import Foundation

enum SessionTitleSource: Hashable {
    case userNamed
    case modelNamed
    case generated
    case placeholder
}

enum SessionStoredTitleOrigin: String, Hashable {
    case user
    case model
}

enum SessionCostVisibilityPreference {
    static let appStorageKey = "showsSessionCosts"
    static let defaultValue = true

    static func value(in userDefaults: UserDefaults = .standard) -> Bool {
        guard userDefaults.object(forKey: appStorageKey) != nil else {
            return defaultValue
        }

        return userDefaults.bool(forKey: appStorageKey)
    }

    static func set(_ value: Bool, in userDefaults: UserDefaults = .standard) {
        userDefaults.set(value, forKey: appStorageKey)
    }
}

struct ClaudeDesktopAccount: Codable, Hashable, Identifiable {
    let accountUUID: String
    let accountName: String?
    let emailAddress: String?

    var id: String { accountUUID }

    init(
        accountUUID: String,
        accountName: String? = nil,
        emailAddress: String? = nil
    ) {
        self.accountUUID = accountUUID
        self.accountName = Self.normalized(accountName)
        self.emailAddress = Self.normalized(emailAddress)
    }

    var compactLabel: String {
        accountName ?? emailAddress ?? fallbackLabel
    }

    var displayLabel: String {
        if let accountName, let emailAddress {
            return "\(accountName) <\(emailAddress)>"
        }

        return accountName ?? emailAddress ?? fallbackLabel
    }

    var searchableText: String {
        [accountName, emailAddress, accountUUID, fallbackLabel]
            .compactMap { $0 }
            .joined(separator: " ")
    }

    var sortKey: String {
        [
            accountName?.lowercased(),
            emailAddress?.lowercased(),
            accountUUID.lowercased()
        ]
        .compactMap { $0 }
        .joined(separator: "|")
    }

    private var fallbackLabel: String {
        "acct \(String(accountUUID.prefix(8)))"
    }

    private static func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        return trimmed
    }
}

