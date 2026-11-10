import CryptoKit
import Foundation
import Testing
@testable import Hireva

@Suite(.serialized)
struct VerificationBootstrapTests {
    @Test
    func verificationEventsRespectPrivacyAndExplicitFullTextOptIn() throws {
        let fields: [String: Any] = ["sessionID": "synthetic-session", "count": 1,
            "text": "RAW_CANARY", "questionText": "RAW_CANARY", "answer": "RAW_CANARY",
            "latestQuestion": "RAW_CANARY", "error": "RAW_CANARY", "triggerReason": "RAW_CANARY",
            "futureUnreviewedField": "RAW_CANARY"]
        var settings = AppSettings.default
        settings.diagnosticTraceMode = .metadataOnly
        let metadata = try #require(HirevaVerificationEventPolicy.fieldsForLogging(fields, settings: settings))
        #expect(Set(metadata.keys) == ["sessionID", "count"])
        settings.diagnosticTraceMode = .fullText
        settings.saveTranscriptsLocally = true
        #expect(HirevaVerificationEventPolicy.fieldsForLogging(fields, settings: settings)?["answer"] as? String == "RAW_CANARY")
        settings.saveTranscriptsLocally = false
        #expect(HirevaVerificationEventPolicy.fieldsForLogging(fields, settings: settings)?["answer"] == nil)
        settings.diagnosticTraceMode = .off
        #expect(HirevaVerificationEventPolicy.fieldsForLogging(fields, settings: settings) == nil)
    }

    @Test
    func workMetricsAreExplicitlyAllowedWithoutTextAndRespectOffMode() throws {
        let names = [
            "workMetricsMonotonicNS",
            "verificationPendingTasks",
            "generationActiveTasks",
            "generationRetiringTasks",
            "generationPendingTasks",
            "liveDetectionActiveTasks",
            "liveDetectionRetiringTasks",
            "liveDetectionPendingTasks",
            "capturePendingTasks",
            "captureRetiringRecords",
            "captureFailedTeardownRecords",
            "documentImportActiveTasks",
            "documentImportRetiringTasks",
            "documentImportPendingTasks",
            "documentEmbeddingActiveTasks",
            "documentEmbeddingRetiringTasks",
            "documentEmbeddingPendingTasks",
            "ragPrefetchActiveTasks",
            "ragPrefetchRetiringTasks",
            "ragPrefetchPendingTasks",
            "localParakeetOwnerVisible",
            "parakeetOwnedWorkPresent",
            "parakeetCleanupFailurePresent",
            "diagnosticSamplingIdentityCount",
            "diagnosticSamplingIdentityCapacity",
            "diagnosticSamplingIdentityEvictions"
        ]
        var fields: [String: Any] = Dictionary(uniqueKeysWithValues: names.map { ($0, 0 as Any) })
        fields["futureUnreviewedField"] = "RAW_CANARY"
        fields["answer"] = "RAW_CANARY"
        var settings = AppSettings.default
        settings.diagnosticTraceMode = .metadataOnly
        let permitted = try #require(HirevaVerificationEventPolicy.fieldsForLogging(fields, settings: settings))
        #expect(Set(permitted.keys) == Set(names))
        #expect(permitted.values.allSatisfy { $0 is Int })
        #expect(JSONSerialization.isValidJSONObject(permitted))
        #expect(HirevaVerificationEventPolicy.allows(event: "work_counts", fields: permitted))
        var withoutOptional = permitted
        withoutOptional.removeValue(forKey: "parakeetOwnedWorkPresent")
        withoutOptional.removeValue(forKey: "parakeetCleanupFailurePresent")
        #expect(HirevaVerificationEventPolicy.allows(event: "work_counts", fields: withoutOptional))
        withoutOptional.removeValue(forKey: "generationPendingTasks")
        #expect(!HirevaVerificationEventPolicy.allows(event: "work_counts", fields: withoutOptional))

        // Exercise the actual policy with malformed values under every new
        // metric key. Text and containers must not pass just because the key does.
        let invalidValues: [Any] = [
            "RAW_CANARY", NSString(string: "RAW_CANARY"),
            ["RAW_CANARY"], ["answer": "RAW_CANARY"], NSNull(),
            Data("RAW_CANARY".utf8)
        ]
        for invalidValue in invalidValues {
            var malformed = Dictionary(uniqueKeysWithValues: names.map { ($0, invalidValue) })
            malformed["sessionID"] = "synthetic-session"
            malformed["count"] = 1
            let filtered = try #require(HirevaVerificationEventPolicy.fieldsForLogging(malformed, settings: settings))
            #expect(Set(filtered.keys) == ["sessionID", "count"])
            #expect(JSONSerialization.isValidJSONObject(filtered))
        }
        // NSNumber is a type boundary, not an integer/range validator. The
        // actual emitter uses UInt64 monotonic time and Int counts/0-or-1 indicators.
        let numericValues: [Any] = [0, 1, UInt64(1), 1.5, NSNumber(value: 1), true]
        for numericValue in numericValues {
            let numeric = Dictionary(uniqueKeysWithValues: names.map { ($0, numericValue) })
            let filtered = try #require(HirevaVerificationEventPolicy.fieldsForLogging(numeric, settings: settings))
            #expect(Set(filtered.keys) == Set(names))
            #expect(filtered.values.allSatisfy { $0 is NSNumber })
            #expect(JSONSerialization.isValidJSONObject(filtered))
        }
        settings.diagnosticTraceMode = .off
        #expect(HirevaVerificationEventPolicy.fieldsForLogging(fields, settings: settings) == nil)
    }

