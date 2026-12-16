import Foundation
import NaturalLanguage

struct RawTranscriptSegment: Equatable {
    var text: String
    var isFinal: Bool
}

struct AcceptedQuestionCandidate: Equatable {
    var text: String
    var confidence: Double
    var intent: QuestionIntent
    var answerStrategy: AnswerStrategy
    var answerRelevanceIntent: AnswerRelevanceIntent
    var duplicateKey: String
    var sourceStartUTF16: Int
    var sourceEndUTF16: Int
}

/// Pure transcript-to-question pipeline. It must not mutate UI state, write the
/// database, call providers, or own generation tasks.
enum QuestionCandidatePipeline {
    /// Complete deictic requests are distinct from truncated ASR. This only
    /// qualifies an utterance for contextual resolution; it never selects facts.
    static func isContextDependentRequest(_ text: String) -> Bool {
        let text = QuestionTextUtilities.collapse(text)
        guard text.count <= 180, !text.contains("…"), !text.contains("..."),
              text.filter({ $0 == "?" || $0 == "？" }).count <= 1 else { return false }
        if text.lowercased().hasPrefix("if ") {
            guard let comma = text.firstIndex(of: ",") else { return false }
            let mainClause = String(text[text.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
            guard QuestionCompletenessGate.isCompleteQuestion(mainClause, isFinal: true) ||
                    (!mainClause.lowercased().hasPrefix("if ") && QuestionRuntimeAcceptanceGuard.isVagueFollowUp(mainClause)) else { return false }
        }
        if QuestionRuntimeAcceptanceGuard.isVagueFollowUp(text) { return true }
        guard QuestionLanguageSupport.containsHan(text) else { return false }
        return QuestionLanguageSupport.completeChineseRequest(text, isFinal: true) &&
            ["这个", "那个", "这样", "那样", "刚才", "上述"].contains(where: text.contains)
    }

    private static let maxInputCharacters = 2_400
    private static let maxExtractedQuestions = 12

    static func extract(from text: String, isFinal: Bool = true, allowContextDependent: Bool = false) -> [AcceptedQuestionCandidate] {
        extract(from: RawTranscriptSegment(text: text, isFinal: isFinal), allowContextDependent: allowContextDependent)
    }

    static func extract(from segment: RawTranscriptSegment, allowContextDependent: Bool = false) -> [AcceptedQuestionCandidate] {
        if allowContextDependent, segment.isFinal, isContextDependentRequest(segment.text) {
            let text = QuestionTextUtilities.collapse(segment.text)
            return [.init(text: text, confidence: 0.8, intent: .unclear, answerStrategy: .clarifyFirst,
                answerRelevanceIntent: .generic, duplicateKey: SemanticDuplicateKeyBuilder.key(for: text),
                sourceStartUTF16: 0, sourceEndUTF16: (segment.text as NSString).length)]
        }
        guard QuestionLanguageSupport.wordCount(segment.text) >= 3 else {
            return []
        }

        // Split against the recognizer's formatted source text so provenance
        // offsets remain stable. Canonicalization can change string length and
        // therefore happens independently inside each source slice.
        let bounded = String(segment.text.prefix(maxInputCharacters))
        let rawQuestions = QuestionLanguageSupport.containsHan(bounded)
            ? (QuestionLanguageSupport.sentenceSlices(bounded) + MultiQuestionSplitter.splitWithRanges(bounded)).sorted { $0.startUTF16 < $1.startUTF16 }
            : MultiQuestionSplitter.splitWithRanges(bounded)
        var questions: [AcceptedQuestionCandidate] = []
        var sourceSliceWasTerminated: [Bool] = []

        for raw in rawQuestions {
            // A splitter slice extends to the next question start. When the
            // recognizer supplied punctuation, exclude any intervening
            // interviewer statement from both the candidate and its source
            // span.
            let sourceSlice: String
            if let questionMark = raw.text.firstIndex(where: { $0 == "?" || $0 == "？" }),
               !shouldKeepCompoundQuestionTail(after: questionMark, in: raw.text) {
                sourceSlice = String(raw.text[...questionMark])
            } else {
                sourceSlice = raw.text
            }
            let canonicalSlice = ASRCanonicalizer.canonicalizeTerms(
                normalizeCoordinatedQuestionPunctuation(sourceSlice)
            )
            let questionText = RawQuestionCleaner.clean(canonicalSlice)
            guard QuestionCompletenessGate.isCompleteQuestion(questionText, isFinal: segment.isFinal),
                  !RawQuestionCleaner.isSmallTalkOnly(questionText) else {
                continue
            }

            let classified = IntentRouter.transcriptClassification(for: questionText)
            let extracted = AcceptedQuestionCandidate(
                text: questionText,
                confidence: classified.confidence,
                intent: classified.intent,
                answerStrategy: classified.strategy,
                answerRelevanceIntent: IntentRouter.answerIntent(for: questionText),
                duplicateKey: SemanticDuplicateKeyBuilder.key(for: questionText),
                sourceStartUTF16: raw.startUTF16,
                sourceEndUTF16: raw.startUTF16 + (sourceSlice as NSString).length
            )
            if let existingIndex = questions.firstIndex(where: {
                $0.duplicateKey == extracted.duplicateKey &&
                    max($0.sourceStartUTF16, extracted.sourceStartUTF16) < min($0.sourceEndUTF16, extracted.sourceEndUTF16)
            }) {
                if extracted.text.count >= questions[existingIndex].text.count {
                    questions[existingIndex] = extracted
                    sourceSliceWasTerminated[existingIndex] = sourceSlice.contains("?") || sourceSlice.contains("？")
                }
                continue
            }
            if let existingIndex = questions.firstIndex(where: {
                $0.duplicateKey == extracted.duplicateKey ||
                    SemanticDuplicateKeyBuilder.areDuplicates($0.text, extracted.text)
            }),
               !sourceSliceWasTerminated[existingIndex] {
                // Consecutive unpunctuated variants in one ASR callback are a
                // recognizer correction/expansion, not a second utterance.
                // Keep the more complete physical span. A terminated first
                // occurrence remains distinct so an explicit later repeat is
                // preserved.
                if extracted.text.count >= questions[existingIndex].text.count {
                    questions[existingIndex] = extracted
                    sourceSliceWasTerminated[existingIndex] = sourceSlice.contains("?") || sourceSlice.contains("？")
                }
                continue
            }
            if let existingIndex = questions.indices.first(where: {
                !sourceSliceWasTerminated[$0] &&
                    isShortUnpunctuatedExpansion(questions[$0].text, extracted.text)
            }) {
                if extracted.text.count >= questions[existingIndex].text.count {
                    questions[existingIndex] = extracted
                    sourceSliceWasTerminated[existingIndex] = sourceSlice.contains("?") || sourceSlice.contains("？")
                }
                continue
            }
            if questions.contains(where: { existing in
                let overlaps = max(existing.sourceStartUTF16, extracted.sourceStartUTF16) < min(existing.sourceEndUTF16, extracted.sourceEndUTF16)
                let existingText = existing.text.lowercased()
                let extractedText = extracted.text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "?.! "))
                return overlaps && extractedText.split(whereSeparator: \.isWhitespace).count <= 5 && existingText.contains(extractedText)
            }) {
                continue
            }
            // Keep semantically repeated questions when they occupy distinct
            // source spans. Ingress provenance decides whether the later span
            // is an intentional repeat or cumulative replay.
            questions.append(extracted)
            sourceSliceWasTerminated.append(sourceSlice.contains("?") || sourceSlice.contains("？"))
            if questions.count >= maxExtractedQuestions { break }
        }

        return removingBoundaryContaminatedCandidates(from: questions)
    }

