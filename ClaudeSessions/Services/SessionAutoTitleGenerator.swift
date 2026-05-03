import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

struct SessionAutoTitleBatchProgress: Equatable {
    let completedCount: Int
    let totalCount: Int

    var statusText: String {
        "Naming \(completedCount)/\(totalCount)"
    }
}

struct SessionAutoTitleResult: Equatable {
    let attemptedCount: Int
    let namedCount: Int
    let skippedCount: Int

    static let zero = SessionAutoTitleResult(attemptedCount: 0, namedCount: 0, skippedCount: 0)
}

struct SessionTitleGenerationContext: Equatable {
    let relatedUserTitles: [String]

    static let empty = SessionTitleGenerationContext(relatedUserTitles: [])
}

protocol SessionTitleGenerating {
    func validateAvailability() throws
    func generateTitle(
        for session: Session,
        summary: String,
        context: SessionTitleGenerationContext
    ) async throws -> String?
}

protocol SessionSummaryGenerating {
    func validateAvailability() throws
    func generateSummary(for session: Session, transcript: String) async throws -> String?
}

protocol SessionQuestionAnswerGenerating {
    func validateAvailability() throws
    func answerQuestion(for session: Session, question: String, transcript: String) async throws -> String?
}

protocol ToolCallRunSummaryGenerating {
    func validateAvailability() throws
    func generateSummary(for session: Session, input: ToolCallRunSummaryInput) async throws -> String?
}

enum SessionTitleGenerationError: LocalizedError, Equatable {
    case scanInProgress
    case unsupportedOS
    case modelUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .scanInProgress:
            return "Wait for the current session scan to finish before naming sessions."
        case .unsupportedOS:
            return "Automatic naming requires Apple’s system language model on macOS 26 or newer."
        case .modelUnavailable(let reason):
            return reason
        }
    }
}

enum SessionQuestionAnswerError: LocalizedError, Equatable {
    case emptyQuestion
    case unsupportedOS
    case modelUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .emptyQuestion:
            return "Ask a question before sending it to Apple Intelligence."
        case .unsupportedOS:
            return "Session Q&A requires Apple’s system language model on macOS 26 or newer."
        case .modelUnavailable(let reason):
            return reason
        }
    }
}

enum SessionSummaryGenerationError: LocalizedError, Equatable {
    case scanInProgress
    case unsupportedOS
    case modelUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .scanInProgress:
            return "Wait for the current session scan to finish before summarizing sessions."
        case .unsupportedOS:
            return "Automatic session summaries require Apple’s system language model on macOS 26 or newer."
        case .modelUnavailable(let reason):
            return reason
        }
    }
}

enum ToolCallRunSummaryGenerationError: LocalizedError, Equatable {
    case unsupportedOS
    case modelUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedOS:
            return "Tool call summaries require Apple’s system language model on macOS 26 or newer."
        case .modelUnavailable(let reason):
            return reason
        }
    }
}

struct ToolCallRunSummaryInput: Hashable {
    let precedingContext: String?
    let followingContext: String?
    let toolCalls: [ToolUse]

    private static let maximumContextLength = 480
    private static let maximumToolCallCount = 12

    func prompt(for session: Session) -> String {
        let beforeContext = clippedContext(precedingContext) ?? "none"
        let afterContext = clippedContext(followingContext) ?? "none"
        let toolCallLines = Array(toolCalls.prefix(Self.maximumToolCallCount).enumerated())
            .map { index, toolCall in
                "\(index + 1). \(toolCall.summaryPromptText)"
            }
            .joined(separator: "\n\n")

        return """
        Summarize the purpose of this consecutive run of Claude tool calls for a transcript row.

        Rules:
        - Return one plain-text sentence only
        - Use 8 to 24 words when possible
        - Explain why the tools were invoked, not just that they were invoked
        - Use the nearby context and the actual tool names and arguments
        - Mention exact files, queries, URLs, commands, or targets when they are central
        - Do not output bullets, numbering, markdown, quotes, or extra commentary
        - Do not say "the assistant used tools to" or "Claude used tools to"

        Project: \(session.projectPath)
        Session title: \(session.titleLabel)

        Context before the tool run:
        \(beforeContext)

        Tool calls:
        \(toolCallLines)

        Context after the tool run:
        \(afterContext)
        """
    }

    func cacheKey(for session: Session) -> String {
        let rawKey = Data(
            """
            \(session.filePath)
            \(session.projectPath)
            \(session.titleLabel)
            \(SessionIntelligenceSanitizer.normalizeExcerpt(precedingContext ?? ""))
            \(toolCalls.map(\.summaryPromptText).joined(separator: "\n---\n"))
            \(SessionIntelligenceSanitizer.normalizeExcerpt(followingContext ?? ""))
            """.utf8
        )

        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: rawKey)
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        return String(decoding: rawKey, as: UTF8.self)
        #endif
    }

    private func clippedContext(_ rawContext: String?) -> String? {
        let normalized = SessionIntelligenceSanitizer.normalizeExcerpt(rawContext ?? "")
        guard !normalized.isEmpty else {
            return nil
        }

        guard normalized.count > Self.maximumContextLength else {
            return normalized
        }

        let cutoffIndex = normalized.index(normalized.startIndex, offsetBy: Self.maximumContextLength)
        let prefix = normalized[..<cutoffIndex]
        if let lastWhitespace = prefix.lastIndex(where: \.isWhitespace) {
            return String(prefix[..<lastWhitespace]).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
        }

        return String(prefix).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }
}

