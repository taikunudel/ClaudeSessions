import Foundation
import XCTest
@testable import ClaudeSessions

final class SessionStoreTests: XCTestCase {
    func testSessionCostVisibilityPreferenceDefaultsVisibleWhenUnset() {
        let suiteName = "ClaudeSessionsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        XCTAssertTrue(SessionCostVisibilityPreference.value(in: defaults))
    }

    func testSessionCostVisibilityPreferencePersistsStoredValue() {
        let suiteName = "ClaudeSessionsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        SessionCostVisibilityPreference.set(false, in: defaults)

        XCTAssertFalse(SessionCostVisibilityPreference.value(in: defaults))
    }

    func testLoadSessionsParsesFractionalTimestampAndUsesCWD() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let username = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
        let sessionFileURL = baseDirectory
            .appendingPathComponent("-Users-\(username)-Projects-MyApp")
            .appendingPathComponent("session-1.jsonl")

        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let timestamp = "2026-02-09T05:50:39.451Z"
        let line = """
        {"type":"user","sessionId":"session-1","timestamp":"\(timestamp)","cwd":"\(homePath)/Projects/MyApp","slug":"demo-session","message":{"role":"user","content":"Hello from user"}}
        """
        try writeJSONLines([line], to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        XCTAssertEqual(sessions.count, 1)
        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.projectPath, "~/Projects/MyApp")
        XCTAssertEqual(session.slug, "demo-session")
        XCTAssertEqual(session.preview, "Hello from user")
        XCTAssertEqual(session.timestamp, try XCTUnwrap(try? Date(timestamp, strategy: .iso8601)))
        XCTAssertEqual(session.lastActivityAt, try XCTUnwrap(try? Date(timestamp, strategy: .iso8601)))
    }

    func testLoadSessionsPrefersExplicitNameForDisplay() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-named.jsonl")

        let line = """
        {"type":"user","sessionId":"session-named","timestamp":"2026-02-09T05:50:39.451Z","name":"Sprint planning","slug":"brisk-lantern","message":{"role":"user","content":"Review the current sprint goals"}}
        """
        try writeJSONLines([line], to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.name, "Sprint planning")
        XCTAssertEqual(session.slug, "brisk-lantern")
        XCTAssertEqual(session.displayName, "Sprint planning")
        XCTAssertEqual(session.titleSource, .userNamed)
        XCTAssertTrue(session.hasUserProvidedTitle)
    }

    func testLoadSessionsUsesCustomTitleForDisplay() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-custom-title.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"session-custom-title","timestamp":"2026-03-07T14:39:58Z","slug":"playful-riding-music","message":{"role":"user","content":"Implement the following plan:"}}
            """,
            """
            {"type":"custom-title","customTitle":"excel taobao","sessionId":"session-custom-title"}
            """,
            """
            {"type":"user","sessionId":"session-custom-title","timestamp":"2026-03-07T14:40:01Z","message":{"role":"user","content":"<local-command-stdout>Session renamed to: excel taobao</local-command-stdout>"}}
            """
        ]
        try writeJSONLines(lines, to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.name, "excel taobao")
        XCTAssertEqual(session.slug, "playful-riding-music")
        XCTAssertEqual(session.displayName, "excel taobao")
        XCTAssertEqual(session.titleSource, .userNamed)
        XCTAssertTrue(session.hasUserProvidedTitle)
    }

    func testLoadSessionsTreatsLegacyUntypedCustomTitleAsModelNamed() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-model-title.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"session-model-title","timestamp":"2026-03-07T14:39:58Z","slug":"playful-riding-music","message":{"role":"user","content":"Review the taobao customs spreadsheet and clean up rejected rows"}}
            """,
            """
            {"type":"custom-title","customTitle":"title generation, spreadsheet cleanup","sessionId":"session-model-title"}
            """
        ]
        try writeJSONLines(lines, to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.displayName, "spreadsheet cleanup")
        XCTAssertEqual(session.titleSource, .modelNamed)
        XCTAssertFalse(session.hasUserProvidedTitle)
    }

    func testLoadSessionsIgnoresMeaninglessModelContinuationTitleAndFallsBackToGeneratedTitle() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-continuation.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"session-continuation","timestamp":"2026-03-09T19:50:03Z","slug":"nested-squishing-tarjan","message":{"role":"user","content":"Claude Cowork industry impact"}}
            """,
            """
            {"type":"custom-title","customTitle":"continuation","sessionId":"session-continuation","source":"model"}
            """
        ]
        try writeJSONLines(lines, to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)

        XCTAssertNil(session.displayName)
        XCTAssertEqual(session.titleSource, .generated)
        XCTAssertEqual(session.titleLabel, "Claude Cowork industry impact")
    }

    func testLoadSessionsStripsContinuationSuffixFromModelTitleWhenUsefulPrefixExists() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-word-limit.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"session-word-limit","timestamp":"2026-03-09T19:50:03Z","slug":"nested-squishing-tarjan","message":{"role":"user","content":"word limit details"}}
            """,
            """
            {"type":"custom-title","customTitle":"word limit, continuation","sessionId":"session-word-limit","source":"model"}
            """
        ]
        try writeJSONLines(lines, to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)

        XCTAssertEqual(session.displayName, "word limit")
        XCTAssertEqual(session.titleSource, .modelNamed)
    }

    func testLoadSessionsParsesContinuationSourceSessionIDFromPlanHandoff() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-handoff.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"session-handoff","timestamp":"2026-03-07T06:30:10Z","slug":"fizzy-humming-hamming","message":{"role":"user","content":"Implement the following plan:\\n\\nIf you need specific details from before exiting plan mode, read the full transcript at: /Users/theo/.claude/projects/-Users-theo/af0e6e81-6afa-4c1f-b6f8-eae604ebabb4.jsonl"}}
            """,
            """
            {"type":"assistant","sessionId":"session-handoff","timestamp":"2026-03-07T06:30:12Z","message":{"role":"assistant","content":"Let's continue."}}
            """
        ]
        try writeJSONLines(lines, to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)

        XCTAssertEqual(session.continuedFromSessionID, "af0e6e81-6afa-4c1f-b6f8-eae604ebabb4")
    }

    func testLoadSessionsUsesCachedSessionsImmediatelyBeforeBackgroundRefreshCompletes() throws {
        let rootDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectory) }

        let cacheSourceDirectory = rootDirectory.appendingPathComponent("cache-source")
        let scanDirectory = rootDirectory.appendingPathComponent("scan-directory")
        let cacheURL = rootDirectory.appendingPathComponent("session-cache.json")

        let cachedSessionURL = cacheSourceDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("cached.jsonl")
        let scannedSessionURL = scanDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("scanned.jsonl")

        let cachedLine = """
        {"type":"user","sessionId":"cached-session","timestamp":"2026-02-09T05:50:39.451Z","slug":"cached-slug","message":{"role":"user","content":"Cached preview"}}
        """
        let scannedLine = """
        {"type":"user","sessionId":"scanned-session","timestamp":"2026-02-10T05:50:39.451Z","slug":"scanned-slug","message":{"role":"user","content":"Fresh preview"}}
        """

        try writeJSONLines([cachedLine], to: cachedSessionURL)
        try writeJSONLines([scannedLine], to: scannedSessionURL)

        let cacheStore = SessionStore(
            basePath: cacheSourceDirectory,
            sessionCacheURL: cacheURL,
            logFileURL: nil
        )
        _ = cacheStore.loadSessionsSynchronously()

        let store = SessionStore(
            basePath: scanDirectory,
            sessionCacheURL: cacheURL,
            logFileURL: nil
        )

        store.loadSessions()

        XCTAssertEqual(store.sessions.map(\.sessionId), ["cached-session"])
        waitUntil("background scan completes") { !store.isLoading }
        XCTAssertEqual(store.sessions.map(\.sessionId), ["scanned-session"])
    }

    func testLoadSessionsSynchronouslyPersistsCacheForNextLaunch() throws {
        let rootDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectory) }

        let firstBaseDirectory = rootDirectory.appendingPathComponent("first-base")
        let secondBaseDirectory = rootDirectory.appendingPathComponent("second-base")
        let cacheURL = rootDirectory.appendingPathComponent("session-cache.json")
        let sessionURL = firstBaseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("persisted.jsonl")

        let line = """
        {"type":"user","sessionId":"persisted-session","timestamp":"2026-02-09T05:50:39.451Z","slug":"persisted-slug","message":{"role":"user","content":"Persisted preview"}}
        """

        try writeJSONLines([line], to: sessionURL)
        try FileManager.default.createDirectory(at: secondBaseDirectory, withIntermediateDirectories: true)

        let firstStore = SessionStore(
            basePath: firstBaseDirectory,
            sessionCacheURL: cacheURL,
            logFileURL: nil
        )
        _ = firstStore.loadSessionsSynchronously()

        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path))

        let secondStore = SessionStore(
            basePath: secondBaseDirectory,
            sessionCacheURL: cacheURL,
            logFileURL: nil
        )
        secondStore.loadSessions()

        XCTAssertEqual(secondStore.sessions.map(\.sessionId), ["persisted-session"])
    }

    func testLoadSessionsAttachesClaudeDesktopAccountsFromDesktopMetadata() throws {
        let rootDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectory) }

        let baseDirectory = rootDirectory.appendingPathComponent("projects")
        let claudeCodeMetadataRoot = rootDirectory.appendingPathComponent("claude-code-sessions")
        let localAgentMetadataRoot = rootDirectory.appendingPathComponent("local-agent-mode-sessions")
        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-account.jsonl")

        let transcriptLine = """
        {"type":"user","sessionId":"session-account","timestamp":"2026-02-09T05:50:39.451Z","slug":"desktop-account-test","message":{"role":"user","content":"Show the desktop accounts"}}
        """
        try writeJSONLines([transcriptLine], to: sessionFileURL)

        try writeJSONObject(
            [
                "cliSessionId": "session-account",
                "sessionId": "desktop-session-1"
            ],
            to: claudeCodeMetadataRoot
                .appendingPathComponent("28b0d706-689b-4eee-85a5-83fa0a665026")
                .appendingPathComponent("org-a")
                .appendingPathComponent("local_kai.json")
        )
        try writeJSONObject(
            [
                "cliSessionId": "session-account",
                "sessionId": "desktop-session-2"
            ],
            to: claudeCodeMetadataRoot
                .appendingPathComponent("28b0d706-689b-4eee-85a5-83fa0a665026")
                .appendingPathComponent("org-b")
                .appendingPathComponent("local_kai_duplicate.json")
        )
        try writeJSONObject(
            [
                "cliSessionId": "session-account",
                "sessionId": "desktop-session-3"
            ],
            to: claudeCodeMetadataRoot
                .appendingPathComponent("b40c33eb-82ce-4f8a-a339-4455b44c6d28")
                .appendingPathComponent("org-a")
                .appendingPathComponent("local_taikun.json")
        )

        try writeJSONObject(
            [
                "accountName": "Kai",
                "emailAddress": "kai@example.com"
            ],
            to: localAgentMetadataRoot
                .appendingPathComponent("28b0d706-689b-4eee-85a5-83fa0a665026")
                .appendingPathComponent("org-a")
                .appendingPathComponent("local_kai_profile.json")
        )
        try writeJSONObject(
            [
                "accountName": "Taikun",
                "emailAddress": "taikun@example.com"
            ],
            to: localAgentMetadataRoot
                .appendingPathComponent("b40c33eb-82ce-4f8a-a339-4455b44c6d28")
                .appendingPathComponent("org-a")
                .appendingPathComponent("local_taikun_profile.json")
        )

        let store = SessionStore(
            basePath: baseDirectory,
            claudeCodeSessionMetadataRootURL: claudeCodeMetadataRoot,
            localAgentSessionMetadataRootURL: localAgentMetadataRoot,
            logFileURL: nil
        )
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)

        XCTAssertEqual(
            session.claudeDesktopAccounts.map(\.accountUUID),
            [
                "28b0d706-689b-4eee-85a5-83fa0a665026",
                "b40c33eb-82ce-4f8a-a339-4455b44c6d28"
            ]
        )
        XCTAssertEqual(session.claudeDesktopAccountCompactSummary, "Kai, Taikun")
        XCTAssertEqual(
            session.claudeDesktopAccountDisplaySummary,
            "Kai <kai@example.com>, Taikun <taikun@example.com>"
        )
        XCTAssertTrue(SessionScopeSummaryBuilder.matchesSearch(session, query: "taikun@example.com"))
    }

    func testLoadSessionsFallsBackToAccountUUIDWhenDesktopProfileIsUnavailable() throws {
        let rootDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectory) }

        let baseDirectory = rootDirectory.appendingPathComponent("projects")
        let claudeCodeMetadataRoot = rootDirectory.appendingPathComponent("claude-code-sessions")
        let localAgentMetadataRoot = rootDirectory.appendingPathComponent("local-agent-mode-sessions")
        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-unresolved.jsonl")

        let transcriptLine = """
        {"type":"user","sessionId":"session-unresolved","timestamp":"2026-02-09T05:50:39.451Z","slug":"desktop-account-fallback","message":{"role":"user","content":"Show the fallback account"}}
        """
        try writeJSONLines([transcriptLine], to: sessionFileURL)
        try FileManager.default.createDirectory(at: localAgentMetadataRoot, withIntermediateDirectories: true)

        try writeJSONObject(
            [
                "cliSessionId": "session-unresolved",
                "sessionId": "desktop-session-unresolved"
            ],
            to: claudeCodeMetadataRoot
                .appendingPathComponent("e678b39c-8139-4bd5-aa0b-49743a779aae")
                .appendingPathComponent("org-a")
                .appendingPathComponent("local_unresolved.json")
        )

        let store = SessionStore(
            basePath: baseDirectory,
            claudeCodeSessionMetadataRootURL: claudeCodeMetadataRoot,
            localAgentSessionMetadataRootURL: localAgentMetadataRoot,
            logFileURL: nil
        )
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)

        XCTAssertEqual(session.claudeDesktopAccounts.count, 1)
        XCTAssertEqual(
            session.claudeDesktopAccounts.first?.accountUUID,
            "e678b39c-8139-4bd5-aa0b-49743a779aae"
        )
        XCTAssertEqual(session.claudeDesktopAccountCompactSummary, "acct e678b39c")
        XCTAssertEqual(session.claudeDesktopAccountDisplaySummary, "acct e678b39c")
        XCTAssertTrue(SessionScopeSummaryBuilder.matchesSearch(session, query: "e678b39c-8139"))
    }

    func testLoadSessionsUsesCachedClaudeDesktopAccountsBeforeRefreshCompletes() throws {
        let rootDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectory) }

        let populatedBaseDirectory = rootDirectory.appendingPathComponent("populated-projects")
        let emptyBaseDirectory = rootDirectory.appendingPathComponent("empty-projects")
        let claudeCodeMetadataRoot = rootDirectory.appendingPathComponent("claude-code-sessions")
        let localAgentMetadataRoot = rootDirectory.appendingPathComponent("local-agent-mode-sessions")
        let cacheURL = rootDirectory.appendingPathComponent("session-cache.json")
        let sessionFileURL = populatedBaseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-cache-account.jsonl")

        let transcriptLine = """
        {"type":"user","sessionId":"session-cache-account","timestamp":"2026-02-09T05:50:39.451Z","slug":"desktop-account-cache","message":{"role":"user","content":"Prime the cache with desktop accounts"}}
        """
        try writeJSONLines([transcriptLine], to: sessionFileURL)
        try FileManager.default.createDirectory(at: emptyBaseDirectory, withIntermediateDirectories: true)

        try writeJSONObject(
            [
                "cliSessionId": "session-cache-account",
                "sessionId": "desktop-session-cache"
            ],
            to: claudeCodeMetadataRoot
                .appendingPathComponent("28b0d706-689b-4eee-85a5-83fa0a665026")
                .appendingPathComponent("org-a")
                .appendingPathComponent("local_cache_account.json")
        )
        try writeJSONObject(
            [
                "accountName": "Kai",
                "emailAddress": "kai@example.com"
            ],
            to: localAgentMetadataRoot
                .appendingPathComponent("28b0d706-689b-4eee-85a5-83fa0a665026")
                .appendingPathComponent("org-a")
                .appendingPathComponent("local_cache_profile.json")
        )

        let firstStore = SessionStore(
            basePath: populatedBaseDirectory,
            sessionCacheURL: cacheURL,
            claudeCodeSessionMetadataRootURL: claudeCodeMetadataRoot,
            localAgentSessionMetadataRootURL: localAgentMetadataRoot,
            logFileURL: nil
        )
        _ = firstStore.loadSessionsSynchronously()

        let secondStore = SessionStore(
            basePath: emptyBaseDirectory,
            sessionCacheURL: cacheURL,
            claudeCodeSessionMetadataRootURL: claudeCodeMetadataRoot,
            localAgentSessionMetadataRootURL: localAgentMetadataRoot,
            logFileURL: nil
        )
        secondStore.loadSessions()

        XCTAssertEqual(secondStore.sessions.map(\.sessionId), ["session-cache-account"])
        XCTAssertEqual(secondStore.sessions.first?.claudeDesktopAccountCompactSummary, "Kai")

        waitUntil("background cache refresh completes") { !secondStore.isLoading }
        XCTAssertTrue(secondStore.sessions.isEmpty)
    }

    func testLoadSessionsParsesStoredSummaryWithoutAdvancingConversationActivity() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-summary.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"session-summary","timestamp":"2026-03-07T14:39:58Z","slug":"playful-riding-music","message":{"role":"user","content":"Clean up the spreadsheet and add a customs sheet"}}
            """,
            """
            {"type":"assistant","sessionId":"session-summary","timestamp":"2026-03-07T14:40:11Z","message":{"role":"assistant","content":"I updated the workbook and added the customs tab."}}
            """,
            """
            {"type":"custom-summary","customSummary":"- Cleaned up the spreadsheet\\n- Added a customs sheet","sessionId":"session-summary","timestamp":"2026-03-07T14:40:30Z","activityTimestamp":"2026-03-07T14:40:11Z","source":"model"}
            """
        ]
        try writeJSONLines(lines, to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)

        XCTAssertEqual(session.displaySummary, "- Cleaned up the spreadsheet\n- Added a customs sheet")
        XCTAssertEqual(session.summaryBulletItems, ["Cleaned up the spreadsheet", "Added a customs sheet"])
        XCTAssertEqual(session.lastActivityAt, try XCTUnwrap(try? Date("2026-03-07T14:40:11Z", strategy: .iso8601)))
        XCTAssertFalse(session.needsSummaryRefresh)
    }

    func testLoadSessionsMarksSummaryAsStaleWhenConversationContinues() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-stale-summary.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"session-stale-summary","timestamp":"2026-03-07T14:39:58Z","slug":"playful-riding-music","message":{"role":"user","content":"Draft the migration plan"}}
            """,
            """
            {"type":"custom-summary","customSummary":"- Drafted the migration plan","sessionId":"session-stale-summary","timestamp":"2026-03-07T14:40:10Z","activityTimestamp":"2026-03-07T14:39:58Z","source":"model"}
            """,
            """
            {"type":"assistant","sessionId":"session-stale-summary","timestamp":"2026-03-07T14:41:00Z","message":{"role":"assistant","content":"I expanded the plan with rollout and rollback steps."}}
            """
        ]
        try writeJSONLines(lines, to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)

        XCTAssertEqual(session.displaySummary, "- Drafted the migration plan")
        XCTAssertEqual(session.lastActivityAt, try XCTUnwrap(try? Date("2026-03-07T14:41:00Z", strategy: .iso8601)))
        XCTAssertTrue(session.needsSummaryRefresh)
    }

    func testLegacyParagraphSummaryStaysCachedWhenSessionActivityIsUnchanged() throws {
        let session = Session(
            id: UUID(),
            sessionId: "legacy-summary",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: try XCTUnwrap(try? Date("2026-03-07T14:39:58Z", strategy: .iso8601)),
            lastActivityAt: try XCTUnwrap(try? Date("2026-03-07T14:40:11Z", strategy: .iso8601)),
            preview: "Clean up the spreadsheet and add a customs sheet",
            summary: "The session cleaned up the spreadsheet. It added a customs sheet.",
            summaryGeneratedAt: try XCTUnwrap(try? Date("2026-03-07T14:40:30Z", strategy: .iso8601)),
            summaryCoveredActivityAt: try XCTUnwrap(try? Date("2026-03-07T14:40:11Z", strategy: .iso8601)),
            slug: "playful-riding-music",
            filePath: "/tmp/legacy-summary.jsonl"
        )

        XCTAssertEqual(
            session.summaryBulletItems,
            ["The session cleaned up the spreadsheet", "It added a customs sheet"]
        )
        XCTAssertFalse(session.needsSummaryRefresh)
    }

    func testDisplayNameDoesNotFallbackToSlug() {
        let session = Session(
            id: UUID(),
            sessionId: "session-with-slug-only",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: Date(),
            preview: Session.placeholderPreview,
            slug: "playful-riding-music",
            filePath: "/tmp/session.jsonl"
        )

        XCTAssertNil(session.displayName)
        XCTAssertEqual(session.titleSource, .placeholder)
        XCTAssertEqual(session.titleLabel, Session.noTitlePlaceholder)
    }

    func testGeneratedTitleUsesPromptSummaryWhenNoExplicitNameExists() {
        let session = Session(
            id: UUID(),
            sessionId: "session-generated-title",
            projectPath: "~/Downloads",
            timestamp: Date(),
            preview: """
            Implement the following plan:

            # Plan: taobao_orders.xlsx - Customs Tab + Delete Non-Successful Orders
            """,
            slug: "playful-riding-music",
            filePath: "/tmp/session.jsonl"
        )

        XCTAssertNil(session.displayName)
        XCTAssertEqual(session.titleSource, .generated)
        XCTAssertEqual(session.titleLabel, "taobao_orders.xlsx - Customs Tab + Delete Non-Successful Orders")
    }

    func testNormalizeTitleStripsModelBoilerplatePrefixes() {
        XCTAssertEqual(
            SessionIntelligenceSanitizer.normalizeTitle("title generation, spreadsheet cleanup"),
            "spreadsheet cleanup"
        )
        XCTAssertEqual(
            SessionIntelligenceSanitizer.normalizeTitle("Generated Title: GPTK & MSroyals"),
            "GPTK & MSroyals"
        )
    }

    func testNormalizeTitlePreservesOneSentenceSummaryPunctuationAndLongerSpecificText() {
        XCTAssertEqual(
            SessionIntelligenceSanitizer.normalizeTitle(
                "Generated Title: The session compares Claude Code Cowork adoption across industries and lists the Legal plugin setup steps."
            ),
            "The session compares Claude Code Cowork adoption across industries and lists the Legal plugin setup steps."
        )
    }

    func testPreferredGeneratedTitleFallsBackToSummaryWhenModelReturnsKeywordTags() {
        let refinedTitle = SessionIntelligenceSanitizer.preferredGeneratedTitle(
            "text generation, specificity, continuation, quality",
            summary: """
            - User aimed to read and understand a specific paper on AutoML-Agent Framework
            - Assisted with project structure, input, and output specifications
            - Noted publication details and literature survey on LLM agents
            """
        )

        XCTAssertEqual(
            refinedTitle,
            "Read and understand a paper on AutoML-Agent Framework"
        )
    }

    func testSessionResumeCommandUsesExpandedProjectPathAndResolvedBinary() {
        let session = Session(
            id: UUID(),
            sessionId: "1234-5678",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: Date(),
            preview: "Preview",
            slug: "resume-session",
            filePath: "/tmp/session.jsonl"
        )

        let command = SessionResumeLauncher.shellCommand(
            for: session,
            claudeExecutablePath: "/Users/theo/.local/bin/claude"
        )

        XCTAssertEqual(
            command,
            "cd '/Users/theo/Projects/ClaudeSessions' && '/Users/theo/.local/bin/claude' --resume '1234-5678'"
        )
    }

    func testSessionResumeCommandFallsBackToClaudeWhenExecutableCannotBeResolved() {
        let session = Session(
            id: UUID(),
            sessionId: "1234-5678",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: Date(),
            preview: "Preview",
            slug: "resume-session",
            filePath: "/tmp/session.jsonl"
        )

        let command = SessionResumeLauncher.resumeCommand(
            for: session,
            claudeExecutablePath: nil,
            resolvedClaudeExecutablePath: nil
        )

        XCTAssertEqual(
            command,
            "cd '/Users/theo/Projects/ClaudeSessions' && 'claude' --resume '1234-5678'"
        )
    }

    func testSessionResumeLauncherFindsClaudeExecutableFromPath() {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeResumeTests-\(UUID().uuidString)", isDirectory: true)
        let executableURL = temporaryDirectory.appendingPathComponent("claude")

        do {
            try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executableURL)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: executableURL.path
            )

            let resolvedPath = SessionResumeLauncher.resolvedClaudeExecutablePath(
                environment: ["PATH": temporaryDirectory.path],
                homeDirectoryPath: "/Users/example"
            )

            XCTAssertEqual(resolvedPath, executableURL.path)
        } catch {
            XCTFail("Failed to prepare executable fixture: \(error)")
        }

        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    func testTranscriptMathRendererDetectsMathSyntax() {
        XCTAssertTrue(TranscriptMathRenderer.containsMathSyntax(#"The answer is \(\alpha + \beta\)."#))
        XCTAssertTrue(TranscriptMathRenderer.containsMathSyntax(#"$$E = mc^2$$"#))
        XCTAssertTrue(TranscriptMathRenderer.containsMathSyntax(#"\frac{1}{2} + \sqrt{x}"#))
        XCTAssertFalse(TranscriptMathRenderer.containsMathSyntax("Cost is $5.00 today"))
        XCTAssertFalse(TranscriptMathRenderer.containsMathSyntax("Plain prose without equations"))
    }

    func testTranscriptMathRendererEscapesHTML() {
        let html = TranscriptMathRenderer.htmlDocument(for: #"<tag> \(\frac{1}{2}\) & text"#)

        XCTAssertTrue(html.contains("&lt;tag&gt;"))
        XCTAssertTrue(html.contains("&amp; text"))
        XCTAssertTrue(html.contains(#"\(\frac{1}{2}\)"#))
    }

    func testTranscriptMathRendererUsesBundledMathJaxAndWrapsBareLatex() {
        let html = TranscriptMathRenderer.htmlDocument(for: #"\frac{1}{2} + \sqrt{x}"#)

        XCTAssertTrue(html.contains(#"src="tex-svg.js""#))
        XCTAssertTrue(html.contains(#"\["#))
        XCTAssertTrue(html.contains(#"\frac{1}{2} + \sqrt{x}"#))
    }

    func testTranscriptMathRendererUnwrapsLatexCodeFences() {
        let html = TranscriptMathRenderer.htmlDocument(for: "```latex\n\\frac{a}{b}\n```")

        XCTAssertFalse(html.contains("```"))
        XCTAssertTrue(html.contains(#"\frac{a}{b}"#))
        XCTAssertTrue(html.contains(#"\["#))
    }

    func testTranscriptRichTextRendererDetectsMarkdownSyntax() {
        XCTAssertTrue(TranscriptRichTextRenderer.containsMarkdownSyntax("# Heading"))
        XCTAssertTrue(TranscriptRichTextRenderer.containsMarkdownSyntax("- bullet"))
        XCTAssertTrue(TranscriptRichTextRenderer.containsMarkdownSyntax("```swift\nprint(1)\n```"))
        XCTAssertTrue(TranscriptRichTextRenderer.containsMarkdownSyntax("**bold** text"))
        XCTAssertTrue(TranscriptRichTextRenderer.containsMarkdownSyntax("[OpenAI](https://openai.com)"))
        XCTAssertFalse(TranscriptRichTextRenderer.containsMarkdownSyntax("Plain prose without markdown"))
    }

    func testTranscriptRichTextRendererUsesBundledMarkdownAndMathScripts() {
        let html = TranscriptRichTextRenderer.htmlDocument(for: """
        # Result

        ```latex
        \\frac{a}{b}
        ```
        """)

        XCTAssertTrue(html.contains(#"src="marked.min.js""#))
        XCTAssertTrue(html.contains(#"src="purify.min.js""#))
        XCTAssertTrue(html.contains(#"src="tex-svg.js""#))

        let expectedMarkdown = #"""
        # Result

        \[
        \frac{a}{b}
        \]
        """#
        let encodedMarkdown = Data(expectedMarkdown.utf8).base64EncodedString()
        XCTAssertTrue(html.contains(encodedMarkdown))
    }

    func testTranscriptRichTextRendererUsesConfiguredFontSize() {
        let html = TranscriptRichTextRenderer.htmlDocument(
            for: "# Heading",
            fontSize: 21
        )

        XCTAssertTrue(html.contains("font-size: 21px;"))
    }

    func testTranscriptRichTextRendererPreloadableTextsDeduplicatesRenderableTextBlocks() {
        let messages = [
            Message(
                role: "assistant",
                contentBlocks: [
                    .text("# Heading"),
                    .text("Plain prose without markdown"),
                    .text("```swift\nprint(1)\n```")
                ]
            ),
            Message(
                role: "user",
                contentBlocks: [
                    .text("# Heading"),
                    .text(#"\frac{1}{2} + \sqrt{x}"#)
                ]
            )
        ]

        XCTAssertEqual(
            TranscriptRichTextRenderer.preloadableTexts(from: messages),
            [
                "# Heading",
                "```swift\nprint(1)\n```",
                #"\frac{1}{2} + \sqrt{x}"#
            ]
        )
    }

    func testTranscriptRichTextRendererPreloadableTextsIncludesCollapsedPreviewForRenderableLongMessage() {
        let longMarkdown = Array(repeating: "- rendered markdown preview", count: 24)
            .joined(separator: "\n")
        let message = Message(
            role: "assistant",
            contentBlocks: [.text(longMarkdown)]
        )

        let preloadableTexts = TranscriptRichTextRenderer.preloadableTexts(from: [message])

        XCTAssertEqual(preloadableTexts.first, longMarkdown)
        XCTAssertEqual(preloadableTexts.count, 2)
        XCTAssertEqual(preloadableTexts.last, message.collapsedPreviewText)
    }

    func testTranscriptMathRendererUsesConfiguredFontSize() {
        let html = TranscriptMathRenderer.htmlDocument(
            for: #"\frac{1}{2}"#,
            fontSize: 19
        )

        XCTAssertTrue(html.contains("font-size: 19px;"))
    }

    func testMessageAutoCollapseUsesLengthThresholdAndBuildsPreview() {
        let repeatedParagraph = Array(
            repeating: "Implement the migration plan and document every rollout step in detail.",
            count: 16
        ).joined(separator: "\n")
        let message = Message(
            role: "assistant",
            contentBlocks: [
                .text(repeatedParagraph),
                .toolUse(
                    ToolUse(
                        name: "Read",
                        input: ["file_path": "/tmp/notes.md"]
                    )
                )
            ]
        )

        XCTAssertTrue(message.isAutoCollapsible)
        XCTAssertLessThanOrEqual(
            message.collapsedPreviewText.components(separatedBy: .newlines).count,
            Message.collapsedPreviewLineLimit
        )
        XCTAssertTrue(message.collapsedPreviewText.contains("Implement the migration plan"))
        XCTAssertTrue(message.collapsedPreviewText.hasSuffix("..."))
    }

    func testSessionSummarySanitizerNormalizesParagraphIntoBullets() {
        let normalized = SessionIntelligenceSanitizer.normalizeSummary(
            """
            Session summary: Cleaned the spreadsheet. Added a customs sheet. Flagged one blocker. Mentioned a fourth detail.
            """
        )

        XCTAssertEqual(
            normalized,
            """
            - Cleaned the spreadsheet
            - Added a customs sheet
            - Flagged one blocker
            """
        )
    }

    func testSessionSummaryWithMoreThanThreeBulletsStaysCachedWhenSessionActivityIsUnchanged() throws {
        let session = Session(
            id: UUID(),
            sessionId: "overlong-summary",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: try XCTUnwrap(try? Date("2026-03-07T14:39:58Z", strategy: .iso8601)),
            lastActivityAt: try XCTUnwrap(try? Date("2026-03-07T14:40:11Z", strategy: .iso8601)),
            preview: "Preview",
            summary: """
            - One
            - Two
            - Three
            - Four
            """,
            summaryGeneratedAt: try XCTUnwrap(try? Date("2026-03-07T14:40:30Z", strategy: .iso8601)),
            summaryCoveredActivityAt: try XCTUnwrap(try? Date("2026-03-07T14:40:11Z", strategy: .iso8601)),
            slug: "playful-riding-music",
            filePath: "/tmp/overlong-summary.jsonl"
        )

        XCTAssertEqual(session.summaryBulletItems.count, 4)
        XCTAssertFalse(session.needsSummaryRefresh)
    }

    func testSessionScanProgressFormatsCountingAndScanningStates() {
        let countingProgress = SessionScanProgress(
            phase: .counting,
            processedFileCount: 125,
            totalFileCount: 0,
            jsonlFileCount: 0,
            sessionsFoundCount: 0
        )
        XCTAssertNil(countingProgress.fractionCompleted)
        XCTAssertEqual(countingProgress.statusText, "Counting files… 125")
        XCTAssertEqual(countingProgress.detailText, "125 files discovered so far")

        let scanningProgress = SessionScanProgress(
            phase: .scanning,
            processedFileCount: 49,
            totalFileCount: 98,
            jsonlFileCount: 12,
            sessionsFoundCount: 7
        )
        XCTAssertEqual(scanningProgress.fractionCompleted ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(scanningProgress.statusText, "Scanning 49/98")
        XCTAssertEqual(scanningProgress.detailText, "7 sessions found // 12 jsonl")
    }

    func testSessionAutomaticRescanPolicyRequiresElapsedHourAndLowCPU() {
        let now = Date(timeIntervalSince1970: 4_000)
        let recentScan = Date(timeIntervalSince1970: 3_700)
        let oldScan = Date(timeIntervalSince1970: 100)

        XCTAssertFalse(
            SessionAutomaticRescanPolicy.shouldTrigger(
                lastCompletedScanAt: nil,
                now: now,
                cpuUsageFraction: 0.12,
                isLoading: false
            )
        )
        XCTAssertFalse(
            SessionAutomaticRescanPolicy.shouldTrigger(
                lastCompletedScanAt: recentScan,
                now: now,
                cpuUsageFraction: 0.12,
                isLoading: false
            )
        )
        XCTAssertFalse(
            SessionAutomaticRescanPolicy.shouldTrigger(
                lastCompletedScanAt: oldScan,
                now: now,
                cpuUsageFraction: 0.72,
                isLoading: false
            )
        )
        XCTAssertFalse(
            SessionAutomaticRescanPolicy.shouldTrigger(
                lastCompletedScanAt: oldScan,
                now: now,
                cpuUsageFraction: 0.12,
                isLoading: true
            )
        )
        XCTAssertTrue(
            SessionAutomaticRescanPolicy.shouldTrigger(
                lastCompletedScanAt: oldScan,
                now: now,
                cpuUsageFraction: 0.12,
                isLoading: false
            )
        )
    }

    func testSessionScopeSummaryForAllProjectsWithoutSearchShowsAllSessions() {
        let sessions = [
            makeSession(sessionId: "alpha-1", projectPath: "~/Alpha", preview: "First session"),
            makeSession(sessionId: "beta-1", projectPath: "~/Beta", preview: "Second session")
        ]

        let summary = SessionScopeSummaryBuilder.build(
            sessions: sessions,
            selectedProject: nil,
            searchText: "",
            titleFilter: .all
        )

        XCTAssertTrue(summary.isAllProjects)
        XCTAssertEqual(summary.scopeTitle, "All Projects")
        XCTAssertEqual(summary.scopeCount, 2)
        XCTAssertEqual(summary.visibleCount, 2)
    }

    func testSessionScopeSummaryFiltersSelectedProjectAndSearchQuery() {
        let sessions = [
            makeSession(
                sessionId: "alpha-1",
                projectPath: "~/Alpha",
                preview: "Review markdown output",
                name: "Alpha Planning"
            ),
            makeSession(
                sessionId: "alpha-2",
                projectPath: "~/Alpha",
                preview: "Different task"
            ),
            makeSession(
                sessionId: "beta-1",
                projectPath: "~/Beta",
                preview: "Review markdown output"
            )
        ]

        let summary = SessionScopeSummaryBuilder.build(
            sessions: sessions,
            selectedProject: "~/Alpha",
            searchText: "markdown",
            titleFilter: .all
        )

        XCTAssertFalse(summary.isAllProjects)
        XCTAssertEqual(summary.scopeTitle, "~/Alpha")
        XCTAssertEqual(summary.scopeCount, 2)
        XCTAssertEqual(summary.visibleCount, 1)
        XCTAssertEqual(summary.visibleSessions.first?.sessionId, "alpha-1")
    }

    func testSessionScopeSummaryCanFilterOnlyUserNamedSessions() {
        let sessions = [
            makeSession(
                sessionId: "user-named",
                projectPath: "~/Alpha",
                preview: "User named preview",
                name: "My Important Session",
                storedTitleOrigin: .user
            ),
            makeSession(
                sessionId: "model-named",
                projectPath: "~/Alpha",
                preview: "Model named preview",
                name: "Spreadsheet cleanup summary",
                storedTitleOrigin: .model
            ),
            makeSession(
                sessionId: "generated",
                projectPath: "~/Alpha",
                preview: "Review the markdown renderer and tighten spacing"
            )
        ]

        let summary = SessionScopeSummaryBuilder.build(
            sessions: sessions,
            selectedProject: "~/Alpha",
            searchText: "",
            titleFilter: .userNamedOnly
        )

        XCTAssertEqual(summary.scopeCount, 3)
        XCTAssertEqual(summary.visibleCount, 1)
        XCTAssertEqual(summary.visibleSessions.map(\.sessionId), ["user-named"])
    }

    func testLoadSessionsSkipsSubagentFiles() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let username = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
        let projectDirectory = baseDirectory.appendingPathComponent("-Users-\(username)-Projects-MyApp")
        let rootSessionFile = projectDirectory.appendingPathComponent("root-session.jsonl")
        let subagentSessionFile = projectDirectory
            .appendingPathComponent("root-session")
            .appendingPathComponent("subagents")
            .appendingPathComponent("agent-a123.jsonl")

        let rootLine = """
        {"type":"user","sessionId":"root-session","timestamp":"2026-02-09T05:50:39.451Z","message":{"role":"user","content":"Keep me"}}
        """
        let subagentLine = """
        {"type":"user","sessionId":"agent-session","timestamp":"2026-02-09T05:51:00.000Z","message":{"role":"user","content":"Skip me"}}
        """

        try writeJSONLines([rootLine], to: rootSessionFile)
        try writeJSONLines([subagentLine], to: subagentSessionFile)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.sessionId, "root-session")
    }

    func testLoadSessionsFallsBackToDirectoryPathWhenCWDIsMissing() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let username = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
        let sessionFileURL = baseDirectory
            .appendingPathComponent("-Users-\(username)-Projects-SampleProject")
            .appendingPathComponent("session-2.jsonl")

        let line = """
        {"type":"user","sessionId":"session-2","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"No cwd available"}}
        """
        try writeJSONLines([line], to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.projectPath, "~/Projects/SampleProject")
    }

    func testLoadSessionsAggregatesUsageAndEstimatesSonnetCost() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-usage.jsonl")

        let userLine = """
        {"type":"user","sessionId":"session-usage","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"Estimate my cost"}}
        """
        let assistantLine = """
        {"type":"assistant","sessionId":"session-usage","timestamp":"2026-02-10T10:00:10Z","message":{"role":"assistant","model":"claude-sonnet-4-6","usage":{"input_tokens":200000,"output_tokens":7000,"cache_read_input_tokens":28499000,"cache_creation_input_tokens":3811000,"cache_creation":{"ephemeral_5m_input_tokens":3811000,"ephemeral_1h_input_tokens":0}},"content":[{"type":"text","text":"Done"}]}}
        """
        try writeJSONLines([userLine, assistantLine], to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.usage.inputTokens, 200000)
        XCTAssertEqual(session.usage.outputTokens, 7000)
        XCTAssertEqual(session.usage.cacheReadInputTokens, 28499000)
        XCTAssertEqual(session.usage.cacheCreationInputTokens, 3811000)
        XCTAssertEqual(session.primaryModelDisplayName, "Sonnet 4.6")
        XCTAssertEqual(session.usage.totalCost, 23.54595, accuracy: 0.0001)
    }

    func testLoadSessionsUsesOneHourCacheWritePricingWhenAvailable() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-opus.jsonl")

        let userLine = """
        {"type":"user","sessionId":"session-opus","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"Estimate my opus cost"}}
        """
        let assistantLine = """
        {"type":"assistant","sessionId":"session-opus","timestamp":"2026-02-10T10:00:10Z","message":{"role":"assistant","model":"claude-opus-4-6","usage":{"input_tokens":1000,"output_tokens":500,"cache_read_input_tokens":0,"cache_creation_input_tokens":1000000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":1000000}},"content":[{"type":"text","text":"Done"}]}}
        """
        try writeJSONLines([userLine, assistantLine], to: sessionFileURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.usage.cacheCreation5mInputTokens, 0)
        XCTAssertEqual(session.usage.cacheCreation1hInputTokens, 1000000)
        XCTAssertEqual(session.primaryModelDisplayName, "Opus 4.6")
        XCTAssertEqual(session.usage.totalCost, 10.0175, accuracy: 0.0001)
    }

    func testUsageStatsModelDisplaySummaryListsAllDistinctModelsInUsageOrder() {
        let usage = UsageStats(
            modelBreakdowns: [
                ModelUsageBreakdown(
                    modelName: "claude-sonnet-4-6",
                    inputTokens: 2_000,
                    outputTokens: 0,
                    cacheReadInputTokens: 0,
                    cacheCreation5mInputTokens: 0,
                    cacheCreation1hInputTokens: 0
                ),
                ModelUsageBreakdown(
                    modelName: "claude-opus-4-6",
                    inputTokens: 500,
                    outputTokens: 0,
                    cacheReadInputTokens: 0,
                    cacheCreation5mInputTokens: 0,
                    cacheCreation1hInputTokens: 0
                ),
                ModelUsageBreakdown(
                    modelName: "claude-sonnet-4-6",
                    inputTokens: 100,
                    outputTokens: 0,
                    cacheReadInputTokens: 0,
                    cacheCreation5mInputTokens: 0,
                    cacheCreation1hInputTokens: 0
                )
            ]
        )

        XCTAssertEqual(usage.modelDisplayNames, ["Sonnet 4.6", "Opus 4.6"])
        XCTAssertEqual(usage.modelDisplaySummary, "Sonnet 4.6 + Opus 4.6")
    }

    func testLoadConversationParsesTextThinkingAndToolUseBlocks() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("conversation.jsonl")

        let userLine = """
        {"type":"user","sessionId":"conversation-1","timestamp":"2026-02-09T05:50:39.451Z","message":{"role":"user","content":"Hi there"}}
        """
        let assistantLine = """
        {"type":"assistant","sessionId":"conversation-1","timestamp":"2026-02-09T05:50:45.900Z","message":{"role":"assistant","content":[{"type":"text","text":"I can help."},{"type":"thinking","thinking":"Reasoning details"},{"type":"tool_use","name":"Bash","input":{"command":"ls","description":"List files"}}]}}
        """
        try writeJSONLines([userLine, assistantLine], to: sessionFileURL)

        let session = Session(
            id: UUID(),
            sessionId: "conversation-1",
            projectPath: "~/Projects/MyApp",
            timestamp: try XCTUnwrap(try? Date("2026-02-09T05:50:39.451Z", strategy: .iso8601)),
            preview: "Hi there",
            slug: "conversation-1",
            filePath: sessionFileURL.path
        )

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let messages = store.loadConversation(for: session)

        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].role, "user")
        XCTAssertEqual(messages[1].role, "assistant")

        guard case .text(let assistantText) = messages[1].contentBlocks[0] else {
            XCTFail("Expected first assistant content block to be text")
            return
        }
        XCTAssertEqual(assistantText, "I can help.")

        guard case .thinking(let thinking) = messages[1].contentBlocks[1] else {
            XCTFail("Expected second assistant content block to be thinking")
            return
        }
        XCTAssertEqual(thinking, "Reasoning details")

        guard case .toolUse(let toolUse) = messages[1].contentBlocks[2] else {
            XCTFail("Expected third assistant content block to be tool use")
            return
        }
        XCTAssertEqual(toolUse.name, "Bash")
        XCTAssertEqual(toolUse.input["command"], "ls")
        XCTAssertEqual(toolUse.input["description"], "List files")
    }

    func testDeleteSessionMovesArtifactsToRecycleBinUpdatesIndexAndStore() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let recycleBinURL = baseDirectory.appendingPathComponent(".recycle-bin", isDirectory: true)
        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let deletedSessionFileURL = projectDirectory.appendingPathComponent("delete-me.jsonl")
        let keptSessionFileURL = projectDirectory.appendingPathComponent("keep-me.jsonl")
        let deletedSessionDirectoryURL = projectDirectory.appendingPathComponent("delete-me", isDirectory: true)
        let indexURL = projectDirectory.appendingPathComponent("sessions-index.json")

        let deletedSessionLine = """
        {"type":"user","sessionId":"delete-me","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"Delete me"}}
        """
        let keptSessionLine = """
        {"type":"user","sessionId":"keep-me","timestamp":"2026-02-10T10:01:00Z","message":{"role":"user","content":"Keep me"}}
        """

        try writeJSONLines([deletedSessionLine], to: deletedSessionFileURL)
        try writeJSONLines([keptSessionLine], to: keptSessionFileURL)
        try FileManager.default.createDirectory(at: deletedSessionDirectoryURL, withIntermediateDirectories: true)
        try "temporary artifact".write(
            to: deletedSessionDirectoryURL.appendingPathComponent("artifact.txt"),
            atomically: true,
            encoding: .utf8
        )

        let indexObject: [String: Any] = [
            "version": 1,
            "originalPath": projectDirectory.path,
            "entries": [
                [
                    "sessionId": "delete-me",
                    "fullPath": deletedSessionFileURL.path,
                    "summary": "Delete me"
                ],
                [
                    "sessionId": "keep-me",
                    "fullPath": keptSessionFileURL.path,
                    "summary": "Keep me"
                ]
            ]
        ]
        let indexData = try JSONSerialization.data(withJSONObject: indexObject, options: [.prettyPrinted, .sortedKeys])
        try indexData.write(to: indexURL, options: .atomic)

        let store = SessionStore(basePath: baseDirectory, recycleBinURL: recycleBinURL, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()
        let sessionToDelete = try XCTUnwrap(sessions.first { $0.sessionId == "delete-me" })

        try store.deleteSession(sessionToDelete)

        XCTAssertFalse(FileManager.default.fileExists(atPath: deletedSessionFileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: deletedSessionDirectoryURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keptSessionFileURL.path))
        XCTAssertEqual(store.recycledSessions.count, 1)

        let recycledSession = try XCTUnwrap(store.recycledSessions.first)
        let recycledDirectoryURL = recycleBinURL.appendingPathComponent(recycledSession.id.uuidString, isDirectory: true)
        XCTAssertEqual(recycledSession.sessionId, "delete-me")
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: recycledDirectoryURL.appendingPathComponent("session.jsonl").path
            )
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: recycledDirectoryURL.appendingPathComponent("artifacts").path
            )
        )

        let updatedIndexData = try Data(contentsOf: indexURL)
        let updatedIndex = try XCTUnwrap(
            JSONSerialization.jsonObject(with: updatedIndexData) as? [String: Any]
        )
        let updatedEntries = try XCTUnwrap(updatedIndex["entries"] as? [[String: Any]])
        XCTAssertEqual(updatedEntries.count, 1)
        XCTAssertEqual(updatedEntries.first?["sessionId"] as? String, "keep-me")

        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(store.sessions.first?.sessionId, "keep-me")
        XCTAssertEqual(store.projects["project"]?.count, 1)
    }

    func testDeleteDiscardableEmptySessionsRemovesOnlyEmptyZeroUsageSessions() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let recycleBinURL = baseDirectory.appendingPathComponent(".recycle-bin", isDirectory: true)
        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let emptyOneURL = projectDirectory.appendingPathComponent("empty-1.jsonl")
        let emptyTwoURL = projectDirectory.appendingPathComponent("empty-2.jsonl")
        let keepURL = projectDirectory.appendingPathComponent("keep-me.jsonl")
        let indexURL = projectDirectory.appendingPathComponent("sessions-index.json")

        let emptyLineOne = """
        {"type":"user","sessionId":"empty-1","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user"}}
        """
        let emptyLineTwo = """
        {"type":"user","sessionId":"empty-2","timestamp":"2026-02-10T10:01:00Z","message":{"role":"user"}}
        """
        let keepLine = """
        {"type":"user","sessionId":"keep-me","timestamp":"2026-02-10T10:02:00Z","message":{"role":"user","content":"Keep me"}}
        """

        try writeJSONLines([emptyLineOne], to: emptyOneURL)
        try writeJSONLines([emptyLineTwo], to: emptyTwoURL)
        try writeJSONLines([keepLine], to: keepURL)

        let indexObject: [String: Any] = [
            "version": 1,
            "originalPath": projectDirectory.path,
            "entries": [
                ["sessionId": "empty-1", "fullPath": emptyOneURL.path],
                ["sessionId": "empty-2", "fullPath": emptyTwoURL.path],
                ["sessionId": "keep-me", "fullPath": keepURL.path]
            ]
        ]
        let indexData = try JSONSerialization.data(withJSONObject: indexObject, options: [.prettyPrinted, .sortedKeys])
        try indexData.write(to: indexURL, options: .atomic)

        let store = SessionStore(basePath: baseDirectory, recycleBinURL: recycleBinURL, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        XCTAssertEqual(sessions.count, 3)
        XCTAssertEqual(sessions.filter(\.isDiscardableEmptySession).count, 2)
        XCTAssertEqual(sessions.first(where: { $0.sessionId == "empty-1" })?.preview, Session.placeholderPreview)

        let deletedCount = try store.deleteDiscardableEmptySessions()

        XCTAssertEqual(deletedCount, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: emptyOneURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: emptyTwoURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keepURL.path))
        XCTAssertEqual(store.recycledSessions.count, 2)

        let updatedIndexData = try Data(contentsOf: indexURL)
        let updatedIndex = try XCTUnwrap(JSONSerialization.jsonObject(with: updatedIndexData) as? [String: Any])
        let updatedEntries = try XCTUnwrap(updatedIndex["entries"] as? [[String: Any]])
        XCTAssertEqual(updatedEntries.count, 1)
        XCTAssertEqual(updatedEntries.first?["sessionId"] as? String, "keep-me")

        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(store.sessions.first?.sessionId, "keep-me")
    }

    func testDeleteZeroUsageSessionsRemovesAnySessionWithZeroTokensAndZeroSpend() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let recycleBinURL = baseDirectory.appendingPathComponent(".recycle-bin", isDirectory: true)
        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let zeroUsageWithContentURL = projectDirectory.appendingPathComponent("redirect.jsonl")
        let emptyZeroUsageURL = projectDirectory.appendingPathComponent("empty.jsonl")
        let keepURL = projectDirectory.appendingPathComponent("keep-me.jsonl")
        let indexURL = projectDirectory.appendingPathComponent("sessions-index.json")

        let zeroUsageWithContentLine = """
        {"type":"user","sessionId":"redirect","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"<local-command-stdout>This conversation is from a different directory.</local-command-stdout>"}}
        """
        let emptyZeroUsageLine = """
        {"type":"user","sessionId":"empty","timestamp":"2026-02-10T10:01:00Z","message":{"role":"user"}}
        """
        let keepUserLine = """
        {"type":"user","sessionId":"keep-me","timestamp":"2026-02-10T10:02:00Z","message":{"role":"user","content":"Keep me"}}
        """
        let keepAssistantLine = """
        {"type":"assistant","sessionId":"keep-me","timestamp":"2026-02-10T10:02:10Z","message":{"role":"assistant","model":"claude-sonnet-4-6","usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":0,"cache_creation_input_tokens":0},"content":[{"type":"text","text":"Done"}]}}
        """

        try writeJSONLines([zeroUsageWithContentLine], to: zeroUsageWithContentURL)
        try writeJSONLines([emptyZeroUsageLine], to: emptyZeroUsageURL)
        try writeJSONLines([keepUserLine, keepAssistantLine], to: keepURL)

        let indexObject: [String: Any] = [
            "version": 1,
            "originalPath": projectDirectory.path,
            "entries": [
                ["sessionId": "redirect", "fullPath": zeroUsageWithContentURL.path],
                ["sessionId": "empty", "fullPath": emptyZeroUsageURL.path],
                ["sessionId": "keep-me", "fullPath": keepURL.path]
            ]
        ]
        let indexData = try JSONSerialization.data(withJSONObject: indexObject, options: [.prettyPrinted, .sortedKeys])
        try indexData.write(to: indexURL, options: .atomic)

        let store = SessionStore(basePath: baseDirectory, recycleBinURL: recycleBinURL, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        XCTAssertEqual(sessions.count, 3)
        XCTAssertEqual(sessions.filter(\.isZeroUsageSession).count, 2)
        XCTAssertFalse(try XCTUnwrap(sessions.first { $0.sessionId == "redirect" }).hasPlaceholderPreview)

        let deletedCount = try store.deleteZeroUsageSessions()

        XCTAssertEqual(deletedCount, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: zeroUsageWithContentURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: emptyZeroUsageURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keepURL.path))
        XCTAssertEqual(store.recycledSessions.count, 2)

        let updatedIndexData = try Data(contentsOf: indexURL)
        let updatedIndex = try XCTUnwrap(JSONSerialization.jsonObject(with: updatedIndexData) as? [String: Any])
        let updatedEntries = try XCTUnwrap(updatedIndex["entries"] as? [[String: Any]])
        XCTAssertEqual(updatedEntries.count, 1)
        XCTAssertEqual(updatedEntries.first?["sessionId"] as? String, "keep-me")

        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(store.sessions.first?.sessionId, "keep-me")
    }

    @MainActor
    func testAutoNameUntitledSessionsPersistsCustomTitlesOnlyForUnnamedSessions() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let unnamedSessionURL = projectDirectory.appendingPathComponent("unnamed.jsonl")
        let namedSessionURL = projectDirectory.appendingPathComponent("named.jsonl")

        let unnamedLine = """
        {"type":"user","sessionId":"unnamed","timestamp":"2026-02-10T10:00:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Review the taobao customs spreadsheet and clean up rejected rows"}}
        """
        let namedLine = """
        {"type":"user","sessionId":"named","timestamp":"2026-02-10T10:01:00Z","name":"Already named","slug":"steady-lantern","message":{"role":"user","content":"Keep this title"}}
        """

        try writeJSONLines([unnamedLine], to: unnamedSessionURL)
        try writeJSONLines([namedLine], to: namedSessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()
        XCTAssertEqual(sessions.count, 2)

        let generator = MockSessionTitleGenerator(
            titlesBySessionID: ["unnamed": "Taobao Customs Cleanup"]
        )
        let summaryGenerator = MockSessionSummaryGenerator(
            summariesBySessionID: [
                "unnamed": """
                - Review the taobao customs spreadsheet
                - Clean up rejected rows
                - Prepare the customs sheet
                """
            ]
        )

        let result = try await store.autoNameUntitledSessions(
            using: generator,
            summaryGenerator: summaryGenerator
        )

        XCTAssertEqual(result.attemptedCount, 1)
        XCTAssertEqual(result.namedCount, 1)
        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertEqual(generator.requestedSessionIDs, ["unnamed"])
        XCTAssertEqual(summaryGenerator.requestedSessionIDs, ["unnamed"])
        XCTAssertEqual(
            generator.requestedSummariesBySessionID["unnamed"],
            """
            - Review the taobao customs spreadsheet
            - Clean up rejected rows
            - Prepare the customs sheet
            """
        )

        let renamedSession = try XCTUnwrap(store.sessions.first { $0.sessionId == "unnamed" })
        XCTAssertEqual(renamedSession.displayName, "Taobao Customs Cleanup")
        XCTAssertEqual(renamedSession.titleSource, .modelNamed)
        XCTAssertFalse(renamedSession.hasUserProvidedTitle)

        let stillNamedSession = try XCTUnwrap(store.sessions.first { $0.sessionId == "named" })
        XCTAssertEqual(stillNamedSession.displayName, "Already named")
        XCTAssertEqual(stillNamedSession.titleSource, .userNamed)

        let unnamedFileContents = try String(contentsOf: unnamedSessionURL, encoding: .utf8)
        XCTAssertTrue(unnamedFileContents.contains(#""type":"custom-title""#))
        XCTAssertTrue(unnamedFileContents.contains(#""customTitle":"Taobao Customs Cleanup""#))
        XCTAssertTrue(unnamedFileContents.contains(#""source":"model""#))

        let namedFileContents = try String(contentsOf: namedSessionURL, encoding: .utf8)
        XCTAssertFalse(namedFileContents.contains(#""type":"custom-title""#))

        let reloadedStore = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let reloadedSessions = reloadedStore.loadSessionsSynchronously()
        let reloadedSession = try XCTUnwrap(reloadedSessions.first { $0.sessionId == "unnamed" })
        XCTAssertEqual(reloadedSession.titleSource, .modelNamed)
    }

    @MainActor
    func testAutoNameUntitledSessionsPassesRelatedUserProvidedTitlesForGroupedSessions() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let namedSessionURL = projectDirectory.appendingPathComponent("named.jsonl")
        let unnamedSessionURL = projectDirectory.appendingPathComponent("unnamed.jsonl")
        let unrelatedSessionURL = projectDirectory.appendingPathComponent("unrelated.jsonl")

        let namedLines = [
            """
            {"type":"user","sessionId":"named","timestamp":"2026-02-10T10:00:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Review taobao customs items"}}
            """,
            """
            {"type":"custom-title","customTitle":"excel taobao","source":"user","sessionId":"named"}
            """
        ]
        let unnamedLines = [
            """
            {"type":"user","sessionId":"unnamed","timestamp":"2026-02-10T10:01:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Delete rejected rows and update customs sheet"}}
            """
        ]
        let unrelatedLines = [
            """
            {"type":"user","sessionId":"unrelated","timestamp":"2026-02-10T10:02:00Z","slug":"other-work","message":{"role":"user","content":"Review MapleRoyals install plan"}}
            """,
            """
            {"type":"custom-title","customTitle":"GPTK & MSroyals","source":"user","sessionId":"unrelated"}
            """
        ]

        try writeJSONLines(namedLines, to: namedSessionURL)
        try writeJSONLines(unnamedLines, to: unnamedSessionURL)
        try writeJSONLines(unrelatedLines, to: unrelatedSessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        _ = store.loadSessionsSynchronously()

        let generator = MockSessionTitleGenerator(
            titlesBySessionID: ["unnamed": "excel taobao cleanup"]
        )
        let summaryGenerator = MockSessionSummaryGenerator(
            summariesBySessionID: [
                "unnamed": """
                - Continue the excel taobao workstream
                - Delete rejected rows
                - Update the customs sheet
                """
            ]
        )

        _ = try await store.autoNameUntitledSessions(
            using: generator,
            summaryGenerator: summaryGenerator
        )

        XCTAssertEqual(generator.requestedSessionIDs, ["unnamed"])
        XCTAssertEqual(
            generator.requestedContextsBySessionID["unnamed"]?.relatedUserTitles,
            ["excel taobao"]
        )
    }

    @MainActor
    func testAutoNameSessionIfNeededSkipsExplicitlyNamedSession() async throws {
        let session = makeSession(
            sessionId: "named-session",
            projectPath: "~/Alpha",
            preview: "Review customs spreadsheet",
            name: "excel taobao",
            storedTitleOrigin: .user
        )
        let store = SessionStore(basePath: URL(fileURLWithPath: "/tmp"), logFileURL: nil)
        store.sessions = [session]

        let generator = MockSessionTitleGenerator(
            titlesBySessionID: ["named-session": "Should not be used"]
        )

        let generatedTitle = try await store.autoNameSessionIfNeeded(session, using: generator)

        XCTAssertEqual(generatedTitle, "excel taobao")
        XCTAssertTrue(generator.requestedSessionIDs.isEmpty)
    }

    @MainActor
    func testGenerateModelTitleForceRenamesExistingSession() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("rename-force.jsonl")
        let lines = [
            """
            {"type":"user","sessionId":"rename-force","timestamp":"2026-02-10T10:00:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Review the taobao customs spreadsheet and clean up rejected rows"}}
            """,
            """
            {"type":"custom-title","customTitle":"excel taobao","source":"user","sessionId":"rename-force"}
            """
        ]
        try writeJSONLines(lines, to: sessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)
        let generator = MockSessionTitleGenerator(
            titlesBySessionID: ["rename-force": "excel taobao cleanup"]
        )
        let summaryGenerator = MockSessionSummaryGenerator(
            summariesBySessionID: [
                "rename-force": """
                - Continue excel taobao
                - Clean the spreadsheet
                - Update customs rows
                """
            ]
        )

        let generatedTitle = try await store.generateModelTitle(
            for: session,
            force: true,
            using: generator,
            summaryGenerator: summaryGenerator
        )

        XCTAssertEqual(generatedTitle, "excel taobao cleanup")
        XCTAssertEqual(generator.requestedSessionIDs, ["rename-force"])
        XCTAssertEqual(
            generator.requestedSummariesBySessionID["rename-force"],
            """
            - Continue excel taobao
            - Clean the spreadsheet
            - Update customs rows
            """
        )

        let renamedSession = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(renamedSession.displayName, "excel taobao cleanup")
        XCTAssertEqual(renamedSession.storedTitleOrigin, .model)
    }

    @MainActor
    func testGenerateModelTitleUsesExistingSummaryInsteadOfRawTranscriptContent() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("summary-naming.jsonl")
        let lines = [
            """
            {"type":"user","sessionId":"summary-naming","timestamp":"2026-02-10T10:00:00Z","slug":"alpha-task","message":{"role":"user","content":"Raw transcript text that should not be used directly"}}
            """,
            """
            {"activityTimestamp":"2026-02-10T10:02:00Z","customSummary":"- Main work: Sort and deduplicate expense receipts\\n- Outcome: Produced a clean expense table","sessionId":"summary-naming","source":"model","timestamp":"2026-02-10T10:03:00Z","type":"custom-summary"}
            """
        ]
        try writeJSONLines(lines, to: sessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)

        let titleGenerator = MockSessionTitleGenerator(
            titlesBySessionID: ["summary-naming": "expense receipt cleanup"]
        )
        let summaryGenerator = MockSessionSummaryGenerator(summariesBySessionID: [:])

        let generatedTitle = try await store.generateModelTitle(
            for: session,
            force: true,
            using: titleGenerator,
            summaryGenerator: summaryGenerator
        )

        XCTAssertEqual(generatedTitle, "expense receipt cleanup")
        XCTAssertTrue(summaryGenerator.requestedSessionIDs.isEmpty)
        XCTAssertEqual(
            titleGenerator.requestedSummariesBySessionID["summary-naming"],
            """
            - Main work: Sort and deduplicate expense receipts
            - Outcome: Produced a clean expense table
            """
        )
    }

    @MainActor
    func testGenerateModelTitleGeneratesFreshSummaryBeforeNamingWhenNeeded() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("summary-first-title.jsonl")
        let lines = [
            """
            {"type":"user","sessionId":"summary-first-title","timestamp":"2026-02-10T10:00:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Compare Claude Code and Cowork browser automation"}}
            """,
            """
            {"type":"assistant","sessionId":"summary-first-title","timestamp":"2026-02-10T10:02:00Z","message":{"role":"assistant","content":"Cowork is easier for browser work, Claude Code is better for repeatable scripts."}}
            """
        ]
        try writeJSONLines(lines, to: sessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)
        let titleGenerator = MockSessionTitleGenerator(
            titlesBySessionID: ["summary-first-title": "Cowork vs Claude Code"]
        )
        let summaryGenerator = MockSessionSummaryGenerator(
            summariesBySessionID: [
                "summary-first-title": """
                - Compare Cowork and Claude Code browser automation
                - Highlight ease of use versus scriptability
                - Recommend the right tool for the workflow
                """
            ]
        )

        let generatedTitle = try await store.generateModelTitle(
            for: session,
            force: true,
            using: titleGenerator,
            summaryGenerator: summaryGenerator
        )

        XCTAssertEqual(generatedTitle, "Cowork vs Claude Code")
        XCTAssertEqual(summaryGenerator.requestedSessionIDs, ["summary-first-title"])
        XCTAssertEqual(
            titleGenerator.requestedSummariesBySessionID["summary-first-title"],
            """
            - Compare Cowork and Claude Code browser automation
            - Highlight ease of use versus scriptability
            - Recommend the right tool for the workflow
            """
        )

        let reloadedStore = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let reloadedSession = try XCTUnwrap(reloadedStore.loadSessionsSynchronously().first)
        XCTAssertEqual(
            reloadedSession.displaySummary,
            """
            - Compare Cowork and Claude Code browser automation
            - Highlight ease of use versus scriptability
            - Recommend the right tool for the workflow
            """
        )
        XCTAssertEqual(reloadedSession.displayName, "Cowork vs Claude Code")
    }

    @MainActor
    func testGenerateModelTitleReplacesGenericKeywordListWithSummaryGroundedTitle() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("automl-agent-title.jsonl")
        let lines = [
            """
            {"type":"user","sessionId":"automl-agent-title","timestamp":"2026-03-13T11:20:00Z","slug":"automl-agent-paper","message":{"role":"user","content":"Read the AutoML-Agent Framework paper and understand the framework design"}}
            """,
            """
            {"type":"assistant","sessionId":"automl-agent-title","timestamp":"2026-03-13T11:22:00Z","message":{"role":"assistant","content":"I outlined the paper structure and listed the framework inputs and outputs."}}
            """
        ]
        try writeJSONLines(lines, to: sessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)
        let titleGenerator = MockSessionTitleGenerator(
            titlesBySessionID: ["automl-agent-title": "text generation, specificity, continuation, quality"]
        )
        let summaryGenerator = MockSessionSummaryGenerator(
            summariesBySessionID: [
                "automl-agent-title": """
                - User aimed to read and understand a specific paper on AutoML-Agent Framework
                - Assisted with project structure, input, and output specifications
                - Noted publication details and literature survey on LLM agents
                """
            ]
        )

        let generatedTitle = try await store.generateModelTitle(
            for: session,
            force: true,
            using: titleGenerator,
            summaryGenerator: summaryGenerator
        )

        XCTAssertEqual(
            generatedTitle,
            "Read and understand a paper on AutoML-Agent Framework"
        )
        XCTAssertEqual(
            store.sessions.first?.displayName,
            "Read and understand a paper on AutoML-Agent Framework"
        )
    }

    func testRenameSessionPersistsUserProvidedTitle() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("rename-me.jsonl")

        let line = """
        {"type":"user","sessionId":"rename-me","timestamp":"2026-02-10T10:00:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Review the taobao customs spreadsheet and clean up rejected rows"}}
        """

        try writeJSONLines([line], to: sessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let originalSession = try XCTUnwrap(store.loadSessionsSynchronously().first)

        try store.renameSession(originalSession, to: "excel taobao")

        let renamedSession = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(renamedSession.displayName, "excel taobao")
        XCTAssertEqual(renamedSession.titleSource, .userNamed)
        XCTAssertTrue(renamedSession.hasUserProvidedTitle)

        let fileContents = try String(contentsOf: sessionURL, encoding: .utf8)
        XCTAssertTrue(fileContents.contains(#""type":"custom-title""#))
        XCTAssertTrue(fileContents.contains(#""customTitle":"excel taobao""#))
        XCTAssertTrue(fileContents.contains(#""source":"user""#))

        let reloadedStore = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let reloadedSession = try XCTUnwrap(reloadedStore.loadSessionsSynchronously().first)
        XCTAssertEqual(reloadedSession.displayName, "excel taobao")
        XCTAssertEqual(reloadedSession.titleSource, .userNamed)
    }

    func testRenameSessionsPersistsUserProvidedTitleAcrossEntireGroup() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionOneURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-one.jsonl")
        let sessionTwoURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-two.jsonl")

        let firstSessionLines = [
            """
            {"type":"user","sessionId":"session-one","timestamp":"2026-03-07T06:28:39Z","cwd":"/Users/theo","slug":"fizzy-humming-hamming","message":{"role":"user","content":"Install MapleRoyals via Whisky"}}
            """,
            """
            {"type":"assistant","sessionId":"session-one","timestamp":"2026-03-07T06:29:12Z","message":{"role":"assistant","content":"Here's the plan."}}
            """
        ]
        let secondSessionLines = [
            """
            {"type":"user","sessionId":"session-two","timestamp":"2026-03-07T06:30:10Z","cwd":"/Users/theo","slug":"fizzy-humming-hamming","message":{"role":"user","content":"Implement the following plan:\\n\\nRead the full transcript at: /Users/theo/.claude/projects/-Users-theo/session-one.jsonl\\n\\nIf you need specific details from before exiting plan mode, read the full transcript at: /Users/theo/.claude/projects/-Users-theo/11111111-2222-3333-4444-555555555555.jsonl"}}
            """,
            """
            {"type":"assistant","sessionId":"session-two","timestamp":"2026-03-07T06:30:20Z","message":{"role":"assistant","content":"Let's do it."}}
            """
        ]

        try writeJSONLines(firstSessionLines, to: sessionOneURL)
        try writeJSONLines(secondSessionLines, to: sessionTwoURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let loadedSessions = store.loadSessionsSynchronously()
        XCTAssertEqual(loadedSessions.count, 2)

        try store.renameSessions(loadedSessions, to: "GPTK & MapleRoyals")

        XCTAssertEqual(store.sessions.map(\.displayName), ["GPTK & MapleRoyals", "GPTK & MapleRoyals"])
        XCTAssertEqual(store.sessions.map(\.titleSource), [.userNamed, .userNamed])

        let firstFileContents = try String(contentsOf: sessionOneURL, encoding: .utf8)
        XCTAssertTrue(firstFileContents.contains(#""customTitle":"GPTK & MapleRoyals""#))
        XCTAssertTrue(firstFileContents.contains(#""source":"user""#))

        let secondFileContents = try String(contentsOf: sessionTwoURL, encoding: .utf8)
        XCTAssertTrue(secondFileContents.contains(#""customTitle":"GPTK & MapleRoyals""#))
        XCTAssertTrue(secondFileContents.contains(#""source":"user""#))
    }

    func testRenameSessionPropagatesUserProvidedTitleAcrossEntireRelatedGroup() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let sessionOneURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-one.jsonl")
        let sessionTwoURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("session-two.jsonl")

        let firstSessionLines = [
            """
            {"type":"user","sessionId":"session-one","timestamp":"2026-03-07T06:28:39Z","cwd":"/Users/theo","slug":"fizzy-humming-hamming","message":{"role":"user","content":"Install MapleRoyals via Whisky"}}
            """
        ]
        let secondSessionLines = [
            """
            {"type":"user","sessionId":"session-two","timestamp":"2026-03-07T06:30:10Z","cwd":"/Users/theo","slug":"fizzy-humming-hamming","message":{"role":"user","content":"Implement the following plan:\\n\\nRead the full transcript at: /Users/theo/.claude/projects/-Users-theo/session-one.jsonl\\n\\nIf you need specific details from before exiting plan mode, read the full transcript at: /Users/theo/.claude/projects/-Users-theo/11111111-2222-3333-4444-555555555555.jsonl"}}
            """
        ]

        try writeJSONLines(firstSessionLines, to: sessionOneURL)
        try writeJSONLines(secondSessionLines, to: sessionTwoURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let loadedSessions = store.loadSessionsSynchronously()
        XCTAssertEqual(loadedSessions.count, 2)

        let propagationTargets = store.renamePropagationTargets(for: [loadedSessions[0]])
        XCTAssertEqual(Set(propagationTargets.map(\.sessionId)), Set(["session-one", "session-two"]))

        try store.renameSession(loadedSessions[0], to: "GPTK & MapleRoyals")

        XCTAssertEqual(store.sessions.map(\.displayName), ["GPTK & MapleRoyals", "GPTK & MapleRoyals"])
        XCTAssertEqual(store.sessions.map(\.titleSource), [.userNamed, .userNamed])
    }

    @MainActor
    func testEnsureSummaryPersistsCustomSummaryAndSkipsFreshSessions() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let sessionURL = projectDirectory.appendingPathComponent("session-summary.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"summary-session","timestamp":"2026-02-10T10:00:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Clean up the spreadsheet and add a customs tab"}}
            """,
            """
            {"type":"assistant","sessionId":"summary-session","timestamp":"2026-02-10T10:02:00Z","message":{"role":"assistant","content":"I removed rejected rows and added the customs sheet."}}
            """
        ]
        try writeJSONLines(lines, to: sessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()
        let session = try XCTUnwrap(sessions.first)
        let conversation = [
            Message(role: "user", timestamp: session.timestamp, contentBlocks: [.text("Clean up the spreadsheet and add a customs tab")]),
            Message(role: "assistant", timestamp: session.lastActivityAt, contentBlocks: [.text("I removed rejected rows and added the customs sheet.")])
        ]

        let generator = MockSessionSummaryGenerator(
            summariesBySessionID: [
                "summary-session": """
                - Cleaned the spreadsheet
                - Removed rejected rows
                - Added the customs sheet
                """
            ]
        )

        let generatedSummary = try await store.ensureSummary(
            for: session,
            conversation: conversation,
            using: generator
        )

        XCTAssertEqual(
            generatedSummary,
            """
            - Cleaned the spreadsheet
            - Removed rejected rows
            - Added the customs sheet
            """
        )
        XCTAssertEqual(generator.requestedSessionIDs, ["summary-session"])

        let summarizedSession = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(summarizedSession.displaySummary, generatedSummary)
        XCTAssertEqual(
            summarizedSession.summaryBulletItems,
            ["Cleaned the spreadsheet", "Removed rejected rows", "Added the customs sheet"]
        )
        XCTAssertFalse(summarizedSession.needsSummaryRefresh)

        let fileContents = try String(contentsOf: sessionURL, encoding: .utf8)
        XCTAssertTrue(fileContents.contains(#""type":"custom-summary""#))
        XCTAssertTrue(
            fileContents.contains(
                #""customSummary":"- Cleaned the spreadsheet\n- Removed rejected rows\n- Added the customs sheet""#
            )
        )
        XCTAssertTrue(fileContents.contains(#""source":"model""#))
        XCTAssertTrue(
            fileContents.contains(
                #""activityTimestamp":"\#(ISO8601DateFormatter().string(from: summarizedSession.lastActivityAt))""#
            )
        )

        let secondGenerator = MockSessionSummaryGenerator(
            summariesBySessionID: ["summary-session": "Should not be used"]
        )
        let secondSummary = try await store.ensureSummary(
            for: summarizedSession,
            conversation: conversation,
            using: secondGenerator
        )

        XCTAssertEqual(secondSummary, generatedSummary)
        XCTAssertTrue(secondGenerator.requestedSessionIDs.isEmpty)

        let reloadedStore = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let reloadedSession = try XCTUnwrap(reloadedStore.loadSessionsSynchronously().first)
        XCTAssertEqual(reloadedSession.displaySummary, generatedSummary)
        XCTAssertFalse(reloadedSession.needsSummaryRefresh)
    }

    @MainActor
    func testEnsureSummarySkipsRegenerationForUnchangedLegacySummary() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let sessionURL = projectDirectory.appendingPathComponent("session-legacy-summary.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"legacy-summary-session","timestamp":"2026-02-10T10:00:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Clean up the spreadsheet and add a customs tab"}}
            """,
            """
            {"type":"assistant","sessionId":"legacy-summary-session","timestamp":"2026-02-10T10:02:00Z","message":{"role":"assistant","content":"I removed rejected rows and added the customs sheet."}}
            """,
            """
            {"type":"custom-summary","customSummary":"The session cleaned up the spreadsheet. It added the customs sheet.","sessionId":"legacy-summary-session","timestamp":"2026-02-10T10:03:00Z","activityTimestamp":"2026-02-10T10:02:00Z","source":"model"}
            """
        ]
        try writeJSONLines(lines, to: sessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)
        let conversation = [
            Message(role: "user", timestamp: session.timestamp, contentBlocks: [.text("Clean up the spreadsheet and add a customs tab")]),
            Message(role: "assistant", timestamp: session.lastActivityAt, contentBlocks: [.text("I removed rejected rows and added the customs sheet.")])
        ]
        let generator = MockSessionSummaryGenerator(
            summariesBySessionID: ["legacy-summary-session": "- Should not run"]
        )

        let summary = try await store.ensureSummary(
            for: session,
            conversation: conversation,
            using: generator
        )

        XCTAssertEqual(
            summary,
            "The session cleaned up the spreadsheet. It added the customs sheet."
        )
        XCTAssertTrue(generator.requestedSessionIDs.isEmpty)
    }

    @MainActor
    func testGenerateSummaryForceRegeneratesFreshSummary() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let sessionURL = projectDirectory.appendingPathComponent("fresh-summary.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"fresh-summary","timestamp":"2026-02-10T10:00:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Clean up the spreadsheet and add a customs tab"}}
            """,
            """
            {"type":"assistant","sessionId":"fresh-summary","timestamp":"2026-02-10T10:02:00Z","message":{"role":"assistant","content":"I removed rejected rows and added the customs sheet."}}
            """,
            """
            {"type":"custom-summary","customSummary":"- Existing summary","sessionId":"fresh-summary","timestamp":"2026-02-10T10:03:00Z","activityTimestamp":"2026-02-10T10:02:00Z","source":"model"}
            """
        ]
        try writeJSONLines(lines, to: sessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)
        let conversation = [
            Message(role: "user", timestamp: session.timestamp, contentBlocks: [.text("Clean up the spreadsheet and add a customs tab")]),
            Message(role: "assistant", timestamp: session.lastActivityAt, contentBlocks: [.text("I removed rejected rows and added the customs sheet.")])
        ]
        let generator = MockSessionSummaryGenerator(
            summariesBySessionID: [
                "fresh-summary": """
                - Cleaned the spreadsheet
                - Removed rejected rows
                - Added the customs sheet
                """
            ]
        )

        let summary = try await store.generateSummary(
            for: session,
            conversation: conversation,
            force: true,
            using: generator
        )

        XCTAssertEqual(generator.requestedSessionIDs, ["fresh-summary"])
        XCTAssertEqual(
            summary,
            """
            - Cleaned the spreadsheet
            - Removed rejected rows
            - Added the customs sheet
            """
        )
    }

    @MainActor
    func testAnswerQuestionUsesQuestionAnswerGenerator() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let sessionURL = projectDirectory.appendingPathComponent("session-question.jsonl")

        let lines = [
            """
            {"type":"user","sessionId":"question-session","timestamp":"2026-02-10T10:00:00Z","slug":"playful-riding-music","message":{"role":"user","content":"Set up GPTK and MapleRoyals via Whisky"}}
            """,
            """
            {"type":"assistant","sessionId":"question-session","timestamp":"2026-02-10T10:02:00Z","message":{"role":"assistant","content":"I installed GPTK and documented the Whisky steps."}}
            """
        ]
        try writeJSONLines(lines, to: sessionURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = try XCTUnwrap(store.loadSessionsSynchronously().first)
        let conversation = [
            Message(role: "user", timestamp: session.timestamp, contentBlocks: [.text("Set up GPTK and MapleRoyals via Whisky")]),
            Message(role: "assistant", timestamp: session.lastActivityAt, contentBlocks: [.text("I installed GPTK and documented the Whisky steps.")])
        ]
        let generator = MockSessionQuestionAnswerGenerator(
            answersBySessionID: ["question-session": "It set up GPTK and MapleRoyals through Whisky."]
        )

        let answer = try await store.answerQuestion(
            for: session,
            conversation: conversation,
            question: "What did this session accomplish?",
            using: generator
        )

        XCTAssertEqual(answer, "It set up GPTK and MapleRoyals through Whisky.")
        XCTAssertEqual(generator.requestedSessionIDs, ["question-session"])
        XCTAssertEqual(generator.requestedQuestionsBySessionID["question-session"], "What did this session accomplish?")
        XCTAssertTrue(generator.requestedTranscriptBySessionID["question-session"]?.contains("assistant: I installed GPTK") == true)
    }

    @MainActor
    func testAnswerQuestionRejectsEmptyQuestion() async throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let session = Session(
            id: UUID(),
            sessionId: "question-session",
            projectPath: "~/Projects/Test",
            timestamp: Date(timeIntervalSince1970: 100),
            preview: "preview",
            slug: "question-session",
            filePath: "/tmp/question-session.jsonl"
        )

        let generator = MockSessionQuestionAnswerGenerator(answersBySessionID: [:])

        do {
            _ = try await store.answerQuestion(
                for: session,
                conversation: [],
                question: "   ",
                using: generator
            )
            XCTFail("Expected empty-question error")
        } catch {
            XCTAssertEqual(error as? SessionQuestionAnswerError, .emptyQuestion)
        }
    }

    func testSessionMaintenanceRecommendationUsesConfiguredThresholds() {
        let mostlyUntitledSessions = (0..<10).map { index in
            makeSession(
                sessionId: "untitled-\(index)",
                projectPath: "~/Alpha",
                preview: "Preview \(index)",
                name: index == 0 ? "Named once" : nil,
                storedTitleOrigin: index == 0 ? .user : nil
            )
        }
        let namingRecommendation = SessionMaintenanceRecommendation.build(from: mostlyUntitledSessions)
        XCTAssertTrue(namingRecommendation.shouldPromptForNaming)
        XCTAssertFalse(namingRecommendation.shouldPromptForEmptyCleanup)

        let mostlyNonEmptySessions = [
            Session(
                id: UUID(),
                sessionId: "empty",
                projectPath: "~/Alpha",
                timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                preview: Session.placeholderPreview,
                slug: "empty",
                filePath: "/tmp/empty.jsonl"
            )
        ] + (1..<10).map { index in
            makeSession(
                sessionId: "non-empty-\(index)",
                projectPath: "~/Alpha",
                preview: "Preview \(index)",
                name: "Named \(index)",
                storedTitleOrigin: .user
            )
        }
        let cleanupRecommendation = SessionMaintenanceRecommendation.build(from: mostlyNonEmptySessions)
        XCTAssertFalse(cleanupRecommendation.shouldPromptForNaming)
        XCTAssertTrue(cleanupRecommendation.shouldPromptForEmptyCleanup)
    }

    func testPinnedSessionPersistsAcrossReloadAndSortsFirst() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }
        let persistentStateURL = baseDirectory.appendingPathComponent("session-state.json")

        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let olderSessionURL = projectDirectory.appendingPathComponent("older.jsonl")
        let newerSessionURL = projectDirectory.appendingPathComponent("newer.jsonl")

        let olderLine = """
        {"type":"user","sessionId":"older","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"Older session"}}
        """
        let newerLine = """
        {"type":"user","sessionId":"newer","timestamp":"2026-02-10T10:10:00Z","message":{"role":"user","content":"Newer session"}}
        """

        try writeJSONLines([olderLine], to: olderSessionURL)
        try writeJSONLines([newerLine], to: newerSessionURL)

        let store = SessionStore(
            basePath: baseDirectory,
            persistentStateURL: persistentStateURL,
            logFileURL: nil
        )
        let sessions = store.loadSessionsSynchronously()

        XCTAssertEqual(sessions.map(\.sessionId), ["newer", "older"])

        let olderSession = try XCTUnwrap(store.sessions.first { $0.sessionId == "older" })
        store.togglePinnedState(for: olderSession)

        XCTAssertTrue(store.isPinned(olderSession))
        XCTAssertEqual(store.sessions.first?.sessionId, "older")
        XCTAssertEqual(Set(try loadPinnedSessionIDs(from: persistentStateURL)), ["older"])

        let reloadedStore = SessionStore(
            basePath: baseDirectory,
            persistentStateURL: persistentStateURL,
            logFileURL: nil
        )
        let reloadedSessions = reloadedStore.loadSessionsSynchronously()

        XCTAssertEqual(reloadedSessions.first?.sessionId, "older")
        XCTAssertTrue(try XCTUnwrap(reloadedSessions.first.map { reloadedStore.isPinned($0) }))
    }

    func testSessionsSortByMostRecentConversationActivityNotCreationTime() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let olderButActiveURL = projectDirectory.appendingPathComponent("older-but-active.jsonl")
        let newerButIdleURL = projectDirectory.appendingPathComponent("newer-but-idle.jsonl")

        let olderButActiveLines = [
            """
            {"type":"user","sessionId":"older-active","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"Started earlier"}}
            """,
            """
            {"type":"assistant","sessionId":"older-active","timestamp":"2026-02-10T10:45:00Z","message":{"role":"assistant","content":[{"type":"text","text":"Continued later"}]}}
            """
        ]
        let newerButIdleLines = [
            """
            {"type":"user","sessionId":"newer-idle","timestamp":"2026-02-10T10:30:00Z","message":{"role":"user","content":"Started later"}}
            """
        ]

        try writeJSONLines(olderButActiveLines, to: olderButActiveURL)
        try writeJSONLines(newerButIdleLines, to: newerButIdleURL)

        let store = SessionStore(basePath: baseDirectory, logFileURL: nil)
        let sessions = store.loadSessionsSynchronously()

        XCTAssertEqual(sessions.map(\.sessionId), ["older-active", "newer-idle"])
        XCTAssertEqual(
            sessions.first(where: { $0.sessionId == "older-active" })?.lastActivityAt,
            try XCTUnwrap(try? Date("2026-02-10T10:45:00Z", strategy: .iso8601))
        )
        XCTAssertEqual(
            sessions.first(where: { $0.sessionId == "newer-idle" })?.lastActivityAt,
            try XCTUnwrap(try? Date("2026-02-10T10:30:00Z", strategy: .iso8601))
        )
    }

    func testDeletingPinnedSessionRemovesPersistedPin() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }
        let persistentStateURL = baseDirectory.appendingPathComponent("session-state.json")

        let recycleBinURL = baseDirectory.appendingPathComponent(".recycle-bin", isDirectory: true)
        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let pinnedSessionURL = projectDirectory.appendingPathComponent("pinned.jsonl")
        let otherSessionURL = projectDirectory.appendingPathComponent("other.jsonl")
        let indexURL = projectDirectory.appendingPathComponent("sessions-index.json")

        let pinnedLine = """
        {"type":"user","sessionId":"pinned","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"Pinned session"}}
        """
        let otherLine = """
        {"type":"user","sessionId":"other","timestamp":"2026-02-10T10:01:00Z","message":{"role":"user","content":"Other session"}}
        """

        try writeJSONLines([pinnedLine], to: pinnedSessionURL)
        try writeJSONLines([otherLine], to: otherSessionURL)

        let indexObject: [String: Any] = [
            "version": 1,
            "originalPath": projectDirectory.path,
            "entries": [
                ["sessionId": "pinned", "fullPath": pinnedSessionURL.path],
                ["sessionId": "other", "fullPath": otherSessionURL.path]
            ]
        ]
        let indexData = try JSONSerialization.data(withJSONObject: indexObject, options: [.prettyPrinted, .sortedKeys])
        try indexData.write(to: indexURL, options: .atomic)

        let store = SessionStore(
            basePath: baseDirectory,
            persistentStateURL: persistentStateURL,
            recycleBinURL: recycleBinURL,
            logFileURL: nil
        )
        _ = store.loadSessionsSynchronously()

        let pinnedSession = try XCTUnwrap(store.sessions.first { $0.sessionId == "pinned" })
        store.togglePinnedState(for: pinnedSession)
        XCTAssertTrue(store.isPinned(pinnedSession))

        try store.deleteSession(pinnedSession)

        XCTAssertFalse(store.pinnedSessionIDs.contains("pinned"))
        XCTAssertEqual(Set(try loadPinnedSessionIDs(from: persistentStateURL)), [])
        XCTAssertTrue(try XCTUnwrap(store.recycledSessions.first).wasPinned)
    }

    func testRestoreRecycledSessionRestoresFilesIndexAndPinnedState() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }
        let persistentStateURL = baseDirectory.appendingPathComponent("session-state.json")

        let recycleBinURL = baseDirectory.appendingPathComponent(".recycle-bin", isDirectory: true)
        let projectDirectory = baseDirectory.appendingPathComponent("project")
        let sessionFileURL = projectDirectory.appendingPathComponent("restore-me.jsonl")
        let sessionDirectoryURL = projectDirectory.appendingPathComponent("restore-me", isDirectory: true)
        let indexURL = projectDirectory.appendingPathComponent("sessions-index.json")

        let sessionLine = """
        {"type":"user","sessionId":"restore-me","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"Restore me"}}
        """

        try writeJSONLines([sessionLine], to: sessionFileURL)
        try FileManager.default.createDirectory(at: sessionDirectoryURL, withIntermediateDirectories: true)
        try "artifact".write(
            to: sessionDirectoryURL.appendingPathComponent("artifact.txt"),
            atomically: true,
            encoding: .utf8
        )

        let indexObject: [String: Any] = [
            "version": 1,
            "originalPath": projectDirectory.path,
            "entries": [
                [
                    "sessionId": "restore-me",
                    "fullPath": sessionFileURL.path,
                    "summary": "Restore me"
                ]
            ]
        ]
        let indexData = try JSONSerialization.data(withJSONObject: indexObject, options: [.prettyPrinted, .sortedKeys])
        try indexData.write(to: indexURL, options: .atomic)

        let store = SessionStore(
            basePath: baseDirectory,
            persistentStateURL: persistentStateURL,
            recycleBinURL: recycleBinURL,
            logFileURL: nil
        )
        _ = store.loadSessionsSynchronously()

        let session = try XCTUnwrap(store.sessions.first)
        store.togglePinnedState(for: session)
        XCTAssertTrue(store.isPinned(session))

        try store.moveSessionToRecycleBin(session)
        let recycledSession = try XCTUnwrap(store.recycledSessions.first)

        try store.restoreRecycledSession(recycledSession)

        XCTAssertTrue(FileManager.default.fileExists(atPath: sessionFileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sessionDirectoryURL.path))
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: sessionDirectoryURL.appendingPathComponent("artifact.txt").path
            )
        )
        XCTAssertTrue(store.recycledSessions.isEmpty)
        XCTAssertEqual(store.sessions.count, 1)

        let restoredSession = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(restoredSession.sessionId, "restore-me")
        XCTAssertTrue(store.isPinned(restoredSession))
        XCTAssertEqual(Set(try loadPinnedSessionIDs(from: persistentStateURL)), ["restore-me"])

        let restoredIndexData = try Data(contentsOf: indexURL)
        let restoredIndex = try XCTUnwrap(
            JSONSerialization.jsonObject(with: restoredIndexData) as? [String: Any]
        )
        let restoredEntries = try XCTUnwrap(restoredIndex["entries"] as? [[String: Any]])
        XCTAssertEqual(restoredEntries.count, 1)
        XCTAssertEqual(restoredEntries.first?["sessionId"] as? String, "restore-me")
        XCTAssertEqual(restoredEntries.first?["summary"] as? String, "Restore me")
    }

    func testPinnedStateMigratesFromLegacyUserDefaultsToPersistentStateFile() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let persistentStateURL = baseDirectory.appendingPathComponent("session-state.json")
        let (userDefaults, suiteName) = makeUserDefaultsSuite()
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        userDefaults.set(["legacy-pin"], forKey: "PinnedSessionIDs")

        let store = SessionStore(
            basePath: baseDirectory,
            persistentStateURL: persistentStateURL,
            logFileURL: nil,
            userDefaults: userDefaults
        )

        XCTAssertEqual(store.pinnedSessionIDs, Set(["legacy-pin"]))
        XCTAssertEqual(Set(try loadPinnedSessionIDs(from: persistentStateURL)), ["legacy-pin"])
        XCTAssertNil(userDefaults.object(forKey: "PinnedSessionIDs"))
    }

    func testLoadSessionsDoesNotPrunePinnedSessionIDsMissingFromCurrentScan() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let persistentStateURL = baseDirectory.appendingPathComponent("session-state.json")
        try savePinnedSessionIDs(["missing", "present"], to: persistentStateURL)

        let sessionFileURL = baseDirectory
            .appendingPathComponent("project")
            .appendingPathComponent("present.jsonl")
        let line = """
        {"type":"user","sessionId":"present","timestamp":"2026-02-10T10:00:00Z","message":{"role":"user","content":"Present session"}}
        """
        try writeJSONLines([line], to: sessionFileURL)

        let store = SessionStore(
            basePath: baseDirectory,
            persistentStateURL: persistentStateURL,
            logFileURL: nil
        )
        let sessions = store.loadSessionsSynchronously()

        let session = try XCTUnwrap(sessions.first)
        XCTAssertTrue(store.isPinned(session))
        XCTAssertEqual(store.pinnedSessionIDs, Set(["missing", "present"]))
        XCTAssertEqual(Set(try loadPinnedSessionIDs(from: persistentStateURL)), Set(["missing", "present"]))
    }

    func testLoadSessionsPurgesExpiredRecycleBinItems() throws {
        let baseDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let recycleBinURL = baseDirectory.appendingPathComponent(".recycle-bin", isDirectory: true)
        let expiredItemID = UUID()
        let expiredItemDirectoryURL = recycleBinURL.appendingPathComponent(expiredItemID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: expiredItemDirectoryURL, withIntermediateDirectories: true)

        let expiredItem = RecycledSession(
            id: expiredItemID,
            sessionId: "expired-session",
            titleLabel: "Expired Session",
            projectPath: "~/Expired",
            preview: "Expired preview",
            originalFilePath: "/tmp/expired-session.jsonl",
            originalSessionDirectoryPath: "/tmp/expired-session",
            hadSessionDirectory: false,
            wasPinned: false,
            deletedAt: Date(timeIntervalSince1970: 1_700_000_000),
            expiresAt: Date(timeIntervalSince1970: 1_700_000_000 - 60),
            archivedIndexEntries: []
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let metadata = try encoder.encode(expiredItem)
        try metadata.write(
            to: expiredItemDirectoryURL.appendingPathComponent("metadata.json"),
            options: .atomic
        )
        try "expired".write(
            to: expiredItemDirectoryURL.appendingPathComponent("session.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        let store = SessionStore(basePath: baseDirectory, recycleBinURL: recycleBinURL, logFileURL: nil)
        _ = store.loadSessionsSynchronously()

        XCTAssertTrue(store.recycledSessions.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: expiredItemDirectoryURL.path))
    }

    func testSessionSpendAnalyticsBuildsWeeklyAndMonthlyTrends() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        calendar.firstWeekday = 2

        let now = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))
        )
        let sessions = [
            makePricedSession(
                sessionId: "current-week-a",
                timestamp: try makeDate(year: 2026, month: 3, day: 6, calendar: calendar),
                inputTokenMillions: 1
            ),
            makePricedSession(
                sessionId: "current-week-b",
                timestamp: try makeDate(year: 2026, month: 3, day: 3, calendar: calendar),
                inputTokenMillions: 2
            ),
            makePricedSession(
                sessionId: "current-month-prior-week",
                timestamp: try makeDate(year: 2026, month: 3, day: 1, calendar: calendar),
                inputTokenMillions: 3
            ),
            makePricedSession(
                sessionId: "previous-month",
                timestamp: try makeDate(year: 2026, month: 2, day: 20, calendar: calendar),
                inputTokenMillions: 4
            )
        ]

        let analytics = SessionSpendAnalytics(
            sessions: sessions,
            calendar: calendar,
            now: now,
            weekCount: 4,
            monthCount: 3
        )

        XCTAssertEqual(analytics.currentWeek.totalCost, 9)
        XCTAssertEqual(analytics.currentMonth.totalCost, 18)
        XCTAssertEqual(analytics.weeklyTrend.map(\.totalCost), [0, 12, 9, 9])
        XCTAssertEqual(analytics.monthlyTrend.map(\.totalCost), [0, 12, 18])
    }

    func testProjectScopeSelectionMapsAllSessionsSentinelToNilScope() {
        XCTAssertEqual(
            ProjectScopeSelection.listSelection(from: nil),
            ProjectScopeSelection.allProjectsID
        )
        XCTAssertNil(
            ProjectScopeSelection.selectedProject(from: ProjectScopeSelection.allProjectsID)
        )
        XCTAssertEqual(
            ProjectScopeSelection.selectedProject(from: "~/Projects/ClaudeSessions"),
            "~/Projects/ClaudeSessions"
        )
    }

    func testSessionListSelectionResolverPreservesMatchingSessionAcrossRescan() {
        let originalSelection = Session(
            id: UUID(),
            sessionId: "session-1",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: Date(timeIntervalSince1970: 100),
            preview: "Original selection",
            slug: "session-1",
            filePath: "/tmp/session-1.jsonl"
        )
        let refreshedSession = Session(
            id: UUID(),
            sessionId: "session-1",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: Date(timeIntervalSince1970: 100),
            preview: "Original selection",
            slug: "session-1",
            filePath: "/tmp/session-1.jsonl"
        )
        let otherSession = Session(
            id: UUID(),
            sessionId: "session-2",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: Date(timeIntervalSince1970: 200),
            preview: "Other session",
            slug: "session-2",
            filePath: "/tmp/session-2.jsonl"
        )

        let scopeSummary = SessionScopeSummaryBuilder.build(
            sessions: [otherSession, refreshedSession],
            selectedProject: nil,
            searchText: "",
            titleFilter: .all
        )
        let browserState = SessionBrowserStateBuilder.build(from: scopeSummary)

        let resolvedSelection = SessionListSelectionResolver.resolve(
            currentSelection: .session(SessionListSelectionKey(session: originalSelection)),
            browserState: browserState
        )

        XCTAssertEqual(
            resolvedSelection,
            .session(SessionListSelectionKey(session: refreshedSession))
        )
    }

    func testSessionListSelectionResolverFallsBackToFirstVisibleEntryWhenSelectionMissing() {
        let missingSelection = Session(
            id: UUID(),
            sessionId: "missing",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: Date(timeIntervalSince1970: 100),
            preview: "Missing selection",
            slug: "missing",
            filePath: "/tmp/missing.jsonl"
        )
        let firstAvailable = Session(
            id: UUID(),
            sessionId: "first",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: Date(timeIntervalSince1970: 200),
            preview: "First session",
            slug: "first",
            filePath: "/tmp/first.jsonl"
        )
        let secondAvailable = Session(
            id: UUID(),
            sessionId: "second",
            projectPath: "~/Projects/ClaudeSessions",
            timestamp: Date(timeIntervalSince1970: 300),
            preview: "Second session",
            slug: "second",
            filePath: "/tmp/second.jsonl"
        )

        let scopeSummary = SessionScopeSummaryBuilder.build(
            sessions: [firstAvailable, secondAvailable],
            selectedProject: nil,
            searchText: "",
            titleFilter: .all
        )
        let browserState = SessionBrowserStateBuilder.build(from: scopeSummary)

        let resolvedSelection = SessionListSelectionResolver.resolve(
            currentSelection: .session(SessionListSelectionKey(session: missingSelection)),
            browserState: browserState
        )

        XCTAssertEqual(
            resolvedSelection,
            .session(SessionListSelectionKey(session: firstAvailable))
        )
    }

    func testSessionGroupBuilderGroupsSessionsThatShareProjectAndSlug() {
        let earliestSession = Session(
            id: UUID(),
            sessionId: "session-1",
            projectPath: "~/Projects/Games",
            timestamp: Date(timeIntervalSince1970: 100),
            lastActivityAt: Date(timeIntervalSince1970: 110),
            preview: "Plan the install",
            slug: "fizzy-humming-hamming",
            filePath: "/tmp/session-1.jsonl"
        )
        let latestSession = Session(
            id: UUID(),
            sessionId: "session-2",
            projectPath: "~/Projects/Games",
            timestamp: Date(timeIntervalSince1970: 120),
            lastActivityAt: Date(timeIntervalSince1970: 140),
            preview: "Execute the plan",
            slug: "fizzy-humming-hamming",
            filePath: "/tmp/session-2.jsonl"
        )
        let unrelatedSession = Session(
            id: UUID(),
            sessionId: "session-3",
            projectPath: "~/Projects/Games",
            timestamp: Date(timeIntervalSince1970: 150),
            lastActivityAt: Date(timeIntervalSince1970: 160),
            preview: "Unrelated work",
            slug: "different-slug",
            filePath: "/tmp/session-3.jsonl"
        )

        let groups = SessionGroupBuilder.build(from: [latestSession, earliestSession, unrelatedSession])

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.sessions.map(\.sessionId), ["session-2", "session-1"])
        XCTAssertEqual(groups.first?.projectPath, "~/Projects/Games")
    }

    func testSessionGroupBuilderSupportsDuplicateSessionIDsWithoutCrashing() {
        let originalSession = Session(
            id: UUID(),
            sessionId: "shared-session-id",
            projectPath: "~/Projects/Games",
            timestamp: Date(timeIntervalSince1970: 100),
            lastActivityAt: Date(timeIntervalSince1970: 110),
            preview: "Plan the install",
            slug: "fizzy-humming-hamming",
            filePath: "/tmp/original.jsonl"
        )
        let mirroredSession = Session(
            id: UUID(),
            sessionId: "shared-session-id",
            projectPath: "~/Projects/Games",
            timestamp: Date(timeIntervalSince1970: 120),
            lastActivityAt: Date(timeIntervalSince1970: 130),
            preview: "Plan mirror",
            slug: "fizzy-humming-hamming",
            filePath: "/tmp/mirrored.jsonl"
        )
        let continuedSession = Session(
            id: UUID(),
            sessionId: "continued-session",
            projectPath: "~/Projects/Games",
            timestamp: Date(timeIntervalSince1970: 140),
            lastActivityAt: Date(timeIntervalSince1970: 150),
            preview: "Execute the plan",
            slug: "different-slug",
            continuedFromSessionID: "shared-session-id",
            filePath: "/tmp/continued.jsonl"
        )

        let groups = SessionGroupBuilder.build(from: [originalSession, mirroredSession, continuedSession])

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(
            Set(groups[0].sessions.map(\.filePath)),
            Set(["/tmp/original.jsonl", "/tmp/mirrored.jsonl", "/tmp/continued.jsonl"])
        )
    }

    func testSessionGroupDefaultDetailSessionUsesMostRecentSubsession() {
        let earlierSession = Session(
            id: UUID(),
            sessionId: "session-1",
            projectPath: "~/Projects/Test",
            timestamp: Date(timeIntervalSince1970: 100),
            lastActivityAt: Date(timeIntervalSince1970: 150),
            preview: "earlier",
            slug: "shared",
            filePath: "/tmp/session-1.jsonl"
        )
        let latestSession = Session(
            id: UUID(),
            sessionId: "session-2",
            projectPath: "~/Projects/Test",
            timestamp: Date(timeIntervalSince1970: 110),
            lastActivityAt: Date(timeIntervalSince1970: 250),
            preview: "latest",
            slug: "shared",
            filePath: "/tmp/session-2.jsonl"
        )

        let group = SessionGroup(
            id: "group-1",
            projectPath: "~/Projects/Test",
            slug: "shared",
            sessions: [earlierSession, latestSession]
        )

        XCTAssertEqual(group.defaultDetailSession.sessionId, "session-2")
        XCTAssertEqual(group.defaultDetailSession.filePath, "/tmp/session-2.jsonl")
    }

    func testSessionGroupDisclosureStateDefaultsNewGroupsToCollapsedAndPreservesExpandedGroups() {
        let initialState = SessionGroupDisclosureState.reconcile(
            collapsedGroupIDs: [],
            initializedGroupIDs: [],
            visibleGroupIDs: Set(["group-a", "group-b"])
        )

        XCTAssertEqual(initialState.collapsedGroupIDs, Set(["group-a", "group-b"]))
        XCTAssertEqual(initialState.initializedGroupIDs, Set(["group-a", "group-b"]))

        let afterExpansion = SessionGroupDisclosureState.reconcile(
            collapsedGroupIDs: Set(["group-a"]),
            initializedGroupIDs: Set(["group-a", "group-b"]),
            visibleGroupIDs: Set(["group-a", "group-b", "group-c"])
        )

        XCTAssertEqual(afterExpansion.collapsedGroupIDs, Set(["group-a", "group-c"]))
        XCTAssertEqual(afterExpansion.initializedGroupIDs, Set(["group-a", "group-b", "group-c"]))
    }

    func testSessionGroupActivationResolverSelectsOnFirstClickAndTogglesWhenAlreadySelected() {
        XCTAssertEqual(
            SessionGroupActivationResolver.resolve(
                selectedItem: nil,
                tappedGroupID: "group-a"
            ),
            .selectGroup
        )

        XCTAssertEqual(
            SessionGroupActivationResolver.resolve(
                selectedItem: .session(
                    SessionListSelectionKey(
                        session: Session(
                            id: UUID(),
                            sessionId: "session-a",
                            projectPath: "~/Projects/Games",
                            timestamp: Date(timeIntervalSince1970: 100),
                            preview: "Plan",
                            slug: "same-slug",
                            filePath: "/tmp/session-a.jsonl"
                        )
                    )
                ),
                tappedGroupID: "group-a"
            ),
            .selectGroup
        )

        XCTAssertEqual(
            SessionGroupActivationResolver.resolve(
                selectedItem: .group("group-a"),
                tappedGroupID: "group-a"
            ),
            .toggleDisclosure
        )
    }

    func testSessionListNumberingNumbersGroupsAndStandaloneSessionsButNotSubsessions() {
        let groupedSessionA = Session(
            id: UUID(),
            sessionId: "grouped-a",
            projectPath: "~/Projects/Games",
            timestamp: Date(timeIntervalSince1970: 100),
            preview: "Plan",
            slug: "same-slug",
            filePath: "/tmp/grouped-a.jsonl"
        )
        let groupedSessionB = Session(
            id: UUID(),
            sessionId: "grouped-b",
            projectPath: "~/Projects/Games",
            timestamp: Date(timeIntervalSince1970: 110),
            preview: "Execute",
            slug: "same-slug",
            filePath: "/tmp/grouped-b.jsonl"
        )
        let standaloneSession = Session(
            id: UUID(),
            sessionId: "standalone",
            projectPath: "~/Projects/Games",
            timestamp: Date(timeIntervalSince1970: 120),
            preview: "Standalone",
            slug: "other-slug",
            filePath: "/tmp/standalone.jsonl"
        )

        let group = SessionGroup(
            id: "group-1",
            projectPath: "~/Projects/Games",
            slug: "same-slug",
            sessions: [groupedSessionA, groupedSessionB]
        )

        let numbering = SessionListNumberingBuilder.build(from: [
            .group(group),
            .session(groupedSessionA, groupID: group.id),
            .session(groupedSessionB, groupID: group.id),
            .session(standaloneSession, groupID: nil)
        ])

        XCTAssertEqual(numbering.visibleEntryCount, 2)
        XCTAssertEqual(numbering.groupIndicesByID[group.id], 1)
        XCTAssertEqual(numbering.standaloneSessionIndicesByKey[SessionListSelectionKey(session: standaloneSession)], 2)
        XCTAssertNil(numbering.index(for: .session(groupedSessionA, groupID: group.id)))
        XCTAssertEqual(numbering.index(for: .group(group)), 1)
        XCTAssertEqual(numbering.index(for: .session(standaloneSession, groupID: nil)), 2)
    }

    func testMessageToolUseBlockIndicesExposeToolUseSections() {
        let message = Message(
            role: "assistant",
            contentBlocks: [
                .text("Plain text"),
                .toolUse(ToolUse(name: "Bash", input: ["command": "ls"])),
                .thinking("Reasoning"),
                .toolUse(ToolUse(name: "Read", input: ["path": "/tmp/file"]))
            ]
        )

        XCTAssertTrue(message.hasToolUseBlocks)
        XCTAssertEqual(message.toolUseBlockIndices, [1, 3])
    }

    @MainActor
    func testClaudeThemeStorePersistsPaletteAndResetRestoresDefault() {
        let (defaults, suiteName) = makeUserDefaultsSuite()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let customizedAccent = ClaudeThemeColorValue(red: 0.8, green: 0.2, blue: 0.4)
        let customizedIndex = ClaudeThemeColorValue(red: 0.7, green: 0.8, blue: 0.3)
        let customizedTime = ClaudeThemeColorValue(red: 0.2, green: 0.7, blue: 0.9)
        let customizedUserTitle = ClaudeThemeColorValue(red: 0.1, green: 0.8, blue: 0.6)
        let customizedGeneratedTitle = ClaudeThemeColorValue(red: 0.9, green: 0.9, blue: 0.7)

        let store = ClaudeThemeStore(userDefaults: defaults)
        XCTAssertEqual(store.palette, ClaudeTheme.defaultPalette)
        XCTAssertEqual(store.transcriptFontSize, ClaudeTheme.defaultTranscriptFontSize)

        var customizedPalette = ClaudeTheme.defaultPalette
        customizedPalette.accentValue = customizedAccent
        customizedPalette.sessionIndexValue = customizedIndex
        customizedPalette.sessionTimeValue = customizedTime
        customizedPalette.userTitleValue = customizedUserTitle
        customizedPalette.generatedTitleValue = customizedGeneratedTitle
        store.palette = customizedPalette
        store.transcriptFontSize = 22

        let reloadedStore = ClaudeThemeStore(userDefaults: defaults)
        XCTAssertEqual(reloadedStore.palette, customizedPalette)
        XCTAssertEqual(reloadedStore.transcriptFontSize, 22)
        XCTAssertEqual(reloadedStore.palette.sessionIndexValue, customizedIndex)
        XCTAssertEqual(reloadedStore.palette.sessionTimeValue, customizedTime)

        reloadedStore.reset()

        let resetStore = ClaudeThemeStore(userDefaults: defaults)
        XCTAssertEqual(resetStore.palette, ClaudeTheme.defaultPalette)
        XCTAssertEqual(resetStore.transcriptFontSize, ClaudeTheme.defaultTranscriptFontSize)
    }

    @MainActor
    func testClaudeThemeStoreClampsTranscriptFontSizeToNewMinimum() {
        let (defaults, suiteName) = makeUserDefaultsSuite()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ClaudeThemeStore(userDefaults: defaults)
        store.transcriptFontSize = 3

        XCTAssertEqual(store.transcriptFontSize, ClaudeTheme.minimumTranscriptFontSize)

        let reloadedStore = ClaudeThemeStore(userDefaults: defaults)
        XCTAssertEqual(reloadedStore.transcriptFontSize, ClaudeTheme.minimumTranscriptFontSize)
    }

    @MainActor
    func testClaudeThemeStoreLoadsLegacyPaletteWithoutTitleColorKeys() throws {
        struct LegacyClaudeThemePalette: Encodable {
            var accentValue: ClaudeThemeColorValue
            var accentDeepValue: ClaudeThemeColorValue
            var accentSoftValue: ClaudeThemeColorValue
            var warmValue: ClaudeThemeColorValue
            var warmSoftValue: ClaudeThemeColorValue
            var primaryTextValue: ClaudeThemeColorValue
            var secondaryTextValue: ClaudeThemeColorValue
            var backgroundTopValue: ClaudeThemeColorValue
            var backgroundMiddleValue: ClaudeThemeColorValue
            var backgroundBottomValue: ClaudeThemeColorValue
            var panelFillValue: ClaudeThemeColorValue
            var panelHighlightValue: ClaudeThemeColorValue
        }

        let (defaults, suiteName) = makeUserDefaultsSuite()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyPalette = LegacyClaudeThemePalette(
            accentValue: ClaudeThemeColorValue(red: 0.7, green: 0.4, blue: 0.2),
            accentDeepValue: ClaudeTheme.defaultPalette.accentDeepValue,
            accentSoftValue: ClaudeTheme.defaultPalette.accentSoftValue,
            warmValue: ClaudeTheme.defaultPalette.warmValue,
            warmSoftValue: ClaudeTheme.defaultPalette.warmSoftValue,
            primaryTextValue: ClaudeThemeColorValue(red: 0.85, green: 0.87, blue: 0.89),
            secondaryTextValue: ClaudeTheme.defaultPalette.secondaryTextValue,
            backgroundTopValue: ClaudeTheme.defaultPalette.backgroundTopValue,
            backgroundMiddleValue: ClaudeTheme.defaultPalette.backgroundMiddleValue,
            backgroundBottomValue: ClaudeTheme.defaultPalette.backgroundBottomValue,
            panelFillValue: ClaudeTheme.defaultPalette.panelFillValue,
            panelHighlightValue: ClaudeTheme.defaultPalette.panelHighlightValue
        )

        let legacyData = try JSONEncoder().encode(legacyPalette)
        defaults.set(legacyData, forKey: "ClaudeThemePalette")

        let store = ClaudeThemeStore(userDefaults: defaults)

        XCTAssertEqual(store.palette.accentValue, legacyPalette.accentValue)
        XCTAssertEqual(store.palette.primaryTextValue, legacyPalette.primaryTextValue)
        XCTAssertEqual(store.palette.sessionIndexValue, legacyPalette.accentValue)
        XCTAssertEqual(store.palette.sessionTimeValue, legacyPalette.accentValue)
        XCTAssertEqual(store.palette.userTitleValue, legacyPalette.accentValue)
        XCTAssertEqual(store.palette.generatedTitleValue, legacyPalette.primaryTextValue)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeSessionsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeUserDefaultsSuite() -> (UserDefaults, String) {
        let suiteName = userDefaultsSuiteName(UUID().uuidString)
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private func userDefaultsSuiteName(_ identifier: String) -> String {
        "ClaudeSessionsTests.\(identifier)"
    }

    private func writeJSONLines(_ lines: [String], to fileURL: URL) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let content = lines.joined(separator: "\n") + "\n"
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    private func writeJSONObject(_ object: [String: Any], to fileURL: URL) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: fileURL, options: .atomic)
    }

    private func loadPinnedSessionIDs(from fileURL: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any]
        )
        return (object["pinnedSessionIDs"] as? [String]) ?? []
    }

    private func savePinnedSessionIDs(_ sessionIDs: [String], to fileURL: URL) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let object: [String: Any] = [
            "version": 1,
            "pinnedSessionIDs": sessionIDs
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: fileURL, options: .atomic)
    }

    private func waitUntil(
        _ description: String,
        timeout: TimeInterval = 3,
        condition: @escaping () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            if condition() {
                return
            }

            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }

        XCTFail("Timed out waiting for \(description)")
    }

    private func makeSession(
        sessionId: String,
        projectPath: String,
        preview: String,
        name: String? = nil,
        storedTitleOrigin: SessionStoredTitleOrigin? = nil
    ) -> Session {
        Session(
            id: UUID(),
            sessionId: sessionId,
            projectPath: projectPath,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            preview: preview,
            name: name,
            storedTitleOrigin: storedTitleOrigin,
            slug: "\(sessionId)-slug",
            filePath: "/tmp/\(sessionId).jsonl"
        )
    }

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        calendar: Calendar
    ) throws -> Date {
        try XCTUnwrap(
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
        )
    }

    private func makePricedSession(
        sessionId: String,
        timestamp: Date,
        inputTokenMillions: Int
    ) -> Session {
        let usage = UsageStats(
            modelBreakdowns: [
                ModelUsageBreakdown(
                    modelName: "claude-sonnet-4-6",
                    inputTokens: inputTokenMillions * 1_000_000,
                    outputTokens: 0,
                    cacheReadInputTokens: 0,
                    cacheCreation5mInputTokens: 0,
                    cacheCreation1hInputTokens: 0
                )
            ]
        )

        return Session(
            id: UUID(),
            sessionId: sessionId,
            projectPath: "~/Projects/Test",
            timestamp: timestamp,
            preview: sessionId,
            slug: sessionId,
            filePath: "/tmp/\(sessionId).jsonl",
            usage: usage
        )
    }
}

