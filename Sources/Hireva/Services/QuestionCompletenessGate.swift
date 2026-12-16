import Foundation

/// Rejects partial ASR fragments before they can trigger answer generation.
enum QuestionCompletenessGate {
    static func isIncompleteFragment(_ text: String) -> Bool {
        let lower = QuestionTextUtilities.collapse(text).lowercased()
        if let mainClause = MultiQuestionSplitter.mainClauseOfScopedQuestion(in: lower) {
            return isIncompleteFragment(mainClause)
        }
        let words = lower.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return false }
        // A transitive request without its object is truncated, not a deictic
        // follow-up. A final ASR marker alone cannot supply that missing object.
        if lower.range(of: #"^(?:why|how) (?:did|would|do|will|can) you (?:choose|select|compare|implement|explain|evaluate|use)[?.! ]*$"#, options: .regularExpression) != nil {
            return true
        }

        // shortcut: guards short article-led subjects; extend if longer fragments are reproduced.
        if lower.range(of: #"^how can (?:a|an|the)\b"#, options: .regularExpression) != nil,
           words.count < 6 {
            return true
        }

        if isTailOnlyQuestion(lower) || hasDanglingAttributiveEnding(lower) {
            return true
        }

        if lower.hasPrefix("why do you want") {
            let request = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,;: "))
            if hasUnfinishedComplement(request) { return true }
            if ["join our team", "this role", "this company", "to work here", "to join us"].contains(where: request.contains) {
                return false
            }
            return request.range(of: #"^why do you want (?:to (?:join|work|apply|intern|collaborate) |(?:this|the|our|that) )\S+"#,
                                 options: .regularExpression) == nil
        }

        if lower.hasPrefix("what kind of "),
           lower.range(of: #"\bhelps? you\b"#, options: .regularExpression) != nil {
            let request = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,;: "))
            if hasUnfinishedComplement(request) ||
                request.range(of: #"\bhelps? you(?: do)?$"#, options: .regularExpression) != nil { return true }
        }

        if lower.hasPrefix("if you had one more month to improve") {
            return !hasOneMoreMonthImprovementComplement(lower)
        }

        if hasDanglingEvidenceQuestionEnding(lower) {
            return true
        }

        if QuestionRuntimeAcceptanceGuard.isVagueFollowUp(lower) ||
            QuestionRuntimeAcceptanceGuard.isKnownIncompleteOrGenericPattern(lower) {
            return true
        }

        let exactFragments = [
            "what was the biggest",
            "what was the biggest technical",
            "what was the biggest technical trade-off",
            "what was the biggest technical tradeoff",
            "tell me about a",
            "tell me about a time",
            "tell me about a time you",
            "can you explain the difference",
            "how did you adapt",
            "how would you diagnose",
            "how would you diagnose a seem",
            "would you ask us",
            "what did you learn",
            "what did you learn from it",
            "what did you learn from that",
            "what did you learn from comp",
            "what questions would you ask",
            "what questions would you ask us",
            "what questions would you ask us about the",
            "what questions would you ask us about that"
        ]
        if exactFragments.contains(lower) {
            return true
        }

        if lower.hasPrefix("when you moved from") || lower.hasPrefix("when you move from") {
            let hasSourceAndDestination = lower.contains(" to ")
            let hasQuestionComplement = lower.contains("which part of the pipeline was most fragile") ||
                lower.contains("which part was most fragile") ||
                lower.contains("what part of the pipeline was most fragile") ||
                lower.contains("what part was most fragile") ||
                lower.contains("what was the most fragile") ||
                lower.contains("how did") ||
                lower.contains("why was")
            return words.count <= 4 || !hasSourceAndDestination || !hasQuestionComplement
        }

        if lower.hasPrefix("when ") {
            return !hasTemporalQuestionComplement(lower)
        }

        let incompleteTails = [
            "which part",
            "which part of",
            "which part of the",
            "which part of the pipeline",
            "what part",
            "what part of",
            "what was",
            "what was the biggest",
            "what was the biggest technical",
            "what was the biggest technical trade-off",
            "what was the biggest technical tradeoff",
            "what did you learn",
            "what did you learn from it",
            "what did you learn from that",
            "what did you learn from comp",
            "tell me about a",
            "tell me about a time",
            "tell me about a time you",
            "tell me about a time you had",
            "can you explain the difference",
            "how did you adapt",
            "how would you diagnose",
            "how would you diagnose a seem",
            "diagnose a seem",
            "what questions would you ask",
            "what questions would you ask us about the",
            "what questions would you ask us about that",
            "why might",
            "how would",
            "about the",
            "also if"
        ]
        if incompleteTails.contains(where: { lower.hasSuffix($0) }) {
            return true
        }

        if lower.hasPrefix("what would you") {
            return words.count < 5
        }
        let shortStarters = ["how would you", "can you tell", "could you explain", "would you ask"]
        for starter in shortStarters where lower.hasPrefix(starter) {
            return words.count < 6
        }

        if lower == "could you explain your" ||
            lower == "can you explain your" ||
            lower == "can you tell me about" ||
            lower == "could you tell me about" {
            return true
        }

        return false
    }

    static func isCompleteQuestion(_ text: String, isFinal: Bool) -> Bool {
        if let mainClause = MultiQuestionSplitter.mainClauseOfScopedQuestion(in: text) {
            return isCompleteQuestion(mainClause, isFinal: isFinal)
        }
        if QuestionLanguageSupport.containsHan(text), MultiQuestionSplitter.questionStarts(in: text.lowercased()).first != 0 {
            return QuestionLanguageSupport.completeChineseRequest(text, isFinal: isFinal)
        }
        let lower = text.lowercased()
        let comparable = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,;: "))
        let words = lower.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count >= 4 else { return false }
        guard !isTailOnlyQuestion(lower) else { return false }

        let incompleteEndings = [
            " can you", " could you", " would you", " do you",
            " and", " or", " but", " because", " with", " to", " for", " about",
            " from", " tell me", " walk me", " when", " which",
            " tell me about a", " tell me about a time", " tell me about a time you",
            " which part", " which part of", " which part of the", " which part of the pipeline",
            " what part", " what part of", " what was", " what was the biggest", " what was the biggest technical",
            " what was the biggest technical trade-off", " what was the biggest technical tradeoff",
            " what did you learn", " what did you learn from it", " what did you learn from that",
            " what did you learn from comp", " why might", " how would", " how did you adapt", " how would you diagnose",
            " how would you diagnose a seem", " diagnose a seem", " can you explain the difference",
            " tell me about a time you had", " what questions would you ask", " what questions would you ask us about the",
            " about the", " what", " how", " if", " also if"
        ]
        if incompleteEndings.contains(where: { comparable.hasSuffix($0) }) {
            return false
        }
        if comparable.hasSuffix(" why"), !comparable.contains(" and why") {
            return false
        }

        guard MultiQuestionSplitter.questionStarts(in: lower).first == 0 else { return false }

        if isIncompleteFragment(comparable) {
            return false
        }

        if lower.hasPrefix("if you had one more month to improve"),
           !hasOneMoreMonthImprovementComplement(lower) {
            return false
        }

        if !isFinal {
            let otherStarters = ["what would you", "how would you", "can you tell", "could you explain"]
            for starter in otherStarters where lower.hasPrefix(starter) {
                if words.count < 6 {
                    return false
                }
            }
        }

        return true
    }

    private static func hasOneMoreMonthImprovementComplement(_ lower: String) -> Bool {
        lower.contains("what would you improve first") ||
            lower.contains("what would you change first") ||
            lower.contains("what would you do first") ||
            lower.contains("what would be your first improvement") ||
            lower.contains("what would be the first thing")
    }

    private static func hasUnfinishedComplement(_ request: String) -> Bool {
        request.range(of: #"\s(?:a|an|the|this|that|our|your|for|with|on|in|at|as|to|after|before|from|and|or|because|my|about|of)$"#,
                      options: .regularExpression) != nil
    }

    private static func hasTemporalQuestionComplement(_ lower: String) -> Bool {
        let request = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,;: "))
        // Direct availability questions need no trailing WH clause. A temporal
        // preface such as "when you finish..." still needs its main question.
        if request.range(of: #"^when (?:(?:can|could|will|would) you (?:start|begin|be available|be able to start)|are you available)\b"#,
                         options: .regularExpression) != nil {
            return !hasUnfinishedComplement(request)
        }
        return lower.contains(" how ") ||
            lower.contains(", how ") ||
            lower.contains(" what ") ||
            lower.contains(", what ") ||
            lower.contains(" which ") ||
            lower.contains(", which ") ||
            lower.contains(" why ") ||
            lower.contains(", why ")
    }

    private static func hasDanglingEvidenceQuestionEnding(_ lower: String) -> Bool {
        let comparable = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,;: "))
        let subjects = [
            "what measures", "which measures", "what metrics", "which metrics",
            "what evidence", "which evidence", "what signals", "which signals",
            "what indicators", "which indicators"
        ]
        let predicates = [
            " show that", " indicate that", " demonstrate that", " suggest that", " signal that"
        ]
        guard subjects.contains(where: comparable.hasPrefix),
              predicates.contains(where: comparable.contains) else {
            return false
        }
        let danglingEndings = [
            " that in", " that on", " that at", " that by", " that from",
            " that with", " that for", " that to", " that the", " that a", " that an"
        ]
        return danglingEndings.contains { comparable.hasSuffix($0) }
    }

    private static func hasDanglingAttributiveEnding(_ lower: String) -> Bool {
        let comparable = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,;: "))
        let words = comparable.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count >= 2, words[words.count - 2] == "a" || words[words.count - 2] == "an" else {
            return false
        }
        let attributiveAdjectives = [
            "critical", "major", "severe", "significant", "complex",
            "difficult", "important", "urgent", "high", "low"
        ]
        return attributiveAdjectives.contains(words.last ?? "")
    }

    static func isTailOnlyQuestion(_ text: String) -> Bool {
        let lower = QuestionTextUtilities.collapse(text)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ".?!,;: "))

        let exactTails = [
            "would you debug it",
            "would you debug that",
            "would you solve it",
            "how would you debug it",
            "how would you debug that",
            "how would you solve it",
            "how would you diagnose it",
            "how would you diagnose that",
            "what would you do",
            "which part was most fragile",
            "which part of the pipeline was most fragile",
            "how would you solve this",
            "how would you diagnose this"
        ]
        if exactTails.contains(lower) {
            return true
        }

        let vagueDebugTails = [
            "debug it",
            "debug that",
            "solve it",
            "solve that",
            "diagnose it",
            "diagnose that"
        ]
        if (lower.hasPrefix("how would you ") || lower.hasPrefix("would you ")) &&
            vagueDebugTails.contains(where: { lower.hasSuffix($0) }) {
            return true
        }

        return false
    }
}