struct AppleIntelligenceSessionTitleGenerator: SessionTitleGenerating {
    func validateAvailability() throws {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw SessionTitleGenerationError.unsupportedOS
        }

        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        guard model.isAvailable else {
            throw SessionTitleGenerationError.modelUnavailable(
                SessionAppleIntelligenceSupport.unavailabilityMessage(
                    for: model.availability,
                    featureDescription: "session naming"
                )
            )
        }
        guard model.supportsLocale(Locale.current) else {
            throw SessionTitleGenerationError.modelUnavailable(
                "Apple Intelligence is available, but the current locale is not supported for automatic naming."
            )
        }
        #else
        throw SessionTitleGenerationError.unsupportedOS
        #endif
    }

    func generateTitle(
        for session: Session,
        summary: String,
        context: SessionTitleGenerationContext
    ) async throws -> String? {
        let cleanedSummary = SessionIntelligenceSanitizer.normalizeExcerpt(summary)
        guard !cleanedSummary.isEmpty else {
            return nil
        }

        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw SessionTitleGenerationError.unsupportedOS
        }

        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        guard model.isAvailable else {
            throw SessionTitleGenerationError.modelUnavailable(
                SessionAppleIntelligenceSupport.unavailabilityMessage(
                    for: model.availability,
                    featureDescription: "session naming"
                )
            )
        }

        let relatedUserTitleContext: String
        if context.relatedUserTitles.isEmpty {
            relatedUserTitleContext = "none"
        } else {
            relatedUserTitleContext = context.relatedUserTitles
                .map { "- \($0)" }
                .joined(separator: "\n")
        }

        let prompt = """
        Generate one concise developer session title from this summary.

        Rules:
        - Return only the title text
        - Prefer main action + exact subject
        - Use 4 to 9 words when possible
        - Preserve exact named entities verbatim
        - Strip scaffolding like "User aimed to", "Assisted with", and "Noted"
        - If the summary is about reading or reviewing a paper, use a verb like Read, Review, or Understand and keep the paper or framework name
        - If related user-provided titles are relevant, keep their exact anchor wording
        - Never return tags, keywords, or abstract nouns by themselves
        - Do not add project prefixes, quotes, colons, or markdown

        Example:
        Summary: - User aimed to read and understand a specific paper on AutoML-Agent Framework
        Good title: Understand AutoML-Agent Framework Paper
        Bad title: specificity

        Project: \(session.projectPath)
        Related user-provided titles:
        \(relatedUserTitleContext)
        Session summary:
        \(cleanedSummary)
        """

        let modelSession = LanguageModelSession(
            model: model,
            instructions: "You write terse, specific developer session titles. Preserve exact anchors. Do not return tags. Respond with title text only."
        )
        let response = try await modelSession.respond(to: prompt)
        return SessionIntelligenceSanitizer.normalizeTitle(response.content)
        #else
        throw SessionTitleGenerationError.unsupportedOS
        #endif
    }
}

struct AppleIntelligenceSessionSummaryGenerator: SessionSummaryGenerating {
    func validateAvailability() throws {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw SessionSummaryGenerationError.unsupportedOS
        }

        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        guard model.isAvailable else {
            throw SessionSummaryGenerationError.modelUnavailable(
                SessionAppleIntelligenceSupport.unavailabilityMessage(
                    for: model.availability,
                    featureDescription: "session summaries"
                )
            )
        }
        guard model.supportsLocale(Locale.current) else {
            throw SessionSummaryGenerationError.modelUnavailable(
                "Apple Intelligence is available, but the current locale is not supported for automatic session summaries."
            )
        }
        #else
        throw SessionSummaryGenerationError.unsupportedOS
        #endif
    }

    func generateSummary(for session: Session, transcript: String) async throws -> String? {
        let cleanedTranscript = SessionIntelligenceSanitizer.normalizeExcerpt(transcript)
        guard !cleanedTranscript.isEmpty else {
            return nil
        }

        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw SessionSummaryGenerationError.unsupportedOS
        }

        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        guard model.isAvailable else {
            throw SessionSummaryGenerationError.modelUnavailable(
                SessionAppleIntelligenceSupport.unavailabilityMessage(
                    for: model.availability,
                    featureDescription: "session summaries"
                )
            )
        }

        let prompt = """
        Summarize this \(session.agent.displayName) coding session for the session header.

        Rules:
        - Return plain text only
        - Return 1 to 3 bullet points
        - Start every bullet with "- "
        - Mention the user's goal, the main work performed, and any notable outcome or blocker
        - Prefer concrete file/task names when they are obvious
        - No heading, no numbering, no quotes, no extra commentary
        - Keep every bullet short and high-signal

        Project: \(session.projectPath)
        Session title: \(session.titleLabel)
        Transcript excerpt:
        \(cleanedTranscript)
        """

        let modelSession = LanguageModelSession(
            model: model,
            instructions: "You write terse, high-signal summaries for developer work sessions. Respond with bullet points only."
        )
        let response = try await modelSession.respond(to: prompt)
        return SessionIntelligenceSanitizer.normalizeSummary(response.content)
        #else
        throw SessionSummaryGenerationError.unsupportedOS
        #endif
    }
}