struct Session: Identifiable, Hashable {
    static let placeholderPreview = "(no preview)"
    static let noTitlePlaceholder = "no title"
    static let untitledSlug = "Untitled"
    static let summaryPlaceholder = "Generating session summary..."
    private static let sessionDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d HH:mm"
        return formatter
    }()

    let id: UUID
    let sessionId: String
    let projectPath: String
    let timestamp: Date
    let lastActivityAt: Date
    let preview: String
    let name: String?
    let storedTitleOrigin: SessionStoredTitleOrigin?
    let summary: String?
    let summaryGeneratedAt: Date?
    let summaryCoveredActivityAt: Date?
    let slug: String
    let continuedFromSessionID: String?
    let filePath: String
    let searchableTranscriptText: String
    let usage: UsageStats
    let claudeDesktopAccounts: [ClaudeDesktopAccount]
    let agent: Agent

    init(
        id: UUID,
        sessionId: String,
        projectPath: String,
        timestamp: Date,
        lastActivityAt: Date? = nil,
        preview: String,
        name: String? = nil,
        storedTitleOrigin: SessionStoredTitleOrigin? = nil,
        summary: String? = nil,
        summaryGeneratedAt: Date? = nil,
        summaryCoveredActivityAt: Date? = nil,
        slug: String,
        continuedFromSessionID: String? = nil,
        filePath: String,
        searchableTranscriptText: String = "",
        usage: UsageStats = .zero,
        claudeDesktopAccounts: [ClaudeDesktopAccount] = [],
        agent: Agent = .claude
    ) {
        self.id = id
        self.sessionId = sessionId
        self.projectPath = projectPath
        self.timestamp = timestamp
        self.lastActivityAt = lastActivityAt ?? timestamp
        self.preview = preview
        self.name = name
        self.storedTitleOrigin = storedTitleOrigin
        self.summary = summary
        self.summaryGeneratedAt = summaryGeneratedAt
        self.summaryCoveredActivityAt = summaryCoveredActivityAt
        self.slug = slug
        self.continuedFromSessionID = continuedFromSessionID
        self.filePath = filePath
        self.searchableTranscriptText = searchableTranscriptText
        self.usage = usage
        self.claudeDesktopAccounts = claudeDesktopAccounts.sorted { lhs, rhs in
            lhs.sortKey < rhs.sortKey
        }
        self.agent = agent
    }

    static func formatDisplayDate(_ date: Date) -> String {
        sessionDateFormatter.string(from: date)
    }

    var formattedDate: String {
        Self.sessionDateFormatter.string(from: timestamp)
    }

    var formattedLastActivityDate: String {
        Self.sessionDateFormatter.string(from: lastActivityAt)
    }

    func withName(_ updatedName: String, storedTitleOrigin: SessionStoredTitleOrigin? = nil) -> Session {
        Session(
            id: id,
            sessionId: sessionId,
            projectPath: projectPath,
            timestamp: timestamp,
            lastActivityAt: lastActivityAt,
            preview: preview,
            name: updatedName,
            storedTitleOrigin: storedTitleOrigin ?? self.storedTitleOrigin,
            summary: summary,
            summaryGeneratedAt: summaryGeneratedAt,
            summaryCoveredActivityAt: summaryCoveredActivityAt,
            slug: slug,
            continuedFromSessionID: continuedFromSessionID,
            filePath: filePath,
            searchableTranscriptText: searchableTranscriptText,
            usage: usage,
            claudeDesktopAccounts: claudeDesktopAccounts,
            agent: agent
        )
    }

    func withSummary(
        _ updatedSummary: String,
        generatedAt: Date,
        coveredActivityAt: Date
    ) -> Session {
        Session(
            id: id,
            sessionId: sessionId,
            projectPath: projectPath,
            timestamp: timestamp,
            lastActivityAt: lastActivityAt,
            preview: preview,
            name: name,
            storedTitleOrigin: storedTitleOrigin,
            summary: updatedSummary,
            summaryGeneratedAt: generatedAt,
            summaryCoveredActivityAt: coveredActivityAt,
            slug: slug,
            continuedFromSessionID: continuedFromSessionID,
            filePath: filePath,
            searchableTranscriptText: searchableTranscriptText,
            usage: usage,
            claudeDesktopAccounts: claudeDesktopAccounts,
            agent: agent
        )
    }

    func withClaudeDesktopAccounts(_ accounts: [ClaudeDesktopAccount]) -> Session {
        Session(
            id: id,
            sessionId: sessionId,
            projectPath: projectPath,
            timestamp: timestamp,
            lastActivityAt: lastActivityAt,
            preview: preview,
            name: name,
            storedTitleOrigin: storedTitleOrigin,
            summary: summary,
            summaryGeneratedAt: summaryGeneratedAt,
            summaryCoveredActivityAt: summaryCoveredActivityAt,
            slug: slug,
            continuedFromSessionID: continuedFromSessionID,
            filePath: filePath,
            searchableTranscriptText: searchableTranscriptText,
            usage: usage,
            claudeDesktopAccounts: accounts,
            agent: agent
        )
    }

    var projectName: String {
        if projectPath == "~" {
            return "~"
        }
        return (projectPath as NSString).lastPathComponent
    }

    var displayName: String? {
        normalizedName(name)
    }

    var hasExplicitTitle: Bool {
        displayName != nil
    }

    var displaySummary: String? {
        normalizedSummary(summary)
    }

    var hasSummary: Bool {
        displaySummary != nil
    }

    var summaryBulletItems: [String] {
        Self.summaryBulletItems(from: displaySummary)
    }

    var needsSummaryRefresh: Bool {
        guard hasSummary else {
            return true
        }

        guard let summaryCoveredActivityAt else {
            return false
        }

        return summaryCoveredActivityAt < lastActivityAt
    }

    var hasUserProvidedTitle: Bool {
        titleSource == .userNamed
    }

    var generatedTitle: String? {
        Self.generateTitle(from: preview)
    }

    var titleSource: SessionTitleSource {
        if hasExplicitTitle {
            switch storedTitleOrigin ?? .user {
            case .user:
                return .userNamed
            case .model:
                return .modelNamed
            }
        }

        if generatedTitle != nil {
            return .generated
        }

        return .placeholder
    }

    var titleLabel: String {
        displayName ?? generatedTitle ?? Self.noTitlePlaceholder
    }

    var searchableTitleText: String? {
        switch titleSource {
        case .userNamed, .modelNamed:
            return displayName
        case .generated:
            return generatedTitle
        case .placeholder:
            return nil
        }
    }

    var groupingSlugKey: String? {
        guard slug != Self.untitledSlug else {
            return nil
        }

        return "\(projectPath)|\(slug)"
    }

    var primaryModelDisplayName: String {
        usage.primaryModelDisplayName ?? "Unknown"
    }

    var modelDisplaySummary: String {
        usage.modelDisplaySummary
    }

    var claudeDesktopAccountCompactSummary: String? {
        let labels = claudeDesktopAccounts.map(\.compactLabel)
        guard let firstLabel = labels.first else {
            return nil
        }

        if labels.count == 1 {
            return firstLabel
        }

        if labels.count == 2 {
            return labels.joined(separator: ", ")
        }

        return "\(labels.prefix(2).joined(separator: ", ")) +\(labels.count - 2)"
    }

    var claudeDesktopAccountDisplaySummary: String? {
        guard !claudeDesktopAccounts.isEmpty else {
            return nil
        }

        return claudeDesktopAccounts
            .map(\.displayLabel)
            .joined(separator: ", ")
    }

    var claudeDesktopAccountSearchText: String? {
        guard !claudeDesktopAccounts.isEmpty else {
            return nil
        }

        return claudeDesktopAccounts
            .map(\.searchableText)
            .joined(separator: " ")
    }

    func matchesTranscriptSearch(normalizedQuery: String) -> Bool {
        guard !normalizedQuery.isEmpty, !searchableTranscriptText.isEmpty else {
            return false
        }

        return searchableTranscriptText.contains(normalizedQuery)
    }

    var isDesktopSession: Bool {
        !claudeDesktopAccounts.isEmpty
    }

    var isDiscardableEmptySession: Bool {
        hasPlaceholderPreview && !usage.hasUsage && usage.totalCost == 0
    }

    var isZeroUsageSession: Bool {
        !usage.hasUsage && usage.totalCost == 0
    }

    var hasPlaceholderPreview: Bool {
        preview == Self.placeholderPreview
    }

    private func normalizedName(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != Self.untitledSlug else {
            return nil
        }

        if storedTitleOrigin == .model {
            return SessionIntelligenceSanitizer.normalizeTitle(trimmed)
        }

        guard !trimmed.isEmpty else {
            return nil
        }

        return trimmed
    }

    private func normalizedSummary(_ value: String?) -> String? {
        guard let value else {
            return nil
        }

        let lines = value
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .drop(while: \.isEmpty)
            .reversed()
            .drop(while: \.isEmpty)
            .reversed()

        guard !lines.isEmpty else {
            return nil
        }

        var summary = lines.joined(separator: "\n")
        summary = summary
            .replacingOccurrences(
                of: #"^\s*(?:summary|session summary)\s*:\s*"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !summary.isEmpty else {
            return nil
        }

        if summary.count > 420 {
            let cutoffIndex = summary.index(summary.startIndex, offsetBy: 420)
            let prefix = summary[..<cutoffIndex]
            if let lastWhitespace = prefix.lastIndex(where: \.isWhitespace) {
                summary = String(prefix[..<lastWhitespace]) + "..."
            } else {
                summary = String(prefix) + "..."
            }
        }

        return summary
    }

    private static func isBulletFormattedSummary(_ value: String?) -> Bool {
        guard let value else {
            return false
        }

        return value
            .components(separatedBy: .newlines)
            .contains { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed.hasPrefix("- ")
                    || trimmed.hasPrefix("• ")
                    || trimmed.hasPrefix("* ")
            }
    }

    static func summaryBulletItems(from value: String?) -> [String] {
        guard let value else {
            return []
        }

        let explicitBullets = value
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .compactMap { line -> String? in
                guard !line.isEmpty else {
                    return nil
                }

                if line.hasPrefix("- ") || line.hasPrefix("• ") || line.hasPrefix("* ") {
                    return String(line.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                }

                return nil
            }
            .filter { !$0.isEmpty }

        if !explicitBullets.isEmpty {
            return explicitBullets
        }

        return value
            .split(whereSeparator: \.isNewline)
            .flatMap { line in
                line.split(separator: ".", omittingEmptySubsequences: true)
            }
            .map { segment in
                segment
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: .punctuationCharacters)
            }
            .filter { !$0.isEmpty }
    }

    static func normalizedSearchText(_ text: String) -> String {
        let compactWhitespace = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard !compactWhitespace.isEmpty else {
            return ""
        }

        return compactWhitespace
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
    }

    private static func generateTitle(from preview: String) -> String? {
        guard preview != placeholderPreview else {
            return nil
        }

        let preferredLines = preview
            .components(separatedBy: .newlines)
            .map(cleanTitleLine)
            .filter { !$0.isEmpty }

        for line in preferredLines {
            let lowercaseLine = line.lowercased()
            guard !isBoilerplateTitleLine(lowercaseLine) else {
                continue
            }

            return shortenTitle(line)
        }

        return nil
    }

    private static func cleanTitleLine(_ line: String) -> String {
        var cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)

        let wrappersToRemove = [
            "<local-command-stdout>",
            "</local-command-stdout>",
            "<command-name>",
            "</command-name>",
            "<command-message>",
            "</command-message>",
            "<command-args>",
            "</command-args>"
        ]

        wrappersToRemove.forEach { wrapper in
            cleaned = cleaned.replacingOccurrences(of: wrapper, with: "")
        }

        cleaned = cleaned.replacingOccurrences(
            of: #"^\s{0,3}(?:#{1,6}|\-|\*|\+|\d+\.)\s*"#,
            with: "",
            options: .regularExpression
        )

        cleaned = cleaned.replacingOccurrences(
            of: #"^\s*(?:plan|title)\s*:\s*"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )

        cleaned = cleaned
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return cleaned
    }

    private static func isBoilerplateTitleLine(_ line: String) -> Bool {
        let prefixes = [
            "implement the following plan",
            "let me",
            "please",
            "can you",
            "i want you to",
            "here's the summary",
            "done.",
            "<local-command-caveat>",
            "session renamed to:"
        ]

        return prefixes.contains { line.hasPrefix($0) }
    }

    private static func shortenTitle(_ value: String) -> String {
        let limit = 64
        guard value.count > limit else {
            return value
        }

        let cutoffIndex = value.index(value.startIndex, offsetBy: limit)
        let prefix = value[..<cutoffIndex]
        if let lastWhitespace = prefix.lastIndex(where: \.isWhitespace) {
            return String(prefix[..<lastWhitespace]) + "..."
        }

        return String(prefix) + "..."
    }
}

