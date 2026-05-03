import OSLog
import SwiftUI

@MainActor
final class SessionBrowserModel: ObservableObject {
    private static let performanceLogger = Logger(
        subsystem: "com.theo.ClaudeSessions",
        category: "BrowserPerformance"
    )

    @Published private(set) var scopeSummary: SessionScopeSummary = .empty
    @Published private(set) var browserState: SessionBrowserState = .empty
    @Published private(set) var revision = 0

    private var transcriptSearchTask: Task<Void, Never>?
    private var activeSearchRequestID = UUID()

    deinit {
        transcriptSearchTask?.cancel()
    }

    func update(
        sessions: [Session],
        selectedProject: String?,
        searchText: String,
        titleFilter: SessionTitleFilter,
        store: SessionStore
    ) {
        transcriptSearchTask?.cancel()

        let scopedSessions = selectedProject.map { project in
            sessions.filter { $0.projectPath == project }
        } ?? sessions
        let filteredScopedSessions = scopedSessions.filter { titleFilter.includes($0) }
        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        activeSearchRequestID = UUID()

        guard !trimmedQuery.isEmpty else {
            publish(
                selectedProject: selectedProject,
                scopedSessions: scopedSessions,
                filteredScopedSessions: filteredScopedSessions,
                visibleSessions: filteredScopedSessions
            )
            return
        }

        let metadataSearchStart = CFAbsoluteTimeGetCurrent()
        let metadataMatches = filteredScopedSessions.filter {
            SessionScopeSummaryBuilder.matchesMetadataSearch($0, query: trimmedQuery)
        }
        publish(
            selectedProject: selectedProject,
            scopedSessions: scopedSessions,
            filteredScopedSessions: filteredScopedSessions,
            visibleSessions: metadataMatches
        )
        Self.performanceLogger.debug(
            "browser_metadata_search query_length=\(trimmedQuery.count) scope_count=\(filteredScopedSessions.count) visible_count=\(metadataMatches.count) elapsed_ms=\(((CFAbsoluteTimeGetCurrent() - metadataSearchStart) * 1000), format: .fixed(precision: 2))"
        )

        let normalizedQuery = Session.normalizedSearchText(trimmedQuery)
        let requestID = UUID()
        activeSearchRequestID = requestID
        transcriptSearchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else {
                return
            }

            let transcriptSearchStart = CFAbsoluteTimeGetCurrent()
            let transcriptMatches = await store.transcriptSearchMatches(
                normalizedQuery: normalizedQuery,
                within: filteredScopedSessions
            )
            guard !Task.isCancelled, activeSearchRequestID == requestID else {
                return
            }

            let mergedVisibleSessions = filteredScopedSessions.filter { session in
                SessionScopeSummaryBuilder.matchesMetadataSearch(session, query: trimmedQuery)
                    || transcriptMatches.contains(session.filePath)
            }
            publish(
                selectedProject: selectedProject,
                scopedSessions: scopedSessions,
                filteredScopedSessions: filteredScopedSessions,
                visibleSessions: mergedVisibleSessions
            )
            Self.performanceLogger.debug(
                "browser_full_search query_length=\(trimmedQuery.count) scope_count=\(filteredScopedSessions.count) visible_count=\(mergedVisibleSessions.count) elapsed_ms=\(((CFAbsoluteTimeGetCurrent() - transcriptSearchStart) * 1000), format: .fixed(precision: 2))"
            )
        }
    }

    private func publish(
        selectedProject: String?,
        scopedSessions: [Session],
        filteredScopedSessions: [Session],
        visibleSessions: [Session]
    ) {
        let summary = SessionScopeSummary(
            selectedProject: selectedProject,
            scopeTitle: selectedProject ?? "All Projects",
            scopedSessions: scopedSessions,
            filteredScopedSessions: filteredScopedSessions,
            visibleSessions: visibleSessions
        )
        scopeSummary = summary
        browserState = SessionBrowserStateBuilder.build(from: summary)
        revision &+= 1
    }
}

