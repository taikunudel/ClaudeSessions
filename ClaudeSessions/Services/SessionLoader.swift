import Foundation
import Combine
import os.log
import Darwin

enum SessionScanPhase: Equatable {
    case counting
    case scanning
}

struct SessionScanProgress: Equatable {
    let phase: SessionScanPhase
    let processedFileCount: Int
    let totalFileCount: Int
    let jsonlFileCount: Int
    let sessionsFoundCount: Int

    var fractionCompleted: Double? {
        guard phase == .scanning, totalFileCount > 0 else {
            return nil
        }

        let rawValue = Double(processedFileCount) / Double(totalFileCount)
        return min(max(rawValue, 0), 1)
    }

    var statusText: String {
        switch phase {
        case .counting:
            return processedFileCount > 0 ? "Counting files… \(processedFileCount)" : "Counting files…"
        case .scanning:
            return "Scanning \(processedFileCount)/\(totalFileCount)"
        }
    }

    var detailText: String {
        switch phase {
        case .counting:
            return processedFileCount > 0 ? "\(processedFileCount) files discovered so far" : "Preparing scan targets"
        case .scanning:
            return "\(sessionsFoundCount) sessions found // \(jsonlFileCount) jsonl"
        }
    }
}

private struct SessionCacheEnvelope: Codable {
    static let currentVersion = 6

    let version: Int
    let cachedAt: Date
    let sessions: [CachedSessionRecord]
}

private struct SessionPersistentStateEnvelope: Codable {
    static let currentVersion = 1

    let version: Int
    let pinnedSessionIDs: [String]
}

private struct CachedSessionRecord: Codable {
    let sessionId: String
    let projectPath: String
    let timestamp: Date
    let lastActivityAt: Date
    let preview: String
    let name: String?
    let storedTitleOrigin: String?
    let summary: String?
    let summaryGeneratedAt: Date?
    let summaryCoveredActivityAt: Date?
    let slug: String
    let continuedFromSessionID: String?
    let filePath: String
    let usage: CachedUsageStats
    let claudeDesktopAccounts: [ClaudeDesktopAccount]
    let agent: String?  // optional for back-compat with caches written before multi-agent support

    init(session: Session) {
        sessionId = session.sessionId
        projectPath = session.projectPath
        timestamp = session.timestamp
        lastActivityAt = session.lastActivityAt
        preview = session.preview
        name = session.name
        storedTitleOrigin = session.storedTitleOrigin?.rawValue
        summary = session.summary
        summaryGeneratedAt = session.summaryGeneratedAt
        summaryCoveredActivityAt = session.summaryCoveredActivityAt
        slug = session.slug
        continuedFromSessionID = session.continuedFromSessionID
        filePath = session.filePath
        usage = CachedUsageStats(usage: session.usage)
        claudeDesktopAccounts = session.claudeDesktopAccounts
        agent = session.agent.rawValue
    }

    func makeSession() -> Session {
        Session(
            id: UUID(),
            sessionId: sessionId,
            projectPath: projectPath,
            timestamp: timestamp,
            lastActivityAt: lastActivityAt,
            preview: preview,
            name: name,
            storedTitleOrigin: storedTitleOrigin.flatMap(SessionStoredTitleOrigin.init(rawValue:)),
            summary: summary,
            summaryGeneratedAt: summaryGeneratedAt,
            summaryCoveredActivityAt: summaryCoveredActivityAt,
            slug: slug,
            continuedFromSessionID: continuedFromSessionID,
            filePath: filePath,
            usage: usage.makeUsageStats(),
            claudeDesktopAccounts: claudeDesktopAccounts,
            agent: agent.flatMap(Agent.init(rawValue:)) ?? .claude
        )
    }
}

private struct SessionFullTextIndexEnvelope: Codable {
    static let currentVersion = 1

    let version: Int
    let cachedAt: Date
    let entries: [SessionFullTextIndexEntry]
}

private struct SessionFullTextIndexEntry: Codable {
    let filePath: String
    let lastActivityAt: Date
    let normalizedTranscriptText: String
}

private actor SessionFullTextIndex {
    private let indexURL: URL
    private let logger: Logger

    private var hasLoaded = false
    private var entriesByFilePath: [String: SessionFullTextIndexEntry] = [:]

    init(indexURL: URL, logger: Logger) {
        self.indexURL = indexURL
        self.logger = logger
    }

    func refresh(for sessions: [Session], pruneStaleEntries: Bool = false) async {
        await loadIfNeeded()

        let sessionsByFilePath = Dictionary(uniqueKeysWithValues: sessions.map { ($0.filePath, $0) })
        var staleFilePaths: Set<String> = []
        if pruneStaleEntries {
            let desiredFilePaths = Set(sessionsByFilePath.keys)
            staleFilePaths = Set(entriesByFilePath.keys).subtracting(desiredFilePaths)
            for filePath in staleFilePaths {
                entriesByFilePath.removeValue(forKey: filePath)
            }
        }

        let sessionsNeedingRefresh = sessionsByFilePath.values
            .filter { session in
                guard let entry = entriesByFilePath[session.filePath] else {
                    return true
                }

                return entry.lastActivityAt < session.lastActivityAt
            }
            .sorted { lhs, rhs in
                if lhs.lastActivityAt != rhs.lastActivityAt {
                    return lhs.lastActivityAt > rhs.lastActivityAt
                }

                return lhs.sessionId < rhs.sessionId
            }

        guard !sessionsNeedingRefresh.isEmpty || !staleFilePaths.isEmpty else {
            return
        }

        for session in sessionsNeedingRefresh {
            if Task.isCancelled {
                return
            }

            let conversation = SessionStore.loadConversation(for: session)
            let normalizedTranscriptText = Session.normalizedSearchText(
                conversation
                    .map(\.plainTextContent)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n\n")
            )
            entriesByFilePath[session.filePath] = SessionFullTextIndexEntry(
                filePath: session.filePath,
                lastActivityAt: session.lastActivityAt,
                normalizedTranscriptText: normalizedTranscriptText
            )
        }

        persist()
    }

    func matches(normalizedQuery: String, within sessions: [Session]) async -> Set<String> {
        guard !normalizedQuery.isEmpty else {
            return []
        }

        await refresh(for: sessions)

        return Set(
            sessions.compactMap { session in
                guard let entry = entriesByFilePath[session.filePath],
                      !entry.normalizedTranscriptText.isEmpty,
                      entry.normalizedTranscriptText.contains(normalizedQuery) else {
                    return nil
                }

                return session.filePath
            }
        )
    }

    private func loadIfNeeded() async {
        guard !hasLoaded else {
            return
        }

        defer { hasLoaded = true }

        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: indexURL.path) else {
            return
        }

        do {
            let data = try Data(contentsOf: indexURL)
            let decoder = JSONDecoder()
            let envelope = try decoder.decode(SessionFullTextIndexEnvelope.self, from: data)
            guard envelope.version == SessionFullTextIndexEnvelope.currentVersion else {
                logger.notice("Ignoring transcript index with unsupported version \(envelope.version)")
                try? fileManager.removeItem(at: indexURL)
                return
            }

            entriesByFilePath = Dictionary(
                uniqueKeysWithValues: envelope.entries.map { ($0.filePath, $0) }
            )
        } catch {
            logger.error("Failed to read transcript index at \(self.indexURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            try? fileManager.removeItem(at: indexURL)
        }
    }

    private func persist() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let envelope = SessionFullTextIndexEnvelope(
                version: SessionFullTextIndexEnvelope.currentVersion,
                cachedAt: Date(),
                entries: entriesByFilePath.values.sorted { $0.filePath < $1.filePath }
            )
            let data = try encoder.encode(envelope)
            try FileManager.default.createDirectory(
                at: indexURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: indexURL, options: .atomic)
        } catch {
            logger.error("Failed to persist transcript index at \(self.indexURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}

private struct ClaudeCodeSessionMetadataRecord: Decodable {
    let cliSessionId: String?
    let sessionId: String?
    let title: String?
    let accountName: String?
    let emailAddress: String?
}

private struct ClaudeLocalAgentSessionMetadataRecord: Decodable {
    let accountName: String?
    let emailAddress: String?
}

private struct ClaudeDesktopAccountProfile {
    var accountName: String?
    var emailAddress: String?

    mutating func merge(accountName: String?, emailAddress: String?) {
        if self.accountName == nil,
           let accountName = normalized(accountName) {
            self.accountName = accountName
        }

        if self.emailAddress == nil,
           let emailAddress = normalized(emailAddress) {
            self.emailAddress = emailAddress
        }
    }

    private func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        return trimmed
    }
}

private struct CachedUsageStats: Codable {
    let modelBreakdowns: [CachedModelUsageBreakdown]

    init(usage: UsageStats) {
        modelBreakdowns = usage.modelBreakdowns.map(CachedModelUsageBreakdown.init)
    }

    func makeUsageStats() -> UsageStats {
        UsageStats(modelBreakdowns: modelBreakdowns.map(\.makeModelUsageBreakdown))
    }
}

private struct CachedModelUsageBreakdown: Codable {
    let modelName: String
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadInputTokens: Int
    let cacheCreation5mInputTokens: Int
    let cacheCreation1hInputTokens: Int

    init(_ breakdown: ModelUsageBreakdown) {
        modelName = breakdown.modelName
        inputTokens = breakdown.inputTokens
        outputTokens = breakdown.outputTokens
        cacheReadInputTokens = breakdown.cacheReadInputTokens
        cacheCreation5mInputTokens = breakdown.cacheCreation5mInputTokens
        cacheCreation1hInputTokens = breakdown.cacheCreation1hInputTokens
    }

    var makeModelUsageBreakdown: ModelUsageBreakdown {
        ModelUsageBreakdown(
            modelName: modelName,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadInputTokens: cacheReadInputTokens,
            cacheCreation5mInputTokens: cacheCreation5mInputTokens,
            cacheCreation1hInputTokens: cacheCreation1hInputTokens
        )
    }
}

struct ArchivedSessionIndexEntry: Codable, Hashable {
    let rawJSONBase64: String

    init?(entry: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(entry),
              let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else {
            return nil
        }

        rawJSONBase64 = data.base64EncodedString()
    }

    func decodedJSONObject() -> [String: Any]? {
        guard let data = Data(base64Encoded: rawJSONBase64),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        return object
    }
}

struct RecycledSession: Identifiable, Codable, Hashable {
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d HH:mm"
        return formatter
    }()

    let id: UUID
    let sessionId: String
    let titleLabel: String
    let projectPath: String
    let preview: String
    let originalFilePath: String
    let originalSessionDirectoryPath: String
    let hadSessionDirectory: Bool
    let wasPinned: Bool
    let deletedAt: Date
    let expiresAt: Date
    let archivedIndexEntries: [ArchivedSessionIndexEntry]

    var formattedDeletedAt: String {
        Self.timestampFormatter.string(from: deletedAt)
    }

    var formattedExpiresAt: String {
        Self.timestampFormatter.string(from: expiresAt)
    }

    func daysRemaining(referenceDate: Date = Date(), calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: referenceDate)
        let end = calendar.startOfDay(for: expiresAt)
        return max(0, calendar.dateComponents([.day], from: start, to: end).day ?? 0)
    }

    func remainingLabel(referenceDate: Date = Date(), calendar: Calendar = .current) -> String {
        let remainingDays = daysRemaining(referenceDate: referenceDate, calendar: calendar)
        return remainingDays == 1 ? "1 day left" : "\(remainingDays) days left"
    }
}