struct AppleIntelligenceSessionQuestionAnswerGenerator: SessionQuestionAnswerGenerating {
    func validateAvailability() throws {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw SessionQuestionAnswerError.unsupportedOS
        }

        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        guard model.isAvailable else {
            throw SessionQuestionAnswerError.modelUnavailable(
                SessionAppleIntelligenceSupport.unavailabilityMessage(
                    for: model.availability,
                    featureDescription: "session questions"
                )
            )
        }
        guard model.supportsLocale(Locale.current) else {
            throw SessionQuestionAnswerError.modelUnavailable(
                "Apple Intelligence is available, but the current locale is not supported for session questions."
            )
        }
        #else
        throw SessionQuestionAnswerError.unsupportedOS
        #endif
    }

    func answerQuestion(for session: Session, question: String, transcript: String) async throws -> String? {
        let normalizedQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuestion.isEmpty else {
            throw SessionQuestionAnswerError.emptyQuestion
        }

        let cleanedTranscript = SessionIntelligenceSanitizer.normalizeExcerpt(transcript)
        guard !cleanedTranscript.isEmpty else {
            return nil
        }

        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw SessionQuestionAnswerError.unsupportedOS
        }

        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        guard model.isAvailable else {
            throw SessionQuestionAnswerError.modelUnavailable(
                SessionAppleIntelligenceSupport.unavailabilityMessage(
                    for: model.availability,
                    featureDescription: "session questions"
                )
            )
        }

        let prompt = """
        Answer a question about this \(session.agent.displayName) coding session using only the provided transcript excerpt.

        Rules:
        - Return plain text only
        - Be concise but useful
        - If the transcript is missing the answer, say that clearly
        - Do not invent actions, files, or outcomes that are not in the transcript
        - Mention uncertainty when the excerpt only partially answers the question

        Project: \(session.projectPath)
        Session title: \(session.titleLabel)
        Question:
        \(normalizedQuestion)

        Transcript excerpt:
        \(cleanedTranscript)
        """

        let modelSession = LanguageModelSession(
            model: model,
            instructions: "You answer grounded questions about a single developer work session. Use only the provided transcript."
        )
        let response = try await modelSession.respond(to: prompt)
        return SessionIntelligenceSanitizer.normalizeAnswer(response.content)
        #else
        throw SessionQuestionAnswerError.unsupportedOS
        #endif
    }
}

struct AppleIntelligenceToolCallRunSummaryGenerator: ToolCallRunSummaryGenerating {
    func validateAvailability() throws {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw ToolCallRunSummaryGenerationError.unsupportedOS
        }

        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        guard model.isAvailable else {
            throw ToolCallRunSummaryGenerationError.modelUnavailable(
                SessionAppleIntelligenceSupport.unavailabilityMessage(
                    for: model.availability,
                    featureDescription: "tool call summaries"
                )
            )
        }
        guard model.supportsLocale(Locale.current) else {
            throw ToolCallRunSummaryGenerationError.modelUnavailable(
                "Apple Intelligence is available, but the current locale is not supported for tool call summaries."
            )
        }
        #else
        throw ToolCallRunSummaryGenerationError.unsupportedOS
        #endif
    }

    func generateSummary(for session: Session, input: ToolCallRunSummaryInput) async throws -> String? {
        guard !input.toolCalls.isEmpty else {
            return nil
        }

        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw ToolCallRunSummaryGenerationError.unsupportedOS
        }

        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        guard model.isAvailable else {
            throw ToolCallRunSummaryGenerationError.modelUnavailable(
                SessionAppleIntelligenceSupport.unavailabilityMessage(
                    for: model.availability,
                    featureDescription: "tool call summaries"
                )
            )
        }

        let modelSession = LanguageModelSession(
            model: model,
            instructions: """
            You explain the purpose of consecutive developer tool calls in one terse sentence.
            Use the surrounding transcript context plus the concrete tool arguments.
            Respond with plain text only.
            """
        )
        let response = try await modelSession.respond(to: input.prompt(for: session))
        return SessionIntelligenceSanitizer.normalizeToolCallRunSummary(response.content)
        #else
        throw ToolCallRunSummaryGenerationError.unsupportedOS
        #endif
    }
}

private enum SessionAppleIntelligenceSupport {
    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    static func model(useCase: SystemLanguageModel.UseCase) -> SystemLanguageModel {
        SystemLanguageModel(useCase: useCase)
    }

    @available(macOS 26.0, *)
    static func unavailabilityMessage(
        for availability: SystemLanguageModel.Availability,
        featureDescription: String
    ) -> String {
        switch availability {
        case .available:
            return "Apple Intelligence is available."
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return "This Mac is not eligible for Apple Intelligence \(featureDescription)."
            case .appleIntelligenceNotEnabled:
                return "Apple Intelligence is turned off. Enable it in System Settings to generate \(featureDescription)."
            case .modelNotReady:
                return "The Apple Intelligence model is not ready yet. Try again after macOS finishes preparing it."
            @unknown default:
                return "Apple Intelligence is temporarily unavailable for \(featureDescription)."
            }
        }
    }
    #endif
}

enum AssistantMessageSummarizer {
    static func isAvailable() -> Bool {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else { return false }
        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        return model.isAvailable && model.supportsLocale(Locale.current)
        #else
        return false
        #endif
    }

