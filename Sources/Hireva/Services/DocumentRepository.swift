import Foundation
import GRDB
import CommonCrypto

public struct CleanRAGIndexRebuildResult: Equatable {
    public let documentsRebuilt: Int
    public let chunksRebuilt: Int
}

enum DocumentIngestionFailureReason: String, Codable, Equatable {
    case documentFormatNotSupported = "document_format_not_supported"
    case documentExtractionFailed = "document_extraction_failed"
    case emptyDocument = "empty_document"
    case profileNeedsReview = "profile_needs_review"
}

struct DocumentIngestionError: LocalizedError, Equatable {
    let reason: DocumentIngestionFailureReason

    var errorDescription: String? {
        reason.rawValue
    }
}

final class DocumentRepository: Sendable {
    private let databaseQueue: DatabaseQueue
    private let meaningfulMinimumCharacters = 80

    init(database: AppDatabase) {
        self.databaseQueue = database.dbQueue
    }

    func saveDocument(type: DocumentType, title: String, content: String, material: ExtractedMaterial? = nil, originalData: Data? = nil) throws -> DocumentRecord {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DocumentIngestionError(reason: .emptyDocument)
        }
        guard !Self.looksLikeUnsupportedDocument(title: title, content: trimmed) else {
            throw DocumentIngestionError(reason: .documentFormatNotSupported)
        }
        let now = Date()
        let existing = try document(type: type)
        