enum SessionRecycleBinError: LocalizedError {
    case missingSessionFile(String)
    case missingRecycleBinItem(String)
    case restoreDestinationAlreadyExists(String)
    case unreadableRestoredSession(String)

    var errorDescription: String? {
        switch self {
        case .missingSessionFile(let path):
            return "Session file is missing: \(path)"
        case .missingRecycleBinItem(let sessionID):
            return "Recycle bin item could not be found for session \(sessionID)."
        case .restoreDestinationAlreadyExists(let path):
            return "Restore target already exists: \(path)"
        case .unreadableRestoredSession(let path):
            return "Session was restored, but could not be reloaded from \(path)."
        }
    }
}

enum SessionTitleEditError: LocalizedError {
    case emptyTitle

    var errorDescription: String? {
        switch self {
        case .emptyTitle:
            return "Session name can't be empty."
        }
    }
}

struct SessionAutomaticRescanPolicy {
    static let minimumRescanInterval: TimeInterval = 60 * 60
    static let lowCPUUsageThreshold = 0.35

    static func shouldTrigger(
        lastCompletedScanAt: Date?,
        now: Date,
        cpuUsageFraction: Double?,
        isLoading: Bool
    ) -> Bool {
        guard !isLoading,
              let lastCompletedScanAt,
              now.timeIntervalSince(lastCompletedScanAt) >= minimumRescanInterval,
              let cpuUsageFraction else {
            return false
        }

        return cpuUsageFraction <= lowCPUUsageThreshold
    }
}

private struct SystemCPULoadSnapshot {
    let user: UInt32
    let system: UInt32
    let idle: UInt32
    let nice: UInt32
}

private final class SystemCPUUsageMonitor {
    private var previousSnapshot: SystemCPULoadSnapshot?

    func currentBusyFraction() -> Double? {
        guard let snapshot = currentSnapshot() else {
            return nil
        }

        defer { previousSnapshot = snapshot }

        guard let previousSnapshot else {
            return nil
        }

        let userDelta = snapshot.user &- previousSnapshot.user
        let systemDelta = snapshot.system &- previousSnapshot.system
        let idleDelta = snapshot.idle &- previousSnapshot.idle
        let niceDelta = snapshot.nice &- previousSnapshot.nice

        let busy = Double(userDelta + systemDelta + niceDelta)
        let total = busy + Double(idleDelta)
        guard total > 0 else {
            return nil
        }

        return busy / total
    }

    private func currentSnapshot() -> SystemCPULoadSnapshot? {
        var loadInfo = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)

        let result = withUnsafeMutablePointer(to: &loadInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else {
            return nil
        }

        return SystemCPULoadSnapshot(
            user: loadInfo.cpu_ticks.0,
            system: loadInfo.cpu_ticks.1,
            idle: loadInfo.cpu_ticks.2,
            nice: loadInfo.cpu_ticks.3
        )
    }
}

final class SessionStore: ObservableObject {
    private static let pinnedSessionsDefaultsKey = "PinnedSessionIDs"
    private static let recycleBinRetentionInterval: TimeInterval = 30 * 24 * 60 * 60
    private static let recycleBinDirectoryName = ".claude-sessions-recycle-bin"
    private static let recycleBinMetadataFileName = "metadata.json"
    private static let recycleBinSessionFileName = "session.jsonl"
    private static let recycleBinArtifactsDirectoryName = "artifacts"
    private static let sessionCacheFileName = ".claude-sessions-cache.json"
    private static let transcriptIndexFileName = ".claude-sessions-full-text-index.json"
    private static let persistentStateFileName = ".claude-sessions-state.json"
    private static let claudeDesktopAppSupportPath = "Library/Application Support/Claude"
    private static let claudeCodeSessionMetadataDirectoryName = "claude-code-sessions"
    private static let localAgentSessionMetadataDirectoryName = "local-agent-mode-sessions"

    @Published var sessions: [Session] = []
    @Published var projects: [String: [Session]] = [:]
    @Published private(set) var recycledSessions: [RecycledSession] = []
    @Published var isLoading = false
    @Published var scanProgress: SessionScanProgress?
    @Published var titleGenerationProgress: SessionAutoTitleBatchProgress?
    @Published private(set) var pinnedSessionIDs: Set<String>

    private let basePath: URL
    private let sessionCacheURL: URL
    private let transcriptIndexURL: URL
    private let persistentStateURL: URL
    private let recycleBinURL: URL
    private let claudeCodeSessionMetadataRootURL: URL?
    private let localAgentSessionMetadataRootURL: URL?
    private let logFileURL: URL?
    private let homeDirectoryPath: String
    private let userDefaults: UserDefaults

    private let logger = Logger(subsystem: "com.theo.ClaudeSessions", category: "SessionLoader")
    private let performanceLogger = Logger(subsystem: "com.theo.ClaudeSessions", category: "Performance")
    private let fullTextIndex: SessionFullTextIndex
    private var sessionMutationRevision = 0
    private var needsFollowUpScan = false
    private let automaticRescanCheckInterval: Duration = .seconds(300)
    private let cpuUsageMonitor = SystemCPUUsageMonitor()
    private var automaticRescanTask: Task<Void, Never>?
    private var lastCompletedScanAt: Date?

    private static var defaultClaudeCodeSessionMetadataRootURL: URL? {
        guard !isRunningUnitTests else {
            return nil
        }

        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(claudeDesktopAppSupportPath, isDirectory: true)
            .appendingPathComponent(claudeCodeSessionMetadataDirectoryName, isDirectory: true)
    }

    private static var defaultLocalAgentSessionMetadataRootURL: URL? {
        guard !isRunningUnitTests else {
            return nil
        }

        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(claudeDesktopAppSupportPath, isDirectory: true)
            .appendingPathComponent(localAgentSessionMetadataDirectoryName, isDirectory: true)
    }

    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    private struct UsageAccumulator {
        var inputTokens = 0
        var outputTokens = 0
        var cacheReadInputTokens = 0
        var cacheCreation5mInputTokens = 0
        var cacheCreation1hInputTokens = 0

        mutating func add(
            inputTokens: Int,
            outputTokens: Int,
            cacheReadInputTokens: Int,
            cacheCreation5mInputTokens: Int,
            cacheCreation1hInputTokens: Int
        ) {
            self.inputTokens += inputTokens
            self.outputTokens += outputTokens
            self.cacheReadInputTokens += cacheReadInputTokens
            self.cacheCreation5mInputTokens += cacheCreation5mInputTokens
            self.cacheCreation1hInputTokens += cacheCreation1hInputTokens
        }
    }

    init(
        basePath: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects"),
        sessionCacheURL: URL? = nil,
        persistentStateURL: URL? = nil,
        recycleBinURL: URL? = nil,
        claudeCodeSessionMetadataRootURL: URL? = nil,
        localAgentSessionMetadataRootURL: URL? = nil,
        logFileURL: URL? = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("ClaudeSessions-debug.log"),
        userDefaults: UserDefaults = .standard
    ) {
        let resolvedBasePath = basePath
        let resolvedSessionCacheURL = sessionCacheURL
            ?? resolvedBasePath.appendingPathComponent(Self.sessionCacheFileName)
        let resolvedTranscriptIndexURL = resolvedBasePath
            .appendingPathComponent(Self.transcriptIndexFileName)
        let resolvedPersistentStateURL = persistentStateURL
            ?? resolvedBasePath.appendingPathComponent(Self.persistentStateFileName)
        let resolvedRecycleBinURL = recycleBinURL
            ?? resolvedBasePath.appendingPathComponent(Self.recycleBinDirectoryName, isDirectory: true)
        let resolvedClaudeCodeSessionMetadataRootURL = claudeCodeSessionMetadataRootURL
            ?? Self.defaultClaudeCodeSessionMetadataRootURL
        let resolvedLocalAgentSessionMetadataRootURL = localAgentSessionMetadataRootURL
            ?? Self.defaultLocalAgentSessionMetadataRootURL
        let initialPinnedSessionIDs = Self.loadPinnedSessionIDs(
            persistentStateURL: resolvedPersistentStateURL,
            legacyUserDefaults: userDefaults
        )

        self.userDefaults = userDefaults
        self.basePath = resolvedBasePath
        self.sessionCacheURL = resolvedSessionCacheURL
        self.transcriptIndexURL = resolvedTranscriptIndexURL
        self.persistentStateURL = resolvedPersistentStateURL
        self.recycleBinURL = resolvedRecycleBinURL
        self.claudeCodeSessionMetadataRootURL = resolvedClaudeCodeSessionMetadataRootURL
        self.localAgentSessionMetadataRootURL = resolvedLocalAgentSessionMetadataRootURL
        self.logFileURL = logFileURL
        self.homeDirectoryPath = FileManager.default.homeDirectoryForCurrentUser.path
        self.fullTextIndex = SessionFullTextIndex(
            indexURL: resolvedTranscriptIndexURL,
            logger: Logger(subsystem: "com.theo.ClaudeSessions", category: "Performance")
        )
        self._pinnedSessionIDs = Published(
            initialValue: initialPinnedSessionIDs
        )
        if userDefaults.object(forKey: Self.pinnedSessionsDefaultsKey) != nil {
            persistPinnedSessions()
        }
    }

    deinit {
        automaticRescanTask?.cancel()
    }