    static func summarize(_ text: String) async -> String? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else { return nil }
        let model = SessionAppleIntelligenceSupport.model(useCase: .general)
        guard model.isAvailable else { return nil }

        do {
            let session = LanguageModelSession(
                model: model,
                instructions: """
                Summarize this developer assistant response in 1-3 short sentences total.
                Focus on the key action or outcome. Be extremely concise.
                No preamble. No bullet points. Start directly.
                """
            )
            let truncated = String(text.prefix(2000))
            let response = try await session.respond(to: "Summarize this:\n\n" + truncated)
            var result = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            // Strip common AI preambles
            for prefix in ["Sure, here", "Here is", "Here's", "Summary:", "The summary"] {
                if result.lowercased().hasPrefix(prefix.lowercased()) {
                    if let colonIdx = result.firstIndex(of: ":") {
                        let afterColon = result[result.index(after: colonIdx)...]
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !afterColon.isEmpty {
                            result = String(afterColon)
                        }
                    } else if let newlineIdx = result.firstIndex(of: "\n") {
                        let afterNewline = result[result.index(after: newlineIdx)...]
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !afterNewline.isEmpty {
                            result = String(afterNewline)
                        }
                    }
                    break
                }
            }
            // Hard limit: keep at most ~3 sentences
            if result.count > 300 {
                let sentences = result.components(separatedBy: ". ")
                let trimmed = sentences.prefix(3).joined(separator: ". ")
                result = trimmed.hasSuffix(".") ? trimmed : trimmed + "."
            }
            return result.isEmpty ? nil : result
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }
}