struct UsageStats: Hashable {
    let modelBreakdowns: [ModelUsageBreakdown]

    static let zero = UsageStats(modelBreakdowns: [])

    init(modelBreakdowns: [ModelUsageBreakdown]) {
        self.modelBreakdowns = modelBreakdowns.sorted { lhs, rhs in
            if lhs.billableTokens == rhs.billableTokens {
                return lhs.modelName < rhs.modelName
            }
            return lhs.billableTokens > rhs.billableTokens
        }
    }

    var inputTokens: Int {
        modelBreakdowns.reduce(0) { $0 + $1.inputTokens }
    }

    var outputTokens: Int {
        modelBreakdowns.reduce(0) { $0 + $1.outputTokens }
    }

    var cacheReadInputTokens: Int {
        modelBreakdowns.reduce(0) { $0 + $1.cacheReadInputTokens }
    }

    var cacheCreationInputTokens: Int {
        modelBreakdowns.reduce(0) { $0 + $1.cacheCreationInputTokens }
    }

    var cacheCreation5mInputTokens: Int {
        modelBreakdowns.reduce(0) { $0 + $1.cacheCreation5mInputTokens }
    }

    var cacheCreation1hInputTokens: Int {
        modelBreakdowns.reduce(0) { $0 + $1.cacheCreation1hInputTokens }
    }