    private func log(_ message: String) {
        guard let logFileURL else {
            return
        }

        let timestamp = ISO8601DateFormatter().string(from: Date())
        let logMessage = "[\(timestamp)] \(message)\n"
        if let data = logMessage.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logFileURL.path) {
                if let fileHandle = try? FileHandle(forWritingTo: logFileURL) {
                    fileHandle.seekToEndOfFile()
                    fileHandle.write(data)
                    try? fileHandle.close()
                }
            } else {
                try? data.write(to: logFileURL)
            }
        }
        logger.debug("\(message, privacy: .public)")
    }

    func loadSessions() {
        guard !isLoading else {
            log("⏭️ Ignored duplicate session scan request while a scan is already running")
            return
        }

        let startupLoadStart = CFAbsoluteTimeGetCurrent()
        if sessions.isEmpty,
           let cachedSessions = loadCachedSessions() {
            log("💾 Loaded \(cachedSessions.count) cached sessions before background scan")
            applyLoadedSessions(cachedSessions, persistCache: false)
            performanceLogger.debug(
                "cached_startup_load session_count=\(cachedSessions.count) elapsed_ms=\(((CFAbsoluteTimeGetCurrent() - startupLoadStart) * 1000), format: .fixed(precision: 2))"
            )
        }

        isLoading = true
        scanProgress = SessionScanProgress(
            phase: .counting,
            processedFileCount: 0,
            totalFileCount: 0,
            jsonlFileCount: 0,
            sessionsFoundCount: 0
        )
        log("🔍 Starting session scan at: \(basePath.path)")
        let scanRevision = sessionMutationRevision
        let scanStart = CFAbsoluteTimeGetCurrent()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let recycledSessions = self.refreshRecycleBinContents()
            let totalFileCount = self.countScanTargets()
            let claudeSessions = self.scanSessions(totalFileCount: totalFileCount)
            let codexSessions = CodexSessionLoader.discoverSessionFilePaths()
                .compactMap { CodexSessionLoader.loadSessionMetadata(fromFileAtPath: $0) }
            let openclawSessions = OpenClawSessionLoader.discoverSessionFilePaths()
                .compactMap { OpenClawSessionLoader.loadSessionMetadata(fromFileAtPath: $0) }
            let loadedSessions = claudeSessions + codexSessions + openclawSessions
            self.log("✅ Found \(loadedSessions.count) sessions (claude=\(claudeSessions.count) codex=\(codexSessions.count) openclaw=\(openclawSessions.count))")
            let scanElapsedMilliseconds = (CFAbsoluteTimeGetCurrent() - scanStart) * 1000
            DispatchQueue.main.async {
                self.recycledSessions = recycledSessions
                if scanRevision == self.sessionMutationRevision {
                    self.applyLoadedSessions(loadedSessions)
                    self.log("📊 Grouped into \(self.projects.count) projects")
                } else {
                    self.log("↩️ Discarded stale scan results because sessions changed during background scan")
                }

                let needsFollowUpScan = self.needsFollowUpScan
                self.isLoading = false
                self.scanProgress = nil
                self.needsFollowUpScan = false
                self.lastCompletedScanAt = Date()
                self.performanceLogger.debug(
                    "background_scan session_count=\(loadedSessions.count) elapsed_ms=\(scanElapsedMilliseconds, format: .fixed(precision: 2))"
                )

                if needsFollowUpScan {
                    self.loadSessions()
                }
            }
        }
    }

    @discardableResult
    func loadSessionsSynchronously() -> [Session] {
        recycledSessions = refreshRecycleBinContents()
        let totalFileCount = countScanTargets(publishProgress: false)
        let claudeSessions = scanSessions(
            totalFileCount: totalFileCount,
            publishProgress: false
        )
        let codexSessions = CodexSessionLoader.discoverSessionFilePaths()
            .compactMap { CodexSessionLoader.loadSessionMetadata(fromFileAtPath: $0) }
        let openclawSessions = OpenClawSessionLoader.discoverSessionFilePaths()
            .compactMap { OpenClawSessionLoader.loadSessionMetadata(fromFileAtPath: $0) }
        applyLoadedSessions(claudeSessions + codexSessions + openclawSessions)
        lastCompletedScanAt = Date()
        return sessions
    }

    func startAutomaticRescanMonitoringIfNeeded() {
        guard automaticRescanTask == nil else {
            return
        }

        _ = cpuUsageMonitor.currentBusyFraction()
        automaticRescanTask = Task(priority: .utility) { [weak self] in
            await self?.runAutomaticRescanLoop()
        }
    }

    @MainActor
    @discardableResult
    func answerQuestion(
        for session: Session,
        conversation: [Message],
        question: String,
        using generator: any SessionQuestionAnswerGenerating = AppleIntelligenceSessionQuestionAnswerGenerator()
    ) async throws -> String? {
        try generator.validateAvailability()

        let currentSession = resolvedSession(matching: session)
        let excerpt = questionAnsweringExcerpt(for: currentSession, conversation: conversation)
        return try await generator.answerQuestion(
            for: currentSession,
            question: question,
            transcript: excerpt
        )
    }

    func isPinned(_ session: Session) -> Bool {
        pinnedSessionIDs.contains(session.sessionId)
    }

    func togglePinnedState(for session: Session) {
        setPinned(!isPinned(session), for: session)
    }

    func setPinned(_ isPinned: Bool, for session: Session) {
        let changed: Bool
        if isPinned {
            changed = pinnedSessionIDs.insert(session.sessionId).inserted
        } else {
            changed = pinnedSessionIDs.remove(session.sessionId) != nil
        }

        guard changed else {
            return
        }

        persistPinnedSessions()
        refreshDerivedCollections()
    }

    @MainActor
    @discardableResult
    func autoNameUntitledSessions(
        using generator: any SessionTitleGenerating = AppleIntelligenceSessionTitleGenerator(),
        summaryGenerator: any SessionSummaryGenerating = AppleIntelligenceSessionSummaryGenerator()
    ) async throws -> SessionAutoTitleResult {
        let untitledSessions = sessions.filter { !$0.hasExplicitTitle }
        guard !untitledSessions.isEmpty else {
            return .zero
        }

        try generator.validateAvailability()

        titleGenerationProgress = SessionAutoTitleBatchProgress(
            completedCount: 0,
            totalCount: untitledSessions.count
        )
        defer { titleGenerationProgress = nil }

        var namedCount = 0
        var skippedCount = 0

        for (index, session) in untitledSessions.enumerated() {
            defer {
                titleGenerationProgress = SessionAutoTitleBatchProgress(
                    completedCount: index + 1,
                    totalCount: untitledSessions.count
                )
            }

            let namingContext = titleGenerationContext(for: session)

            do {
                let titleSummary = try await titleGenerationSummary(
                    for: session,
                    using: summaryGenerator
                )
                guard let titleSummary else {
                    skippedCount += 1
                    continue
                }

                guard let rawGeneratedTitle = try await generator.generateTitle(
                    for: session,
                    summary: titleSummary,
                    context: namingContext
                ) else {
                    skippedCount += 1
                    continue
                }

                guard let generatedTitle = SessionIntelligenceSanitizer.preferredGeneratedTitle(
                    rawGeneratedTitle,
                    summary: titleSummary,
                    relatedUserTitles: namingContext.relatedUserTitles
                ) else {
                    skippedCount += 1
                    continue
                }

                try persistCustomTitle(generatedTitle, for: session, source: .model)
                applyCustomTitle(generatedTitle, storedTitleOrigin: .model, to: session)
                namedCount += 1
            } catch {
                log("⚠️ Failed to auto-name session \(session.sessionId): \(error.localizedDescription)")
                skippedCount += 1
            }
        }

        log("🏷️ Auto-named \(namedCount) of \(untitledSessions.count) untitled sessions")
        return SessionAutoTitleResult(
            attemptedCount: untitledSessions.count,
            namedCount: namedCount,
            skippedCount: skippedCount
        )
    }

    @MainActor
    @discardableResult
    func autoNameSessionIfNeeded(
        _ session: Session,
        using generator: any SessionTitleGenerating = AppleIntelligenceSessionTitleGenerator(),
        summaryGenerator: any SessionSummaryGenerating = AppleIntelligenceSessionSummaryGenerator()
    ) async throws -> String? {
        try await generateModelTitle(
            for: session,
            force: false,
            using: generator,
            summaryGenerator: summaryGenerator
        )
    }

    @MainActor
    @discardableResult
    func generateModelTitle(
        for session: Session,
        force: Bool = false,
        using generator: any SessionTitleGenerating = AppleIntelligenceSessionTitleGenerator(),
        summaryGenerator: any SessionSummaryGenerating = AppleIntelligenceSessionSummaryGenerator()
    ) async throws -> String? {
        let currentSession = resolvedSession(matching: session)
        guard force || !currentSession.hasExplicitTitle else {
            return currentSession.displayName
        }

        try generator.validateAvailability()

        guard let titleSummary = try await titleGenerationSummary(
            for: currentSession,
            using: summaryGenerator
        ) else {
            return currentSession.displayName
        }

        let namingContext = titleGenerationContext(for: currentSession)
        guard let rawGeneratedTitle = try await generator.generateTitle(
            for: currentSession,
            summary: titleSummary,
            context: namingContext
        ) else {
            return currentSession.displayName
        }

        guard let generatedTitle = SessionIntelligenceSanitizer.preferredGeneratedTitle(
            rawGeneratedTitle,
            summary: titleSummary,
            relatedUserTitles: namingContext.relatedUserTitles
        ) else {
            return currentSession.displayName
        }

        try persistCustomTitle(generatedTitle, for: currentSession, source: .model)
        applyCustomTitle(generatedTitle, storedTitleOrigin: .model, to: currentSession)
        return currentSession
            .withName(generatedTitle, storedTitleOrigin: .model)
            .displayName
    }

    @MainActor
    @discardableResult
    func ensureSummary(
        for session: Session,
        conversation: [Message],
        using generator: any SessionSummaryGenerating = AppleIntelligenceSessionSummaryGenerator()
    ) async throws -> String? {
        try await generateSummary(
            for: session,
            conversation: conversation,
            force: false,
            using: generator
        )
    }

    @MainActor
    @discardableResult
    func generateSummary(
        for session: Session,
        conversation: [Message],
        force: Bool = false,
        using generator: any SessionSummaryGenerating = AppleIntelligenceSessionSummaryGenerator()
    ) async throws -> String? {
        let currentSession = resolvedSession(matching: session)
        guard force || currentSession.needsSummaryRefresh else {
            return currentSession.displaySummary
        }

        try generator.validateAvailability()

        let excerpt = summarizationExcerpt(for: currentSession, conversation: conversation)
        guard let generatedSummary = try await generator.generateSummary(
            for: currentSession,
            transcript: excerpt
        ) else {
            return currentSession.displaySummary
        }

        let generatedAt = Date()
        try persistCustomSummary(
            generatedSummary,
            for: currentSession,
            generatedAt: generatedAt,
            coveredActivityAt: currentSession.lastActivityAt
        )
        applyCustomSummary(
            generatedSummary,
            generatedAt: generatedAt,
            coveredActivityAt: currentSession.lastActivityAt,
            to: currentSession
        )

        return currentSession
            .withSummary(
                generatedSummary,
                generatedAt: generatedAt,
                coveredActivityAt: currentSession.lastActivityAt
            )
            .displaySummary
    }

    @MainActor
    private func titleGenerationSummary(
        for session: Session,
        using summaryGenerator: any SessionSummaryGenerating
    ) async throws -> String? {
        let currentSession = resolvedSession(matching: session)

        if let existingSummary = currentSession.displaySummary,
           !currentSession.needsSummaryRefresh {
            return existingSummary
        }

        let conversation = loadConversation(for: currentSession)
        return try await generateSummary(
            for: currentSession,
            conversation: conversation,
            force: false,
            using: summaryGenerator
        )
    }

    func renameSession(_ session: Session, to updatedTitle: String) throws {
        try renameSessions([session], to: updatedTitle)
    }

    func renamePropagationTargets(for sessions: [Session]) -> [Session] {
        let seedSessions = uniqueResolvedSessions(matching: sessions)
        guard !seedSessions.isEmpty else {
            return []
        }

        var relatedKeys = Set(seedSessions.map(relatedSessionKey(for:)))
        for seedSession in seedSessions {
            relatedKeys.formUnion(relatedSessions(for: seedSession).map(relatedSessionKey(for:)))
        }

        return self.sessions.filter { relatedKeys.contains(relatedSessionKey(for: $0)) }
    }

    func renameSessions(_ sessions: [Session], to updatedTitle: String) throws {
        let trimmedTitle = updatedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw SessionTitleEditError.emptyTitle
        }

        let propagationTargets = renamePropagationTargets(for: sessions)
        let sessionsNeedingUpdate = propagationTargets.filter {
            $0.displayName != trimmedTitle || $0.storedTitleOrigin != .user
        }

        guard !sessionsNeedingUpdate.isEmpty else {
            return
        }

        for session in sessionsNeedingUpdate {
            try persistCustomTitle(trimmedTitle, for: session, source: .user)
        }

        applyCustomTitles(trimmedTitle, storedTitleOrigin: .user, to: sessionsNeedingUpdate)
    }

    func moveSessionToRecycleBin(_ session: Session) throws {
        _ = try recycleSessions([session])
    }

    func deleteSession(_ session: Session) throws {
        try moveSessionToRecycleBin(session)
    }

    @discardableResult
    func deleteDiscardableEmptySessions() throws -> Int {
        try recycleSessions(sessions.filter(\.isDiscardableEmptySession))
    }

    @discardableResult
    func deleteZeroUsageSessions() throws -> Int {
        try recycleSessions(sessions.filter(\.isZeroUsageSession))
    }

    func restoreRecycledSession(_ recycledSession: RecycledSession) throws {
        let fileManager = FileManager.default
        let itemDirectoryURL = recycleBinItemDirectory(for: recycledSession)
        let recycledFileURL = itemDirectoryURL.appendingPathComponent(Self.recycleBinSessionFileName)
        let recycledArtifactsURL = itemDirectoryURL.appendingPathComponent(
            Self.recycleBinArtifactsDirectoryName,
            isDirectory: true
        )
        let originalFileURL = URL(fileURLWithPath: recycledSession.originalFilePath)
        let originalSessionDirectoryURL = URL(fileURLWithPath: recycledSession.originalSessionDirectoryPath)

        guard fileManager.fileExists(atPath: recycledFileURL.path) else {
            throw SessionRecycleBinError.missingRecycleBinItem(recycledSession.sessionId)
        }

        if fileManager.fileExists(atPath: originalFileURL.path) {
            throw SessionRecycleBinError.restoreDestinationAlreadyExists(originalFileURL.path)
        }

        if recycledSession.hadSessionDirectory,
           fileManager.fileExists(atPath: originalSessionDirectoryURL.path) {
            throw SessionRecycleBinError.restoreDestinationAlreadyExists(originalSessionDirectoryURL.path)
        }

        try fileManager.createDirectory(
            at: originalFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fileManager.moveItem(at: recycledFileURL, to: originalFileURL)

        if recycledSession.hadSessionDirectory,
           fileManager.fileExists(atPath: recycledArtifactsURL.path) {
            try fileManager.moveItem(at: recycledArtifactsURL, to: originalSessionDirectoryURL)
        }

        restoreSessionIndexEntries(recycledSession.archivedIndexEntries, in: originalFileURL.deletingLastPathComponent())

        if recycledSession.wasPinned {
            pinnedSessionIDs.insert(recycledSession.sessionId)
            persistPinnedSessions()
        }

        try fileManager.removeItem(at: itemDirectoryURL)
        recycledSessions = refreshRecycleBinContents(purgeExpired: false)

        guard let restoredSession = parseSession(from: originalFileURL) else {
            let _ = loadSessionsSynchronously()
            throw SessionRecycleBinError.unreadableRestoredSession(originalFileURL.path)
        }

        sessions.append(restoredSession)
        refreshDerivedCollections()
        registerSessionMutation()
        persistSessionCache()
    }

    func permanentlyDeleteRecycledSession(_ recycledSession: RecycledSession) throws {
        let itemDirectoryURL = recycleBinItemDirectory(for: recycledSession)
        guard FileManager.default.fileExists(atPath: itemDirectoryURL.path) else {
            recycledSessions = refreshRecycleBinContents(purgeExpired: false)
            throw SessionRecycleBinError.missingRecycleBinItem(recycledSession.sessionId)
        }

        try FileManager.default.removeItem(at: itemDirectoryURL)
        recycledSessions = refreshRecycleBinContents(purgeExpired: false)
    }

    @discardableResult
    private func recycleSessions(_ sessionsToRecycle: [Session]) throws -> Int {
        guard !sessionsToRecycle.isEmpty else {
            return 0
        }

        var recycledIDs = Set<UUID>()
        var firstError: Error?

        for session in sessionsToRecycle {
            do {
                try recycleSessionArtifacts(session)
                recycledIDs.insert(session.id)
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }

        if !recycledIDs.isEmpty {
            removeSessions(withIDs: recycledIDs)
            recycledSessions = refreshRecycleBinContents(purgeExpired: false)
        }

        if let firstError {
            throw firstError
        }

        return sessionsToRecycle.count
    }

    private func recycleSessionArtifacts(_ session: Session) throws {
        let fileManager = FileManager.default
        let sessionFileURL = URL(fileURLWithPath: session.filePath)
        let sessionDirectoryURL = sessionFileURL.deletingPathExtension()
        let recycleDirectoryID = UUID()
        let recycleDirectoryURL = recycleBinItemDirectory(for: recycleDirectoryID)

        guard fileManager.fileExists(atPath: sessionFileURL.path) else {
            throw SessionRecycleBinError.missingSessionFile(sessionFileURL.path)
        }

        try fileManager.createDirectory(at: recycleBinURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: recycleDirectoryURL, withIntermediateDirectories: true)

        let recycledFileURL = recycleDirectoryURL.appendingPathComponent(Self.recycleBinSessionFileName)
        let recycledArtifactsURL = recycleDirectoryURL.appendingPathComponent(
            Self.recycleBinArtifactsDirectoryName,
            isDirectory: true
        )
        let hadSessionDirectory = fileManager.fileExists(atPath: sessionDirectoryURL.path)
        let archivedIndexEntries = archivedSessionIndexEntries(
            for: session,
            in: sessionFileURL.deletingLastPathComponent()
        )

        do {
            try fileManager.moveItem(at: sessionFileURL, to: recycledFileURL)

            if hadSessionDirectory {
                try fileManager.moveItem(at: sessionDirectoryURL, to: recycledArtifactsURL)
            }

            let now = Date()
            let recycledSession = RecycledSession(
                id: recycleDirectoryID,
                sessionId: session.sessionId,
                titleLabel: session.titleLabel,
                projectPath: session.projectPath,
                preview: session.preview,
                originalFilePath: session.filePath,
                originalSessionDirectoryPath: sessionDirectoryURL.path,
                hadSessionDirectory: hadSessionDirectory,
                wasPinned: isPinned(session),
                deletedAt: now,
                expiresAt: now.addingTimeInterval(Self.recycleBinRetentionInterval),
                archivedIndexEntries: archivedIndexEntries
            )
            try persistRecycledSession(recycledSession, in: recycleDirectoryURL)
            removeSessionFromIndexIfNeeded(session, in: sessionFileURL.deletingLastPathComponent())
            log("🗑️ Moved session to recycle bin: \(session.sessionId)")
        } catch {
            if fileManager.fileExists(atPath: recycledFileURL.path) &&
                !fileManager.fileExists(atPath: sessionFileURL.path) {
                try? fileManager.moveItem(at: recycledFileURL, to: sessionFileURL)
            }

            if fileManager.fileExists(atPath: recycledArtifactsURL.path) &&
                !fileManager.fileExists(atPath: sessionDirectoryURL.path) {
                try? fileManager.moveItem(at: recycledArtifactsURL, to: sessionDirectoryURL)
            }

            try? fileManager.removeItem(at: recycleDirectoryURL)
            throw error
        }
    }

    private func recycleBinItemDirectory(for identifier: UUID) -> URL {
        recycleBinURL.appendingPathComponent(identifier.uuidString, isDirectory: true)
    }

    private func recycleBinItemDirectory(for recycledSession: RecycledSession) -> URL {
        recycleBinItemDirectory(for: recycledSession.id)
    }

    private func refreshRecycleBinContents(
        purgeExpired: Bool = true,
        referenceDate: Date = Date()
    ) -> [RecycledSession] {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: recycleBinURL, withIntermediateDirectories: true)

        guard let itemURLs = try? fileManager.contentsOfDirectory(
            at: recycleBinURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var recycledSessions: [RecycledSession] = []

        for itemURL in itemURLs {
            let metadataURL = itemURL.appendingPathComponent(Self.recycleBinMetadataFileName)
            guard let data = try? Data(contentsOf: metadataURL) else {
                try? fileManager.removeItem(at: itemURL)
                continue
            }

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601

            guard let recycledSession = try? decoder.decode(RecycledSession.self, from: data) else {
                try? fileManager.removeItem(at: itemURL)
                continue
            }

            if purgeExpired && recycledSession.expiresAt <= referenceDate {
                try? fileManager.removeItem(at: itemURL)
                log("🧹 Purged expired recycle bin item: \(recycledSession.sessionId)")
                continue
            }

            recycledSessions.append(recycledSession)
        }

        return recycledSessions.sorted { lhs, rhs in
            if lhs.deletedAt != rhs.deletedAt {
                return lhs.deletedAt > rhs.deletedAt
            }
            return lhs.sessionId < rhs.sessionId
        }
    }

    private func persistRecycledSession(
        _ recycledSession: RecycledSession,
        in directoryURL: URL
    ) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(recycledSession)
        try data.write(
            to: directoryURL.appendingPathComponent(Self.recycleBinMetadataFileName),
            options: .atomic
        )
    }

    private func archivedSessionIndexEntries(
        for session: Session,
        in projectDirectoryURL: URL
    ) -> [ArchivedSessionIndexEntry] {
        let indexURL = projectDirectoryURL.appendingPathComponent("sessions-index.json")
        guard FileManager.default.fileExists(atPath: indexURL.path),
              let data = try? Data(contentsOf: indexURL),
              let indexObject = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = indexObject["entries"] as? [[String: Any]] else {
            return []
        }

        return entries
            .filter { entry in
                let indexedSessionID = entry["sessionId"] as? String
                let indexedPath = entry["fullPath"] as? String
                return indexedSessionID == session.sessionId || indexedPath == session.filePath
            }
            .compactMap(ArchivedSessionIndexEntry.init(entry:))
    }

    private func restoreSessionIndexEntries(
        _ archivedEntries: [ArchivedSessionIndexEntry],
        in projectDirectoryURL: URL
    ) {
        guard !archivedEntries.isEmpty else {
            return
        }

        let indexURL = projectDirectoryURL.appendingPathComponent("sessions-index.json")
        var indexObject: [String: Any]
        var entries: [[String: Any]]

        if FileManager.default.fileExists(atPath: indexURL.path),
           let data = try? Data(contentsOf: indexURL),
           let parsedIndex = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            indexObject = parsedIndex
            entries = parsedIndex["entries"] as? [[String: Any]] ?? []
        } else {
            indexObject = [
                "version": 1,
                "originalPath": projectDirectoryURL.path
            ]
            entries = []
        }

        var existingSessionIDs = Set(entries.compactMap { $0["sessionId"] as? String })
        var existingPaths = Set(entries.compactMap { $0["fullPath"] as? String })
        var didAppend = false

        for archivedEntry in archivedEntries {
            guard let entry = archivedEntry.decodedJSONObject() else {
                continue
            }

            let sessionID = entry["sessionId"] as? String
            let fullPath = entry["fullPath"] as? String

            if let sessionID, existingSessionIDs.contains(sessionID) {
                continue
            }
            if let fullPath, existingPaths.contains(fullPath) {
                continue
            }

            entries.append(entry)
            if let sessionID {
                existingSessionIDs.insert(sessionID)
            }
            if let fullPath {
                existingPaths.insert(fullPath)
            }
            didAppend = true
        }

        guard didAppend else {
            return
        }

        indexObject["entries"] = entries
        if let data = try? JSONSerialization.data(
            withJSONObject: indexObject,
            options: [.prettyPrinted, .sortedKeys]
        ) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func countScanTargets(publishProgress: Bool = true) -> Int {
        let fileManager = FileManager.default

        log("📂 Checking if base path exists: \(basePath.path)")
        guard fileManager.fileExists(atPath: basePath.path) else {
            log("❌ Base path does not exist!")
            if publishProgress {
                publishScanProgress(
                    SessionScanProgress(
                        phase: .counting,
                        processedFileCount: 0,
                        totalFileCount: 0,
                        jsonlFileCount: 0,
                        sessionsFoundCount: 0
                    ),
                    force: true
                )
            }
            return 0
        }
        log("✅ Base path exists")

        log("🔄 Creating counting enumerator...")
        guard let enumerator = fileManager.enumerator(
            at: basePath,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            log("❌ Failed to create counting enumerator")
            return 0
        }
        log("✅ Counting enumerator created")

        var fileCount = 0
        var lastPublishedCount = 0

        for case let fileURL as URL in enumerator {
            if fileURL.path.contains("/subagents/") {
                continue
            }

            fileCount += 1

            if shouldPublishScanUpdate(processedCount: fileCount, lastPublishedCount: lastPublishedCount, totalCount: 0) {
                lastPublishedCount = fileCount
                if publishProgress {
                    publishScanProgress(
                        SessionScanProgress(
                            phase: .counting,
                            processedFileCount: fileCount,
                            totalFileCount: 0,
                            jsonlFileCount: 0,
                            sessionsFoundCount: 0
                        )
                    )
                }
            }
        }

        if publishProgress {
            publishScanProgress(
                SessionScanProgress(
                    phase: .counting,
                    processedFileCount: fileCount,
                    totalFileCount: 0,
                    jsonlFileCount: 0,
                    sessionsFoundCount: 0
                ),
                force: true
            )
        }

        return fileCount
    }

    private func scanSessions(
        totalFileCount: Int,
        publishProgress: Bool = true
    ) -> [Session] {
        var sessions: [Session] = []
        let fileManager = FileManager.default

        log("📂 Checking if base path exists: \(basePath.path)")
        guard fileManager.fileExists(atPath: basePath.path) else {
            log("❌ Base path does not exist!")
            return sessions
        }
        log("✅ Base path exists")

        log("🔄 Creating enumerator...")
        guard let enumerator = fileManager.enumerator(
            at: basePath,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            log("❌ Failed to create enumerator")
            return sessions
        }
        log("✅ Enumerator created")

        var fileCount = 0
        var jsonlCount = 0
        var lastPublishedCount = 0
        log("🔄 Starting enumeration...")
        for case let fileURL as URL in enumerator {
            // Skip subagent sessions
            if fileURL.path.contains("/subagents/") {
                continue
            }

            fileCount += 1
            if fileCount % 50 == 0 {
                log("  ... processed \(fileCount) files so far")
            }

            // Only process .jsonl files
            if fileURL.pathExtension == "jsonl" {
                jsonlCount += 1

                if let session = parseSession(from: fileURL) {
                    sessions.append(session)
                }
            }

            if shouldPublishScanUpdate(
                processedCount: fileCount,
                lastPublishedCount: lastPublishedCount,
                totalCount: totalFileCount
            ) {
                lastPublishedCount = fileCount
                if publishProgress {
                    publishScanProgress(
                        SessionScanProgress(
                            phase: .scanning,
                            processedFileCount: fileCount,
                            totalFileCount: totalFileCount,
                            jsonlFileCount: jsonlCount,
                            sessionsFoundCount: sessions.count
                        )
                    )
                }
            }
        }

        if publishProgress {
            publishScanProgress(
                SessionScanProgress(
                    phase: .scanning,
                    processedFileCount: fileCount,
                    totalFileCount: max(totalFileCount, fileCount),
                    jsonlFileCount: jsonlCount,
                    sessionsFoundCount: sessions.count
                ),
                force: true
            )
        }

        let enrichedSessions = attachClaudeDesktopAccounts(to: sessions)
        log("📊 Scanned \(fileCount) files, \(jsonlCount) jsonl files, found \(enrichedSessions.count) valid sessions")
        return enrichedSessions
    }

    private func shouldPublishScanUpdate(
        processedCount: Int,
        lastPublishedCount: Int,
        totalCount: Int
    ) -> Bool {
        if processedCount == 0 {
            return false
        }

        if processedCount == totalCount && totalCount > 0 {
            return true
        }

        let publishInterval = max(25, totalCount / 80)
        return processedCount == 1 || processedCount - lastPublishedCount >= publishInterval
    }

    private func publishScanProgress(_ progress: SessionScanProgress, force: Bool = false) {
        DispatchQueue.main.async {
            if !force, self.scanProgress == progress {
                return
            }

            self.scanProgress = progress
        }
    }

    private func parseSession(from fileURL: URL) -> Session? {
        guard let fileContents = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return nil
        }

        var sessionId: String?
        var timestamp: Date?
        var lastActivityAt: Date?
        var slug: String?
        var name: String?
        var storedTitleOrigin: SessionStoredTitleOrigin?
        var summary: String?
        var summaryGeneratedAt: Date?
        var summaryCoveredActivityAt: Date?
        var preview: String?
        var continuedFromSessionID: String?
        var cwd: String?
        var usageByModel: [String: UsageAccumulator] = [:]
        var sawUntypedCustomTitle = false
        var sawUserRenameConfirmation = false

        fileContents.enumerateLines { [self] line, _ in
            guard let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }

            let entryType = json["type"] as? String

            if entryType == "custom-title",
               let customTitle = json["customTitle"] as? String {
                name = customTitle
                if let sourceValue = json["source"] as? String,
                   let parsedOrigin = SessionStoredTitleOrigin(rawValue: sourceValue) {
                    storedTitleOrigin = parsedOrigin
                } else {
                    sawUntypedCustomTitle = true
                    storedTitleOrigin = nil
                }
            }

            if entryType == "custom-summary",
               let customSummary = json["customSummary"] as? String {
                summary = customSummary
                summaryGeneratedAt = (json["timestamp"] as? String).flatMap(parseTimestamp(_:))
                summaryCoveredActivityAt = (json["activityTimestamp"] as? String).flatMap(parseTimestamp(_:))
            }

            // Extract session metadata
            if sessionId == nil, let id = json["sessionId"] as? String {
                sessionId = id
            }
            if timestamp == nil, let ts = json["timestamp"] as? String {
                timestamp = parseTimestamp(ts)
            }
            if (entryType == "user" || entryType == "assistant"),
               let ts = json["timestamp"] as? String,
               let parsedTimestamp = parseTimestamp(ts) {
                if let currentLastActivityAt = lastActivityAt {
                    lastActivityAt = max(currentLastActivityAt, parsedTimestamp)
                } else {
                    lastActivityAt = parsedTimestamp
                }
            }
            if slug == nil, let s = json["slug"] as? String {
                slug = s
            }
            if let sessionName = json["name"] as? String {
                name = sessionName
                storedTitleOrigin = .user
            } else if let sessionTitle = json["title"] as? String {
                name = sessionTitle
                storedTitleOrigin = .user
            }

            if let message = json["message"] as? [String: Any],
               let content = message["content"] as? String,
               let renamedTitle = parseRenamedTitle(from: content) {
                name = renamedTitle
                storedTitleOrigin = .user
                sawUserRenameConfirmation = true
            }
            if cwd == nil, let currentWorkingDirectory = json["cwd"] as? String {
                cwd = currentWorkingDirectory
            }

            accumulateUsage(from: json, into: &usageByModel)

            // Look for first user message
            if preview == nil,
               json["type"] as? String == "user",
               let message = json["message"] as? [String: Any],
               message["role"] as? String == "user" {
                if continuedFromSessionID == nil,
                   let messageText = plainTextContent(from: message) {
                    continuedFromSessionID = parseContinuationSourceSessionID(from: messageText)
                }

                if let content = message["content"] as? String {
                    preview = content
                } else if let contentArray = message["content"] as? [[String: Any]],
                          let firstBlock = contentArray.first,
                          firstBlock["type"] as? String == "text",
                          let text = firstBlock["text"] as? String {
                    preview = text
                }
            }
        }

        guard let sessionId = sessionId,
              let timestamp = timestamp else {
            return nil
        }

        if storedTitleOrigin == nil, name != nil {
            if sawUserRenameConfirmation {
                storedTitleOrigin = .user
            } else if sawUntypedCustomTitle {
                storedTitleOrigin = .model
            }
        }

        let projectPath = cwd.map(normalizeProjectPath(_:))
            ?? parseProjectPath(fileURL.deletingLastPathComponent().lastPathComponent)
        let usage = UsageStats(modelBreakdowns: usageByModel.map { modelName, accumulator in
            ModelUsageBreakdown(
                modelName: modelName,
                inputTokens: accumulator.inputTokens,
                outputTokens: accumulator.outputTokens,
                cacheReadInputTokens: accumulator.cacheReadInputTokens,
                cacheCreation5mInputTokens: accumulator.cacheCreation5mInputTokens,
                cacheCreation1hInputTokens: accumulator.cacheCreation1hInputTokens
            )
        })

        return Session(
            id: UUID(),
            sessionId: sessionId,
            projectPath: projectPath,
            timestamp: timestamp,
            lastActivityAt: lastActivityAt,
            preview: preview ?? Session.placeholderPreview,
            name: name,
            storedTitleOrigin: storedTitleOrigin,
            summary: summary,
            summaryGeneratedAt: summaryGeneratedAt,
            summaryCoveredActivityAt: summaryCoveredActivityAt,
            slug: slug ?? Session.untitledSlug,
            continuedFromSessionID: continuedFromSessionID,
            filePath: fileURL.path,
            usage: usage
        )
    }

    private func parseTimestamp(_ timestamp: String) -> Date? {
        try? Date(timestamp, strategy: .iso8601)
    }

    private func parseRenamedTitle(from content: String) -> String? {
        let marker = "Session renamed to:"
        guard let range = content.range(of: marker) else {
            return nil
        }

        let title = content[range.upperBound...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "</local-command-stdout>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return title.isEmpty ? nil : title
    }

    private func plainTextContent(from message: [String: Any]) -> String? {
        if let content = message["content"] as? String {
            let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedContent.isEmpty ? nil : trimmedContent
        }

        guard let contentBlocks = message["content"] as? [[String: Any]] else {
            return nil
        }

        let text = contentBlocks
            .compactMap { block -> String? in
                guard block["type"] as? String == "text" else {
                    return nil
                }
                return (block["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

        return text.isEmpty ? nil : text
    }

    private func parseContinuationSourceSessionID(from content: String) -> String? {
        let pattern = #"/([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})\.jsonl\b"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(content.startIndex..<content.endIndex, in: content)
        guard let match = expression.firstMatch(in: content, range: range),
              let sessionIDRange = Range(match.range(at: 1), in: content) else {
            return nil
        }

        return String(content[sessionIDRange])
    }

    private func accumulateUsage(
        from json: [String: Any],
        into usageByModel: inout [String: UsageAccumulator]
    ) {
        guard json["type"] as? String == "assistant",
              let message = json["message"] as? [String: Any],
              let modelName = message["model"] as? String,
              let usage = message["usage"] as? [String: Any] else {
            return
        }

        var cacheCreation5mInputTokens = 0
        var cacheCreation1hInputTokens = 0

        if let cacheCreation = usage["cache_creation"] as? [String: Any] {
            cacheCreation5mInputTokens = integerValue(cacheCreation["ephemeral_5m_input_tokens"])
            cacheCreation1hInputTokens = integerValue(cacheCreation["ephemeral_1h_input_tokens"])
        }

        let totalCacheCreationInputTokens = integerValue(usage["cache_creation_input_tokens"])
        let accountedCacheCreationTokens = cacheCreation5mInputTokens + cacheCreation1hInputTokens

        if accountedCacheCreationTokens == 0 {
            cacheCreation5mInputTokens = totalCacheCreationInputTokens
        } else if accountedCacheCreationTokens < totalCacheCreationInputTokens {
            cacheCreation5mInputTokens += totalCacheCreationInputTokens - accountedCacheCreationTokens
        }

        var accumulator = usageByModel[modelName] ?? UsageAccumulator()
        accumulator.add(
            inputTokens: integerValue(usage["input_tokens"]),
            outputTokens: integerValue(usage["output_tokens"]),
            cacheReadInputTokens: integerValue(usage["cache_read_input_tokens"]),
            cacheCreation5mInputTokens: cacheCreation5mInputTokens,
            cacheCreation1hInputTokens: cacheCreation1hInputTokens
        )
        usageByModel[modelName] = accumulator
    }

    private func integerValue(_ value: Any?) -> Int {
        switch value {
        case let intValue as Int:
            return intValue
        case let numberValue as NSNumber:
            return numberValue.intValue
        case let stringValue as String:
            return Int(stringValue) ?? 0
        default:
            return 0
        }
    }

    private func normalizeProjectPath(_ path: String) -> String {
        if path == homeDirectoryPath {
            return "~"
        }

        guard path.hasPrefix(homeDirectoryPath + "/") else {
            return path
        }

        return "~" + String(path.dropFirst(homeDirectoryPath.count))
    }

    private func parseProjectPath(_ dirName: String) -> String {
        // Convert "-Users-<username>-Projects-Nutritionist" to "~/Projects/Nutritionist"
        let components = dirName.split(separator: "-")
        guard !components.isEmpty else { return "~" }

        let username = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
        if components.count == 2 && components[0] == "Users" && components[1] == Substring(username) {
            return "~"
        }

        // Find "Users" and "<username>" indices
        if let usersIndex = components.firstIndex(of: "Users"),
           usersIndex + 1 < components.count && components[usersIndex + 1] == Substring(username) {
            let pathComponents = components[(usersIndex + 2)...]
            if pathComponents.isEmpty {
                return "~"
            }
            return "~/" + pathComponents.joined(separator: "/")
        }

        return dirName
    }

    private func attachClaudeDesktopAccounts(to sessions: [Session]) -> [Session] {
        guard !sessions.isEmpty else {
            return sessions
        }

        let desktopMetadata = loadClaudeDesktopMetadataBySessionID()
        guard !desktopMetadata.accountUUIDs.isEmpty else {
            return sessions
        }

        let profilesByAccountUUID = loadClaudeDesktopAccountProfilesByUUID()
        var sessionsWithAccounts = 0
        var sessionsWithDesktopTitle = 0

        let enrichedSessions = sessions.map { session in
            guard let accountUUIDs = desktopMetadata.accountUUIDs[session.sessionId],
                  !accountUUIDs.isEmpty else {
                return session
            }

            let accounts = accountUUIDs
                .map { accountUUID -> ClaudeDesktopAccount in
                    let profile = profilesByAccountUUID[accountUUID]
                    return ClaudeDesktopAccount(
                        accountUUID: accountUUID,
                        accountName: profile?.accountName,
                        emailAddress: profile?.emailAddress
                    )
                }
                .sorted { lhs, rhs in
                    lhs.sortKey < rhs.sortKey
                }

            sessionsWithAccounts += 1

            var enriched = session.withClaudeDesktopAccounts(accounts)

            if !session.hasUserProvidedTitle,
               session.storedTitleOrigin != .model,
               let desktopTitle = desktopMetadata.titles[session.sessionId],
               !desktopTitle.isEmpty {
                enriched = enriched.withName(desktopTitle, storedTitleOrigin: .model)
                sessionsWithDesktopTitle += 1
            }

            return enriched
        }

        log("👤 Attached desktop account metadata to \(sessionsWithAccounts)/\(sessions.count) sessions (\(sessionsWithDesktopTitle) desktop titles)")
        return enrichedSessions
    }

    private struct ClaudeDesktopSessionMetadata {
        var accountUUIDs: [String: Set<String>] = [:]
        var titles: [String: String] = [:]
    }

    private func loadClaudeDesktopMetadataBySessionID() -> ClaudeDesktopSessionMetadata {
        guard let claudeCodeSessionMetadataRootURL else {
            return ClaudeDesktopSessionMetadata()
        }

        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: claudeCodeSessionMetadataRootURL.path),
              let enumerator = fileManager.enumerator(
                at: claudeCodeSessionMetadataRootURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else {
            return ClaudeDesktopSessionMetadata()
        }

        let decoder = JSONDecoder()
        var metadata = ClaudeDesktopSessionMetadata()

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "json",
                  fileURL.lastPathComponent.hasPrefix("local_"),
                  let relativeComponents = metadataRelativePathComponents(
                    for: fileURL,
                    within: claudeCodeSessionMetadataRootURL
                  ),
                  relativeComponents.count >= 3 else {
                continue
            }

            do {
                let record = try decoder.decode(
                    ClaudeCodeSessionMetadataRecord.self,
                    from: Data(contentsOf: fileURL)
                )
                guard let linkedSessionID = record.cliSessionId ?? record.sessionId,
                      !linkedSessionID.isEmpty else {
                    continue
                }

                let accountUUID = relativeComponents[0]
                metadata.accountUUIDs[linkedSessionID, default: []].insert(accountUUID)

                if metadata.titles[linkedSessionID] == nil,
                   let title = record.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !title.isEmpty {
                    metadata.titles[linkedSessionID] = title
                }
            } catch {
                log("⚠️ Failed to read Claude Code metadata at \(fileURL.path): \(error.localizedDescription)")
            }
        }

        return metadata
    }

    private func loadClaudeDesktopAccountProfilesByUUID() -> [String: ClaudeDesktopAccountProfile] {
        let fileManager = FileManager.default
        let decoder = JSONDecoder()
        var profilesByAccountUUID: [String: ClaudeDesktopAccountProfile] = [:]

        // Scan local-agent-mode-sessions (primary source for accountName/emailAddress)
        if let localAgentSessionMetadataRootURL,
           fileManager.fileExists(atPath: localAgentSessionMetadataRootURL.path),
           let enumerator = fileManager.enumerator(
               at: localAgentSessionMetadataRootURL,
               includingPropertiesForKeys: [.isRegularFileKey],
               options: [.skipsHiddenFiles]
           ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension == "json",
                      fileURL.lastPathComponent.hasPrefix("local_"),
                      let relativeComponents = metadataRelativePathComponents(
                        for: fileURL,
                        within: localAgentSessionMetadataRootURL
                      ),
                      relativeComponents.count >= 3 else {
                    continue
                }

                do {
                    let record = try decoder.decode(
                        ClaudeLocalAgentSessionMetadataRecord.self,
                        from: Data(contentsOf: fileURL)
                    )
                    guard record.accountName != nil || record.emailAddress != nil else {
                        continue
                    }

                    let accountUUID = relativeComponents[0]
                    var profile = profilesByAccountUUID[accountUUID] ?? ClaudeDesktopAccountProfile()
                    profile.merge(accountName: record.accountName, emailAddress: record.emailAddress)
                    profilesByAccountUUID[accountUUID] = profile
                } catch {
                    log("⚠️ Failed to read Claude local-agent metadata at \(fileURL.path): \(error.localizedDescription)")
                }
            }
        }

        // Also scan claude-code-sessions (newer Desktop sessions may include account fields)
        if let claudeCodeSessionMetadataRootURL,
           fileManager.fileExists(atPath: claudeCodeSessionMetadataRootURL.path),
           let enumerator = fileManager.enumerator(
               at: claudeCodeSessionMetadataRootURL,
               includingPropertiesForKeys: [.isRegularFileKey],
               options: [.skipsHiddenFiles]
           ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension == "json",
                      fileURL.lastPathComponent.hasPrefix("local_"),
                      let relativeComponents = metadataRelativePathComponents(
                        for: fileURL,
                        within: claudeCodeSessionMetadataRootURL
                      ),
                      relativeComponents.count >= 3 else {
                    continue
                }

                do {
                    let record = try decoder.decode(
                        ClaudeCodeSessionMetadataRecord.self,
                        from: Data(contentsOf: fileURL)
                    )
                    guard record.accountName != nil || record.emailAddress != nil else {
                        continue
                    }

                    let accountUUID = relativeComponents[0]
                    var profile = profilesByAccountUUID[accountUUID] ?? ClaudeDesktopAccountProfile()
                    profile.merge(accountName: record.accountName, emailAddress: record.emailAddress)
                    profilesByAccountUUID[accountUUID] = profile
                } catch {
                    // Already logged during metadata scan; skip silently here
                }
            }
        }

        return profilesByAccountUUID
    }

    private func metadataRelativePathComponents(for fileURL: URL, within rootURL: URL) -> [String]? {
        let normalizedRootComponents = rootURL.standardizedFileURL.pathComponents
        let normalizedFileComponents = fileURL.standardizedFileURL.pathComponents

        guard normalizedFileComponents.starts(with: normalizedRootComponents) else {
            return nil
        }

        return Array(normalizedFileComponents.dropFirst(normalizedRootComponents.count))
    }

    private func applyLoadedSessions(_ loadedSessions: [Session], persistCache: Bool = true) {
        sessions = loadedSessions
        refreshDerivedCollections()
        if persistCache {
            persistSessionCache()
        }
        refreshFullTextIndexInBackground(for: loadedSessions)
    }

    private func applyCustomTitle(
        _ title: String,
        storedTitleOrigin: SessionStoredTitleOrigin,
        to targetSession: Session
    ) {
        applyCustomTitles(
            title,
            storedTitleOrigin: storedTitleOrigin,
            to: [targetSession]
        )
    }

    private func applyCustomTitles(
        _ title: String,
        storedTitleOrigin: SessionStoredTitleOrigin,
        to targetSessions: [Session]
    ) {
        let targetIDs = Set(targetSessions.map(\.id))
        sessions = sessions.map { session in
            guard targetIDs.contains(session.id) else {
                return session
            }

            return session.withName(title, storedTitleOrigin: storedTitleOrigin)
        }
        refreshDerivedCollections()
        registerSessionMutation()
        persistSessionCache()
    }

    private func applyCustomSummary(
        _ summary: String,
        generatedAt: Date,
        coveredActivityAt: Date,
        to targetSession: Session
    ) {
        sessions = sessions.map { session in
            guard session.id == targetSession.id else {
                return session
            }

            return session.withSummary(
                summary,
                generatedAt: generatedAt,
                coveredActivityAt: coveredActivityAt
            )
        }
        refreshDerivedCollections()
        registerSessionMutation()
        persistSessionCache()
    }

    private func namingExcerpt(for session: Session) -> String {
        let conversation = loadConversation(for: session)
        var excerptBlocks: [String] = []
        var characterBudget = 0
        let characterLimit = 1800

        for message in conversation where message.role == "user" {
            for block in message.contentBlocks {
                guard let text = textContent(for: block) else {
                    continue
                }

                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    continue
                }

                let clipped = clippedText(trimmed, maxLength: 320)
                let line = "user: \(clipped)"
                let projectedCount = characterBudget + line.count + 2
                guard projectedCount <= characterLimit else {
                    return excerptBlocks.isEmpty ? session.preview : excerptBlocks.joined(separator: "\n\n")
                }

                excerptBlocks.append(line)
                characterBudget = projectedCount

                if excerptBlocks.count >= 4 {
                    return excerptBlocks.joined(separator: "\n\n")
                }
            }
        }

        if excerptBlocks.isEmpty {
            return session.preview
        }

        return excerptBlocks.joined(separator: "\n\n")
    }

    private func titleGenerationContext(for session: Session) -> SessionTitleGenerationContext {
        let relatedUserTitles = relatedSessions(for: session)
            .filter(\.hasUserProvidedTitle)
            .compactMap(\.displayName)
            .uniquedPreservingOrder()

        return SessionTitleGenerationContext(relatedUserTitles: relatedUserTitles)
    }

    private func relatedSessions(for seedSession: Session) -> [Session] {
        let allSessions = sessions
        let seedKey = relatedSessionKey(for: seedSession)
        var queue = [seedSession]
        var visitedKeys = Set([seedKey])
        var relatedSessions: [Session] = []

        while let currentSession = queue.first {
            queue.removeFirst()

            for candidate in allSessions {
                let candidateKey = relatedSessionKey(for: candidate)
                guard !visitedKeys.contains(candidateKey),
                      sessionsShareNamingContext(currentSession, candidate) else {
                    continue
                }

                visitedKeys.insert(candidateKey)
                queue.append(candidate)
                relatedSessions.append(candidate)
            }
        }

        return relatedSessions
    }

    private func relatedSessionKey(for session: Session) -> String {
        "\(session.sessionId)|\(session.filePath)"
    }

    private func sessionsShareNamingContext(_ lhs: Session, _ rhs: Session) -> Bool {
        guard lhs.projectPath == rhs.projectPath else {
            return false
        }

        if lhs.sessionId == rhs.sessionId {
            return true
        }

        if let lhsGroupingSlugKey = lhs.groupingSlugKey,
           lhsGroupingSlugKey == rhs.groupingSlugKey {
            return true
        }

        if lhs.sessionId == rhs.continuedFromSessionID
            || lhs.continuedFromSessionID == rhs.sessionId {
            return true
        }

        if let lhsParentSessionID = lhs.continuedFromSessionID,
           lhsParentSessionID == rhs.continuedFromSessionID {
            return true
        }

        return false
    }

    private func runAutomaticRescanLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: automaticRescanCheckInterval)
            guard !Task.isCancelled else {
                return
            }

            let cpuUsageFraction = cpuUsageMonitor.currentBusyFraction()
            let shouldTrigger = await MainActor.run { [weak self] in
                guard let self else {
                    return false
                }

                return SessionAutomaticRescanPolicy.shouldTrigger(
                    lastCompletedScanAt: self.lastCompletedScanAt,
                    now: Date(),
                    cpuUsageFraction: cpuUsageFraction,
                    isLoading: self.isLoading
                )
            }

            guard shouldTrigger else {
                continue
            }

            await MainActor.run { [weak self] in
                guard let self else {
                    return
                }

                self.log("⏰ Triggering automatic background rescan after one hour of low CPU usage")
                self.loadSessions()
            }
        }
    }

    private func summarizationExcerpt(for session: Session, conversation: [Message]) -> String {
        let messageSnippets: [String] = conversation.compactMap { (message: Message) -> String? in
            let textBlocks = message.contentBlocks.compactMap { block in
                textContent(for: block)
            }
            let mergedText = textBlocks
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")

            guard !mergedText.isEmpty else {
                return nil
            }

            let clipped = clippedText(mergedText, maxLength: 420)
            return "\(message.role): \(clipped)"
        }

        let selectedSnippets: [String]
        if messageSnippets.count > 8 {
            selectedSnippets = Array(messageSnippets.prefix(4))
                + ["... later in the session ..."]
                + Array(messageSnippets.suffix(4))
        } else {
            selectedSnippets = messageSnippets
        }

        var excerptBlocks: [String] = []
        var characterBudget = 0
        let characterLimit = 3_600

        for snippet in selectedSnippets {
            let projectedCount = characterBudget + snippet.count + 2
            guard projectedCount <= characterLimit else {
                break
            }

            excerptBlocks.append(snippet)
            characterBudget = projectedCount
        }

        if excerptBlocks.isEmpty {
            return session.preview
        }

        return excerptBlocks.joined(separator: "\n\n")
    }

    private func questionAnsweringExcerpt(for session: Session, conversation: [Message]) -> String {
        let messageSnippets: [String] = conversation.compactMap { message -> String? in
            let textBlocks = message.contentBlocks.compactMap { block in
                textContent(for: block)
            }
            let mergedText = textBlocks
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")

            guard !mergedText.isEmpty else {
                return nil
            }

            let clipped = clippedText(mergedText, maxLength: 650)
            return "\(message.role): \(clipped)"
        }

        let selectedSnippets: [String]
        if messageSnippets.count > 14 {
            selectedSnippets = Array(messageSnippets.prefix(6))
                + ["... later in the session ..."]
                + Array(messageSnippets.suffix(8))
        } else {
            selectedSnippets = messageSnippets
        }

        var excerptBlocks = ["session: \(session.titleLabel) // \(session.projectPath)"]
        var characterBudget = excerptBlocks[0].count + 2
        let characterLimit = 8_000

        for snippet in selectedSnippets {
            let projectedCount = characterBudget + snippet.count + 2
            guard projectedCount <= characterLimit else {
                break
            }

            excerptBlocks.append(snippet)
            characterBudget = projectedCount
        }

        return excerptBlocks.joined(separator: "\n\n")
    }

    private func textContent(for block: ContentBlock) -> String? {
        switch block {
        case .text(let text):
            return text
        case .toolUse:
            return nil
        case .thinking:
            return nil
        }
    }

    private func clippedText(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else {
            return text
        }

        let cutoffIndex = text.index(text.startIndex, offsetBy: maxLength)
        let prefix = text[..<cutoffIndex]
        if let lastWhitespace = prefix.lastIndex(where: \.isWhitespace) {
            return String(prefix[..<lastWhitespace]) + "..."
        }

        return String(prefix) + "..."
    }

    private func resolvedSession(matching session: Session) -> Session {
        if let exactMatch = sessions.first(where: { $0.id == session.id }) {
            return exactMatch
        }

        if let persistedMatch = sessions.first(where: {
            $0.sessionId == session.sessionId && $0.filePath == session.filePath
        }) {
            return persistedMatch
        }

        return session
    }

    private func uniqueResolvedSessions(matching candidateSessions: [Session]) -> [Session] {
        var seenKeys = Set<String>()

        return candidateSessions.compactMap { session in
            let resolvedSession = resolvedSession(matching: session)
            let key = "\(resolvedSession.sessionId)|\(resolvedSession.filePath)"
            guard seenKeys.insert(key).inserted else {
                return nil
            }
            return resolvedSession
        }
    }

    private func removeSessions(withIDs deletedIDs: Set<UUID>) {
        let deletedSessionIDs = Set(
            sessions
                .filter { deletedIDs.contains($0.id) }
                .map(\.sessionId)
        )
        sessions.removeAll { deletedIDs.contains($0.id) }
        if !deletedSessionIDs.isEmpty {
            pinnedSessionIDs.subtract(deletedSessionIDs)
            persistPinnedSessions()
        }
        refreshDerivedCollections()
        registerSessionMutation()
        persistSessionCache()
    }

    private func refreshDerivedCollections() {
        sessions.sort(by: sessionSortComparator(lhs:rhs:))
        projects = Dictionary(grouping: sessions, by: { $0.projectPath })
    }

    private func sessionSortComparator(lhs: Session, rhs: Session) -> Bool {
        let lhsPinned = pinnedSessionIDs.contains(lhs.sessionId)
        let rhsPinned = pinnedSessionIDs.contains(rhs.sessionId)

        if lhsPinned != rhsPinned {
            return lhsPinned && !rhsPinned
        }

        if lhs.lastActivityAt != rhs.lastActivityAt {
            return lhs.lastActivityAt > rhs.lastActivityAt
        }

        if lhs.timestamp != rhs.timestamp {
            return lhs.timestamp > rhs.timestamp
        }

        return lhs.sessionId < rhs.sessionId
    }

    private func persistPinnedSessions() {
        do {
            let envelope = SessionPersistentStateEnvelope(
                version: SessionPersistentStateEnvelope.currentVersion,
                pinnedSessionIDs: Array(pinnedSessionIDs).sorted()
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(envelope)
            try FileManager.default.createDirectory(
                at: persistentStateURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: persistentStateURL, options: .atomic)
            userDefaults.removeObject(forKey: Self.pinnedSessionsDefaultsKey)
        } catch {
            log("⚠️ Failed to persist pinned sessions at \(persistentStateURL.path): \(error.localizedDescription)")
        }
    }

    private static func loadPinnedSessionIDs(
        persistentStateURL: URL,
        legacyUserDefaults: UserDefaults
    ) -> Set<String> {
        if let persistedPinnedSessionIDs = loadPinnedSessionIDsFromPersistentState(at: persistentStateURL) {
            return persistedPinnedSessionIDs
        }

        let legacyPinnedSessionIDs = Set(legacyUserDefaults.stringArray(forKey: pinnedSessionsDefaultsKey) ?? [])
        return legacyPinnedSessionIDs
    }

    private static func loadPinnedSessionIDsFromPersistentState(at url: URL) -> Set<String>? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }

        do {
            let envelope = try JSONDecoder().decode(
                SessionPersistentStateEnvelope.self,
                from: Data(contentsOf: url)
            )
            guard envelope.version == SessionPersistentStateEnvelope.currentVersion else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            return Set(envelope.pinnedSessionIDs)
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    private func registerSessionMutation() {
        sessionMutationRevision += 1
        if isLoading {
            needsFollowUpScan = true
        }
    }

    private func loadCachedSessions() -> [Session]? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: sessionCacheURL.path) else {
            return nil
        }

        do {
            let decoder = JSONDecoder()
            let data = try Data(contentsOf: sessionCacheURL)
            let envelope = try decoder.decode(SessionCacheEnvelope.self, from: data)
            guard envelope.version == SessionCacheEnvelope.currentVersion else {
                log("⚠️ Ignoring session cache with unsupported version \(envelope.version)")
                try? fileManager.removeItem(at: sessionCacheURL)
                return nil
            }

            return envelope.sessions.map { $0.makeSession() }
        } catch {
            log("⚠️ Failed to read cached sessions at \(sessionCacheURL.path): \(error.localizedDescription)")
            try? fileManager.removeItem(at: sessionCacheURL)
            return nil
        }
    }

    private func persistSessionCache() {
        do {
            let fileManager = FileManager.default
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

            let envelope = SessionCacheEnvelope(
                version: SessionCacheEnvelope.currentVersion,
                cachedAt: Date(),
                sessions: sessions.map(CachedSessionRecord.init(session:))
            )
            let data = try encoder.encode(envelope)
            try fileManager.createDirectory(
                at: sessionCacheURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: sessionCacheURL, options: .atomic)
        } catch {
            log("⚠️ Failed to persist session cache at \(sessionCacheURL.path): \(error.localizedDescription)")
        }
    }

    private func persistCustomTitle(
        _ title: String,
        for session: Session,
        source: SessionStoredTitleOrigin
    ) throws {
        let payload: [String: Any] = [
            "customTitle": title,
            "sessionId": session.sessionId,
            "source": source.rawValue,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "type": "custom-title",
            "uuid": UUID().uuidString
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        guard let line = String(data: data, encoding: .utf8),
              let lineData = (line + "\n").data(using: .utf8) else {
            throw CocoaError(.fileWriteUnknown)
        }

        let fileURL = URL(fileURLWithPath: session.filePath)
        let fileHandle = try FileHandle(forWritingTo: fileURL)
        defer { try? fileHandle.close() }
        try fileHandle.seekToEnd()
        try fileHandle.write(contentsOf: lineData)
    }

    private func persistCustomSummary(
        _ summary: String,
        for session: Session,
        generatedAt: Date,
        coveredActivityAt: Date
    ) throws {
        let formatter = ISO8601DateFormatter()
        let payload: [String: Any] = [
            "activityTimestamp": formatter.string(from: coveredActivityAt),
            "customSummary": summary,
            "sessionId": session.sessionId,
            "source": "model",
            "timestamp": formatter.string(from: generatedAt),
            "type": "custom-summary",
            "uuid": UUID().uuidString
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        guard let line = String(data: data, encoding: .utf8),
              let lineData = (line + "\n").data(using: .utf8) else {
            throw CocoaError(.fileWriteUnknown)
        }

        let fileURL = URL(fileURLWithPath: session.filePath)
        let fileHandle = try FileHandle(forWritingTo: fileURL)
        defer { try? fileHandle.close() }
        try fileHandle.seekToEnd()
        try fileHandle.write(contentsOf: lineData)
    }

    private func removeSessionFromIndexIfNeeded(_ session: Session, in projectDirectoryURL: URL) {
        let indexURL = projectDirectoryURL.appendingPathComponent("sessions-index.json")
        guard FileManager.default.fileExists(atPath: indexURL.path) else {
            return
        }

        do {
            let data = try Data(contentsOf: indexURL)
            guard var indexObject = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  var entries = indexObject["entries"] as? [[String: Any]] else {
                log("⚠️ Failed to parse sessions index: \(indexURL.path)")
                return
            }

            let originalCount = entries.count
            entries.removeAll { entry in
                let indexedSessionID = entry["sessionId"] as? String
                let indexedPath = entry["fullPath"] as? String
                return indexedSessionID == session.sessionId || indexedPath == session.filePath
            }

            guard entries.count != originalCount else {
                return
            }

            indexObject["entries"] = entries
            let updatedData = try JSONSerialization.data(withJSONObject: indexObject, options: [.prettyPrinted, .sortedKeys])
            try updatedData.write(to: indexURL, options: .atomic)
            log("🗑️ Removed session from index: \(indexURL.path)")
        } catch {
            log("⚠️ Failed to update sessions index at \(indexURL.path): \(error.localizedDescription)")
        }
    }

    static func loadConversation(fromFileAtPath filePath: String) -> [Message] {
        ConversationFileParser.loadConversation(fromFileAtPath: filePath)
    }

    static func loadConversation(for session: Session) -> [Message] {
        switch session.agent {
        case .claude:
            return ConversationFileParser.loadConversation(fromFileAtPath: session.filePath)
        case .codex:
            return CodexSessionLoader.loadConversation(fromFileAtPath: session.filePath)
        case .openclaw:
            return OpenClawSessionLoader.loadConversation(fromFileAtPath: session.filePath)
        }
    }

    func transcriptSearchMatches(normalizedQuery: String, within sessions: [Session]) async -> Set<String> {
        let searchStart = CFAbsoluteTimeGetCurrent()
        let matches = await fullTextIndex.matches(normalizedQuery: normalizedQuery, within: sessions)
        let elapsedMilliseconds = (CFAbsoluteTimeGetCurrent() - searchStart) * 1000
        performanceLogger.debug(
            "transcript_search query_length=\(normalizedQuery.count) session_count=\(sessions.count) match_count=\(matches.count) elapsed_ms=\(elapsedMilliseconds, format: .fixed(precision: 2))"
        )
        return matches
    }

    func loadConversation(for session: Session) -> [Message] {
        Self.loadConversation(for: session)
    }

    private func refreshFullTextIndexInBackground(for sessions: [Session]) {
        let uniqueSessions = Array(
            Dictionary(uniqueKeysWithValues: sessions.map { ($0.filePath, $0) }).values
        )
        let fullTextIndex = self.fullTextIndex
        Task(priority: .utility) { [fullTextIndex, uniqueSessions] in
            await fullTextIndex.refresh(for: uniqueSessions, pruneStaleEntries: true)
        }
    }
}

private extension Sequence where Element: Hashable {
    func uniquedPreservingOrder() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

private enum ConversationFileParser {
    static func loadConversation(fromFileAtPath filePath: String) -> [Message] {
        guard let fileContents = try? String(contentsOfFile: filePath, encoding: .utf8) else {
            return []
        }

        var messages: [Message] = []

        fileContents.enumerateLines { line, _ in
            guard let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["type"] as? String,
                  (type == "user" || type == "assistant"),
                  let message = json["message"] as? [String: Any],
                  let role = message["role"] as? String else {
                return
            }

            let timestamp = (json["timestamp"] as? String).flatMap(parseTimestamp(_:))
            let blocks = parseContentBlocks(message["content"])

            if !blocks.isEmpty {
                messages.append(Message(role: role, timestamp: timestamp, contentBlocks: blocks))
            }
        }

        return messages
    }

    private static func parseTimestamp(_ timestamp: String) -> Date? {
        try? Date(timestamp, strategy: .iso8601)
    }

    private static func parseContentBlocks(_ content: Any?) -> [ContentBlock] {
        var blocks: [ContentBlock] = []

        if let text = content as? String {
            blocks.append(.text(text))
        } else if let contentArray = content as? [[String: Any]] {
            for block in contentArray {
                guard let blockType = block["type"] as? String else { continue }

                switch blockType {
                case "text":
                    if let text = block["text"] as? String {
                        blocks.append(.text(text))
                    }
                case "thinking":
                    if let thinking = block["thinking"] as? String {
                        blocks.append(.thinking(thinking))
                    }
                case "tool_use":
                    if let name = block["name"] as? String,
                       let input = block["input"] as? [String: Any] {
                        let stringInput = input.mapValues { "\($0)" }
                        blocks.append(.toolUse(ToolUse(name: name, input: stringInput)))
                    }
                default:
                    break
                }
            }
        }

        return blocks
    }
}