struct ContentView: View {
    @EnvironmentObject var store: SessionStore
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.claudeWindowChromeMetrics) private var chrome
    @State private var selectedProject: String?
    @State private var selectedItem: SessionListSelection?
    @State private var searchText = ""
    @StateObject private var browserModel = SessionBrowserModel()
    @AppStorage("sessionTitleFilter") private var titleFilterRawValue = SessionTitleFilter.all.rawValue
    @AppStorage("librarySidebarIsVisible") private var isSidebarVisible = true
    @AppStorage("selectedAgent") private var selectedAgentRaw: String = Agent.claude.rawValue

    private var selectedAgent: Agent {
        Agent(rawValue: selectedAgentRaw) ?? .claude
    }
    @AppStorage("librarySidebarMeasuredWidth") private var sidebarMeasuredWidth = 290.0
    @AppStorage("sessionBrowserMeasuredWidth") private var browserMeasuredWidth = 390.0
    @State private var sidebarDragStartWidth: CGFloat?
    @State private var browserDragStartWidth: CGFloat?

    private let sidebarAnimation = Animation.spring(response: 0.28, dampingFraction: 0.86, blendDuration: 0.08)
    private let sidebarMinimumWidth: CGFloat = 260
    private let sidebarMaximumWidth: CGFloat = 360
    private let browserMinimumWidth: CGFloat = 320
    private let detailMinimumWidth: CGFloat = 440
    private let splitDividerWidth: CGFloat = 6

    private var titleFilter: SessionTitleFilter {
        get { SessionTitleFilter(rawValue: titleFilterRawValue) ?? .all }
        nonmutating set { titleFilterRawValue = newValue.rawValue }
    }

    private var titleFilterBinding: Binding<SessionTitleFilter> {
        Binding(
            get: { titleFilter },
            set: { titleFilter = $0 }
        )
    }

    private var resolvedSidebarWidth: CGFloat {
        clampSidebarWidth(CGFloat(sidebarMeasuredWidth))
    }

    var body: some View {
        GeometryReader { proxy in
            let sidebarReservation = isSidebarVisible
                ? resolvedSidebarWidth + splitDividerWidth
                : 0
            let availableMainWidth = max(0, proxy.size.width - sidebarReservation)
            let browserWidth = clampedBrowserWidth(for: availableMainWidth)
            let sidebarHeight = max(0, proxy.size.height)

            ZStack(alignment: .topLeading) {
                ClaudeBackdrop()

                mainContent(browserWidth: browserWidth, totalWidth: availableMainWidth)
                    .padding(.leading, sidebarReservation)

                sidebarSlot(height: sidebarHeight)
                    .zIndex(1)

                // Sidebar toggle in title bar, right of traffic lights
                titleBarSidebarToggle
                    .zIndex(2)
            }
            .animation(sidebarAnimation, value: isSidebarVisible)
        }
        .ignoresSafeArea(.container, edges: .top)
        .tint(theme.accent)
        .foregroundStyle(theme.primaryText)
        .onAppear {
            store.startAutomaticRescanMonitoringIfNeeded()
            if store.sessions.isEmpty {
                store.loadSessions()
            }
            refreshBrowserSnapshot()
        }
        .onChange(of: store.sessions) { _ in
            refreshBrowserSnapshot()
        }
        .onChange(of: selectedProject) { _ in
            refreshBrowserSnapshot()
        }
        .onChange(of: searchText) { _ in
            refreshBrowserSnapshot()
        }
        .onChange(of: titleFilterRawValue) { _ in
            refreshBrowserSnapshot()
        }
        .onChange(of: selectedAgentRaw) { _ in
            selectedProject = nil
            selectedItem = nil
            refreshBrowserSnapshot()
        }
        .onChange(of: browserModel.revision) { _ in
            synchronizeSelections()
        }
    }

    private func mainContent(browserWidth: CGFloat, totalWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            SessionListView(
                scopeSummary: browserModel.scopeSummary,
                browserState: browserModel.browserState,
                searchText: $searchText,
                titleFilter: titleFilterBinding,
                selectedItem: $selectedItem,
                toggleSidebar: toggleSidebarVisibility
            )
            .frame(width: browserWidth, alignment: .leading)

            browserDetailDivider(totalWidth: totalWidth)

            detailPane
                .frame(minWidth: detailMinimumWidth, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
                .claudePanelSurface(.detail)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func sidebarSlot(height: CGFloat) -> some View {
        sidebarOverlay(height: height)
            .offset(x: isSidebarVisible ? 0 : -(resolvedSidebarWidth + splitDividerWidth))
            .opacity(isSidebarVisible ? 1 : 0)
            .allowsHitTesting(isSidebarVisible)
            .frame(width: resolvedSidebarWidth + splitDividerWidth, height: height, alignment: .topLeading)
    }

    private func sidebarOverlay(height: CGFloat) -> some View {
        ZStack(alignment: .trailing) {
            ProjectSidebar(
                selectedProject: $selectedProject,
                scopeSummary: browserModel.scopeSummary,
                toggleSidebar: toggleSidebarVisibility
            )
            .frame(width: resolvedSidebarWidth, height: height, alignment: .topLeading)
            .background {
                Rectangle()
                    .fill(.regularMaterial)
                    .overlay(theme.backgroundBase.opacity(0.06))
            }
            .shadow(color: .clear, radius: 0)

            dividerHandle(
                onChanged: { translation in
                    let anchorWidth = sidebarDragStartWidth ?? resolvedSidebarWidth
                    if sidebarDragStartWidth == nil {
                        sidebarDragStartWidth = anchorWidth
                    }

                    sidebarMeasuredWidth = Double(clampSidebarWidth(anchorWidth + translation))
                },
                onEnded: {
                    sidebarDragStartWidth = nil
                },
                showsLine: true
            )
        }
        .frame(width: resolvedSidebarWidth + splitDividerWidth, height: height, alignment: .topLeading)
    }

    private func browserDetailDivider(totalWidth: CGFloat) -> some View {
        dividerHandle(
            onChanged: { translation in
                let anchorWidth = browserDragStartWidth ?? clampedBrowserWidth(for: totalWidth)
                if browserDragStartWidth == nil {
                    browserDragStartWidth = anchorWidth
                }

                browserMeasuredWidth = Double(
                    clampBrowserWidth(anchorWidth + translation, totalWidth: totalWidth)
                )
            },
            onEnded: {
                browserDragStartWidth = nil
            }
        )
    }

    private func dividerHandle(
        onChanged: @escaping (CGFloat) -> Void,
        onEnded: @escaping () -> Void,
        showsLine: Bool = true
    ) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.clear)

            if showsLine {
                Rectangle()
                    .fill(theme.subtleBorder.opacity(0.85))
                    .frame(width: 1)
            }
        }
        .frame(width: splitDividerWidth)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { isHovering in
            if isHovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    onChanged(value.translation.width)
                }
                .onEnded { _ in
                    onEnded()
                }
        )
    }

    private func synchronizeSelections() {
        if let selectedProject, store.projects[selectedProject] == nil {
            self.selectedProject = nil
            return
        }

        selectedItem = SessionListSelectionResolver.resolve(
            currentSelection: selectedItem,
            browserState: browserModel.browserState
        )
    }

    private func refreshBrowserSnapshot() {
        browserModel.update(
            sessions: store.sessions.filter { $0.agent == selectedAgent },
            selectedProject: selectedProject,
            searchText: searchText,
            titleFilter: titleFilter,
            store: store
        )
    }

    private var titleBarSidebarToggle: some View {
        Button(action: toggleSidebarVisibility) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.primaryText.opacity(0.7))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isSidebarVisible ? "Hide sidebar" : "Show sidebar")
        .padding(.leading, chrome.trafficLightClearanceLeading + 4)
        .padding(.top, 9)
        .background(
            GeometryReader { geo in
                Color.clear.onAppear {
                    TitleBarDragView.sidebarToggleExclusionRect = NSRect(
                        x: geo.frame(in: .global).origin.x,
                        y: geo.frame(in: .global).origin.y,
                        width: geo.frame(in: .global).width,
                        height: geo.frame(in: .global).height
                    )
                }
            }
        )
    }

    private func toggleSidebarVisibility() {
        withAnimation(sidebarAnimation) {
            isSidebarVisible.toggle()
        }
    }

    private func clampSidebarWidth(_ width: CGFloat) -> CGFloat {
        min(max(width, sidebarMinimumWidth), sidebarMaximumWidth)
    }

    private func clampedBrowserWidth(for totalWidth: CGFloat) -> CGFloat {
        clampBrowserWidth(CGFloat(browserMeasuredWidth), totalWidth: totalWidth)
    }

    private func clampBrowserWidth(_ width: CGFloat, totalWidth: CGFloat) -> CGFloat {
        let maximumBrowserWidth = max(
            browserMinimumWidth,
            totalWidth - detailMinimumWidth - splitDividerWidth
        )
        return min(max(width, browserMinimumWidth), maximumBrowserWidth)
    }

    @ViewBuilder
    private func detailView(for selectedItem: SessionListSelection) -> some View {
        switch selectedItem {
        case .group(let groupID):
            if let group = browserModel.browserState.groupsByID[groupID] {
                ConversationView(
                    session: group.defaultDetailSession,
                    sessionGroup: group
                )
            } else {
                detailFallbackView
            }
        case .session(let sessionKey):
            if let session = browserModel.browserState.session(for: sessionKey) {
                ConversationView(
                    session: session,
                    sessionGroup: browserModel.browserState.group(for: session)
                )
            } else {
                detailFallbackView
            }
        }
    }

    private var detailFallbackView: some View {
        DetailPlaceholder(
            iconName: "text.bubble.fill",
            title: "Select a session to view",
            subtitle: "Choose a session from the middle column to explore the full conversation.",
            progress: nil
        )
    }

    @ViewBuilder
    private var detailPane: some View {
        if let selectedItem {
            detailView(for: selectedItem)
        } else if store.isLoading {
            DetailPlaceholder(
                iconName: "clock.arrow.circlepath",
                title: store.scanProgress?.statusText ?? "Scanning Claude sessions",
                subtitle: store.scanProgress?.detailText
                    ?? "Your conversations will appear automatically when loading finishes.",
                progress: store.scanProgress
            )
        } else {
            DetailPlaceholder(
                iconName: store.sessions.isEmpty ? "tray.fill" : "text.bubble.fill",
                title: store.sessions.isEmpty ? "No sessions loaded" : "Select a session to view",
                subtitle: store.sessions.isEmpty
                    ? "No Claude sessions were found in `~/.claude/projects`."
                    : "Choose a session from the middle column to explore the full conversation.",
                progress: nil
            )
        }
    }
}