    @Test
    func strictVerificationMetadataSurvivesTheConsentFilter() throws {
        var settings = AppSettings.default
        settings.diagnosticTraceMode = .metadataOnly
        let events: [(String, [String: Any])] = [
            ("bootstrap.started", ["runID": "synthetic", "databaseLocation": "isolated_verification_support",
                "scenarioSHA256": String(repeating: "a", count: 64)]),
            ("asr.transcript", ["sessionID": "s", "segmentID": "t", "textCharacters": 12, "textWords": 2,
                "source": "systemAudio", "speaker": "interviewer", "asrProvider": "local_parakeet",
                "isFinal": true, "finalizationReason": "final_accepted"]),
            ("control.queue_overflow", ["count": 8]),
            ("bootstrap.manual_ui_ready", ["synthetic": true]),
            ("ollama.transport.request_count", ["sessionID": "s", "questionID": "q", "generationID": "g", "count": 2]),
        ]
        for (event, fields) in events {
            let filtered = try #require(HirevaVerificationEventPolicy.fieldsForLogging(fields, settings: settings))
            #expect(Set(filtered.keys) == Set(fields.keys))
            #expect(HirevaVerificationEventPolicy.allows(event: event, fields: filtered))
        }
    }

    @Test
    func localAnswerPayloadRequiresTheExplicitSyntheticFullTextEntry() {
        let fields: [String: Any] = ["runID": "r", "sessionID": "s", "questionID": "q", "generationID": "g",
            "launchID": "l", "requestIndex": 0, "attempt": 1, "prompt": "synthetic prompt",
            "modelName": "synthetic model", "thinkingEnabled": false]
        #expect(!HirevaVerificationEventPolicy.allows(event: "local_answer.request_prepared", fields: fields))
        #expect(HirevaVerificationEventPolicy.allows(event: "local_answer.request_prepared", fields: fields,
            allowSyntheticFullText: true))
        var unreviewed = fields
        unreviewed["unexpectedPayload"] = "RAW_CANARY"
        #expect(!HirevaVerificationEventPolicy.allows(event: "local_answer.request_prepared", fields: unreviewed,
            allowSyntheticFullText: true))
        #expect(!HirevaVerificationEventPolicy.allows(event: "unknown.event", fields: fields,
            allowSyntheticFullText: true))
    }

    @Test
    func transcriptEvidenceExcludesSystemStatusAndRecordsInterviewSpeaker() {
        #expect(!HirevaVerificationEventPolicy.recordsTranscript(isSystemSpeaker: true))
        #expect(HirevaVerificationEventPolicy.recordsTranscript(isSystemSpeaker: false))
        #expect(!HirevaVerificationEventPolicy.recordsTranscript(
            isSystemSpeaker: false,
            isFinal: false
        ))
    }

    @Test
    func visibleSuggestionEvidenceRetainsHistoryAndDeduplicatesCurrentCard() {
        let history = ["answer-a", "answer-b"]
        #expect(HirevaVerificationEventPolicy.orderedUniqueCandidates(
            history: history,
            current: "answer-b",
            id: { $0 }
        ) == history)
        #expect(HirevaVerificationEventPolicy.orderedUniqueCandidates(
            history: history,
            current: "answer-c",
            id: { $0 }
        ) == ["answer-a", "answer-b", "answer-c"])
        let payload: [String: Any] = [
            "alignmentVerdict": HirevaVerificationEventPolicy.alignmentVerdictValue(.aligned),
        ]
        #expect(JSONSerialization.isValidJSONObject(payload))
        #expect(payload["alignmentVerdict"] as? String == "aligned")
    }

    @Test
    func verificationEvidenceAllowlistRejectsPathsRawAnswersAndErrors() {
        #expect(HirevaVerificationEventPolicy.allows(
            event: "bootstrap.started",
            fields: ["runID": "synthetic-run", "databaseLocation": "isolated_verification_support", "scenarioSHA256": String(repeating: "a", count: 64)]
        ))
        #expect(!HirevaVerificationEventPolicy.allows(
            event: "bootstrap.started",
            fields: ["databasePath": "private-path-token"]
        ))
        #expect(!HirevaVerificationEventPolicy.allows(
            event: "suggestion.visible",
            fields: ["answer": "private-answer-token"]
        ))
        #expect(!HirevaVerificationEventPolicy.allows(
            event: "suggestion.visible",
            fields: ["questionText": "private-question-token"]
        ))
        #expect(!HirevaVerificationEventPolicy.allows(
            event: "dialogue.decision",
            fields: ["ignoredReason": "private-reason-token"]
        ))
        #expect(!HirevaVerificationEventPolicy.allows(
            event: "app.error",
            fields: ["error": "private-error-token"]
        ))
        #expect(!HirevaVerificationEventPolicy.allows(event: "unknown.event", fields: [:]))
        #expect(HirevaVerificationEventPolicy.finalizationReasonCode("final is longer or similar") == "final_accepted")
        #expect(HirevaVerificationEventPolicy.finalizationReasonCode("provider supplied detail") == "other")
        #expect(HirevaVerificationEventPolicy.verificationTurnID(sessionID: "session-1", turnIndex: 2) == "session-1.2")
    }

    @Test
    func syntheticDocumentSeederSatisfiesProductionOnboardingGate() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("VerificationSeeder-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        let database = try AppDatabase(path: databaseURL)
        let repository = DocumentRepository(database: database)
        let seeded = try HirevaVerificationDocumentSeeder.seed(
            in: repository,
            candidateStatements: [String(repeating: "Swift system audio reliability evidence. ", count: 12)],
            opportunityStatements: [String(repeating: "Role requires macOS release engineering. ", count: 12)]
        )

        #expect(seeded.candidate.type == DocumentType.cv)
        #expect(seeded.opportunity.type == DocumentType.jobDescription)
        #expect(!ProductionContextPolicy.isSynthetic(id: seeded.candidate.id, name: seeded.candidate.title))
        #expect(!ProductionContextPolicy.isSynthetic(id: seeded.opportunity.id, name: seeded.opportunity.title))
        #expect(try repository.isOnboardingComplete())
    }

    @Test
    func typedSyntheticProjectFactsRetainExactSourcesAndMustAllBeAdmitted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TypedVerification-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = DocumentRepository(database: try AppDatabase(path: root.appendingPathComponent("fixture.sqlite")))
        let lines = [
            "I built a small database learning prototype.",
            "I tested transaction rollback with deliberately injected failures.",
            "I compared concurrent updates and index trade offs in the prototype."
        ]
        let statements = [lines.joined(separator: "\n")]
        let seeded = try HirevaVerificationDocumentSeeder.seed(
            in: repository, candidateStatements: statements,
            opportunityStatements: ["The role requires explaining database transactions."],
            candidateEvidenceTypes: ["project"]
        )
        let extraction = StructuredEvidenceExtractor().extract(
            documentID: seeded.candidate.id, classification: .resume,
            content: seeded.candidate.content, persistedChunks: try repository.chunks(type: .cv)
        )
        let evidence = extraction.candidateEvidence
        #expect(evidence.map(\.statement) == lines)
        #expect(evidence.map(\.sourceSpan) == lines.map(Optional.some))
        #expect(evidence.allSatisfy { $0.isUsable && $0.explicitness == .explicit && $0.evidenceType == .project && $0.sourceChunkID != nil })
        func admitted(_ rows: [ProfileEvidence], declared: [String] = statements) -> Bool {
            HirevaVerificationDocumentSeeder.admitsDeclaredCandidateEvidence(
                statements: declared, types: ["project"], documentID: seeded.candidate.id, evidence: rows
            )
        }
        #expect(admitted(evidence))
        #expect(!admitted(Array(evidence.prefix(1))))
        var modified = evidence
        modified[1].explicitness = .inferred
        #expect(!admitted(modified))
        modified = evidence
        modified[1].sourceDocumentID = "different-document"
        #expect(!admitted(modified))
        modified = evidence
        modified[1].sourceSpan = "different-source"
        #expect(!admitted(modified))
        modified = evidence
        modified[1].evidenceType = .skill
        #expect(!admitted(modified))
        #expect(!admitted(evidence, declared: [statements[0] + "\n" + lines[1]]))

        // Untyped product-style extraction retains its conservative behavior.
        let legacy = StructuredEvidenceExtractor().extract(
            documentID: "legacy", classification: .resume, content: statements[0]
        ).candidateEvidence
        #expect(legacy.filter(\.isUsable).count == 1)
        #expect(legacy.suffix(2).allSatisfy { $0.explicitness == .inferred })
    }

    @Test
    func typedSyntheticSectionsResetBetweenEvidenceBlocks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MixedVerification-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = DocumentRepository(database: try AppDatabase(path: root.appendingPathComponent("fixture.sqlite")))
        let statements = ["Designed a synthetic ledger exercise.", "Swift concurrency and SQLite.", "Mentored a small synthetic team."]
        let types = ["project", "skill", "experience"]
        let seeded = try HirevaVerificationDocumentSeeder.seed(
            in: repository, candidateStatements: statements, opportunityStatements: ["Synthetic role requirements."],
            candidateEvidenceTypes: types
        )
        let evidence = StructuredEvidenceExtractor().extract(
            documentID: seeded.candidate.id, classification: .resume, content: seeded.candidate.content
        ).candidateEvidence
        #expect(evidence.map(\.statement) == statements)
        #expect(evidence.map { $0.evidenceType.rawValue } == types)
        #expect(HirevaVerificationDocumentSeeder.admitsDeclaredCandidateEvidence(
            statements: statements, types: types, documentID: seeded.candidate.id, evidence: evidence
        ))
    }

    @Test
    func invalidSyntheticTypesFailBeforeAnyDocumentWrite() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("InvalidTypedVerification-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = DocumentRepository(database: try AppDatabase(path: root.appendingPathComponent("fixture.sqlite")))
        let invalidDeclarations: [([String], [String])] = [
            (["A declared synthetic statement."], []),
            (["A declared synthetic statement."], ["other"]),
            (["A declared synthetic statement."], ["required_skill"]),
            (["A declared synthetic statement."], ["unknown"]),
            (["A declared synthetic statement."], ["project", "skill"]),
            ([], []), ([""], ["project"]), ([" \n\t"], ["project"])
        ]
        for (statements, types) in invalidDeclarations {
            #expect(throws: (any Error).self) {
                try HirevaVerificationDocumentSeeder.seed(
                    in: repository, candidateStatements: statements,
                    opportunityStatements: ["A synthetic role."], candidateEvidenceTypes: types
                )
            }
            #expect(try repository.documents().isEmpty)
        }
        #expect(!HirevaVerificationDocumentSeeder.admitsDeclaredCandidateEvidence(
            statements: [], types: [], documentID: "fixture", evidence: []
        ))
    }

    @Test
    func verificationReadinessAcceptsOnlyUsableContextStates() {
        #expect(HirevaVerificationReadinessPolicy.accepts(.ready, hasUsableCandidateContext: true))
        #expect(HirevaVerificationReadinessPolicy.accepts(.needsReview, hasUsableCandidateContext: true))
        #expect(!HirevaVerificationReadinessPolicy.accepts(.ready, hasUsableCandidateContext: false))
        #expect(!HirevaVerificationReadinessPolicy.accepts(.noDocuments, hasUsableCandidateContext: true))
    }

    @Test
    func configurationRequiresEveryFailClosedInputAndSyntheticScenario() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("VerificationConfig-\(UUID().uuidString)")
        let output = root.appendingPathComponent("output", isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let models = root.appendingPathComponent("models", isDirectory: true)
        let scenario = root.appendingPathComponent("scenario.json")
        defer { try? FileManager.default.removeItem(at: root) }
        for directory in [root, output, support, models] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let scenarioSHA256 = try writeConfigurationScenario(
            to: scenario,
            synthetic: true,
            runID: "verification-test"
        )

        var environment = [
            "HIREVA_VERIFICATION_MODE": "1",
            "HIREVA_VERIFICATION_SCENARIO_PATH": scenario.path,
            "HIREVA_VERIFICATION_SCENARIO_SHA256": scenarioSHA256,
            "HIREVA_VERIFICATION_RUN_NONCE": String(repeating: "a", count: 32),
            "HIREVA_VERIFICATION_OUTPUT_ROOT": output.path,
            "HIREVA_VERIFICATION_APP_SUPPORT_DIR": support.path,
            "HIREVA_VERIFICATION_MODEL_ROOT": models.path,
        ]
        let configuration = try #require(HirevaVerificationConfiguration.load(
            environment: environment,
            bundleSourceRoot: "/definitely/a/different/source/root"
        ))
        #expect(configuration.runID == "verification-test")
        #expect(configuration.runNonce == String(repeating: "a", count: 32))
        #expect(configuration.scenarioSHA256 == scenarioSHA256)
        #expect(configuration.outputDirectory == output.standardizedFileURL)
        #expect(configuration.applicationSupportDirectory == support.standardizedFileURL)
        #expect(configuration.localModelsDirectory == models.standardizedFileURL)
        #expect(configuration.userDefaultsSuiteName.hasSuffix(".\(String(repeating: "a", count: 32))"))

        var secondRunEnvironment = environment
        secondRunEnvironment["HIREVA_VERIFICATION_RUN_NONCE"] = String(repeating: "b", count: 32)
        let secondRun = try #require(HirevaVerificationConfiguration.load(
            environment: secondRunEnvironment,
            bundleSourceRoot: nil
        ))
        #expect(secondRun.userDefaultsSuiteName != configuration.userDefaultsSuiteName)

        let scenarioLink = root.appendingPathComponent("scenario-link.json")
        try FileManager.default.createSymbolicLink(at: scenarioLink, withDestinationURL: scenario)
        var linkedScenario = environment
        linkedScenario["HIREVA_VERIFICATION_SCENARIO_PATH"] = scenarioLink.path
        #expect(HirevaVerificationConfiguration.load(environment: linkedScenario, bundleSourceRoot: nil) == nil)

        let outputLink = root.appendingPathComponent("output-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: outputLink, withDestinationURL: output)
        var linkedOutput = environment
        linkedOutput["HIREVA_VERIFICATION_OUTPUT_ROOT"] = outputLink.path
        #expect(HirevaVerificationConfiguration.load(environment: linkedOutput, bundleSourceRoot: nil) == nil)

        var missingMode = environment
        missingMode.removeValue(forKey: "HIREVA_VERIFICATION_MODE")
        #expect(HirevaVerificationConfiguration.load(environment: missingMode, bundleSourceRoot: nil) == nil)

        var missingDigest = environment
        missingDigest.removeValue(forKey: "HIREVA_VERIFICATION_SCENARIO_SHA256")
        #expect(HirevaVerificationConfiguration.load(environment: missingDigest, bundleSourceRoot: nil) == nil)

        var missingNonce = environment
        missingNonce.removeValue(forKey: "HIREVA_VERIFICATION_RUN_NONCE")
        #expect(HirevaVerificationConfiguration.load(environment: missingNonce, bundleSourceRoot: nil) == nil)

        try FileHandle(forWritingTo: scenario).closeAfterWriting(Data([0x0A]))
        #expect(HirevaVerificationConfiguration.load(environment: environment, bundleSourceRoot: nil) == nil)

        environment["HIREVA_VERIFICATION_SCENARIO_SHA256"] = try writeConfigurationScenario(
            to: scenario,
            synthetic: false,
            runID: "verification-test"
        )
        #expect(HirevaVerificationConfiguration.load(environment: environment, bundleSourceRoot: nil) == nil)
    }

    @Test
    func configurationRejectsRepositoryContainedOutputAndMissingModelRoot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("VerificationContainment-\(UUID().uuidString)")
        let sourceRoot = root.appendingPathComponent("source", isDirectory: true)
        let output = sourceRoot.appendingPathComponent("output", isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let scenario = root.appendingPathComponent("scenario.json")
        defer { try? FileManager.default.removeItem(at: root) }
        for directory in [sourceRoot, output, support] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let scenarioSHA256 = try writeConfigurationScenario(
            to: scenario,
            synthetic: true,
            runID: "containment-test"
        )
        let environment = [
            "HIREVA_VERIFICATION_MODE": "1",
            "HIREVA_VERIFICATION_SCENARIO_PATH": scenario.path,
            "HIREVA_VERIFICATION_SCENARIO_SHA256": scenarioSHA256,
            "HIREVA_VERIFICATION_RUN_NONCE": String(repeating: "c", count: 32),
            "HIREVA_VERIFICATION_OUTPUT_ROOT": output.path,
            "HIREVA_VERIFICATION_APP_SUPPORT_DIR": support.path,
            "HIREVA_VERIFICATION_MODEL_ROOT": root.appendingPathComponent("missing-model-root").path,
        ]

        #expect(HirevaVerificationConfiguration.load(environment: environment, bundleSourceRoot: sourceRoot.path) == nil)
        #expect(HirevaVerificationConfiguration.load(environment: environment, bundleSourceRoot: nil) == nil)
    }

    private func writeConfigurationScenario(
        to url: URL,
        synthetic: Bool,
        runID: String
    ) throws -> String {
        let payload: [String: Any] = [
            "synthetic": synthetic,
            "runID": runID,
            "provenance": [
                "schemaVersion": 1,
                "origin": "project_authored_synthetic_fixture",
                "containsRealPersonalData": false,
                "reviewedForRelease": true,
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        try data.write(to: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

private extension FileHandle {
    func closeAfterWriting(_ data: Data) throws {
        try seekToEnd()
        try write(contentsOf: data)
        try close()
    }
}