enum SessionIntelligenceSanitizer {
    static func normalizeTitle(_ rawTitle: String) -> String? {
        let lines = rawTitle
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard var title = lines.first else {
            return nil
        }

        title = stripTitleBoilerplate(from: title)
            .replacingOccurrences(
                of: #"^\s*(?:continuation|continued|follow(?:\s|-)?up|subsession|subtask|session\s+continuation|continued\s+session|next\s+session|new\s+session|resumed\s+session)\s*(?:[:\-–—,]\s*|\s+)"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(
                of: #"(?:\s*(?:[:\-–—,]\s*|\s+))(?:continuation|continued|follow(?:\s|-)?up|subsession|subtask|session\s+continuation|continued\s+session|next\s+session|new\s+session|resumed\s+session)\s*$"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(of: #"^["'`]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"["'`]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !title.isEmpty,
              !isMeaninglessTitle(title) else {
            return nil
        }

        if title.count > 140 {
            let cutoffIndex = title.index(title.startIndex, offsetBy: 140)
            let prefix = title[..<cutoffIndex]
            if let lastWhitespace = prefix.lastIndex(where: \.isWhitespace) {
                title = String(prefix[..<lastWhitespace])
            } else {
                title = String(prefix)
            }
        }

        guard !title.isEmpty,
              !isMeaninglessTitle(title) else {
            return nil
        }

        return title
    }

    static func preferredGeneratedTitle(
        _ rawGeneratedTitle: String?,
        summary: String,
        relatedUserTitles: [String] = []
    ) -> String? {
        let normalizedGeneratedTitle = rawGeneratedTitle.flatMap(normalizeTitle)
        let fallbackTitle = summaryBasedTitle(
            from: summary,
            relatedUserTitles: relatedUserTitles
        )

        guard let normalizedGeneratedTitle else {
            return fallbackTitle
        }

        guard let fallbackTitle else {
            return normalizedGeneratedTitle
        }

        let anchors = salientAnchorPhrases(from: summary, relatedUserTitles: relatedUserTitles)
        let generatedHasAnchor = containsAnchor(in: normalizedGeneratedTitle, anchors: anchors)
        let fallbackHasAnchor = containsAnchor(in: fallbackTitle, anchors: anchors)

        if looksLikeKeywordTagList(normalizedGeneratedTitle) {
            return fallbackTitle
        }

        if genericAbstractTokenCount(in: normalizedGeneratedTitle) >= 2 {
            return fallbackTitle
        }

        if !generatedHasAnchor && fallbackHasAnchor {
            return fallbackTitle
        }

        return normalizedGeneratedTitle
    }

    static func summaryBasedTitle(
        from summary: String,
        relatedUserTitles: [String] = []
    ) -> String? {
        let normalizedSummary = normalizeSummary(summary) ?? summary
        let candidateLines = Session.summaryBulletItems(from: normalizedSummary)
        let anchors = salientAnchorPhrases(from: normalizedSummary, relatedUserTitles: relatedUserTitles)
        var bestCandidate: String?
        var bestScore = Int.min

        for (index, line) in candidateLines.enumerated() {
            guard let candidate = summaryTitleCandidate(from: line) else {
                continue
            }

            let score = scoreSummaryTitleCandidate(
                candidate,
                index: index,
                anchors: anchors,
                relatedUserTitles: relatedUserTitles
            )
            if score > bestScore {
                bestScore = score
                bestCandidate = candidate
            }
        }

        if let bestCandidate = bestCandidate.flatMap(normalizeTitle) {
            return bestCandidate
        }

        for relatedUserTitle in relatedUserTitles {
            if let normalizedRelatedTitle = normalizeTitle(relatedUserTitle) {
                return normalizedRelatedTitle
            }
        }

        return nil
    }

    static func normalizeAnswer(_ rawAnswer: String) -> String? {
        let answer = rawAnswer
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .drop(while: \.isEmpty)
            .reversed()
            .drop(while: \.isEmpty)
            .reversed()
            .joined(separator: "\n")
            .replacingOccurrences(
                of: #"^\s*(?:answer|response)\s*:\s*"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return answer.isEmpty ? nil : answer
    }

    static func normalizeToolCallRunSummary(_ rawSummary: String) -> String? {
        let normalizedLines = rawSummary
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !normalizedLines.isEmpty else {
            return nil
        }

        let firstLine = normalizeBulletLine(normalizedLines[0]) ?? normalizedLines[0]
        let cleaned = cleanedSummaryLine(firstLine)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleaned.isEmpty else {
            return nil
        }

        let firstSentence = splitSummarySentenceCandidates(from: cleaned).first ?? cleaned
        let clipped = clippedBullet(firstSentence, maxLength: 160)
        guard !clipped.isEmpty else {
            return nil
        }

        if clipped.hasSuffix(".") || clipped.hasSuffix("!") || clipped.hasSuffix("?") || clipped.hasSuffix("...") {
            return clipped
        }

        return clipped + "."
    }

    static func stripTitleBoilerplate(from rawTitle: String) -> String {
        rawTitle
            .replacingOccurrences(
                of: #"^\s*(?:title\s+generation|generated\s+title|automatic\s+title|auto\s+title|session\s+title|title)\s*(?:[:\-–—,]\s*|\s+)"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(of: #"^["'`]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"["'`]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isMeaninglessTitle(_ title: String) -> Bool {
        let normalizedTitle = title
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))

        let meaninglessTitles: Set<String> = [
            "continuation",
            "continued",
            "follow up",
            "follow-up",
            "subsession",
            "subtask",
            "session continuation",
            "continued session",
            "next session",
            "new session",
            "resumed session",
            "session"
        ]

        return meaninglessTitles.contains(normalizedTitle)
    }

    private static func summaryTitleCandidate(from line: String) -> String? {
        var candidate = cleanedSummaryLine(line)
        guard !candidate.isEmpty else {
            return nil
        }

        let prefixPatterns = [
            #"^\s*(?:user\s+(?:aimed|wanted|asked|needed|tried|planned)\s+to)\s+"#,
            #"^\s*(?:user\s+goal(?:\s+was)?\s+to)\s+"#,
            #"^\s*(?:main\s+work|goal|task|focus|topic|objective|summary|result|outcome|blocker|problem|note|notes)\s*:\s*"#,
            #"^\s*(?:assisted|helped)\s+with\s+"#,
            #"^\s*(?:worked|focused)\s+on\s+"#,
            #"^\s*(?:continued|continuing)\s+(?:the\s+)?"#,
            #"^\s*(?:noted|documented|recorded|captured)\s+"#,
            #"^\s*the\s+session\s+(?:covered|handled|focused\s+on|addressed)\s+"#
        ]

        for pattern in prefixPatterns {
            candidate = candidate.replacingOccurrences(
                of: pattern,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }

        candidate = candidate
            .replacingOccurrences(
                of: #"\ba\s+specific\s+"#,
                with: "a ",
                options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(
                of: #"\bthe\s+specific\s+"#,
                with: "the ",
                options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))

        guard !candidate.isEmpty else {
            return nil
        }

        let firstCharacter = String(candidate.prefix(1)).uppercased()
        return firstCharacter + candidate.dropFirst()
    }

    private static func scoreSummaryTitleCandidate(
        _ candidate: String,
        index: Int,
        anchors: [String],
        relatedUserTitles: [String]
    ) -> Int {
        let normalizedCandidate = candidate.lowercased()
        var score = max(0, 8 - (index * 2))
        score += anchors.filter { containsPhrase(candidate, $0) }.count * 12
        score += relatedUserTitles.filter { containsPhrase(candidate, $0) }.count * 8

        if startsWithActionVerb(candidate) {
            score += 4
        }

        if normalizedCandidate.hasPrefix("publication details")
            || normalizedCandidate.hasPrefix("literature survey") {
            score -= 6
        }

        if normalizedCandidate.hasPrefix("project structure")
            || normalizedCandidate.hasPrefix("input and output") {
            score -= 4
        }

        score -= genericAbstractTokenCount(in: candidate) * 2
        return score
    }

    private static func salientAnchorPhrases(
        from summary: String,
        relatedUserTitles: [String]
    ) -> [String] {
        var anchors: [String] = []
        let cleanedSummary = normalizeExcerpt(summary)

        for relatedUserTitle in relatedUserTitles {
            if let normalizedRelatedTitle = normalizedAnchorPhrase(
                relatedUserTitle,
                allowPlainSingleWord: true
            ) {
                anchors.append(normalizedRelatedTitle)
            }
        }

        anchors.append(contentsOf: regexMatches(
            pattern: #"\b[\w./-]+\.[A-Za-z0-9]{2,8}\b"#,
            in: cleanedSummary
        ))
        anchors.append(contentsOf: regexMatches(
            pattern: #"\b(?:[A-Z][A-Za-z0-9]*(?:[-/][A-Za-z0-9]+)*|[A-Z]{2,}[A-Za-z0-9-]*)(?:\s+(?:[A-Z][A-Za-z0-9]*(?:[-/][A-Za-z0-9]+)*|[A-Z]{2,}[A-Za-z0-9-]*))*\b"#,
            in: cleanedSummary
        ))
        anchors.append(contentsOf: regexMatches(
            pattern: #"(?i)\b(?:paper|app|library|plugin|dataset|command|tool|framework|package|model)\s+(?:on|for|called|named)?\s*([A-Za-z0-9][A-Za-z0-9&+./_-]*(?:\s+[A-Za-z0-9][A-Za-z0-9&+./_-]*){0,4})"#,
            in: cleanedSummary,
            captureGroup: 1
        ))

        var seen = Set<String>()
        var normalizedAnchors: [String] = []

        for anchor in anchors {
            guard let normalizedAnchor = normalizedAnchorPhrase(anchor) else {
                continue
            }

            let seenKey = normalizedAnchor.lowercased()
            guard seen.insert(seenKey).inserted else {
                continue
            }

            normalizedAnchors.append(normalizedAnchor)
        }

        return normalizedAnchors
    }

    private static func normalizedAnchorPhrase(
        _ rawAnchor: String,
        allowPlainSingleWord: Bool = false
    ) -> String? {
        let anchor = cleanedSummaryLine(rawAnchor)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))

        guard anchor.count >= 3 else {
            return nil
        }

        let lowercasedAnchor = anchor.lowercased()
        let ignoredSingleWordAnchors: Set<String> = [
            "user",
            "main",
            "goal",
            "task",
            "focus",
            "topic",
            "outcome",
            "result",
            "blocker",
            "problem",
            "summary",
            "session",
            "project",
            "publication",
            "details"
        ]

        if !anchor.contains(" "),
           !anchor.contains("-"),
           !anchor.contains("."),
           !allowPlainSingleWord {
            let hasSpecialSignal = anchor == anchor.uppercased()
                || anchor.range(of: #"[A-Z].+[A-Z]"#, options: .regularExpression) != nil
                || anchor.range(of: #"\d"#, options: .regularExpression) != nil

            guard hasSpecialSignal else {
                return nil
            }
        }

        if !anchor.contains(" "),
           !anchor.contains("-"),
           !anchor.contains("."),
           ignoredSingleWordAnchors.contains(lowercasedAnchor) {
            return nil
        }

        return anchor
    }

    private static func containsAnchor(in text: String, anchors: [String]) -> Bool {
        anchors.contains { containsPhrase(text, $0) }
    }

    private static func containsPhrase(_ text: String, _ phrase: String) -> Bool {
        text.range(
            of: phrase,
            options: [.caseInsensitive, .diacriticInsensitive]
        ) != nil
    }

    private static func startsWithActionVerb(_ candidate: String) -> Bool {
        let actionVerbs = [
            "read",
            "review",
            "understand",
            "compare",
            "sort",
            "clean",
            "update",
            "delete",
            "add",
            "fix",
            "build",
            "implement",
            "draft",
            "analyze",
            "research",
            "summarize",
            "explain",
            "prepare",
            "explore",
            "migrate",
            "optimize",
            "refactor"
        ]

        let normalizedCandidate = candidate.lowercased()
        return actionVerbs.contains { normalizedCandidate.hasPrefix($0 + " ") }
    }

    private static func looksLikeKeywordTagList(_ title: String) -> Bool {
        guard title.contains(",") else {
            return false
        }

        let segments = title
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard segments.count >= 2 else {
            return false
        }

        return segments.allSatisfy { segment in
            segment.split(whereSeparator: \.isWhitespace).count <= 4
        }
    }

    private static func genericAbstractTokenCount(in title: String) -> Int {
        let abstractTerms = [
            "continuation",
            "specificity",
            "quality",
            "workflow",
            "discussion",
            "overview",
            "summary",
            "generation",
            "task",
            "tasks",
            "project work",
            "session work"
        ]

        let normalizedTitle = title.lowercased()
        return abstractTerms.reduce(into: 0) { partialResult, term in
            if normalizedTitle.contains(term) {
                partialResult += 1
            }
        }
    }

    private static func regexMatches(
        pattern: String,
        in text: String,
        captureGroup: Int = 0
    ) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard captureGroup < match.numberOfRanges,
                  let matchRange = Range(match.range(at: captureGroup), in: text) else {
                return nil
            }

            return String(text[matchRange])
        }
    }

