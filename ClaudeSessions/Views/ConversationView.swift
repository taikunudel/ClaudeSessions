import AppKit
import OSLog
import SwiftUI

struct ConversationView: View {
    private static let performanceLogger = Logger(
        subsystem: "com.theo.ClaudeSessions",
        category: "ConversationPerformance"
    )

    @EnvironmentObject var store: SessionStore
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.claudeTranscriptFontSize) private var transcriptFontSize
    @Environment(\.claudeWindowChromeMetrics) private var chrome
    let session: Session
    let sessionGroup: SessionGroup?
    @State private var messages: [Message] = []
    @State private var annotatedMessageCache: [AnnotatedMessage] = []
    @State private var isLoading = true
    @State private var isGeneratingSummary = false
    @State private var summaryText: String?
    @State private var summaryErrorMessage: String?
    @State private var deleteErrorMessage: String?
    @State private var renameErrorMessage: String?
    @State private var resumeCommandPresentation: ResumeCommandPresentation?
    @State private var isGeneratingTitle = false
    @State private var showQuestionComposer = false
    @State private var sessionQuestionDraft = ""
    @State private var questionAnswerText: String?
    @State private var questionErrorMessage: String?
    @State private var isAnsweringQuestion = false
    @State private var expandedToolRunIDs: Set<String> = []
    @State private var currentUserPromptNavIndex: Int = 0
    @State private var toolRunSummaries: [String: String] = [:]
    @State private var messageSummaries: [UUID: String] = [:]
    @State private var expandedMessageIDs: Set<UUID> = []
    @State private var messageSummaryTask: Task<Void, Never>?
    @State private var loadingToolRunSummaryIDs: Set<String> = []
    @State private var toolRunSummaryTask: Task<Void, Never>?
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var hoveredHeaderAction: ConversationHeaderAction?
    @State private var backgroundConversationTask: Task<Void, Never>?
    @FocusState private var isTitleFieldFocused: Bool
    @FocusState private var isQuestionFieldFocused: Bool

    private let detailContentMaxWidth: CGFloat = 980
    private let compactHeaderControlWidth: CGFloat = 44
    private let headerControlSpacing: CGFloat = 12

    private var detailFontScale: Double {
        ClaudeTheme.detailFontScale(for: transcriptFontSize)
    }

    private var currentSession: Session {
        store.sessions.first(where: {
            $0.id == session.id || ($0.sessionId == session.sessionId && $0.filePath == session.filePath)
        }) ?? session
    }

    private var renameTargets: [Session] {
        let seedSessions: [Session]
        if let sessionGroup {
            seedSessions = sessionGroup.sessions
        } else {
            seedSessions = [currentSession]
        }

        let propagatedTargets = store.renamePropagationTargets(for: seedSessions)
        return propagatedTargets.isEmpty ? seedSessions : propagatedTargets
    }

    private var renameHelpText: String {
        renameTargets.count > 1
            ? "Double-click to rename this session group"
            : "Double-click to rename this session"
    }

    var body: some View {
        GeometryReader { proxy in
            let transcriptRenderWidth = max(360, min(proxy.size.width - 32, detailContentMaxWidth))

            VStack(spacing: 0) {
                detailActionBarPanel
                detailBodyPanel(renderWidth: transcriptRenderWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
            .frame(minWidth: 440)
            .task(id: session.id) {
                await loadConversation(renderWidth: transcriptRenderWidth)
            }
        }
        .environment(\.claudeDetailFontScale, detailFontScale)
        .onChange(of: session.displaySummary) { newValue in
            summaryText = newValue
        }
        .onChange(of: messages) { newValue in
            annotatedMessageCache = buildAnnotatedMessages(from: newValue)
        }
        .onDisappear {
            toolRunSummaryTask?.cancel()
            toolRunSummaryTask = nil
            backgroundConversationTask?.cancel()
            backgroundConversationTask = nil
            messageSummaryTask?.cancel()
            messageSummaryTask = nil
        }
        .alert("Unable to Move Session", isPresented: deleteErrorIsPresented) {
            Button("OK", role: .cancel) {
                deleteErrorMessage = nil
            }
        } message: {
            Text(deleteErrorMessage ?? "Unknown error")
        }
        .alert("Unable to Rename Session", isPresented: renameErrorIsPresented) {
            Button("OK", role: .cancel) {
                renameErrorMessage = nil
            }
        } message: {
            Text(renameErrorMessage ?? "Unknown error")
        }
        .sheet(item: $resumeCommandPresentation) { presentation in
            ResumeCommandSheet(presentation: presentation)
                .environment(\.claudeThemePalette, theme)
        }
    }

    private var detailActionBarPanel: some View {
        sessionActionBar
        .padding(.horizontal, 16)
        .padding(.top, chrome.topBandHeight + chrome.panelHeaderTopPadding)
        .padding(.bottom, 8)
        .frame(maxWidth: detailContentMaxWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    @ViewBuilder
    private func detailBodyPanel(renderWidth: CGFloat) -> some View {
        if isLoading {
            VStack(spacing: 14) {
                ProgressView()
                Text("Loading transcript...")
                    .font(.system(size: detailFontSize(20, minimum: 16, maximum: 28), weight: .semibold))
                ClaudeJustifiedText(
                    text: "Messages appear first. Rich text and layout keep preparing in the background.",
                    fontSize: detailFontSize(14, minimum: 12, maximum: 20),
                    textColor: NSColor(theme.secondaryText),
                    lineSpacing: detailFontSize(3, minimum: 3, maximum: 5)
                )
            }
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 24)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        detailScrollableHeader
                            .padding(.bottom, 12)

                        ForEach(annotatedMessageCache) { item in
                            let message = item.message
                            MessageBubble(
                                message: message,
                                renderWidth: renderWidth,
                                showHeader: item.showHeader,
                                isLastInGroup: item.isLastInGroup,
                                isExpanded: true,
                                agent: currentSession.agent,
                                onToggleExpansion: nil,
                                isToolUseExpanded: { blockIndex in
                                    isToolUseExpanded(messageID: message.id, blockIndex: blockIndex)
                                },
                                toolRunCacheKey: { toolUses in
                                    toolRunCacheKey(toolUses: toolUses, session: currentSession)
                                },
                                toolRunSummary: { key in toolRunSummaries[key] },
                                isToolRunLoading: { key in loadingToolRunSummaryIDs.contains(key) },
                                isToolRunExpanded: { key in expandedToolRunIDs.contains(key) },
                                onToggleToolRun: { key in
                                    if expandedToolRunIDs.contains(key) {
                                        expandedToolRunIDs.remove(key)
                                    } else {
                                        expandedToolRunIDs.insert(key)
                                    }
                                },
                                messageSummary: messageSummaries[message.id],
                                isMessageBodyExpanded: expandedMessageIDs.contains(message.id),
                                onToggleMessageBody: {
                                    if expandedMessageIDs.contains(message.id) {
                                        expandedMessageIDs.remove(message.id)
                                    } else {
                                        expandedMessageIDs.insert(message.id)
                                    }
                                }
                            )
                            .id(item.id)
                        }

                    }
                    .frame(maxWidth: detailContentMaxWidth, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .center)

                }
                .scrollIndicators(.visible)
                .overlay(alignment: .bottomTrailing) {
                    transcriptNavigationButtons(proxy: proxy)
                        .padding(.trailing, 20)
                        .padding(.bottom, 20)
                }
            }
        }
    }

    private struct AnnotatedMessage: Identifiable {
        let id: UUID
        let message: Message
        let showHeader: Bool
        let isLastInGroup: Bool
    }

    private func buildAnnotatedMessages(from messages: [Message]) -> [AnnotatedMessage] {
        // Merge consecutive same-role messages, keeping text messages separate
        // but folding tool-only messages into the preceding assistant message
        let merged = mergeConsecutiveAssistantMessages(messages)

        var groups: [[Message]] = []
        var current: [Message] = []

        for message in merged {
            if let last = current.last, last.role == message.role, withinGroupingWindow(last.timestamp, message.timestamp) {
                current.append(message)
            } else {
                if !current.isEmpty { groups.append(current) }
                current = [message]
            }
        }
        if !current.isEmpty { groups.append(current) }

        var result: [AnnotatedMessage] = []
        for group in groups {
            for (index, message) in group.enumerated() {
                result.append(AnnotatedMessage(
                    id: message.id,
                    message: message,
                    showHeader: index == 0,
                    isLastInGroup: index == group.count - 1
                ))
            }
        }
        return result
    }

    private func mergeConsecutiveAssistantMessages(_ messages: [Message]) -> [Message] {
        guard !messages.isEmpty else { return [] }

        var result: [Message] = []

        for message in messages {
            guard message.role == "assistant",
                  let prev = result.last,
                  prev.role == "assistant" else {
                result.append(message)
                continue
            }

            // Merge ALL consecutive assistant messages into one
            let combinedBlocks = prev.contentBlocks + message.contentBlocks
            let merged = Message(
                id: prev.id,
                role: prev.role,
                timestamp: prev.timestamp,
                contentBlocks: combinedBlocks
            )
            result[result.count - 1] = merged
        }

        return result
    }

    private static let messageGroupingWindowSeconds: TimeInterval = 600 // 10 minutes

    private func withinGroupingWindow(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a.timeIntervalSince(b)) <= Self.messageGroupingWindowSeconds
    }

    private var sessionActionBar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                HStack(spacing: headerControlSpacing) {
                    aiActionsMenu
                        .frame(width: compactHeaderControlWidth, alignment: .leading)
                }

                Spacer(minLength: 0)

                HStack(spacing: headerControlSpacing) {
                    headerActionButton(
                        title: "Resume",
                        action: resumeSession,
                        hoverAction: .resume
                    ) {
                        Image(systemName: "terminal")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.primaryText)
                    }

                    headerActionButton(
                        title: headerActionTitle(for: .pin),
                        action: togglePin,
                        hoverAction: .pin
                    ) {
                        Image(systemName: store.isPinned(currentSession) ? "pin.slash" : "pin")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.primaryText)
                    }

                    headerActionButton(
                        title: "Delete",
                        action: moveSessionToRecycleBin,
                        hoverAction: .delete,
                        textTint: theme.secondaryText,
                        accessibilityLabel: "Delete"
                    ) {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.secondaryText)
                    }
                }
            }

            HStack(spacing: 0) {
                HStack(spacing: headerControlSpacing) {
                    headerHoverLabelSlot(for: .ai)
                        .frame(width: compactHeaderControlWidth, alignment: .leading)
                }

                Spacer(minLength: 0)

                HStack(spacing: headerControlSpacing) {
                    headerHoverLabelSlot(for: .resume)
                    headerHoverLabelSlot(for: .pin)
                    headerHoverLabelSlot(for: .delete)
                }
            }
            .frame(height: 13)
        }
        .controlSize(.small)
        .font(.system(.subheadline, weight: .medium))
    }

    private func headerActionButton<Icon: View>(
        title: String,
        action: @escaping () -> Void,
        hoverAction: ConversationHeaderAction,
        textTint: Color? = nil,
        accessibilityLabel: String? = nil,
        @ViewBuilder icon: @escaping () -> Icon
    ) -> some View {
        Button(action: action) {
            ConversationToolbarActionLabel(
                title: title,
                textTint: textTint ?? theme.primaryText,
                isExpanded: false
            ) {
                icon()
            }
        }
        .frame(width: compactHeaderControlWidth, alignment: .leading)
        .buttonStyle(.plain)
        .onHover { isHovering in
            setHoveredHeaderAction(hoverAction, isHovering: isHovering)
        }
        .accessibilityLabel(accessibilityLabel ?? title)
        .help(title)
    }

    private var aiActionsMenu: some View {
        Menu {
            Button(action: manuallyGenerateTitle) {
                Label(
                    currentSession.hasExplicitTitle ? "AI Rename" : "AI Name",
                    systemImage: "sparkles"
                )
            }

            Button(action: manuallyRegenerateSummary) {
                Label(
                    summaryText == nil ? "Generate Summary" : "Regenerate Summary",
                    systemImage: "text.redaction"
                )
            }

            Button(action: presentQuestionComposer) {
                Label("Ask Session", systemImage: "questionmark.bubble")
            }
        } label: {
            ConversationToolbarActionLabel(
                title: "AI",
                textTint: theme.accent,
                isExpanded: false
            ) {
                if isGeneratingTitle {
                    ProgressView()
                        .controlSize(.small)
                        .tint(theme.accent)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isLoading || isGeneratingTitle || isGeneratingSummary || isAnsweringQuestion)
        .onHover { isHovering in
            setHoveredHeaderAction(.ai, isHovering: isHovering)
        }
        .accessibilityLabel("AI")
        .help("AI actions")
    }

    private var detailScrollableHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            sessionContextHeader
            summarySection
            questionSection
            transcriptHeaderRow
        }
        .frame(maxWidth: 760, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sessionContextHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if store.isPinned(currentSession) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(theme.accent)
                }

                if currentSession.hasUserProvidedTitle {
                    Image(systemName: "star.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(theme.userTitle)
                }

                sessionTitleEditor
            }

            Text(currentSession.projectPath)
                .font(.system(size: detailFontSize(15, minimum: 12, maximum: 22)))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(2)

            if let accountSummary = currentSession.claudeDesktopAccountDisplaySummary {
                Label(accountSummary, systemImage: "person.crop.circle")
                    .font(.system(size: detailFontSize(12, minimum: 10, maximum: 18)))
                    .foregroundStyle(theme.secondaryText.opacity(0.92))
                    .lineLimit(1)
            }

            sessionMetadataSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sessionMetadataSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(currentSession.formattedDate)
                .font(.system(size: detailFontSize(13, minimum: 11, maximum: 18), weight: .medium))
                .foregroundStyle(theme.accent)

            Text(tokenUsageLine)
                .font(.system(size: detailFontSize(12, minimum: 10, maximum: 16), weight: .medium))
                .foregroundStyle(theme.secondaryText)
                .monospacedDigit()
        }
    }

    private var tokenUsageLine: String {
        let parts = [
            "In \(currentSession.usage.formattedInputTokens)",
            "Out \(currentSession.usage.formattedOutputTokens)",
            "Cache R \(currentSession.usage.formattedCacheReadTokens)",
            "Cache W \(currentSession.usage.formattedCacheWriteTokens)"
        ]
        return parts.joined(separator: " · ")
    }

    private func sessionMetadataItem(
        label: String,
        value: String,
        valueTint: Color? = nil,
        monospaced: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: detailFontSize(11, minimum: 10, maximum: 16), weight: .medium))
                .foregroundStyle(theme.secondaryText)

            if monospaced {
                Text(value)
                    .font(.system(size: detailFontSize(14, minimum: 12, maximum: 22), weight: .medium))
                    .foregroundStyle(valueTint ?? theme.primaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text(value)
                    .font(.system(size: detailFontSize(14, minimum: 12, maximum: 22), weight: .medium))
                    .foregroundStyle(valueTint ?? theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private var transcriptHeaderRow: some View {
        Text("Transcript")
            .font(.system(size: detailFontSize(12, minimum: 10, maximum: 18), weight: .medium))
            .foregroundStyle(theme.secondaryText)
    }

    @ViewBuilder
    private var sessionTitleEditor: some View {
        if isEditingTitle {
            TextField(Session.noTitlePlaceholder, text: $titleDraft)
                .textFieldStyle(.plain)
                .font(.system(size: detailFontSize(28, minimum: 20, maximum: 42), weight: .semibold))
                .foregroundStyle(theme.userTitle)
                .focused($isTitleFieldFocused)
                .onSubmit(commitTitleEdit)
                .onAppear {
                    isTitleFieldFocused = true
                }
                .onChange(of: isTitleFieldFocused) { isFocused in
                    if !isFocused, isEditingTitle {
                        commitTitleEdit()
                    }
                }
        } else {
            Text(currentSession.titleLabel)
                .font(.system(size: detailFontSize(28, minimum: 20, maximum: 42), weight: .semibold))
                .foregroundStyle(titleColor)
                .lineLimit(2)
                .onTapGesture(count: 2, perform: beginTitleEditing)
                .help(renameHelpText)
        }
    }

    @ViewBuilder
    private var summarySection: some View {
        if summaryText != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text("Summary")
                    .font(.system(size: detailFontSize(12, minimum: 10, maximum: 18), weight: .medium))
                    .foregroundStyle(theme.secondaryText)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(summaryBulletItems.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 8) {
                            Text("•")
                                .font(.system(size: detailFontSize(13, minimum: 11, maximum: 20), weight: .semibold))
                                .foregroundStyle(theme.accent)

                            Text(item)
                                .font(.system(size: detailFontSize(14, minimum: 12, maximum: 22)))
                                .foregroundStyle(theme.primaryText)
                                .lineSpacing(detailFontSize(4, minimum: 3, maximum: 6))
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isGeneratingSummary {
                    summaryStatusRow("Refreshing summary…")
                }
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if isGeneratingSummary {
            VStack(alignment: .leading, spacing: 6) {
                Text("Summary")
                    .font(.system(size: detailFontSize(12, minimum: 10, maximum: 18), weight: .medium))
                    .foregroundStyle(theme.secondaryText)

                summaryStatusRow("Generating summary…")
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let summaryErrorMessage {
            VStack(alignment: .leading, spacing: 6) {
                Text("Summary")
                    .font(.system(size: detailFontSize(12, minimum: 10, maximum: 18), weight: .medium))
                    .foregroundStyle(theme.secondaryText)

                ClaudeJustifiedText(
                    text: summaryErrorMessage,
                    fontSize: detailFontSize(12, minimum: 10, maximum: 18),
                    textColor: NSColor(theme.secondaryText),
                    lineSpacing: detailFontSize(3, minimum: 3, maximum: 5)
                )
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @MainActor
    private func loadConversation(renderWidth: CGFloat) async {
        let activeSession = currentSession
        let activeConversationKey = Self.conversationKey(for: activeSession)
        let palette = theme
        let fontSize = transcriptFontSize
        let loadStart = CFAbsoluteTimeGetCurrent()

        isLoading = true
        messages = []
        annotatedMessageCache = []
        expandedToolRunIDs = []
        currentUserPromptNavIndex = 0
        toolRunSummaries = [:]
        loadingToolRunSummaryIDs = []
        toolRunSummaryTask?.cancel()
        toolRunSummaryTask = nil
        messageSummaries = [:]
        expandedMessageIDs = []
        messageSummaryTask?.cancel()
        messageSummaryTask = nil
        backgroundConversationTask?.cancel()
        backgroundConversationTask = nil
        isEditingTitle = false
        titleDraft = ""
        summaryText = activeSession.displaySummary
        summaryErrorMessage = nil
        renameErrorMessage = nil
        isGeneratingTitle = false
        showQuestionComposer = false
        sessionQuestionDraft = ""
        questionAnswerText = nil
        questionErrorMessage = nil
        isAnsweringQuestion = false
        isGeneratingSummary = activeSession.needsSummaryRefresh
        TranscriptHTMLWebViewRuntime.shared.prewarmIfNeeded()

        let loadedMessages = await TranscriptConversationPrerenderer.shared.conversation(
            for: activeSession
        )

        guard !Task.isCancelled, isStillShowingConversation(key: activeConversationKey) else {
            return
        }

        messages = loadedMessages
        annotatedMessageCache = buildAnnotatedMessages(from: loadedMessages)
        isLoading = false
        loadToolRunSummariesIfNeeded(messages: loadedMessages)
        generateMessageSummaries(for: annotatedMessageCache)
        Self.performanceLogger.debug(
            "session_first_paint session=\(activeSession.sessionId, privacy: .public) elapsed_ms=\(((CFAbsoluteTimeGetCurrent() - loadStart) * 1000), format: .fixed(precision: 2))"
        )

        backgroundConversationTask = Task { @MainActor in
            await finishConversationPreparation(
                for: activeSession,
                conversationKey: activeConversationKey,
                loadedMessages: loadedMessages,
                palette: palette,
                fontSize: fontSize,
                renderWidth: renderWidth,
                loadStart: loadStart
            )
        }
    }

    @MainActor
    private func finishConversationPreparation(
        for session: Session,
        conversationKey: String,
        loadedMessages: [Message],
        palette: ClaudeThemePalette,
        fontSize: Double,
        renderWidth: CGFloat,
        loadStart: CFAbsoluteTime
    ) async {
        await preloadRichTextDocuments(
            for: loadedMessages,
            renderWidth: renderWidth
        )
        guard !Task.isCancelled, isStillShowingConversation(key: conversationKey) else {
            return
        }

        await TranscriptConversationPrerenderer.shared.markPrepared(
            for: session,
            palette: palette,
            fontSize: fontSize,
            renderWidth: renderWidth
        )
        Self.performanceLogger.debug(
            "session_rich_text_ready session=\(session.sessionId, privacy: .public) elapsed_ms=\(((CFAbsoluteTimeGetCurrent() - loadStart) * 1000), format: .fixed(precision: 2))"
        )

        await TranscriptConversationPrerenderer.shared.enqueuePreload(
            for: store.sessions,
            palette: palette,
            fontSize: fontSize,
            renderWidth: renderWidth,
            prioritizedProjectPath: session.projectPath,
            prioritizedSessionID: session.sessionId
        )

        guard !Task.isCancelled, isStillShowingConversation(key: conversationKey) else {
            return
        }

        await autoNameCurrentSessionIfNeeded(session)
        guard !Task.isCancelled, isStillShowingConversation(key: conversationKey) else {
            return
        }

        await ensureSessionSummary(for: session, using: loadedMessages)
    }

    private func preloadRichTextDocuments(
        for loadedMessages: [Message],
        renderWidth: CGFloat
    ) async {
        let texts = TranscriptRichTextRenderer.preloadableTexts(from: loadedMessages)
        guard !texts.isEmpty else {
            return
        }

        let palette = theme
        let fontSize = transcriptFontSize
        let htmlDocuments = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(
                    returning: texts.map {
                        TranscriptHTMLDocumentCache.shared.htmlDocument(
                            for: $0,
                            palette: palette,
                            fontSize: fontSize
                        )
                    }
                )
            }
        }

        guard !Task.isCancelled else {
            return
        }

        await TranscriptHTMLLayoutPreloader.shared.preload(
            htmlDocuments: htmlDocuments,
            baseURL: TranscriptRichTextRenderer.baseURL,
            width: renderWidth
        )
    }

    @MainActor
    private func ensureSessionSummary(for session: Session, using loadedMessages: [Message]) async {
        let activeSession = resolvedSession(for: session)
        guard activeSession.needsSummaryRefresh else {
            isGeneratingSummary = false
            return
        }

        do {
            let generatedSummary = try await store.ensureSummary(
                for: activeSession,
                conversation: loadedMessages
            )
            guard !Task.isCancelled, isStillShowing(session: activeSession) else {
                return
            }

            summaryText = generatedSummary
            summaryErrorMessage = nil
        } catch {
            guard !Task.isCancelled, isStillShowing(session: activeSession) else {
                return
            }

            if summaryText == nil {
                summaryErrorMessage = error.localizedDescription
            }
        }

        isGeneratingSummary = false
    }

    private func resumeSession() {
        let command = SessionResumeLauncher.resumeCommand(for: currentSession)
        let copiedToClipboard = SessionResumeLauncher.copyToPasteboard(command)
        resumeCommandPresentation = ResumeCommandPresentation(
            command: command,
            copiedToClipboard: copiedToClipboard
        )
    }

    @MainActor
    private func autoNameCurrentSessionIfNeeded(_ session: Session) async {
        let activeSession = resolvedSession(for: session)
        guard !activeSession.hasExplicitTitle else {
            return
        }

        isGeneratingTitle = true
        defer { isGeneratingTitle = false }

        do {
            _ = try await store.autoNameSessionIfNeeded(activeSession)
        } catch {
            // Automatic naming should stay silent; manual AI rename surfaces errors.
        }
    }

    private func manuallyGenerateTitle() {
        Task { @MainActor in
            isGeneratingTitle = true
            defer { isGeneratingTitle = false }

            do {
                _ = try await store.generateModelTitle(for: currentSession, force: true)
            } catch {
                renameErrorMessage = error.localizedDescription
            }
        }
    }

    private func manuallyRegenerateSummary() {
        Task { @MainActor in
            isGeneratingSummary = true
            summaryErrorMessage = nil
            defer { isGeneratingSummary = false }

            do {
                let generatedSummary = try await store.generateSummary(
                    for: currentSession,
                    conversation: messages,
                    force: true
                )
                summaryText = generatedSummary
            } catch {
                summaryErrorMessage = error.localizedDescription
            }
        }
    }

    private func presentQuestionComposer() {
        showQuestionComposer = true
        questionErrorMessage = nil

        DispatchQueue.main.async {
            isQuestionFieldFocused = true
        }
    }

    private func askQuestionAboutSession() {
        let trimmedQuestion = sessionQuestionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuestion.isEmpty else {
            questionErrorMessage = SessionQuestionAnswerError.emptyQuestion.localizedDescription
            showQuestionComposer = true
            isQuestionFieldFocused = true
            return
        }

        Task { @MainActor in
            isAnsweringQuestion = true
            showQuestionComposer = true
            questionErrorMessage = nil
            defer { isAnsweringQuestion = false }

            do {
                let answer = try await store.answerQuestion(
                    for: currentSession,
                    conversation: messages,
                    question: trimmedQuestion
                )
                questionAnswerText = answer
                if answer == nil {
                    questionErrorMessage = "The transcript excerpt did not contain enough information to answer that."
                }
            } catch {
                questionErrorMessage = error.localizedDescription
            }
        }
    }

    private func clearQuestionComposer() {
        sessionQuestionDraft = ""
        questionAnswerText = nil
        questionErrorMessage = nil
        showQuestionComposer = false
    }

    private func togglePin() {
        store.togglePinnedState(for: currentSession)
    }

    private func moveSessionToRecycleBin() {
        do {
            try store.moveSessionToRecycleBin(currentSession)
        } catch {
            deleteErrorMessage = error.localizedDescription
        }
    }

    private var titleColor: Color {
        theme.sessionTitleColor(for: currentSession.titleSource)
    }

    private var shouldShowQuestionSection: Bool {
        showQuestionComposer || questionAnswerText != nil || questionErrorMessage != nil || isAnsweringQuestion
    }

    @ViewBuilder
    private var questionSection: some View {
        if shouldShowQuestionSection {
            VStack(alignment: .leading, spacing: 8) {
                Text("Ask Session")
                    .font(.system(size: detailFontSize(12, minimum: 10, maximum: 18), weight: .medium))
                    .foregroundStyle(theme.secondaryText)

                HStack(alignment: .top, spacing: 10) {
                    TextField("Ask Apple Intelligence about this session…", text: $sessionQuestionDraft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: detailFontSize(15, minimum: 12, maximum: 22)))
                        .foregroundStyle(theme.primaryText)
                        .focused($isQuestionFieldFocused)
                        .lineLimit(1...4)
                        .onSubmit(askQuestionAboutSession)

                    Button(isAnsweringQuestion ? "Asking…" : "Ask") {
                        askQuestionAboutSession()
                    }
                    .buttonStyle(.plain)
                    .claudeButtonFootprint(minWidth: 54)
                    .disabled(isLoading || isAnsweringQuestion || sessionQuestionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Clear") {
                        clearQuestionComposer()
                    }
                    .buttonStyle(.plain)
                    .claudeButtonFootprint(minWidth: 54)
                    .disabled(isAnsweringQuestion && questionAnswerText == nil)
                }
                .font(.system(size: detailFontSize(13, minimum: 11, maximum: 18), weight: .medium))

                if let questionAnswerText {
                    ClaudeJustifiedText(
                        text: questionAnswerText,
                        fontSize: detailFontSize(15, minimum: 12, maximum: 22),
                        textColor: NSColor(theme.primaryText),
                        lineSpacing: detailFontSize(3, minimum: 3, maximum: 5)
                    )
                } else if isAnsweringQuestion {
                    summaryStatusRow("Thinking…")
                } else if let questionErrorMessage {
                    ClaudeJustifiedText(
                        text: questionErrorMessage,
                        fontSize: detailFontSize(12, minimum: 10, maximum: 18),
                        textColor: NSColor(theme.secondaryText),
                        lineSpacing: detailFontSize(3, minimum: 3, maximum: 5)
                    )
                }
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var summaryBulletItems: [String] {
        let items = Session.summaryBulletItems(from: summaryText)
        let resolvedItems = items.isEmpty ? [summaryText].compactMap { $0 } : items
        return Array(resolvedItems.prefix(3))
    }

    private var deleteErrorIsPresented: Binding<Bool> {
        Binding(
            get: { deleteErrorMessage != nil },
            set: { if !$0 { deleteErrorMessage = nil } }
        )
    }

    private var renameErrorIsPresented: Binding<Bool> {
        Binding(
            get: { renameErrorMessage != nil },
            set: { if !$0 { renameErrorMessage = nil } }
        )
    }

    private var userPromptIDs: [UUID] {
        annotatedMessageCache
            .filter { $0.message.role == "user" }
            .map(\.id)
    }

    private func transcriptNavigationButtons(proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 6) {
            Button { jumpToPreviousUserPrompt(proxy: proxy) } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(theme.primaryText.opacity(0.8))
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .help("Previous user prompt")

            Button { jumpToNextUserPrompt(proxy: proxy) } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(theme.primaryText.opacity(0.8))
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .help("Next user prompt")

            Button { jumpToEnd(proxy: proxy) } label: {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(theme.primaryText.opacity(0.8))
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .help("Jump to end")
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.panelHighlight.opacity(0.85))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(theme.subtleBorder.opacity(0.6), lineWidth: 1)
        }
    }

    private func jumpToPreviousUserPrompt(proxy: ScrollViewProxy) {
        let ids = userPromptIDs
        guard !ids.isEmpty else { return }
        currentUserPromptNavIndex = max(0, currentUserPromptNavIndex - 1)
        withAnimation {
            proxy.scrollTo(ids[currentUserPromptNavIndex], anchor: .top)
        }
    }

    private func jumpToNextUserPrompt(proxy: ScrollViewProxy) {
        let ids = userPromptIDs
        guard !ids.isEmpty else { return }
        currentUserPromptNavIndex = min(ids.count - 1, currentUserPromptNavIndex + 1)
        withAnimation {
            proxy.scrollTo(ids[currentUserPromptNavIndex], anchor: .top)
        }
    }

    private func jumpToEnd(proxy: ScrollViewProxy) {
        let ids = userPromptIDs
        guard !ids.isEmpty else { return }
        // Jump to the last user prompt — this is the practical "end" of meaningful content
        currentUserPromptNavIndex = ids.count - 1
        withAnimation {
            proxy.scrollTo(ids[currentUserPromptNavIndex], anchor: .top)
        }
    }

    private static func conversationKey(for session: Session) -> String {
        "\(session.sessionId)|\(session.filePath)"
    }

    @MainActor
    private func isStillShowingConversation(key: String) -> Bool {
        Self.conversationKey(for: currentSession) == key
    }

    @MainActor
    private func isStillShowing(session: Session) -> Bool {
        isStillShowingConversation(key: Self.conversationKey(for: session))
    }

    @MainActor
    private func resolvedSession(for session: Session) -> Session {
        store.sessions.first(where: {
            $0.id == session.id || ($0.sessionId == session.sessionId && $0.filePath == session.filePath)
        }) ?? session
    }

    private func setHoveredHeaderAction(_ action: ConversationHeaderAction, isHovering: Bool) {
        withAnimation(.easeInOut(duration: 0.18)) {
            if isHovering {
                hoveredHeaderAction = action
            } else if hoveredHeaderAction == action {
                hoveredHeaderAction = nil
            }
        }
    }

    private func headerActionTitle(for action: ConversationHeaderAction) -> String {
        switch action {
        case .ai:
            return "AI"
        case .expandAll:
            return ""
        case .resume:
            return "Resume"
        case .pin:
            return store.isPinned(currentSession) ? "Unpin" : "Pin"
        case .delete:
            return "Delete"
        }
    }

    @ViewBuilder
    private func headerHoverLabelSlot(for action: ConversationHeaderAction) -> some View {
        Text(hoveredHeaderAction == action ? headerActionTitle(for: action) : "")
            .font(.system(size: detailFontSize(11, minimum: 10, maximum: 16), weight: .semibold))
            .foregroundStyle(theme.secondaryText)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(width: 44)
            .opacity(hoveredHeaderAction == action ? 1 : 0)
            .animation(.easeInOut(duration: 0.18), value: hoveredHeaderAction)
    }

    private func beginTitleEditing() {
        isEditingTitle = true
        titleDraft = renameTargets.first(where: \.hasExplicitTitle)?.displayName ?? currentSession.displayName ?? ""
        isTitleFieldFocused = true
    }

    private func commitTitleEdit() {
        let trimmedTitle = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        guard isEditingTitle else {
            return
        }

        guard !trimmedTitle.isEmpty else {
            renameErrorMessage = SessionTitleEditError.emptyTitle.localizedDescription
            isTitleFieldFocused = true
            return
        }

        do {
            try store.renameSessions(renameTargets, to: trimmedTitle)
            isEditingTitle = false
            isTitleFieldFocused = false
        } catch {
            renameErrorMessage = error.localizedDescription
            isTitleFieldFocused = true
        }
    }


    private func isToolUseExpanded(messageID: UUID, blockIndex: Int) -> Bool {
        true
    }

    // MARK: - Tool run summarization

    private func toolRunCacheKey(toolUses: [ToolUse], session: Session) -> String {
        ToolCallRunSummaryInput(
            precedingContext: nil,
            followingContext: nil,
            toolCalls: toolUses
        ).cacheKey(for: session)
    }

    private func generateMessageSummaries(for annotatedMessages: [AnnotatedMessage]) {
        messageSummaryTask?.cancel()

        let assistantMessages = annotatedMessages.filter {
            $0.message.role == "assistant" && $0.message.hasTextBlocks
        }
        guard !assistantMessages.isEmpty else { return }

        let sessionPath = currentSession.filePath
        let cache = AssistantMessageSummaryCache.shared

        // First pass: load all cached summaries immediately
        for item in assistantMessages {
            let textContent = item.message.textContent
            guard !textContent.isEmpty else { continue }
            let cacheKey = AssistantMessageSummaryCache.cacheKey(
                sessionFilePath: sessionPath, textContent: textContent
            )
            if let cached = cache.summary(for: cacheKey) {
                messageSummaries[item.id] = cached
            }
        }

        // Second pass: generate missing summaries asynchronously
        guard AssistantMessageSummarizer.isAvailable() else { return }

        messageSummaryTask = Task { @MainActor in
            for item in assistantMessages {
                guard !Task.isCancelled else { return }
                guard messageSummaries[item.id] == nil else { continue }

                let textContent = item.message.textContent
                guard !textContent.isEmpty else { continue }

                let cacheKey = AssistantMessageSummaryCache.cacheKey(
                    sessionFilePath: sessionPath, textContent: textContent
                )

                if let summary = await AssistantMessageSummarizer.summarize(textContent) {
                    guard !Task.isCancelled else { return }
                    messageSummaries[item.id] = summary
                    cache.store(summary: summary, for: cacheKey)
                }
            }
        }
    }

    private func loadToolRunSummariesIfNeeded(messages: [Message]) {
        toolRunSummaryTask?.cancel()
        let session = currentSession

        toolRunSummaryTask = Task { @MainActor in
            let generator = AppleIntelligenceToolCallRunSummaryGenerator()
            do {
                try generator.validateAvailability()
            } catch {
                return
            }

            for message in messages where message.role == "assistant" {
                guard !Task.isCancelled else { return }
                for run in consecutiveToolRuns(in: message) {
                    guard !Task.isCancelled else { return }
                    let key = toolRunCacheKey(toolUses: run.toolUses, session: session)
                    guard toolRunSummaries[key] == nil else { continue }

                    loadingToolRunSummaryIDs.insert(key)
                    let input = buildToolRunInput(
                        toolUses: run.toolUses,
                        startBlockIndex: run.startIndex,
                        message: message,
                        allMessages: messages
                    )
                    if let summary = try? await generator.generateSummary(for: session, input: input) {
                        toolRunSummaries[key] = summary
                    }
                    loadingToolRunSummaryIDs.remove(key)
                }
            }
        }
    }

    private func consecutiveToolRuns(in message: Message) -> [(toolUses: [ToolUse], startIndex: Int)] {
        var runs: [(toolUses: [ToolUse], startIndex: Int)] = []
        var current: [ToolUse] = []
        var currentStart = 0

        for (index, block) in message.contentBlocks.enumerated() {
            if case .toolUse(let t) = block {
                if current.isEmpty { currentStart = index }
                current.append(t)
            } else if !current.isEmpty {
                runs.append((toolUses: current, startIndex: currentStart))
                current = []
            }
        }
        if !current.isEmpty { runs.append((toolUses: current, startIndex: currentStart)) }
        return runs
    }

    private func buildToolRunInput(
        toolUses: [ToolUse],
        startBlockIndex: Int,
        message: Message,
        allMessages: [Message]
    ) -> ToolCallRunSummaryInput {
        let blocks = message.contentBlocks
        let endBlockIndex = startBlockIndex + toolUses.count

        let precedingInMessage = blocks[0..<startBlockIndex]
            .compactMap { if case .text(let t) = $0 { return t } else { return nil } }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let followingInMessage = endBlockIndex < blocks.count
            ? blocks[endBlockIndex...]
                .compactMap { if case .text(let t) = $0 { return t } else { return nil } }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            : ""

        let msgIdx = allMessages.firstIndex(where: { $0.id == message.id })

        let preceding: String?
        if !precedingInMessage.isEmpty {
            preceding = precedingInMessage
        } else if let idx = msgIdx, idx > 0 {
            let prev = allMessages[idx - 1].textContent
            preceding = prev.isEmpty ? nil : prev
        } else {
            preceding = nil
        }

        let following: String?
        if !followingInMessage.isEmpty {
            following = followingInMessage
        } else if let idx = msgIdx, idx < allMessages.count - 1 {
            let next = allMessages[idx + 1].textContent
            following = next.isEmpty ? nil : next
        } else {
            following = nil
        }

        return ToolCallRunSummaryInput(
            precedingContext: preceding,
            followingContext: following,
            toolCalls: toolUses
        )
    }

    private func summaryStatusRow(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(theme.accent)

            Text(text)
                .font(.system(size: detailFontSize(12, minimum: 10, maximum: 18), design: .monospaced))
                .foregroundStyle(theme.secondaryText)
        }
    }

    private func detailFontSize(_ base: CGFloat, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        let scaled = base * CGFloat(detailFontScale)
        return Swift.min(Swift.max(scaled, minimum), maximum)
    }
}

private enum ConversationHeaderAction: Hashable {
    case ai
    case expandAll
    case resume
    case pin
    case delete
}

private struct ConversationToolbarActionLabel<Icon: View>: View {
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.claudeDetailFontScale) private var detailFontScale

    let title: String
    let textTint: Color
    let isExpanded: Bool
    var isEnabled = true
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        HStack(spacing: isExpanded ? 8 : 0) {
            icon()
                .frame(width: 14, height: 14, alignment: .center)

            if isExpanded {
                Text(title)
                    .font(.system(size: scaledSize(12, minimum: 11, maximum: 17), weight: .semibold))
                    .foregroundStyle(isEnabled ? textTint : theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .allowsTightening(true)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, isExpanded ? 10 : 7)
        .claudeButtonFootprint(minWidth: 44, height: 28, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(.snappy(duration: 0.18), value: isExpanded)
    }

    private func scaledSize(_ base: CGFloat, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        let scaled = base * CGFloat(detailFontScale)
        return Swift.min(Swift.max(scaled, minimum), maximum)
    }
}

enum SessionResumeLauncher {
    static func resumeCommand(
        for session: Session,
        claudeExecutablePath: String? = nil,
        resolvedClaudeExecutablePath: @autoclosure () -> String? = SessionResumeLauncher.resolvedClaudeExecutablePath()
    ) -> String {
        let executablePath: String
        switch session.agent {
        case .claude:
            executablePath = claudeExecutablePath ?? resolvedClaudeExecutablePath() ?? session.agent.resumeBinaryName
        case .codex, .openclaw:
            executablePath = session.agent.resumeBinaryName
        }
        return shellCommand(for: session, executablePath: executablePath)
    }

    @discardableResult
    static func copyToPasteboard(_ command: String, pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(command, forType: .string)
    }

    static func shellCommand(for session: Session, executablePath: String) -> String {
        let workingDirectory = (session.projectPath as NSString).expandingTildeInPath
        return "cd \(shellQuoted(workingDirectory)) && \(shellQuoted(executablePath)) \(session.agent.resumeFlag) \(shellQuoted(session.sessionId))"
    }

    static func shellCommand(for session: Session, claudeExecutablePath: String) -> String {
        shellCommand(for: session, executablePath: claudeExecutablePath)
    }

    static func resolvedClaudeExecutablePath(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectoryPath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        fileManager: FileManager = .default
    ) -> String? {
        let candidatePaths = [
            environment["CLAUDE_PATH"],
            "\(homeDirectoryPath)/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "/usr/bin/claude"
        ].compactMap { $0 }

        for path in candidatePaths where fileManager.isExecutableFile(atPath: path) {
            return path
        }

        let pathDirectories = environment["PATH"]?
            .split(separator: ":")
            .map(String.init) ?? []

        for directory in pathDirectories {
            let candidate = (directory as NSString).appendingPathComponent("claude")
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        return nil
    }
    private static func shellQuoted(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}

private struct ResumeCommandPresentation: Identifiable {
    let id = UUID()
    let command: String
    let copiedToClipboard: Bool
}

private struct ResumeCommandSheet: View {
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.dismiss) private var dismiss

    private let footerButtonWidth: CGFloat = 80

    let presentation: ResumeCommandPresentation
    @State private var copiedToClipboard: Bool

    init(presentation: ResumeCommandPresentation) {
        self.presentation = presentation
        _copiedToClipboard = State(initialValue: presentation.copiedToClipboard)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Resume Command")
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                    .foregroundStyle(theme.primaryText)

                ClaudeJustifiedText(
                    text: "Copy and run this in Terminal to resume the session.",
                    fontSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize,
                    textColor: NSColor(theme.secondaryText),
                    lineSpacing: 3
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ScrollView {
                Text(presentation.command)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(theme.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(14)
            }
            .frame(minHeight: 120)
            .claudePanel(cornerRadius: 12)

            HStack {
                if copiedToClipboard {
                    Text("Copied to clipboard.")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(theme.accent)
                } else {
                    Text("Select or copy the command.")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                }

                Spacer()

                Button("Copy") {
                    copiedToClipboard = SessionResumeLauncher.copyToPasteboard(presentation.command)
                }
                .buttonStyle(.plain)
                .claudeButtonFootprint(width: footerButtonWidth)

                Button("Close") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .claudeButtonFootprint(width: footerButtonWidth)
                .keyboardShortcut(.defaultAction)
            }
            .font(.system(.body, design: .monospaced))
        }
        .padding(18)
        .frame(width: 640)
        .background(theme.backgroundMiddleValue.color)
    }
}