enum SessionListSelectionResolver {
    static func resolve(
        currentSelection: SessionListSelection?,
        browserState: SessionBrowserState
    ) -> SessionListSelection? {
        guard let currentSelection else {
            return browserState.visibleEntries.first?.selection
        }

        switch currentSelection {
        case .group(let groupID):
            if browserState.visibleGroupIDs.contains(groupID) {
                return currentSelection
            }
        case .session(let sessionKey):
            if browserState.visibleSessionKeys.contains(sessionKey) {
                return currentSelection
            }
        }

        return browserState.visibleEntries.first?.selection
    }
}

private struct SessionGroupDetailView: View {
    @EnvironmentObject var store: SessionStore
    @Environment(\.claudeThemePalette) private var theme
    @AppStorage(SessionCostVisibilityPreference.appStorageKey)
    private var showsSessionCosts = SessionCostVisibilityPreference.defaultValue

    let sessionGroup: SessionGroup
    let onSelectSession: (Session) -> Void

    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var renameErrorMessage: String?
    @FocusState private var isTitleFieldFocused: Bool

    private let statColumns = [GridItem(.adaptive(minimum: 104), spacing: 10)]

    var body: some View {
        VStack(spacing: 12) {
            groupOverviewPanel
            groupMembersPanel
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .padding(.top, 4)
        .frame(minWidth: 440)
        .alert("Unable to Rename Group", isPresented: renameErrorIsPresented) {
            Button("OK", role: .cancel) {
                renameErrorMessage = nil
            }
        } message: {
            Text(renameErrorMessage ?? "Unknown error")
        }
    }

    private var groupOverviewPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.accent)