    static func normalizeSummary(_ rawSummary: String) -> String? {
        let lines = rawSummary
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !lines.isEmpty else {
            return nil
        }

        let explicitBullets = lines.compactMap { normalizeBulletLine($0) }
        let bulletCandidates = explicitBullets.isEmpty
            ? normalizedBulletCandidates(from: lines)
            : explicitBullets
        let bulletLines = Array(bulletCandidates.prefix(3))
            .map { clippedBullet($0, maxLength: 140) }
            .filter { !$0.isEmpty }

        guard !bulletLines.isEmpty else {
            return nil
        }

        return bulletLines
            .map { "- \($0)" }
            .joined(separator: "\n")
    }

    static func normalizeExcerpt(_ rawExcerpt: String) -> String {
        rawExcerpt
            .replacingOccurrences(of: "<local-command-caveat>", with: "")
            .replacingOccurrences(of: "</local-command-caveat>", with: "")
            .replacingOccurrences(of: "<local-command-stdout>", with: "")
            .replacingOccurrences(of: "</local-command-stdout>", with: "")
            .replacingOccurrences(of: "<command-name>", with: "")
            .replacingOccurrences(of: "</command-name>", with: "")
            .replacingOccurrences(of: "<command-message>", with: "")
            .replacingOccurrences(of: "</command-message>", with: "")
            .replacingOccurrences(of: "<command-args>", with: "")
            .replacingOccurrences(of: "</command-args>", with: "")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeBulletLine(_ line: String) -> String? {
        let normalized = cleanedSummaryLine(line)
        guard !normalized.isEmpty else {
            return nil
        }

        if normalized.hasPrefix("- ") || normalized.hasPrefix("• ") || normalized.hasPrefix("* ") {
            return cleanedSummaryLine(String(normalized.dropFirst(2)))
        }

        if let range = normalized.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
            return cleanedSummaryLine(String(normalized[range.upperBound...]))
        }

        return nil
    }