    var totalCost: Double {
        modelBreakdowns.reduce(0) { $0 + $1.cost }
    }

    var hasUsage: Bool {
        inputTokens > 0 ||
        outputTokens > 0 ||
        cacheReadInputTokens > 0 ||
        cacheCreationInputTokens > 0
    }

    var primaryModelDisplayName: String? {
        let pricedBreakdowns = modelBreakdowns.filter(\.hasKnownPricing)
        let relevantBreakdowns = pricedBreakdowns.isEmpty ? modelBreakdowns : pricedBreakdowns

        guard let primaryBreakdown = relevantBreakdowns.first else {
            return nil
        }

        if Set(relevantBreakdowns.map(\.displayName)).count > 1 {
            return "Mixed"
        }

        return primaryBreakdown.displayName
    }

    var modelDisplayNames: [String] {
        var names: [String] = []
        var seen = Set<String>()

        for breakdown in modelBreakdowns {
            let displayName = breakdown.displayName
            guard seen.insert(displayName).inserted else {
                continue
            }
            names.append(displayName)
        }

        return names
    }

    var modelDisplaySummary: String {
        let names = modelDisplayNames

        guard !names.isEmpty else {
            return "Unknown"
        }

        return names.joined(separator: " + ")
    }

    var formattedInputTokens: String {
        inputTokens.formattedTokenMillions
    }