private final class MockSessionTitleGenerator: SessionTitleGenerating {
    private let titlesBySessionID: [String: String]
    private(set) var requestedSessionIDs: [String] = []
    private(set) var requestedContextsBySessionID: [String: SessionTitleGenerationContext] = [:]
    private(set) var requestedSummariesBySessionID: [String: String] = [:]

    init(titlesBySessionID: [String: String]) {
        self.titlesBySessionID = titlesBySessionID
    }

    func validateAvailability() throws {}

    func generateTitle(
        for session: Session,
        summary: String,
        context: SessionTitleGenerationContext
    ) async throws -> String? {
        requestedSessionIDs.append(session.sessionId)
        requestedContextsBySessionID[session.sessionId] = context
        requestedSummariesBySessionID[session.sessionId] = summary
        return titlesBySessionID[session.sessionId]
    }
}

private final class MockSessionSummaryGenerator: SessionSummaryGenerating {
    private let summariesBySessionID: [String: String]
    private(set) var requestedSessionIDs: [String] = []

    init(summariesBySessionID: [String: String]) {
        self.summariesBySessionID = summariesBySessionID
    }

    func validateAvailability() throws {}

    func generateSummary(for session: Session, transcript: String) async throws -> String? {
        requestedSessionIDs.append(session.sessionId)
        return summariesBySessionID[session.sessionId]
    }
}

private final class MockSessionQuestionAnswerGenerator: SessionQuestionAnswerGenerating {
    private let answersBySessionID: [String: String]
    private(set) var requestedSessionIDs: [String] = []
    private(set) var requestedQuestionsBySessionID: [String: String] = [:]
    private(set) var requestedTranscriptBySessionID: [String: String] = [:]

    init(answersBySessionID: [String: String]) {
        self.answersBySessionID = answersBySessionID
    }

    func validateAvailability() throws {}

    func answerQuestion(for session: Session, question: String, transcript: String) async throws -> String? {
        requestedSessionIDs.append(session.sessionId)
        requestedQuestionsBySessionID[session.sessionId] = question
        requestedTranscriptBySessionID[session.sessionId] = transcript
        if question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SessionQuestionAnswerError.emptyQuestion
        }
        return answersBySessionID[session.sessionId]
    }
}