    private static func normalizedBulletCandidates(from lines: [String]) -> [String] {
        let cleanedLines = lines
            .map(cleanedSummaryLine)
            .filter { !$0.isEmpty }

        guard !cleanedLines.isEmpty else {
            return []
        }

        if cleanedLines.count > 1 {
            return cleanedLines
        }

        return splitSummarySentenceCandidates(from: cleanedLines[0])
    }

    private static func splitSummarySentenceCandidates(from value: String) -> [String] {
        let normalizedValue = value
            .replacingOccurrences(of: "; ", with: ". ")
            .replacingOccurrences(of: "\n", with: ". ")

        let sentenceCandidates = normalizedValue
            .components(separatedBy: ". ")
            .map(cleanedSummaryLine)
            .filter { !$0.isEmpty }

        return sentenceCandidates.isEmpty ? [value] : sentenceCandidates
    }

    private static func cleanedSummaryLine(_ value: String) -> String {
        value
            .replacingOccurrences(
                of: #"^\s*(?:summary|session summary)\s*:\s*"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(of: #"^["'`]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"["'`]+$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func clippedBullet(_ value: String, maxLength: Int) -> String {
        guard value.count > maxLength else {
            return value
        }

        let cutoffIndex = value.index(value.startIndex, offsetBy: maxLength)
        let prefix = value[..<cutoffIndex]

        if let lastWhitespace = prefix.lastIndex(where: \.isWhitespace) {
            return String(prefix[..<lastWhitespace]).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
        }

        return String(prefix).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }
}

final class ToolCallRunSummaryCache {
    static let shared = ToolCallRunSummaryCache()

    private let cache = NSCache<NSString, NSString>()
    private let lock = NSLock()
    private let persistenceQueue = DispatchQueue(
        label: "com.theo.ClaudeSessions.ToolCallRunSummaryCache.persistence",
        qos: .utility
    )
    private var pendingPersistWorkItem: DispatchWorkItem?
    private var persistedEntries: [String: PersistedToolCallRunSummaryCacheEntry] = [:]
    private let persistentURL: URL?

    private static let maxPersistedEntryCount = 4_000

    private init() {
        cache.countLimit = 512
        persistentURL = Self.makePersistentCacheURL()
        loadPersistedEntries()
    }

    func summary(for cacheKey: String) -> String? {
        let key = cacheKey as NSString

        lock.lock()
        defer { lock.unlock() }

        if let cachedSummary = cache.object(forKey: key) {
            return cachedSummary as String
        }

        guard let persistedEntry = persistedEntries[cacheKey] else {
            return nil
        }

        cache.setObject(persistedEntry.summary as NSString, forKey: key)
        return persistedEntry.summary
    }

    func store(summary: String, for cacheKey: String) {
        let normalizedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedSummary.isEmpty else {
            return
        }

        lock.lock()
        cache.setObject(normalizedSummary as NSString, forKey: cacheKey as NSString)
        persistedEntries[cacheKey] = PersistedToolCallRunSummaryCacheEntry(
            summary: normalizedSummary,
            storedAt: Date()
        )
        trimPersistedEntriesIfNeededLocked()
        schedulePersistLocked()
        lock.unlock()
    }

    private func trimPersistedEntriesIfNeededLocked() {
        guard persistedEntries.count > Self.maxPersistedEntryCount else {
            return
        }

        let overflowCount = persistedEntries.count - Self.maxPersistedEntryCount
        let keysToRemove = persistedEntries
            .sorted { lhs, rhs in
                lhs.value.storedAt < rhs.value.storedAt
            }
            .prefix(overflowCount)
            .map(\.key)

        for key in keysToRemove {
            persistedEntries.removeValue(forKey: key)
        }
    }

    private func schedulePersistLocked() {
        guard let persistentURL else {
            return
        }

        pendingPersistWorkItem?.cancel()
        let entries = persistedEntries
        let workItem = DispatchWorkItem {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601

            let envelope = PersistedToolCallRunSummaryCacheEnvelope(
                version: PersistedToolCallRunSummaryCacheEnvelope.currentVersion,
                entries: entries
            )

            do {
                let data = try encoder.encode(envelope)
                try FileManager.default.createDirectory(
                    at: persistentURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: persistentURL, options: .atomic)
            } catch {
                // Cache writes are opportunistic; ignore failures.
            }
        }

        pendingPersistWorkItem = workItem
        persistenceQueue.asyncAfter(deadline: .now() + 1, execute: workItem)
    }