        let sanitizedResult = DocumentTextSanitizer.sanitize(trimmed)
        let sanitizedText = sanitizedResult.sanitizedContent
        guard !sanitizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DocumentIngestionError(reason: .documentExtractionFailed)
        }
        let preview = sanitizedResult.sanitizedPreview
        let warningsStr = sanitizedResult.sanitizationWarnings.joined(separator: "\n")
        
        let record = DocumentRecord(
            id: existing?.id ?? UUID().uuidString,
            type: type,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? type.title : title,
            content: trimmed,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now,
            sanitizedContent: sanitizedText,
            sanitizedPreview: preview,
            sanitizationWarnings: warningsStr
        )
        let chunks = TextChunker.chunks(from: sanitizedText)

        try databaseQueue.write { db in
            try db.execute(
                sql: """
                INSERT INTO documents (
                    id, type, title, content, created_at, updated_at,
                    sanitized_content, sanitized_preview, sanitization_warnings
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    type = excluded.type,
                    title = excluded.title,
                    content = excluded.content,
                    updated_at = excluded.updated_at,
                    sanitized_content = excluded.sanitized_content,
                    sanitized_preview = excluded.sanitized_preview,
                    sanitization_warnings = excluded.sanitization_warnings
                """,
                arguments: [
                    record.id,
                    record.type.rawValue,
                    record.title,
                    record.content,
                    DateCoding.string(from: record.createdAt),
                    DateCoding.string(from: record.updatedAt),
                    record.sanitizedContent,
                    record.sanitizedPreview,
                    record.sanitizationWarnings
                ]
            )
            if let material, let originalData {
                try db.execute(sql: "INSERT OR REPLACE INTO document_sources (document_id, metadata_json, original_data) VALUES (?, ?, ?)", arguments: [record.id, try JSONEncoder().encode(material), originalData])
            } else {
                try db.execute(sql: "DELETE FROM document_sources WHERE document_id = ?", arguments: [record.id])
            }
            try db.execute(sql: "DELETE FROM document_chunks WHERE document_id = ?", arguments: [record.id])
            for (index, chunk) in chunks.enumerated() {
                try db.execute(
                    sql: """
                    INSERT INTO document_chunks (
                        id, document_id, document_type, chunk_index, content, keywords,
                        section_title, word_count, metadata_json, created_at
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        UUID().uuidString,
                        record.id,
                        record.type.rawValue,
                        index,
                        chunk.content,
                        chunk.keywords.joined(separator: ","),
                        chunk.sectionTitle,
                        chunk.wordCount,
                        chunk.metadataJSON,
                        DateCoding.string(from: now)
                    ]
                )
            }
        }
        return record
    }

    private static func looksLikeUnsupportedDocument(title: String, content: String) -> Bool {
        let lowerTitle = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let unsupportedExtensions = [".pdf", ".doc", ".docx", ".pages", ".rtf"]
        if unsupportedExtensions.contains(where: lowerTitle.hasSuffix) {
            return true
        }
        let prefix = String(content.prefix(16))
        return prefix.hasPrefix("%PDF-") || prefix.hasPrefix("PK\u{3}\u{4}")
    }

    func source(documentID: String) throws -> (material: ExtractedMaterial, data: Data)? {
        try databaseQueue.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM document_sources WHERE document_id = ?", arguments: [documentID]) else { return nil }
            return (try JSONDecoder().decode(ExtractedMaterial.self, from: row["metadata_json"] as Data), row["original_data"])
        }
    }

    func document(type: DocumentType) throws -> DocumentRecord? {
        try databaseQueue.read { db in
            let row = try Row.fetchOne(db, sql: "SELECT * FROM documents WHERE type = ? ORDER BY updated_at DESC LIMIT 1", arguments: [type.rawValue])
            return row.map(Self.makeDocument)
        }
    }

    func documents() throws -> [DocumentRecord] {
        try databaseQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM documents ORDER BY updated_at DESC")
                .map(Self.makeDocument)
        }
    }

    func chunks(type: DocumentType) throws -> [DocumentChunk] {
        try databaseQueue.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT document_chunks.*, documents.type AS resolved_document_type
                FROM document_chunks
                JOIN documents ON documents.id = document_chunks.document_id
                WHERE documents.type = ?
                ORDER BY chunk_index ASC
                """,
                arguments: [type.rawValue]
            ).map(Self.makeChunk)
        }
    }

    func chunks(documentID: String) throws -> [DocumentChunk] {
        try databaseQueue.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT * FROM document_chunks WHERE document_id = ? ORDER BY chunk_index ASC",
                arguments: [documentID]
            ).map(Self.makeChunk)
        }
    }

    func deleteDocument(id: String) throws {
        try databaseQueue.write { db in
            try Self.eraseEvidenceCopies(documentID: id, db: db)
            try db.execute(
                sql: "DELETE FROM suggestion_card_retrieved_chunks WHERE document_id = ?",
                arguments: [id]
            )
            try db.execute(sql: "DELETE FROM documents WHERE id = ?", arguments: [id])
        }
    }

    // Deletion is the privacy exception to immutable historical evidence: retain
    // citation IDs as tombstones, but erase the requested source and its copies.
    static func eraseEvidenceCopies(documentID: String, db: Database) throws {
        let snapshots = try Row.fetchAll(db, sql: "SELECT id, payload_json FROM interview_context_snapshots")
        let affectedSnapshots = Set(try snapshots.compactMap { row -> String? in
            let data: Data = row["payload_json"]
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let evidence = object?["candidateEvidence"] as? [[String: Any]] ?? []
            return evidence.contains { $0["sourceDocumentID"] as? String == documentID } ? (row["id"] as String) : nil
        })
        for row in try Row.fetchAll(db, sql: "SELECT session_id, payload_json FROM practice_runs") {
            var run = try JSONDecoder().decode(PracticeRun.self, from: row["payload_json"] as Data)
            var changed = false
            for index in run.attempts.indices {
                let attempt = run.attempts[index]
                guard affectedSnapshots.contains(attempt.contextSnapshotID ?? run.snapshotID ?? "") else { continue }
                func dependsOnCandidate(_ task: InterviewTaskDescriptor?) -> Bool {
                    task?.decision?.usesCandidateEvidence ?? task?.requiresPersonalEvidence ?? true
                }
                var affected = false
                if dependsOnCandidate(attempt.task) {
                    run.attempts[index].feedback = nil
                    run.attempts[index].hinted = attempt.hinted || attempt.feedback != nil
                    affected = true
                }
                if let oldVersions = attempt.corrections {
                    for old in oldVersions.indices where dependsOnCandidate(oldVersions[old].task) {
                        run.attempts[index].corrections?[old].feedback = nil
                        affected = true
                    }
                }
                guard affected else { continue }
                try db.execute(sql: "DELETE FROM knowledge_reviews WHERE id = ?", arguments: [attempt.id])
                changed = true
            }
            if changed {
                try db.execute(sql: "UPDATE practice_runs SET payload_json = ? WHERE session_id = ?", arguments: [try JSONEncoder().encode(run), run.sessionID])
                try db.execute(sql: "DELETE FROM recap_reports WHERE session_id = ?", arguments: [run.sessionID])
                try db.execute(sql: "DELETE FROM recap_unit_cache WHERE session_id = ?", arguments: [run.sessionID])
            }
        }
        func redact(_ value: Any) -> Any {
            if let items = value as? [Any] { return items.map(redact) }
            guard var object = value as? [String: Any] else { return value }
            if object["sourceDocumentID"] as? String == documentID {
                object["statement"] = "[Source deleted]"
                object["sourceSpan"] = NSNull()
                object["confirmation"] = NSNull()
                object["explicitness"] = "user_rejected"
            }
            if let ids = object["sourceDocumentIDs"] as? [String], ids.contains(documentID) {
                object["sourceDocumentIDs"] = ids.filter { $0 != documentID }
                object["generatedSummary"] = NSNull()
            }
            return object.mapValues(redact)
        }
        for table in ["candidate_profiles", "opportunity_contexts", "interview_context_snapshots"] {
            for row in try Row.fetchAll(db, sql: "SELECT id, payload_json FROM \(table)") {
                let data: Data = row["payload_json"]
                let object = try JSONSerialization.jsonObject(with: data)
                let redacted = try JSONSerialization.data(withJSONObject: redact(object), options: [.sortedKeys])
                try db.execute(sql: "UPDATE \(table) SET payload_json = ? WHERE id = ?", arguments: [redacted, row["id"] as String])
            }
        }
        for row in try Row.fetchAll(db, sql: "SELECT id, payload_json FROM preparation_records WHERE kind = 'story-draft'") {
            let data: Data = row["payload_json"]
            if let draft = try? JSONDecoder().decode(StoryDraft.self, from: data), draft.sourceDocumentIDs.contains(documentID) {
                try db.execute(sql: "DELETE FROM preparation_records WHERE id = ?", arguments: [row["id"] as String])
            }
        }
        try db.execute(sql: "UPDATE suggestion_cards SET prompt_context_preview = NULL, strategy = '[Source deleted]', caution = NULL, say_first = '[Source deleted]', key_points_json = '[]', follow_up_ready_json = '[]', evidence_used_json = '[]', raw_json = NULL WHERE id IN (SELECT suggestion_card_id FROM suggestion_card_retrieved_chunks WHERE document_id = ?)", arguments: [documentID])
        try db.execute(sql: "UPDATE suggestion_card_retrieved_chunks SET full_content = '[Source deleted]', content_preview = '[Source deleted]', keywords_json = '[]', section_title = NULL, word_count = 0 WHERE document_id = ?", arguments: [documentID])
    }

    func onboardingCompletion() throws -> (hasCV: Bool, hasJD: Bool) {
        let cv = try document(type: .cv)
        let jd = try document(type: .jobDescription)
        return (
            hasMeaningfulContent(cv?.content),
            hasMeaningfulContent(jd?.content)
        )
    }

    func isOnboardingComplete() throws -> Bool {
        let completion = try onboardingCompletion()
        return completion.hasCV && completion.hasJD
    }

    func deleteAllDocuments() throws {
        try databaseQueue.write { db in
            try db.execute(sql: "DELETE FROM interview_context_snapshots")
            try db.execute(sql: "DELETE FROM candidate_profiles")
            try db.execute(sql: "DELETE FROM opportunity_contexts")
            try db.execute(sql: "DELETE FROM preparation_records")
            try db.execute(sql: "DELETE FROM suggestion_card_retrieved_chunks")
            try db.execute(sql: "DELETE FROM documents")
        }
    }

    func latexPollutedChunkCount() throws -> Int {
        try databaseQueue.read { db in
            let contents = try String.fetchAll(
                db,
                sql: """
                SELECT content
                FROM document_chunks
                """
            )
            return contents.filter(DocumentTextSanitizer.containsResidualLatexFormattingNoise).count
        }
    }

    @discardableResult
    func rebuildCleanRAGIndex() throws -> CleanRAGIndexRebuildResult {
        let storedDocuments = try documents()
        let now = Date()
        var chunksRebuilt = 0

        try databaseQueue.write { db in
            for document in storedDocuments {
                let rawContent = document.content.trimmingCharacters(in: .whitespacesAndNewlines)
                let sanitized = DocumentTextSanitizer.sanitize(rawContent)
                let chunks = TextChunker.chunks(from: sanitized.sanitizedContent)
                chunksRebuilt += chunks.count

                try db.execute(
                    sql: """
                    UPDATE documents
                    SET content = ?,
                        sanitized_content = ?,
                        sanitized_preview = ?,
                        sanitization_warnings = ?
                    WHERE id = ?
                    """,
                    arguments: [
                        rawContent,
                        sanitized.sanitizedContent,
                        sanitized.sanitizedPreview,
                        sanitized.sanitizationWarnings.joined(separator: "\n"),
                        document.id
                    ]
                )

                try db.execute(
                    sql: "DELETE FROM document_chunks WHERE document_id = ?",
                    arguments: [document.id]
                )

                for (index, chunk) in chunks.enumerated() {
                    try db.execute(
                        sql: """
                        INSERT INTO document_chunks (
                            id, document_id, document_type, chunk_index, content, keywords,
                            section_title, word_count, metadata_json, created_at
                        )
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """,
                        arguments: [
                            UUID().uuidString,
                            document.id,
                            document.type.rawValue,
                            index,
                            chunk.content,
                            chunk.keywords.joined(separator: ","),
                            chunk.sectionTitle,
                            chunk.wordCount,
                            chunk.metadataJSON,
                            DateCoding.string(from: now)
                        ]
                    )
                }
            }
        }

        return CleanRAGIndexRebuildResult(
            documentsRebuilt: storedDocuments.count,
            chunksRebuilt: chunksRebuilt
        )
    }

    private func hasMeaningfulContent(_ content: String?) -> Bool {
        guard let content else { return false }
        return content.trimmingCharacters(in: .whitespacesAndNewlines).count >= meaningfulMinimumCharacters
    }

    private static func makeDocument(row: Row) -> DocumentRecord {
        DocumentRecord(
            id: row["id"],
            type: DocumentType(rawValue: row["type"]) ?? .cv,
            title: row["title"],
            content: row["content"],
            createdAt: DateCoding.date(from: row["created_at"]),
            updatedAt: DateCoding.date(from: row["updated_at"]),
            sanitizedContent: row["sanitized_content"],
            sanitizedPreview: row["sanitized_preview"],
            sanitizationWarnings: row["sanitization_warnings"]
        )
    }

    private static func makeChunk(row: Row) -> DocumentChunk {
        let typeString: String = row["resolved_document_type"] ?? row["document_type"]
        let keywordsString: String? = row["keywords"]
        
        let embeddingData: Data? = row["embedding"]
        let embeddingModel: String? = row["embedding_model"]
        let embeddingProvider: String? = row["embedding_provider"]
        let embeddingDimension: Int? = row["embedding_dimension"]
        let embeddingContentHash: String? = row["embedding_content_hash"]
        let embeddingCreatedAtStr: String? = row["embedding_created_at"]
        let embeddingCreatedAt = embeddingCreatedAtStr.flatMap { DateCoding.date(from: $0) }

        return DocumentChunk(
            id: row["id"],
            documentID: row["document_id"],
            documentType: DocumentType(rawValue: typeString) ?? .cv,
            chunkIndex: row["chunk_index"],
            content: row["content"],
            keywords: keywordsString?.split(separator: ",").map(String.init) ?? [],
            sectionTitle: row["section_title"],
            wordCount: row["word_count"],
            metadataJSON: row["metadata_json"],
            createdAt: DateCoding.date(from: row["created_at"]),
            embedding: embeddingData,
            embeddingModel: embeddingModel,
            embeddingProvider: embeddingProvider,
            embeddingDimension: embeddingDimension,
            embeddingContentHash: embeddingContentHash,
            embeddingCreatedAt: embeddingCreatedAt
        )
    }

    // MARK: - Embedding Repository Extensions

    func chunksWithEmbeddings(type: DocumentType) throws -> [DocumentChunk] {
        try databaseQueue.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT document_chunks.*, documents.type AS resolved_document_type
                FROM document_chunks
                JOIN documents ON documents.id = document_chunks.document_id
                WHERE documents.type = ? AND document_chunks.embedding IS NOT NULL
                ORDER BY chunk_index ASC
                """,
                arguments: [type.rawValue]
            ).map(Self.makeChunk)
        }
    }

    struct EmbeddingSource {
        let chunk: DocumentChunk
        // Keep the exact stored representation, avoiding Date round-trip loss.
        let documentRevision: String
    }

    func embeddingSources(type: DocumentType? = nil) throws -> [EmbeddingSource] {
        try databaseQueue.read { db in
            let sql = """
            SELECT document_chunks.*, documents.type AS resolved_document_type,
                   documents.updated_at AS expected_document_revision
            FROM document_chunks
            JOIN documents ON documents.id = document_chunks.document_id
            """
            let rows: [Row]
            if let type {
                rows = try Row.fetchAll(db, sql: sql + " WHERE documents.type = ? ORDER BY chunk_index ASC", arguments: [type.rawValue])
            } else {
                rows = try Row.fetchAll(db, sql: sql + " ORDER BY chunk_index ASC")
            }
            return rows.map { EmbeddingSource(chunk: Self.makeChunk(row: $0), documentRevision: $0["expected_document_revision"]) }
        }
    }

    private static let unchangedEmbeddingSource = """
        document_chunks.id = ? AND document_chunks.document_id = ?
        AND document_chunks.content = ? AND document_chunks.section_title IS ?
        AND EXISTS (SELECT 1 FROM documents
                    WHERE documents.id = document_chunks.document_id AND documents.updated_at = ? AND documents.type = ?)
        """

    func embeddingSourceIsCurrent(_ source: EmbeddingSource) throws -> Bool {
        try databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT 1 FROM document_chunks WHERE " + Self.unchangedEmbeddingSource,
                arguments: [source.chunk.id, source.chunk.documentID, source.chunk.content, source.chunk.sectionTitle, source.documentRevision, source.chunk.documentType.rawValue]) != nil
        }
    }

    /// Identity/content admission and vector writing are one SQLite transaction.
    /// A missing or replaced source is a rejection, never an INSERT or success.
    @discardableResult
    func updateChunkEmbeddingIfUnchanged(source: EmbeddingSource, embedding: [Float], model: String,
                                         provider: String, dimension: Int, contentHash: String) throws -> Bool {
        let data = VectorStore.encodeEmbedding(embedding)
        let now = DateCoding.string(from: Date())
        return try databaseQueue.write { db in
            try db.execute(sql: """
                UPDATE document_chunks
                SET embedding = ?, embedding_model = ?, embedding_provider = ?,
                    embedding_dimension = ?, embedding_content_hash = ?, embedding_created_at = ?
                WHERE
                """ + " " + Self.unchangedEmbeddingSource,
                arguments: [data, model, provider, dimension, contentHash, now,
                    source.chunk.id, source.chunk.documentID, source.chunk.content, source.chunk.sectionTitle, source.documentRevision, source.chunk.documentType.rawValue])
            return db.changesCount == 1
        }
    }

    // Compatibility for synchronous explicit vector seeding. Async production
    // callers freeze an EmbeddingSource before their provider await and use the
    // conditional operation above; this entry no longer owns another SQL writer.
    func updateChunkEmbedding(chunkID: String, embedding: [Float], model: String,
                              provider: String, dimension: Int, contentHash: String) throws {
        guard let source = try embeddingSources().first(where: { $0.chunk.id == chunkID }) else { return }
        try updateChunkEmbeddingIfUnchanged(source: source, embedding: embedding, model: model,
            provider: provider, dimension: dimension, contentHash: contentHash)
    }

    func allChunks() throws -> [DocumentChunk] {
        try databaseQueue.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT document_chunks.*, documents.type AS resolved_document_type
                FROM document_chunks
                JOIN documents ON documents.id = document_chunks.document_id
                ORDER BY chunk_index ASC
                """
            ).map(Self.makeChunk)
        }
    }

    func calculateContentHash(
        content: String,
        sectionTitle: String?,
        chunkerVersion: String = "v1",
        provider: String,
        modelName: String,
        dimension: Int
    ) -> String {
        let secTitle = sectionTitle ?? ""
        let raw = content + "|" + secTitle + "|" + chunkerVersion + "|" + provider + "|" + modelName + "|" + String(dimension)
        guard let data = raw.data(using: .utf8) else { return "" }
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes {
            _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &hash)
        }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    func embeddingCoverage(currentProvider: String, currentModel: String) throws -> EmbeddingCoverage {
        let chunks = try allChunks()
        let total = chunks.count
        
        let validChunks = chunks.filter { chunk in
            guard let hash = chunk.embeddingContentHash,
                  let provider = chunk.embeddingProvider,
                  let model = chunk.embeddingModel,
                  let dim = chunk.embeddingDimension,
                  chunk.embedding != nil else {
                return false
            }
            let expectedHash = calculateContentHash(
                content: chunk.content,
                sectionTitle: chunk.sectionTitle,
                provider: currentProvider,
                modelName: currentModel,
                dimension: dim
            )
            return hash == expectedHash && provider == currentProvider && model == currentModel
        }
        
        let chunksWithEmbeddings = validChunks.count
        let coveragePercent = total > 0 ? (Double(chunksWithEmbeddings) / Double(total) * 100.0) : 100.0
        let staleChunksCount = total - chunksWithEmbeddings
        let dimension = validChunks.first?.embeddingDimension
        
        return EmbeddingCoverage(
            totalChunks: total,
            chunksWithEmbeddings: chunksWithEmbeddings,
            coveragePercent: coveragePercent,
            modelName: currentModel,
            provider: currentProvider,
            dimension: dimension,
            staleChunksCount: staleChunksCount
        )
    }
}

public struct EmbeddingCoverage: Codable, Equatable {
    public let totalChunks: Int
    public let chunksWithEmbeddings: Int
    public let coveragePercent: Double
    public let modelName: String?
    public let provider: String?
    public let dimension: Int?
    public let staleChunksCount: Int
}