                    if sessionGroup.hasUserProvidedTitle {
                        Image(systemName: "star.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(theme.userTitle)
                    }

                    groupTitleEditor
                }

                Text(sessionGroup.projectPath)
                    .font(.system(.subheadline, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)

                ClaudeJustifiedText(
                    text: "This group links continuation sessions. Renaming one member inside the app renames the whole group.",
                    fontSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize,
                    textColor: NSColor(theme.secondaryText),
                    lineSpacing: 3
                )
            }

            LazyVGrid(columns: statColumns, alignment: .leading, spacing: 10) {
                ClaudeStatPill(label: "Sessions", value: "\(sessionGroup.sessions.count)")
                ClaudeStatPill(label: "Latest", value: sessionGroup.formattedLastActivityDate, tint: theme.sessionTime)
                ClaudeStatPill(label: "Started", value: Session.formatDisplayDate(sessionGroup.earliestSession.timestamp))
                if showsSessionCosts {
                    ClaudeStatPill(
                        label: "Spend",
                        value: sessionGroup.totalCost.formatted(
                            .currency(code: "USD").precision(.fractionLength(2))
                        ),
                        tint: sessionGroup.totalCost > 0 ? theme.warm : theme.secondaryText
                    )
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var groupMembersPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("group members")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(theme.secondaryText)

                ForEach(sessionGroup.sessions, id: \.id) { session in
                    Button(action: { onSelectSession(session) }) {
                        GroupedSessionMemberRow(session: session, isPinned: store.isPinned(session))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var groupTitleEditor: some View {
        if isEditingTitle {
            TextField(Session.noTitlePlaceholder, text: $titleDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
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
            Text(sessionGroup.titleLabel)
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.sessionTitleColor(for: sessionGroup.titleSource))
                .lineLimit(1)
                .onTapGesture(count: 2, perform: beginTitleEditing)
                .help("Double-click to rename this session group")
        }
    }

    private var renameErrorIsPresented: Binding<Bool> {
        Binding(
            get: { renameErrorMessage != nil },
            set: { if !$0 { renameErrorMessage = nil } }
        )
    }

    private func beginTitleEditing() {
        isEditingTitle = true
        titleDraft = sessionGroup.sessions.first(where: \.hasExplicitTitle)?.displayName ?? ""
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
            try store.renameSessions(sessionGroup.sessions, to: trimmedTitle)
            isEditingTitle = false
            isTitleFieldFocused = false
        } catch {
            renameErrorMessage = error.localizedDescription
            isTitleFieldFocused = true
        }
    }
}

private struct GroupedSessionMemberRow: View {
    @Environment(\.claudeThemePalette) private var theme
    @AppStorage(SessionCostVisibilityPreference.appStorageKey)
    private var showsSessionCosts = SessionCostVisibilityPreference.defaultValue

    let session: Session
    let isPinned: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Label(session.formattedLastActivityDate, systemImage: "calendar")
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(theme.sessionTime)

                Text(session.modelDisplaySummary)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)

                if let accountSummary = session.claudeDesktopAccountCompactSummary {
                    Label(accountSummary, systemImage: "person.crop.circle")
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .foregroundStyle(theme.secondaryText.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 8)

                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }

                if showsSessionCosts {
                    Text(session.usage.formattedTotalCost)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(session.usage.totalCost > 0 ? theme.warm : theme.secondaryText)
                        .monospacedDigit()
                }
            }

            Text(session.titleLabel)
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .foregroundStyle(theme.sessionTitleColor(for: session.titleSource))
                .lineLimit(1)

            Text(session.preview)
                .font(.system(.body, design: .monospaced).weight(.medium))
                .lineLimit(2)
                .foregroundStyle(theme.primaryText)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.subtleBorder.opacity(0.85))
                .frame(height: 1)
        }
    }
}

private struct DetailPlaceholder: View {
    @Environment(\.claudeThemePalette) private var theme

    let iconName: String
    let title: String
    let subtitle: String
    let progress: SessionScanProgress?

    var body: some View {
        VStack {
            VStack(spacing: 16) {
                Image(systemName: iconName)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .frame(width: 56, height: 56)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(theme.accentSoft.opacity(0.35))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(theme.subtleBorder, lineWidth: 1)
                    )

                VStack(spacing: 6) {
                    Text(title)
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)

                    if let progress {
                        Group {
                            if let fractionCompleted = progress.fractionCompleted {
                                ProgressView(value: fractionCompleted)
                                    .tint(theme.accent)
                            } else {
                                ProgressView()
                                    .tint(theme.accent)
                            }
                        }
                        .frame(width: 220)
                        .padding(.top, 10)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 420)
            .claudePanel(highlighted: true, cornerRadius: 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