    private func loadPersistedEntries() {
        guard let persistentURL,
              FileManager.default.fileExists(atPath: persistentURL.path) else {
            return
        }

        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let data = try Data(contentsOf: persistentURL)
            let envelope = try decoder.decode(
                PersistedToolCallRunSummaryCacheEnvelope.self,
                from: data
            )

            guard envelope.version == PersistedToolCallRunSummaryCacheEnvelope.currentVersion else {
                try? FileManager.default.removeItem(at: persistentURL)
                return
            }

            persistedEntries = envelope.entries
        } catch {
            try? FileManager.default.removeItem(at: persistentURL)
        }
    }

    private static func makePersistentCacheURL() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ClaudeSessions", isDirectory: true)
            .appendingPathComponent("tool-run-summary-cache.json")
    }
}

private struct PersistedToolCallRunSummaryCacheEnvelope: Codable {
    static let currentVersion = 1

    let version: Int
    let entries: [String: PersistedToolCallRunSummaryCacheEntry]
}

private struct PersistedToolCallRunSummaryCacheEntry: Codable {
    let summary: String
    let storedAt: Date
}

// MARK: - Assistant Message Summary Cache

final class AssistantMessageSummaryCache {
    static let shared = AssistantMessageSummaryCache()

    private let cache = NSCache<NSString, NSString>()
    private let lock = NSLock()
    private let persistenceQueue = DispatchQueue(
        label: "com.theo.ClaudeSessions.AssistantMessageSummaryCache.persistence",
        qos: .utility
    )
    private var pendingPersistWorkItem: DispatchWorkItem?
    private var persistedEntries: [String: PersistedMessageSummaryCacheEntry] = [:]
    private let persistentURL: URL?

    private static let maxPersistedEntryCount = 4_000

    private init() {
        cache.countLimit = 512
        persistentURL = Self.makePersistentCacheURL()
        loadPersistedEntries()
    }

    func summary(for cacheKey: String) -> String? {
        let key = cacheKey as NSString

        lock.lock()
        defer { lock.unlock() }

        if let cached = cache.object(forKey: key) {
            return cached as String
        }

        guard let persisted = persistedEntries[cacheKey] else {
            return nil
        }

        cache.setObject(persisted.summary as NSString, forKey: key)
        return persisted.summary
    }

    func store(summary: String, for cacheKey: String) {
        let normalized = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }

        lock.lock()
        cache.setObject(normalized as NSString, forKey: cacheKey as NSString)
        persistedEntries[cacheKey] = PersistedMessageSummaryCacheEntry(
            summary: normalized,
            storedAt: Date()
        )
        trimIfNeededLocked()
        schedulePersistLocked()
        lock.unlock()
    }

    static func cacheKey(sessionFilePath: String, textContent: String) -> String {
        let input = "\(sessionFilePath)|\(String(textContent.prefix(500)))"
        let data = Data(input.utf8)
        let digest = CryptoKit.SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func trimIfNeededLocked() {
        guard persistedEntries.count > Self.maxPersistedEntryCount else { return }
        let overflow = persistedEntries.count - Self.maxPersistedEntryCount
        let keysToRemove = persistedEntries
            .sorted { $0.value.storedAt < $1.value.storedAt }
            .prefix(overflow)
            .map(\.key)
        for key in keysToRemove {
            persistedEntries.removeValue(forKey: key)
        }
    }

    private func schedulePersistLocked() {
        guard let persistentURL else { return }
        pendingPersistWorkItem?.cancel()
        let entries = persistedEntries
        let workItem = DispatchWorkItem {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let envelope = PersistedMessageSummaryCacheEnvelope(
                version: PersistedMessageSummaryCacheEnvelope.currentVersion,
                entries: entries
            )
            do {
                let data = try encoder.encode(envelope)
                try FileManager.default.createDirectory(
                    at: persistentURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: persistentURL, options: .atomic)
            } catch {}
        }
        pendingPersistWorkItem = workItem
        persistenceQueue.asyncAfter(deadline: .now() + 1, execute: workItem)
    }

    private func loadPersistedEntries() {
        guard let persistentURL,
              FileManager.default.fileExists(atPath: persistentURL.path) else { return }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let data = try Data(contentsOf: persistentURL)
            let envelope = try decoder.decode(PersistedMessageSummaryCacheEnvelope.self, from: data)
            guard envelope.version == PersistedMessageSummaryCacheEnvelope.currentVersion else {
                try? FileManager.default.removeItem(at: persistentURL)
                return
            }
            persistedEntries = envelope.entries
        } catch {
            try? FileManager.default.removeItem(at: persistentURL)
        }
    }

    private static func makePersistentCacheURL() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ClaudeSessions", isDirectory: true)
            .appendingPathComponent("message-summary-cache.json")
    }
}

private struct PersistedMessageSummaryCacheEnvelope: Codable {
    static let currentVersion = 1
    let version: Int
    let entries: [String: PersistedMessageSummaryCacheEntry]
}

private struct PersistedMessageSummaryCacheEntry: Codable {
    let summary: String
    let storedAt: Date
}