    var formattedOutputTokens: String {
        outputTokens.formattedTokenMillions
    }

    var formattedCacheReadTokens: String {
        cacheReadInputTokens.formattedTokenMillions
    }

    var formattedCacheWriteTokens: String {
        cacheCreationInputTokens.formattedTokenMillions
    }

    var formattedTotalCost: String {
        totalCost.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }
}

enum SpendTrendGranularity: String, CaseIterable, Identifiable {
    case weekly
    case monthly

    var id: Self { self }

    var title: String {
        switch self {
        case .weekly:
            return "Weekly"
        case .monthly:
            return "Monthly"
        }
    }
}

struct SpendPeriodSummary: Hashable {
    let totalCost: Double
}

struct SpendTrendBucket: Identifiable, Hashable {
    let periodStart: Date
    let totalCost: Double
    let granularity: SpendTrendGranularity

    var id: Date { periodStart }

    var label: String {
        switch granularity {
        case .weekly:
            return Self.weekFormatter.string(from: periodStart)
        case .monthly:
            return Self.monthFormatter.string(from: periodStart)
        }
    }

    private static let weekFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM yy"
        return formatter
    }()
}

struct SessionSpendAnalytics: Hashable {
    let currentWeek: SpendPeriodSummary
    let currentMonth: SpendPeriodSummary
    let weeklyTrend: [SpendTrendBucket]
    let monthlyTrend: [SpendTrendBucket]

    init(
        sessions: [Session],
        calendar: Calendar = .autoupdatingCurrent,
        now: Date = Date(),
        weekCount: Int = 8,
        monthCount: Int = 6
    ) {
        let billableSessions = sessions.filter { $0.usage.totalCost > 0 }
        let currentWeekInterval = calendar.dateInterval(of: .weekOfYear, for: now)
        let currentMonthInterval = calendar.dateInterval(of: .month, for: now)

        currentWeek = Self.summary(
            for: currentWeekInterval,
            sessions: billableSessions
        )
        currentMonth = Self.summary(
            for: currentMonthInterval,
            sessions: billableSessions
        )
        weeklyTrend = Self.trend(
            for: .weekOfYear,
            granularity: .weekly,
            sessions: billableSessions,
            calendar: calendar,
            now: now,
            count: weekCount
        )
        monthlyTrend = Self.trend(
            for: .month,
            granularity: .monthly,
            sessions: billableSessions,
            calendar: calendar,
            now: now,
            count: monthCount
        )
    }

    private static func summary(
        for interval: DateInterval?,
        sessions: [Session]
    ) -> SpendPeriodSummary {
        guard let interval else {
            return SpendPeriodSummary(totalCost: 0)
        }

        return SpendPeriodSummary(
            totalCost: sessions.reduce(0) { partialResult, session in
                guard interval.contains(session.timestamp) else {
                    return partialResult
                }
                return partialResult + session.usage.totalCost
            }
        )
    }

    private static func trend(
        for component: Calendar.Component,
        granularity: SpendTrendGranularity,
        sessions: [Session],
        calendar: Calendar,
        now: Date,
        count: Int
    ) -> [SpendTrendBucket] {
        guard count > 0,
              let currentInterval = calendar.dateInterval(of: component, for: now) else {
            return []
        }

        return (0 ..< count).reversed().compactMap { offset in
            guard let periodDate = calendar.date(
                byAdding: component,
                value: -offset,
                to: currentInterval.start
            ),
            let interval = calendar.dateInterval(of: component, for: periodDate) else {
                return nil
            }

            let totalCost = sessions.reduce(0) { partialResult, session in
                guard interval.contains(session.timestamp) else {
                    return partialResult
                }
                return partialResult + session.usage.totalCost
            }

            return SpendTrendBucket(
                periodStart: interval.start,
                totalCost: totalCost,
                granularity: granularity
            )
        }
    }
}

struct ModelUsageBreakdown: Hashable {
    let modelName: String
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadInputTokens: Int
    let cacheCreation5mInputTokens: Int
    let cacheCreation1hInputTokens: Int

    var cacheCreationInputTokens: Int {
        cacheCreation5mInputTokens + cacheCreation1hInputTokens
    }