    private static func isShortUnpunctuatedExpansion(_ existing: String, _ candidate: String) -> Bool {
        let existingText = QuestionTextUtilities.collapse(existing)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "?.! "))
        let candidateText = QuestionTextUtilities.collapse(candidate)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "?.! "))
        let shorter: String
        let longer: String
        if existingText.count <= candidateText.count {
            shorter = existingText
            longer = candidateText
        } else {
            shorter = candidateText
            longer = existingText
        }
        guard longer.hasPrefix(shorter) else { return false }
        let suffix = String(longer.dropFirst(shorter.count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixWords = suffix.split(whereSeparator: \.isWhitespace)
        guard !suffixWords.isEmpty, suffixWords.count <= 4 else { return false }
        let independentQuestionStarts = ["what ", "how ", "why ", "when ", "where ", "which ", "who ", "could ", "would ", "can ", "do ", "did ", "is ", "are "]
        return !independentQuestionStarts.contains { suffix.hasPrefix($0) }
    }

    /// Removes a splitter artifact only when both clean halves are already
    /// present as independent candidates. This preserves genuine compound
    /// questions while rejecting a cumulative-ASR span that accidentally
    /// concatenates two questions already extracted from adjacent spans.
    private static func removingBoundaryContaminatedCandidates(
        from questions: [AcceptedQuestionCandidate]
    ) -> [AcceptedQuestionCandidate] {
        guard questions.count >= 3 else { return questions }
        let normalized = questions.map { SemanticDuplicateKeyBuilder.key(for: $0.text) }
        return questions.indices.compactMap { index in
            let candidate = normalized[index]
            let isContaminated = questions.indices.contains { prefixIndex in
                guard prefixIndex != index else { return false }
                let prefix = normalized[prefixIndex]
                guard candidate.count > prefix.count,
                      candidate.hasPrefix(prefix) else { return false }
                let suffix = String(candidate.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard suffix.split(whereSeparator: \.isWhitespace).count >= 3 else { return false }
                return questions.indices.contains { suffixIndex in
                    guard suffixIndex != index, suffixIndex != prefixIndex else { return false }
                    let cleanSuffix = normalized[suffixIndex]
                    return suffix == cleanSuffix ||
                        suffix.hasPrefix(cleanSuffix) ||
                        cleanSuffix.hasPrefix(suffix)
                }
            }
            return isContaminated ? nil : questions[index]
        }
    }

    private static func normalizeCoordinatedQuestionPunctuation(_ text: String) -> String {
        QuestionTextUtilities.regexReplace(
            #"\?\s+and\s+(how|what|why|which)\b"#,
            in: text,
            with: ", and $1"
        )
    }

    private static func shouldKeepCompoundQuestionTail(after questionMark: String.Index, in text: String) -> Bool {
        let tailStart = text.index(after: questionMark)
        guard tailStart < text.endIndex else { return false }
        let tail = String(text[tailStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerTail = tail.lowercased()
        let prefix = String(text[..<questionMark]).lowercased()
        if ["and how ", "and what ", "and why ", "and which "].contains(where: lowerTail.hasPrefix) {
            return true
        }
        if lowerTail.hasPrefix("what made ") {
            return prefix.contains("system") ||
                prefix.contains("project") ||
                prefix.contains("pipeline")
        }
        return prefix.hasPrefix("what did you do before") &&
            lowerTail.hasPrefix("were you") &&
            (lowerTail.contains("background") || lowerTail.contains("projects") || lowerTail.contains("experience"))
    }
}

enum MultiQuestionSplitter {
    struct QuestionSlice: Equatable {
        let text: String
        let startUTF16: Int
        let endUTF16: Int
    }

    static func split(_ text: String) -> [String] {
        splitWithRanges(text).map(\.text)
    }

    static func splitWithRanges(_ text: String) -> [QuestionSlice] {
        let bounded = text
        let starts = questionStarts(in: bounded)
        guard !starts.isEmpty else { return [] }

        var questions: [QuestionSlice] = []
        let boundedUTF16Length = (bounded as NSString).length
        for index in starts.indices {
            let start = starts[index]
            let end = index + 1 < starts.count ? starts[index + 1] : boundedUTF16Length
            guard start < end else { continue }
            let startIndex = String.Index(utf16Offset: start, in: bounded)
            let endIndex = String.Index(utf16Offset: end, in: bounded)
            guard startIndex <= endIndex, endIndex <= bounded.endIndex else {
                continue
            }
            questions.append(QuestionSlice(
                text: String(bounded[startIndex..<endIndex]),
                startUTF16: start,
                endUTF16: end
            ))
        }
        return questions
    }

    // These source-defined patterns are immutable and independent of an utterance.
    // Compile once; matching still reads only the caller's copied source value.
    private static let questionStartExpressions: [NSRegularExpression] = {
        let auxiliaryQuestionStarts = [
            "\\bcould\\s+you\\b",
            "\\bcan\\s+you\\b",
            "\\bwould\\s+you\\b",
            "\\bdo\\s+you\\s+have\\b",
            "\\bdid\\s+you\\b",
            "\\bhave\\s+you\\b",
            "\\bis\\s+there\\b",
            "\\bwas\\s+it\\b",
            "\\bwere\\s+you\\b",
            "\\bwill\\s+you\\b",
            #"(?:^|(?<=[.!?]\s))(?:you|your|we|it|this|that|the)\b[^.!?\n]{3,180}(?:,\s*(?:right|correct)\s*\??|\s+(?:right|correct)\s*\?)\s*$"#
        ]
        let imperativeQuestionStarts = [
            #"^(?:compare(?:\s+and\s+contrast)?|contrast|distinguish)\s+[^.!?\n]{1,120}\s+(?:and|with|to|from|versus)\s+(?!(?:the|an?|our|your|their)\s*[.!?]?\s*$)\w+"#,
            "\\btell\\s+me\\s+about\\b",
            "\\btell\\s+us\\s+about\\b",
            "\\btell\\s+(?:me|us)\\s+(?:how|what|why|which|where|when)\\b",
            "\\bwalk\\s+me\\s+through\\b",
            "\\bdescribe\\b",
            "\\bexplain\\b",
            "\\bgive\\s+me\\s+an\\s+example\\b",
            "\\btalk\\s+about\\b",
            "\\belaborate\\b",
            "\\bimagine(?:\\s+that)?\\b"
        ]
        let conditionalQuestionStarts = [
            "\\balso,?\\s+if\\b",
            "\\bnow,?\\s+if\\b",
            "\\band\\s+if\\b",
            "\\bwhat\\s+about\\s+if\\b",
            "\\bif\\s+(?:your|you|the|same)\\b",
            "\\bsuppose\\b"
        ]
        let whQuestionStarts = [
            #"^what\s+(?:evidence|limitation|constraint|risk|result|baseline|trade-?off)\s+(?:[-a-z0-9'’]+\s+){0,12}(?:prepares|matters|supports|shows|demonstrates|limits|affects)\s+\w+"#,
            "\\bwhat\\s+(?:happened|happens)\\b",
            "^what\\s+(?:causes|caused|creates|created|prevents|prevented|affects|affected|attracts|attracted|motivates|motivated)\\b",
            "\\bwhat\\s+questions?\\s+(?:would|do|should|could)\\b",
            "\\bwhat\\s+(?:did|does|do|was|were|would|could|should|made|makes)\\b",
            "^what\\s+(?:is|are)\\b",
            #"^what\s+(?:[-a-z0-9'’]+\s+){1,8}can\s+you\b"#,
            #"^what\s+kind\s+of\s+(?:[-a-z0-9'’]+\s+){1,12}helps?\s+you\s+[-a-z0-9'’]+"#,
            "^what\\s+(?:[-a-z0-9'’]+\\s+){1,7}[a-z]{3,}(?:s|ed)\\s+(?:how|why|what|which|who|where|when|your|you|the|this|that|a|an)\\b",
            "\\bwhat\\s+(?!(?:is|are)\\b)(?:[-a-z0-9'’]+\\s+){1,5}(?:did|does|do|was|were|would|could|should|created|caused|needed|mattered|failed)\\b",
            "\\bwhich\\s+robots?\\s+have\\s+you\\b",
            "\\bwhich\\s+(?:[-a-z0-9'’]+\\s+){0,8}(?:did|does|do|was|were|would|could|should|became|created|caused|made|failed|mattered|part|component|module|subsystem|stage|step)\\b",
            "\\band\\s+how\\s+did\\b",
            "\\bbefore\\b.{0,140}\\bwhat\\s+(?:[a-z0-9'’]+\\s+){0,8}(?:did|does|do|was|were|would|could|should|needed|mattered|failed)\\b",
            "\\bhow\\s+did\\b",
            "\\bhow\\s+do\\b",
            "\\bhow\\s+does\\b",
            "\\bhow\\s+can\\b",
            "\\bhow\\s+are\\s+you\\b",
            "\\bhow\\s+would\\b",
            "\\bhow\\s+should\\b",
            "\\bhow\\s+comfortable\\b",
            "\\bwhy\\s+are\\s+you\\b",
            "\\bwhy\\s+(?:is|are|was|were|should|can|could|would|will|may|must|does)\\b",
            "\\bwhy\\s+did\\b",
            "\\bwhy\\s+do\\b",
            "\\bwhy\\s+might\\b",
            "^where\\s+(?:did|does|do|was|were|would|could|should|is|are|can)\\b",
            "^which\\s+(?:parts?|aspects?|areas?)\\b",
            "^what\\s+(?:part|aspect|area)\\b"
        ]
        let contextualQuestionStarts = [
            "\\bprior\\s+to\\s+your\\s+msc\\b"
        ]
        let temporalQuestionStarts = [
            "\\bwhen\\b",
            "\\bwhen\\b.{0,120}\\b(?:how|what|which|why)\\b",
            "\\bwhen\\s+you\\s+(?:moved|move)\\b",
            "\\bbefore\\b.{0,140}\\b(?:how|what|which|why)\\b",
            "\\bsince\\b.{0,140}\\b(?:how|what|which|why)\\b"
        ]
        let patterns = auxiliaryQuestionStarts +
            imperativeQuestionStarts +
            conditionalQuestionStarts +
            whQuestionStarts +
            temporalQuestionStarts +
            contextualQuestionStarts
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }()

    static func questionStarts(in source: String) -> [Int] {
        recognizedQuestionStarts(in: source).map { start in
            attachedScopeRange(in: source, before: start)?.location ?? start
        }
    }

    /// The scope stays in the displayed question, while completeness still
    /// checks its interrogative clause (a prefix cannot complete a fragment).
    static func mainClauseOfScopedQuestion(in source: String) -> String? {
        guard let start = recognizedQuestionStarts(in: source).first,
              start > 0,
              attachedScopeRange(in: source, before: start)?.location == 0 else { return nil }
        return String(source[String.Index(utf16Offset: start, in: source)...])
    }

    private static let scopePrefixExpression = try? NSRegularExpression(
        pattern: #"(?:^|[.!?])\s*((?:(?:in|during|within|for)\s+|your\s+)[^,.!?;\n]{1,140},\s*)$"#,
        options: [.caseInsensitive]
    )

    private static func attachedScopeRange(in source: String, before start: Int) -> NSRange? {
        let preceding = (source as NSString).substring(to: start)
        return scopePrefixExpression?.firstMatch(in: preceding,
            range: NSRange(location: 0, length: (preceding as NSString).length))?.range(at: 1)
    }

    private static let leadingFillers = try? NSRegularExpression(
        pattern: #"^\s*(?:(?:um+|uh+|uhm+|erm+|hmm+|well|so)\b[\s,;:]+){1,3}"#,
        options: [.caseInsensitive]
    )

    private static func recognizedQuestionStarts(in source: String) -> [Int] {
        var starts = Set<Int>()
        // Anchor existing patterns after a short filled pause. Matching the
        // original string keeps captured UTF-16 offsets relative to the input.
        let fullRange = NSRange(location: 0, length: (source as NSString).length)
        let start = leadingFillers?.firstMatch(in: source, range: fullRange)?.range.length ?? 0
        let range = NSRange(location: start, length: fullRange.length - start)
        for regex in questionStartExpressions {
            for match in regex.matches(in: source, options: [], range: range) {
                starts.insert(match.range.location)
            }
        }

        var filtered: [Int] = []
        for start in starts.sorted() {
            if start >= 4,
               starts.contains(start - 4),
               (source as NSString).substring(with: NSRange(location: start - 4, length: 4)).lowercased() == "and " {
                // "and how/what/why/which" matches both the coordinated-start
                // pattern and the nested interrogative pattern. Keep only the
                // outer start so the coordination decision is authoritative.
                continue
            }
            let currentIndex = String.Index(utf16Offset: start, in: source)
            let currentClause = String(source[currentIndex...]).lowercased()
            let precedingText = String(source[..<currentIndex]).lowercased()
            if isAuxiliaryNestedInsideWHQuestion(precedingText: precedingText, currentClause: currentClause) {
                continue
            }
            if isNarrativeImperative(precedingText: precedingText, currentClause: currentClause) {
                continue
            }
            if isEmbeddedWHComplementStart(precedingText: precedingText, currentClause: currentClause) {
                continue
            }
            if isEmbeddedSupposeStart(precedingText: precedingText, currentClause: currentClause) {
                continue
            }
            if isBeforeInterviewerPrefaceBeforeIndependentQuestion(currentClause) {
                continue
            }
            if let previous = filtered.last {
                if start - previous < 18 {
                    continue
                }
                let previousIndex = String.Index(utf16Offset: previous, in: source)
                let previousClause = String(source[previousIndex..<currentIndex]).lowercased()
                if !previousClause.contains("?"),
                   isEmbeddedAuxiliaryTail(previousClause: previousClause, currentClause: currentClause) {
                    continue
                }
                if isBackgroundCompoundContinuation(previousClause: previousClause, currentClause: currentClause) {
                    continue
                }
                if isCoordinatedCompoundContinuation(previousClause: previousClause, currentClause: currentClause) {
                    continue
                }
                if previousClause.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("prior to your msc"),
                   currentClause.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("what ") {
                    continue
                }
                if start - previous < 260,
                   (previousClause.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("suppose ") ||
                    previousClause.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("imagine")) {
                    continue
                }
                if start - previous < 140,
                   (previousClause.contains("when you moved") || previousClause.contains("when you move")),
                   !currentClause.hasPrefix("why do") {
                    continue
                }
                if isBeforeGerundPhraseBeforeIndependentQuestion(currentClause) {
                    continue
                }
                if start - previous < 140, previousClause.contains("if the same issue") {
                    continue
                }
                if start - previous < 220,
                   !previousClause.contains("?"),
                   isInlineTemporalTail(currentClause),
                   clauseAlreadyStartedQuestion(previousClause) {
                    continue
                }
                if start - previous < 220,
                   !previousClause.contains("?"),
                   isConditionalAntecedent(previousClause),
                   isQuestionTail(currentClause) {
                    if !antecedentAlreadyContainsQuestionComplement(previousClause) {
                        continue
                    }
                }
                if start - previous < 180,
                   !previousClause.contains("?"),
                   isClauseConnectorExpectingTail(previousClause),
                   isQuestionTail(currentClause) {
                    continue
                }
                if start - previous < 180,
                   !previousClause.contains("?"),
                   isDependentIfClause(currentClause),
                   !conditionalClauseContainsOwnQuestionComplement(currentClause),
                   clauseAlreadyStartedQuestion(previousClause) {
                    continue
                }
                if start - previous < 220,
                   !previousClause.contains("?"),
                   isDependentTemporalClause(currentClause),
                   !temporalClauseContainsQuestionComplement(currentClause),
                   clauseAlreadyStartedQuestion(previousClause) {
                    continue
                }
                if start - previous < 260,
                   !previousClause.contains("?"),
                   isMitigationTail(currentClause),
                   previousClause.contains("real world execution") || previousClause.contains("demo environment") {
                    continue
                }
                if start - previous < 180,
                   !previousClause.contains("?"),
                   previousClause.contains("if your") || previousClause.contains("also if") {
                    continue
                }
                if start - previous < 180,
                   !previousClause.contains("?"),
                   currentClause.hasPrefix("if your"),
                   previousClause.contains("how would") {
                    continue
                }
            }
            filtered.append(start)
        }
        return filtered
    }

    private static func isCoordinatedCompoundContinuation(
        previousClause: String,
        currentClause: String
    ) -> Bool {
        let previous = previousClause.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = currentClause.trimmingCharacters(in: .whitespacesAndNewlines)
        let interrogatives = ["how ", "what ", "why ", "which "]
        let startsCoordinatedQuestion = current.hasPrefix("and ") &&
            interrogatives.contains { current.dropFirst(4).hasPrefix($0) }
        let continuesAfterConnector = previous.hasSuffix(", and") &&
            interrogatives.contains(where: current.hasPrefix)
        return clauseAlreadyStartedQuestion(previous) &&
            (startsCoordinatedQuestion || continuesAfterConnector)
    }

    private static func isAuxiliaryNestedInsideWHQuestion(precedingText: String, currentClause: String) -> Bool {
        let preceding = precedingText.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = currentClause.trimmingCharacters(in: .whitespacesAndNewlines)
        let whWords = ["what", "which", "how", "why", "where", "when", "who"]
        let auxiliaryPrefixes = [
            "would you ", "could you ", "should you ",
            "did you ", "do you ", "does ",
            "was ", "were ", "is ", "are "
        ]
        return whWords.contains(where: preceding.hasSuffix) &&
            auxiliaryPrefixes.contains(where: current.hasPrefix)
    }

    private static func isEmbeddedSupposeStart(precedingText: String, currentClause: String) -> Bool {
        let current = currentClause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current.hasPrefix("suppose ") else { return false }

        let preceding = precedingText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !preceding.isEmpty else { return false }
        if let last = preceding.last, ".?!".contains(last) {
            return false
        }
        let conversationalPrefaces = ["okay", "okay,", "now", "now,", "next", "next,", "then", "then,"]
        let hasConversationalPreface = conversationalPrefaces.contains {
            preceding == $0 || preceding.hasSuffix(" \($0)")
        }
        return !hasConversationalPreface
    }

    private static func isEmbeddedWHComplementStart(precedingText: String, currentClause: String) -> Bool {
        let current = currentClause.trimmingCharacters(in: .whitespacesAndNewlines)
        let whPrefixes = ["what ", "why ", "how ", "which ", "where ", "when ", "who "]
        guard whPrefixes.contains(where: current.hasPrefix) else { return false }

        let preceding = precedingText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !preceding.isEmpty,
              preceding.last.map({ !".?!,".contains($0) }) == true else {
            return false
        }
        if clauseAlreadyStartedQuestion(preceding) {
            return false
        }
        let reportingVerbs = [
            " explained", " explains",
            " described", " describes",
            " discussed", " discusses",
            " stated", " states",
            " showed", " shows",
            " knew", " knows",
        ]
        return reportingVerbs.contains { preceding.contains($0) }
    }

    private static func isConditionalAntecedent(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("if ") ||
            trimmed.contains(" if ") ||
            trimmed.hasPrefix("since ") ||
            trimmed.hasPrefix("before ") ||
            trimmed.hasPrefix("also if ") ||
            trimmed.hasPrefix("and if ") ||
            trimmed.hasPrefix("when ") ||
            trimmed.contains(" when ")
    }

    private static func isEmbeddedAuxiliaryTail(previousClause: String, currentClause: String) -> Bool {
        let previous = previousClause.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = currentClause.trimmingCharacters(in: .whitespacesAndNewlines)
        let conversationalTurnBoundaries = [
            " great thanks", " great, thanks", " thanks", " thank you",
            " okay", " all right", " moving on"
        ]
        if conversationalTurnBoundaries.contains(where: previous.hasSuffix) {
            return false
        }
        if current.hasPrefix("were you involved with"), current.split(whereSeparator: \.isWhitespace).count <= 5 {
            return true
        }
        let auxiliaryTails = [
            "would you ", "could you ", "should you ", "can you ",
            "did you ", "do you ", "does ", "was ", "were ", "is ", "are "
        ]
        let finiteQuestionVerbs: Set<Substring> = [
            "am", "is", "are", "was", "were",
            "do", "does", "did", "have", "has", "had",
            "can", "could", "will", "would", "should"
        ]
        guard auxiliaryTails.contains(where: current.hasPrefix) else { return false }
        // In "... and what baseline would you use?", only the final WH
        // phrase determines whether the auxiliary starts a new question.
        let whWords: Set<Substring> = ["what", "which", "how", "why", "where", "when", "who"]
        let words = previous.split(whereSeparator: \.isWhitespace)
        guard let marker = words.lastIndex(where: whWords.contains) else { return false }
        return finiteQuestionVerbs.isDisjoint(with: words[marker...])
    }

    private static func antecedentAlreadyContainsQuestionComplement(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        let complementMarkers = [
            " what ", ", what ",
            " how ", ", how ",
            " which ", ", which ",
            " why ", ", why "
        ]
        return complementMarkers.contains { trimmed.contains($0) }
    }

    private static func isClauseConnectorExpectingTail(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(" and") ||
            trimmed.hasSuffix(", and") ||
            trimmed.hasSuffix(" or") ||
            trimmed.hasSuffix(", or")
    }

    private static func isDependentIfClause(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("if ")
    }

    private static func conditionalClauseContainsOwnQuestionComplement(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        let complementMarkers = [
            " how ", ", how ",
            " what ", ", what ",
            " which ", ", which "
        ]
        guard let complementIndex = firstMarkerIndex(in: trimmed, markers: complementMarkers) else {
            return false
        }
        let laterIndependentStarts = [
            " why do ", " why did ", " why might ",
            " how comfortable ",
            " do you have ",
            " could you ", " can you ", " would you ",
            " tell me ", " walk me "
        ]
        guard let boundaryIndex = firstMarkerIndex(in: trimmed, markers: laterIndependentStarts) else {
            return true
        }
        return complementIndex < boundaryIndex
    }

    private static func isDependentTemporalClause(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("when ") ||
            trimmed.hasPrefix("while ") ||
            trimmed.hasPrefix("after ") ||
            trimmed.hasPrefix("before ")
    }

    private static func isInlineTemporalTail(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("before it ") ||
            trimmed.hasPrefix("before they ") ||
            trimmed.hasPrefix("before that ") ||
            trimmed.hasPrefix("before this ") ||
            trimmed.hasPrefix("after it ") ||
            trimmed.hasPrefix("after they ") ||
            trimmed.hasPrefix("when it ") ||
            trimmed.hasPrefix("when they ") ||
            trimmed.hasPrefix("while it ") ||
            trimmed.hasPrefix("while they ")
    }

    private static func isBeforeGerundPhraseBeforeIndependentQuestion(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("before ") else { return false }
        let words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count >= 3, words[1].hasSuffix("ing") else { return false }
        return [" how ", " what ", " which ", " why "].contains { trimmed.contains($0) }
    }

    private static func isBeforeInterviewerPrefaceBeforeIndependentQuestion(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        let startsWithPreface = trimmed.hasPrefix("before i ask") ||
            trimmed.hasPrefix("before we ask") ||
            trimmed.hasPrefix("before i explain") ||
            trimmed.hasPrefix("before we explain") ||
            trimmed.hasPrefix("before i tell") ||
            trimmed.hasPrefix("before we tell")
        guard startsWithPreface else { return false }
        return [
            " can you ", " could you ", " would you ",
            " what ", " how ", " why ", " which "
        ].contains { trimmed.contains($0) }
    }

    private static func isNarrativeImperative(precedingText: String, currentClause: String) -> Bool {
        let clause = currentClause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clause.hasPrefix("explain ") ||
                clause.hasPrefix("describe ") ||
                clause.hasPrefix("tell me ") ||
                clause.hasPrefix("tell us ") ||
                clause.hasPrefix("talk about ") ||
                clause.hasPrefix("elaborate ") ||
                clause.hasPrefix("imagine ") else {
            return false
        }
        let sentencePrefix = precedingText
            .split(whereSeparator: { ".!?".contains($0) })
            .last
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !sentencePrefix.isEmpty else { return false }

        let directRequestPrefixes = [
            "i want you to", "we want you to",
            "i'd like you to", "we'd like you to",
            "i’d like you to", "we’d like you to",
            "i would like you to", "we would like you to"
        ]
        if directRequestPrefixes.contains(sentencePrefix) {
            return false
        }

        let promptQualifiers: Set<String> = [
            "please", "briefly", "kindly", "now", "next", "then", "and", "also", "finally"
        ]
        let prefixWords = sentencePrefix.split(whereSeparator: \.isWhitespace).map(String.init)
        return prefixWords.isEmpty || !prefixWords.allSatisfy(promptQualifiers.contains)
    }

    private static func temporalClauseContainsQuestionComplement(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        let complementMarkers = [
            " how ", ", how ",
            " what ", ", what ",
            " which ", ", which ",
            " why ", ", why "
        ]
        return complementMarkers.contains { trimmed.contains($0) }
    }

    private static func clauseAlreadyStartedQuestion(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("what ") ||
            trimmed.hasPrefix("how ") ||
            trimmed.hasPrefix("why ") ||
            trimmed.hasPrefix("which ") ||
            trimmed.hasPrefix("can you ") ||
            trimmed.hasPrefix("could you ") ||
            trimmed.hasPrefix("would you ") ||
            trimmed.hasPrefix("do you ") ||
            trimmed.hasPrefix("did you ") ||
            trimmed.hasPrefix("have you ") ||
            trimmed.hasPrefix("is there ") ||
            trimmed.hasPrefix("was it ") ||
            trimmed.hasPrefix("were you ") ||
            trimmed.hasPrefix("you have ") ||
            trimmed.hasPrefix("prior to your msc") ||
            trimmed.hasPrefix("tell me ") ||
            trimmed.hasPrefix("walk me ") ||
            trimmed.hasPrefix("describe ") ||
            trimmed.hasPrefix("explain ") ||
            trimmed.hasPrefix("imagine ")
    }

    private static func isQuestionTail(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("how would") ||
            trimmed.hasPrefix("what would") ||
            trimmed.hasPrefix("what ") ||
            trimmed.hasPrefix("how ") ||
            trimmed.hasPrefix("would you") ||
            trimmed.hasPrefix("which part") ||
            trimmed.hasPrefix("which ") ||
            trimmed.hasPrefix("what part") ||
            trimmed.hasPrefix("how did") ||
            trimmed.hasPrefix("were you") ||
            trimmed.hasPrefix("did you") ||
            trimmed.hasPrefix("have you") ||
            trimmed.hasPrefix("why was")
    }

    private static func isBackgroundCompoundContinuation(previousClause: String, currentClause: String) -> Bool {
        let previous = previousClause.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = currentClause.trimmingCharacters(in: .whitespacesAndNewlines)
        if previous.hasPrefix("what did you do before"), current.hasPrefix("were you") {
            return current.contains("background") || current.contains("projects") || current.contains("experience")
        }
        guard previous.contains("were you") || previous.contains("background") || previous.contains("what projects") else { return false }
        return current.hasPrefix("what was your background") ||
            current.hasPrefix("what projects") ||
            current.hasPrefix("were you involved")
    }

    private static func isMitigationTail(_ clause: String) -> Bool {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("and how did you mitigate") ||
            trimmed.hasPrefix("how did you mitigate") ||
            trimmed.hasPrefix("and how did mitigate") ||
            trimmed.hasPrefix("how did mitigate") ||
            trimmed.hasPrefix("and how would you mitigate") ||
            trimmed.hasPrefix("how would you mitigate") ||
            trimmed.hasPrefix("and how would mitigate") ||
            trimmed.hasPrefix("how would mitigate")
    }

    private static func firstMarkerIndex(in text: String, markers: [String]) -> String.Index? {
        markers
            .compactMap { text.range(of: $0, options: [.caseInsensitive])?.lowerBound }
            .min()
    }
}

enum RawQuestionCleaner {
    static func clean(_ raw: String) -> String {
        var cleaned = QuestionTextUtilities.collapse(raw)
        let leadingNoise = [
            "first ",
            "great thanks ",
            "great, thanks ",
            "okay interesting ",
            "okay, interesting ",
            "right ",
            "good ",
            "thanks ",
            "also, ",
            "also ",
            "now, ",
            "now ",
            "what about ",
            "and "
        ]
        var lower = cleaned.lowercased()
        var removedPrefix = true
        while removedPrefix {
            removedPrefix = false
            for prefix in leadingNoise where lower.hasPrefix(prefix) {
                cleaned.removeFirst(prefix.count)
                cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                lower = cleaned.lowercased()
                removedPrefix = true
                break
            }
        }
        if lower.hasPrefix("when you when you moved ") {
            cleaned = "When you moved " + String(cleaned.dropFirst("when you when you moved ".count))
            lower = cleaned.lowercased()
        } else if lower.hasPrefix("when you when you move ") {
            cleaned = "When you move " + String(cleaned.dropFirst("when you when you move ".count))
            lower = cleaned.lowercased()
        }

        cleaned = truncateAtTransitionPhrase(cleaned)
        cleaned = QuestionCanonicalizer.canonicalize(cleaned)
        cleaned = QuestionCanonicalizer.removeDanglingQuestionTail(cleaned)
        cleaned = removeTrailingNoise(cleaned)

        while let last = cleaned.last, ".!,;:".contains(last) {
            cleaned.removeLast()
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        cleaned = normalizeDependentTemporalQuestion(cleaned)
        return normalizeLeadingCapitalization(cleaned)
    }

    static func isSmallTalkOnly(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["thanks", "thank you", "great thanks", "hi", "hello"].contains(lower)
    }

    private static func removeTrailingNoise(_ text: String) -> String {
        var cleaned = text
        let trailingNoise = [
            " great thanks",
            " great, thanks",
            " okay interesting",
            " okay, interesting",
            " right",
            " makes sense",
            " good",
            " thanks"
        ]
        var removedSuffix = true
        while removedSuffix {
            removedSuffix = false
            let lower = cleaned.lowercased()
            for suffix in trailingNoise where lower.hasSuffix(suffix) {
                cleaned.removeLast(suffix.count)
                cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                removedSuffix = true
                break
            }
        }
        return cleaned
    }

    private static func truncateAtTransitionPhrase(_ text: String) -> String {
        let lower = text.lowercased()
        let transitions = [
            " now let us switch to",
            " now let's switch to",
            " now lets switch to",
            " let us switch to",
            " let's switch to",
            " lets switch to",
            " now let us talk about",
            " now let's talk about",
            " now lets talk about",
            " now we can move to",
            " moving on to"
        ]

        let firstRange = transitions
            .compactMap { lower.range(of: $0) }
            .min { $0.lowerBound < $1.lowerBound }
        guard let firstRange else { return text }
        return String(text[..<firstRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeLeadingCapitalization(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func normalizeDependentTemporalQuestion(_ text: String) -> String {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cleaned.lowercased()
        guard lower.hasPrefix("before ") else { return cleaned }

        let markers = [" what ", " how ", " which ", " why "]
        guard let markerRange = markers
            .compactMap({ cleaned.range(of: $0, options: [.caseInsensitive]) })
            .min(by: { $0.lowerBound < $1.lowerBound })
        else { return cleaned }

        let prefix = String(cleaned[..<markerRange.lowerBound])
        if !prefix.contains(",") {
            cleaned.insert(",", at: markerRange.lowerBound)
        }

        let normalized = cleaned.lowercased()
        let asksQuestion = [
            " did ", " does ", " do ", " was ", " were ",
            " would ", " could ", " should ", " needed "
        ].contains { normalized.contains($0) }
        if asksQuestion, !cleaned.hasSuffix("?") {
            cleaned.append("?")
        }
        return cleaned
    }
}

/// System tokenizer supplies word/sentence boundaries for scripts without
/// spaces. This is ingress syntax/completeness, not semantic task classification.
/// Reference: Apple NaturalLanguage / Tokenizing natural language text.
enum QuestionLanguageSupport {
    static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
    }
    static func wordCount(_ text: String) -> Int {
        guard containsHan(text) else { return text.split(whereSeparator: \.isWhitespace).count }
        return wordTokens(text).count
    }
    static func wordTokens(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]).lowercased() }
    }
    static func sentenceSlices(_ text: String) -> [MultiQuestionSplitter.QuestionSlice] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).compactMap { range in
            let raw = text[range]
            guard let start = raw.firstIndex(where: { !$0.isWhitespace }) else { return nil }
            let slice = String(text[start..<range.upperBound])
            return .init(text: slice, startUTF16: NSRange(start..<range.upperBound, in: text).location,
                         endUTF16: NSRange(start..<range.upperBound, in: text).upperBound)
        }
    }
    static func completeChineseRequest(_ text: String, isFinal: Bool) -> Bool {
        guard isFinal, wordCount(text) >= 3 else { return false }
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.hasSuffix("…"), !raw.hasSuffix("...") else { return false }
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !content.isEmpty, !content.hasSuffix("…") else { return false }
        if ["然后", "因为", "如果", "以及", "或者", "关于", "一个", "如何", "怎么", "为什么"].contains(where: content.hasSuffix) { return false }
        let imperative = ["请", "解释", "说明", "比较", "设计", "实现", "分析", "介绍", "描述", "讲述", "讲一次", "谈谈", "举例"]
        if imperative.contains(where: content.hasPrefix) { return true }
        let interrogative = ["如何", "为什么", "怎么", "哪些", "什么", "是否", "能否", "多少", "何时", "哪里"]
        let narrative = ["我", "我们", "他说", "她说"].contains(where: content.hasPrefix)
        return (!narrative || text.contains("？") || text.contains("?")) &&
            (interrogative.contains(where: content.contains) || content.hasSuffix("吗") || content.hasSuffix("呢"))
    }
}