    var billableTokens: Int {
        inputTokens + outputTokens + cacheReadInputTokens + cacheCreationInputTokens
    }

    var displayName: String {
        ModelPricingCatalog.displayName(for: modelName)
    }

    var hasKnownPricing: Bool {
        ModelPricingCatalog.pricing(for: modelName) != nil
    }

    var cost: Double {
        guard let pricing = ModelPricingCatalog.pricing(for: modelName) else {
            return 0
        }

        return pricing.cost(
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadInputTokens: cacheReadInputTokens,
            cacheCreation5mInputTokens: cacheCreation5mInputTokens,
            cacheCreation1hInputTokens: cacheCreation1hInputTokens
        )
    }
}

private struct ModelPricing {
    let inputCostPerMillion: Double
    let outputCostPerMillion: Double
    let cacheReadCostPerMillion: Double
    let cacheWrite5mCostPerMillion: Double
    let cacheWrite1hCostPerMillion: Double

    func cost(
        inputTokens: Int,
        outputTokens: Int,
        cacheReadInputTokens: Int,
        cacheCreation5mInputTokens: Int,
        cacheCreation1hInputTokens: Int
    ) -> Double {
        let million = 1_000_000.0

        return (Double(inputTokens) / million * inputCostPerMillion) +
            (Double(outputTokens) / million * outputCostPerMillion) +
            (Double(cacheReadInputTokens) / million * cacheReadCostPerMillion) +
            (Double(cacheCreation5mInputTokens) / million * cacheWrite5mCostPerMillion) +
            (Double(cacheCreation1hInputTokens) / million * cacheWrite1hCostPerMillion)
    }
}

private enum ModelPricingCatalog {
    static func pricing(for modelName: String) -> ModelPricing? {
        let normalizedName = modelName.lowercased()

        switch normalizedName {
        case let name where name.contains("claude-opus-4-6"),
             let name where name.contains("claude-opus-4-5"):
            return ModelPricing(
                inputCostPerMillion: 5,
                outputCostPerMillion: 25,
                cacheReadCostPerMillion: 0.5,
                cacheWrite5mCostPerMillion: 6.25,
                cacheWrite1hCostPerMillion: 10
            )

        case let name where name.contains("claude-sonnet-4-6"),
             let name where name.contains("claude-sonnet-4-5"),
             let name where name.contains("claude-sonnet-3-7"),
             let name where name.contains("claude-3-7-sonnet"),
             let name where name.contains("claude-3-5-sonnet"):
            return ModelPricing(
                inputCostPerMillion: 3,
                outputCostPerMillion: 15,
                cacheReadCostPerMillion: 0.3,
                cacheWrite5mCostPerMillion: 3.75,
                cacheWrite1hCostPerMillion: 6
            )

        case let name where name.contains("claude-3-5-haiku"),
             let name where name.contains("claude-haiku-3-5"):
            return ModelPricing(
                inputCostPerMillion: 0.8,
                outputCostPerMillion: 4,
                cacheReadCostPerMillion: 0.08,
                cacheWrite5mCostPerMillion: 1,
                cacheWrite1hCostPerMillion: 1.6
            )

        default:
            return nil
        }
    }

    static func displayName(for modelName: String) -> String {
        let normalizedName = modelName.lowercased()

        switch normalizedName {
        case let name where name.contains("claude-opus-4-6"):
            return "Opus 4.6"
        case let name where name.contains("claude-opus-4-5"):
            return "Opus 4.5"
        case let name where name.contains("claude-sonnet-4-6"):
            return "Sonnet 4.6"
        case let name where name.contains("claude-sonnet-4-5"):
            return "Sonnet 4.5"
        case let name where name.contains("claude-sonnet-3-7"),
             let name where name.contains("claude-3-7-sonnet"):
            return "Sonnet 3.7"
        case let name where name.contains("claude-3-5-sonnet"):
            return "Sonnet 3.5"
        case let name where name.contains("claude-3-5-haiku"),
             let name where name.contains("claude-haiku-3-5"):
            return "Haiku 3.5"
        case let name where name.contains("synthetic"):
            return "Synthetic"
        default:
            return modelName
        }
    }
}

private extension Int {
    var formattedTokenMillions: String {
        let millions = Double(self) / 1_000_000
        return millions.formatted(.number.precision(.fractionLength(3))) + "m"
    }
}
