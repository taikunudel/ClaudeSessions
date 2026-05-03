import SwiftUI

enum SessionTitleFilter: String, CaseIterable, Identifiable {
    case all
    case userNamedOnly

    var id: String { rawValue }

    var menuTitle: String {
        switch self {
        case .all:
            return "All Titles"
        case .userNamedOnly:
            return "Named by Me"
        }
    }

    var controlValueLabel: String {
        switch self {
        case .all:
            return "All"
        case .userNamedOnly:
            return "Mine"
        }
    }

    func includes(_ session: Session) -> Bool {
        switch self {
        case .all:
            return true
        case .userNamedOnly:
            return session.hasUserProvidedTitle
        }
    }
}

struct SessionScopeSummary: Equatable {
    let selectedProject: String?
    let scopeTitle: String
    let scopedSessions: [Session]
    let filteredScopedSessions: [Session]
    let visibleSessions: [Session]

    var isAllProjects: Bool {
        selectedProject == nil
    }

    var scopeCount: Int {
        scopedSessions.count
    }

    var visibleCount: Int {
        visibleSessions.count
    }

    var scopeLabel: String {
        isAllProjects ? "All Projects" : "Filtered"
    }

    var shortScopeTitle: String {
        guard !isAllProjects else {
            return "All Projects"
        }

        if scopeTitle == "~" {
            return "~"
        }

        let lastPathComponent = (scopeTitle as NSString).lastPathComponent
        return lastPathComponent.isEmpty ? scopeTitle : lastPathComponent
    }
}

extension SessionScopeSummary {
    static let empty = SessionScopeSummary(
        selectedProject: nil,
        scopeTitle: "All Projects",
        scopedSessions: [],
        filteredScopedSessions: [],
        visibleSessions: []
    )
}

enum SessionScopeSummaryBuilder {
    static func build(
        sessions: [Session],
        selectedProject: String?,
        searchText: String,
        titleFilter: SessionTitleFilter
    ) -> SessionScopeSummary {
        let scopedSessions = selectedProject.map { project in
            sessions.filter { $0.projectPath == project }
        } ?? sessions

        let titleFilteredSessions = scopedSessions.filter { titleFilter.includes($0) }

        let visibleSessions: [Session]
        if searchText.isEmpty {
            visibleSessions = titleFilteredSessions
        } else {
            let normalizedQuery = Session.normalizedSearchText(searchText)
            visibleSessions = titleFilteredSessions.filter {
                matchesSearch($0, query: searchText, normalizedQuery: normalizedQuery)
            }
        }

        return SessionScopeSummary(
            selectedProject: selectedProject,
            scopeTitle: selectedProject ?? "All Projects",
            scopedSessions: scopedSessions,
            filteredScopedSessions: titleFilteredSessions,
            visibleSessions: visibleSessions
        )
    }

    static func matchesSearch(_ session: Session, query: String, normalizedQuery: String) -> Bool {
        matchesMetadataSearch(session, query: query)
            || session.matchesTranscriptSearch(normalizedQuery: normalizedQuery)
    }

    static func matchesMetadataSearch(_ session: Session, query: String) -> Bool {
        (session.searchableTitleText?.localizedStandardContains(query) ?? false) ||
        session.preview.localizedStandardContains(query) ||
        session.modelDisplaySummary.localizedStandardContains(query) ||
        (session.claudeDesktopAccountSearchText?.localizedStandardContains(query) ?? false)
    }
}

struct SessionListSelectionKey: Hashable {
    let sessionId: String
    let filePath: String

    init(session: Session) {
        sessionId = session.sessionId
        filePath = session.filePath
    }
}

enum SessionListSelection: Hashable {
    case group(String)
    case session(SessionListSelectionKey)
}

struct SessionGroup: Identifiable, Hashable {
    let id: String
    let projectPath: String
    let slug: String
    let sessions: [Session]

    var defaultDetailSession: Session {
        latestSession
    }

    var latestSession: Session {
        sessions.max(by: { $0.lastActivityAt < $1.lastActivityAt }) ?? sessions[0]
    }

    var earliestSession: Session {
        sessions.min(by: { $0.timestamp < $1.timestamp }) ?? sessions[0]
    }

    var titleSource: SessionTitleSource {
        preferredTitleSession?.titleSource ?? .placeholder
    }

    var titleLabel: String {
        preferredTitleSession?.titleLabel ?? Session.noTitlePlaceholder
    }

    var hasUserProvidedTitle: Bool {
        sessions.contains(where: \.hasUserProvidedTitle)
    }

    var formattedLastActivityDate: String {
        Session.formatDisplayDate(latestSession.lastActivityAt)
    }

    var sessionCountLabel: String {
        "\(sessions.count) sessions"
    }

    var totalCost: Double {
        sessions.reduce(0) { $0 + $1.usage.totalCost }
    }

    private var preferredTitleSession: Session? {
        let orderedSessions = sessions.sorted { lhs, rhs in
            if lhs.lastActivityAt != rhs.lastActivityAt {
                return lhs.lastActivityAt > rhs.lastActivityAt
            }

            return lhs.timestamp > rhs.timestamp
        }

        return orderedSessions.first(where: { $0.titleSource == .userNamed })
            ?? orderedSessions.first(where: { $0.titleSource == .modelNamed })
            ?? orderedSessions.first(where: { $0.titleSource == .generated })
            ?? orderedSessions.first
    }
}

enum SessionBrowserEntry: Hashable, Identifiable {
    case group(SessionGroup)
    case session(Session, groupID: String?)

    var id: String {
        switch self {
        case .group(let group):
            return "group:\(group.id)"
        case .session(let session, _):
            return "session:\(session.sessionId)|\(session.filePath)"
        }
    }

    var selection: SessionListSelection {
        switch self {
        case .group(let group):
            return .group(group.id)
        case .session(let session, _):
            return .session(SessionListSelectionKey(session: session))
        }
    }
}

struct SessionBrowserState {
    let sessionGroups: [SessionGroup]
    let groupsByID: [String: SessionGroup]
    let sessionGroupByKey: [SessionListSelectionKey: SessionGroup]
    let visibleEntries: [SessionBrowserEntry]
    let visibleSessionKeys: Set<SessionListSelectionKey>
    let visibleGroupIDs: Set<String>
    let sessionsByKey: [SessionListSelectionKey: Session]

    func group(for session: Session) -> SessionGroup? {
        sessionGroupByKey[SessionListSelectionKey(session: session)]
    }

    func session(for key: SessionListSelectionKey) -> Session? {
        sessionsByKey[key]
    }
}

extension SessionBrowserState {
    static let empty = SessionBrowserState(
        sessionGroups: [],
        groupsByID: [:],
        sessionGroupByKey: [:],
        visibleEntries: [],
        visibleSessionKeys: [],
        visibleGroupIDs: [],
        sessionsByKey: [:]
    )
}

struct SessionListNumbering {
    let visibleEntryCount: Int
    let groupIndicesByID: [String: Int]
    let standaloneSessionIndicesByKey: [SessionListSelectionKey: Int]

    func index(for entry: SessionBrowserEntry) -> Int? {
        switch entry {
        case .group(let group):
            return groupIndicesByID[group.id]
        case .session(let session, let groupID):
            guard groupID == nil else {
                return nil
            }
            return standaloneSessionIndicesByKey[SessionListSelectionKey(session: session)]
        }
    }
}

enum SessionListNumberingBuilder {
    static func build(from entries: [SessionBrowserEntry]) -> SessionListNumbering {
        let topLevelEntries = entries.filter { entry in
            if case .session(_, let groupID) = entry, groupID != nil {
                return false
            }
            return true
        }

        let groupIndicesByID: [String: Int] = Dictionary(
            uniqueKeysWithValues: topLevelEntries.enumerated().compactMap { offset, entry in
                guard case .group(let group) = entry else {
                    return nil
                }
                return (group.id, offset + 1)
            }
        )

        let standaloneSessionIndicesByKey: [SessionListSelectionKey: Int] = Dictionary(
            uniqueKeysWithValues: topLevelEntries.enumerated().compactMap { offset, entry in
                guard case .session(let session, let groupID) = entry,
                      groupID == nil else {
                    return nil
                }
                return (SessionListSelectionKey(session: session), offset + 1)
            }
        )

        return SessionListNumbering(
            visibleEntryCount: topLevelEntries.count,
            groupIndicesByID: groupIndicesByID,
            standaloneSessionIndicesByKey: standaloneSessionIndicesByKey
        )
    }
}

enum SessionBrowserStateBuilder {
    static func build(from scopeSummary: SessionScopeSummary) -> SessionBrowserState {
        let sessionGroups = SessionGroupBuilder.build(from: scopeSummary.filteredScopedSessions)
        let groupsByID = Dictionary(uniqueKeysWithValues: sessionGroups.map { ($0.id, $0) })
        let sessionGroupByKey = sessionGroups.reduce(into: [SessionListSelectionKey: SessionGroup]()) { partialResult, group in
            for session in group.sessions {
                partialResult[SessionListSelectionKey(session: session)] = group
            }
        }

        let visibleSessionKeys = Set(scopeSummary.visibleSessions.map { SessionListSelectionKey(session: $0) })
        let visibleEntries = buildVisibleEntries(
            visibleSessions: scopeSummary.visibleSessions,
            groupsByID: groupsByID,
            sessionGroupByKey: sessionGroupByKey,
            visibleSessionKeys: visibleSessionKeys
        )
        let visibleGroupIDs = Set(
            visibleEntries.compactMap { entry -> String? in
                guard case .group(let group) = entry else {
                    return nil
                }
                return group.id
            }
        )
        let sessionsByKey = Dictionary(
            uniqueKeysWithValues: scopeSummary.filteredScopedSessions.map { session in
                (SessionListSelectionKey(session: session), session)
            }
        )

        return SessionBrowserState(
            sessionGroups: sessionGroups,
            groupsByID: groupsByID,
            sessionGroupByKey: sessionGroupByKey,
            visibleEntries: visibleEntries,
            visibleSessionKeys: visibleSessionKeys,
            visibleGroupIDs: visibleGroupIDs,
            sessionsByKey: sessionsByKey
        )
    }

    static func buildVisibleEntries(
        visibleSessions: [Session],
        groupsByID: [String: SessionGroup],
        sessionGroupByKey: [SessionListSelectionKey: SessionGroup],
        visibleSessionKeys: Set<SessionListSelectionKey>
    ) -> [SessionBrowserEntry] {
        let visibleMembersByGroupID = groupsByID.reduce(into: [String: [Session]]()) { partialResult, element in
            partialResult[element.key] = element.value.sessions.filter {
                visibleSessionKeys.contains(SessionListSelectionKey(session: $0))
            }
        }

        var emittedGroupIDs = Set<String>()
        var entries: [SessionBrowserEntry] = []

        for session in visibleSessions {
            let sessionKey = SessionListSelectionKey(session: session)
            guard let sessionGroup = sessionGroupByKey[sessionKey],
                  let visibleMembers = visibleMembersByGroupID[sessionGroup.id],
                  visibleMembers.count > 1 else {
                entries.append(.session(session, groupID: nil))
                continue
            }

            if emittedGroupIDs.insert(sessionGroup.id).inserted {
                entries.append(.group(sessionGroup))
                entries.append(contentsOf: visibleMembers.map { .session($0, groupID: sessionGroup.id) })
            }
        }

        return entries
    }
}

enum SessionGroupBuilder {
    static func build(from sessions: [Session]) -> [SessionGroup] {
        guard sessions.count > 1 else {
            return []
        }

        let orderByKey = Dictionary(uniqueKeysWithValues: sessions.enumerated().map { index, session in
            (SessionListSelectionKey(session: session), index)
        })
        let sessionIndicesByID = Dictionary(grouping: sessions.enumerated(), by: { $0.element.sessionId })
            .mapValues { matches in
                matches.map(\.offset)
            }
        var disjointSet = SessionDisjointSet(count: sessions.count)

        for (index, session) in sessions.enumerated() {
            if let continuedFromSessionID = session.continuedFromSessionID,
               let relatedIndices = sessionIndicesByID[continuedFromSessionID] {
                for relatedIndex in relatedIndices {
                    disjointSet.union(index, relatedIndex)
                }
            }
        }

        let duplicatedSlugBuckets = Dictionary(grouping: sessions.enumerated()) { element in
            element.element.groupingSlugKey
        }
        .compactMapValues { bucket in
            let validMembers = bucket.filter { $0.element.groupingSlugKey != nil }
            return validMembers.count > 1 ? validMembers : nil
        }

        for bucket in duplicatedSlugBuckets.values {
            guard let firstIndex = bucket.first?.offset else {
                continue
            }

            for member in bucket.dropFirst() {
                disjointSet.union(firstIndex, member.offset)
            }
        }

        let groupedIndices = Dictionary(grouping: sessions.indices) { disjointSet.find($0) }

        return groupedIndices.values.compactMap { indices in
            guard indices.count > 1 else {
                return nil
            }

            let groupedSessions = indices
                .map { sessions[$0] }
                .sorted {
                    (orderByKey[SessionListSelectionKey(session: $0)] ?? 0)
                        < (orderByKey[SessionListSelectionKey(session: $1)] ?? 0)
                }

            guard let firstSession = groupedSessions.first else {
                return nil
            }

            let id = groupedSessions
                .map { session in
                    "\(session.sessionId)|\(session.filePath)"
                }
                .sorted()
                .joined(separator: "|")

            return SessionGroup(
                id: id,
                projectPath: firstSession.projectPath,
                slug: firstSession.slug,
                sessions: groupedSessions
            )
        }
        .sorted {
            let lhsOrder = orderByKey[SessionListSelectionKey(session: $0.sessions[0])] ?? 0
            let rhsOrder = orderByKey[SessionListSelectionKey(session: $1.sessions[0])] ?? 0
            return lhsOrder < rhsOrder
        }
    }
}

private struct SessionDisjointSet {
    private var parents: [Int]

    init(count: Int) {
        parents = Array(0..<count)
    }

    mutating func find(_ value: Int) -> Int {
        if parents[value] == value {
            return value
        }

        parents[value] = find(parents[value])
        return parents[value]
    }

    mutating func union(_ lhs: Int, _ rhs: Int) {
        let lhsRoot = find(lhs)
        let rhsRoot = find(rhs)
        guard lhsRoot != rhsRoot else {
            return
        }

        if lhsRoot < rhsRoot {
            parents[rhsRoot] = lhsRoot
        } else {
            parents[lhsRoot] = rhsRoot
        }
    }
}

enum SessionGroupDisclosureState {
    static func reconcile(
        collapsedGroupIDs: Set<String>,
        initializedGroupIDs: Set<String>,
        visibleGroupIDs: Set<String>
    ) -> (collapsedGroupIDs: Set<String>, initializedGroupIDs: Set<String>) {
        let retainedCollapsedGroupIDs = collapsedGroupIDs.intersection(visibleGroupIDs)
        let retainedInitializedGroupIDs = initializedGroupIDs.intersection(visibleGroupIDs)
        let newlyVisibleGroupIDs = visibleGroupIDs.subtracting(retainedInitializedGroupIDs)

        return (
            collapsedGroupIDs: retainedCollapsedGroupIDs.union(newlyVisibleGroupIDs),
            initializedGroupIDs: retainedInitializedGroupIDs.union(newlyVisibleGroupIDs)
        )
    }
}

struct SessionListView: View {
    @EnvironmentObject var store: SessionStore
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.claudeWindowChromeMetrics) private var chrome
    let scopeSummary: SessionScopeSummary
    let browserState: SessionBrowserState
    @Binding var searchText: String
    @Binding var titleFilter: SessionTitleFilter
    @Binding var selectedItem: SessionListSelection?
    var toggleSidebar: (() -> Void)?
    @AppStorage("sessionRowPreviewLineCount") private var previewLineCount = SessionPreviewLineCount.defaultValue
    @AppStorage(SessionCostVisibilityPreference.appStorageKey)
    private var showsSessionCosts = SessionCostVisibilityPreference.defaultValue
    @State private var collapsedGroupIDs: Set<String> = []
    @State private var initializedGroupIDs: Set<String> = []

    private var visibleEntries: [SessionBrowserEntry] {
        browserState.visibleEntries.filter { entry in
            guard case .session(_, let groupID) = entry,
                  let groupID else {
                return true
            }

            return !collapsedGroupIDs.contains(groupID)
        }
    }

    private var visibleSessions: [Session] {
        scopeSummary.visibleSessions
    }

    private var browserSummaryText: String {
        let sessionLabel = scopeSummary.visibleCount == 1 ? "session" : "sessions"
        let baseSummary: String
        if scopeSummary.visibleCount == scopeSummary.scopeCount {
            baseSummary = "\(scopeSummary.visibleCount) \(sessionLabel) in view"
        } else {
            baseSummary = "\(scopeSummary.visibleCount) of \(scopeSummary.scopeCount) \(sessionLabel) shown"
        }

        let groupCount = browserState.sessionGroups.count
        guard groupCount > 0 else {
            return baseSummary
        }

        let groupLabel = groupCount == 1 ? "1 group" : "\(groupCount) groups"
        return "\(baseSummary) • \(groupLabel)"
    }

    var body: some View {
        VStack(spacing: 8) {
            browserHeaderPanel

            browserBodyPanel
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .frame(minWidth: 320)
        .claudePanelSurface(.browser)
        .onAppear {
            synchronizeGroupDisclosureState()
            synchronizeSelection()
        }
        .onChange(of: scopeSummary) { _ in
            synchronizeGroupDisclosureState()
            synchronizeSelection()
        }
    }

    private var sidebarToggleButton: some View {
        Button(action: { toggleSidebar?() }) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.primaryText)
                .frame(width: 16, height: 16)
                .claudeButtonFootprint(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Toggle sidebar")
    }

    private var browserHeaderPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 8) {
                    browserSearchField
                    browserControlRow
                }

                VStack(alignment: .leading, spacing: 10) {
                    browserSearchField
                    browserControlRow
                }
            }

            HStack(alignment: .center, spacing: 10) {
                Text(browserSummaryText)
                    .font(.system(.caption))
                    .foregroundStyle(theme.secondaryText)

                Spacer(minLength: 0)

                Text(searchText.isEmpty ? scopeSummary.shortScopeTitle : "Searching in \(scopeSummary.scopeTitle)")
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(theme.secondaryText.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, chrome.topBandHeight + chrome.panelHeaderTopPadding)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var browserBodyPanel: some View {
        if store.isLoading && visibleSessions.isEmpty {
            VStack(spacing: 14) {
                if let progress = store.scanProgress,
                   let fractionCompleted = progress.fractionCompleted {
                    ProgressView(value: fractionCompleted)
                        .tint(theme.accent)
                        .frame(width: 180)
                } else {
                    ProgressView()
                }

                Text(store.scanProgress?.statusText ?? "Loading sessions...")
                    .font(.system(.title3, weight: .semibold))
                Text(
                    store.scanProgress?.detailText
                        ?? "Scanning `~/.claude/projects` for conversations."
                )
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
        } else if visibleSessions.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: searchText.isEmpty ? "tray.fill" : "sparkle.magnifyingglass")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text(searchText.isEmpty ? "No sessions found" : "No matching sessions")
                    .font(.system(.title3, weight: .semibold))
                Text(
                    searchText.isEmpty
                        ? "No Claude session files were found for the current filter."
                        : "Try a different search term."
                )
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
        } else {
            let numbering = SessionListNumberingBuilder.build(from: browserState.visibleEntries)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(visibleEntries) { entry in
                        switch entry {
                        case .group(let group):
                            let groupSelection = SessionListSelection.group(group.id)

                            SessionGroupRow(
                                group: group,
                                entryIndex: numbering.index(for: entry),
                                visibleEntryCount: numbering.visibleEntryCount,
                                showsSessionCosts: showsSessionCosts,
                                isCollapsed: collapsedGroupIDs.contains(group.id),
                                isSelected: selectedItem == groupSelection,
                                onSelect: {
                                    selectedItem = groupSelection
                                },
                                onToggleDisclosure: {
                                    toggleGroup(group.id)
                                }
                            )

                        case .session(let session, let groupID):
                            Button {
                                selectedItem = entry.selection
                            } label: {
                                SessionRow(
                                    session: session,
                                    entryIndex: numbering.index(for: entry),
                                    visibleEntryCount: numbering.visibleEntryCount,
                                    isPinned: store.isPinned(session),
                                    showsSessionCosts: showsSessionCosts,
                                    previewLineCount: previewLineCount,
                                    groupID: groupID,
                                    isSelected: selectedItem == entry.selection
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.visible)
        }
    }

    private func synchronizeSelection() {
        guard !visibleEntries.isEmpty else {
            selectedItem = nil
            return
        }

        if let selectedItem {
            switch selectedItem {
            case .group(let groupID):
                if browserState.visibleGroupIDs.contains(groupID) {
                    return
                }
            case .session(let sessionKey):
                if browserState.visibleSessionKeys.contains(sessionKey) {
                    return
                }
            }
        }

        if let firstEntry = visibleEntries.first {
            selectedItem = firstEntry.selection
            return
        }
    }

    private func synchronizeGroupDisclosureState() {
        let reconciledState = SessionGroupDisclosureState.reconcile(
            collapsedGroupIDs: collapsedGroupIDs,
            initializedGroupIDs: initializedGroupIDs,
            visibleGroupIDs: browserState.visibleGroupIDs
        )
        collapsedGroupIDs = reconciledState.collapsedGroupIDs
        initializedGroupIDs = reconciledState.initializedGroupIDs

        if case .session(let sessionKey) = selectedItem,
           let selectedGroup = browserState.sessionGroupByKey[sessionKey],
           collapsedGroupIDs.contains(selectedGroup.id) {
            selectedItem = .group(selectedGroup.id)
        }
    }

    private func toggleGroup(_ groupID: String) {
        if collapsedGroupIDs.contains(groupID) {
            collapsedGroupIDs.remove(groupID)
        } else {
            collapsedGroupIDs.insert(groupID)
            if case .session(let sessionKey) = selectedItem,
               let selectedGroup = browserState.sessionGroupByKey[sessionKey],
               selectedGroup.id == groupID {
                selectedItem = .group(groupID)
            }
        }
    }
}

private extension SessionListView {
    var browserSearchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.secondaryText)

            TextField("Search sessions…", text: $searchText)
                .font(.system(.body))
                .textFieldStyle(.plain)

            if !searchText.isEmpty {
                Button(action: { searchText = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(theme.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.panelFill.opacity(0.76))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(theme.subtleBorder.opacity(0.8), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var browserControlRow: some View {
        HStack(spacing: 8) {
            previewLineCountMenu
            titleFilterToggle
            costVisibilityButton
        }
    }

    var titleFilterToggle: some View {
        Button {
            titleFilter = titleFilter == .all ? .userNamedOnly : .all
        } label: {
            HStack(spacing: 6) {
                Image(systemName: titleFilter == .all ? "line.3.horizontal.decrease.circle" : "person.crop.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(titleFilter == .all ? theme.secondaryText : theme.accent)

                Text(titleFilter == .all ? "All titles" : "Mine only")
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(titleFilter == .all ? theme.primaryText : theme.accent)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .claudeButtonFootprint(minWidth: 78, height: 28, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var costVisibilityButton: some View {
        Button {
            showsSessionCosts.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: showsSessionCosts ? "dollarsign.circle.fill" : "dollarsign.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(showsSessionCosts ? theme.accent : theme.secondaryText)

                Text(showsSessionCosts ? "Costs on" : "Costs off")
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(showsSessionCosts ? theme.primaryText : theme.secondaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .claudeButtonFootprint(minWidth: 72, height: 28, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var previewLineCountMenu: some View {
        Menu {
            ForEach(SessionPreviewLineCount.allCases) { option in
                Button {
                    previewLineCount = option.rawValue
                } label: {
                    if previewLineCount == option.rawValue {
                        Label(option.menuTitle, systemImage: "checkmark")
                    } else {
                        Text(option.menuTitle)
                    }
                }
            }
        } label: {
            browserControlLabel(
                value: previewLineCount == 0 ? "Title only" : "\(previewLineCount) lines",
                systemImage: "text.alignleft"
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    func browserControlLabel(value: String, systemImage: String, showsChevron: Bool = true) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.secondaryText)

            Text(value)
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(theme.primaryText)

            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .claudeButtonFootprint(minWidth: 60, height: 28, alignment: .leading)
    }
}

private struct SessionRow: View {
    @Environment(\.claudeThemePalette) private var theme

    let session: Session
    let entryIndex: Int?
    let visibleEntryCount: Int
    let isPinned: Bool
    let showsSessionCosts: Bool
    let previewLineCount: Int
    let groupID: String?
    let isSelected: Bool

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(session.titleLabel)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)

                if session.hasUserProvidedTitle {
                    Image(systemName: "star.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(theme.userTitle)
                }

                Spacer(minLength: 0)

                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }

                if showsSessionCosts, groupID == nil {
                    Text(session.usage.formattedTotalCost)
                        .font(.system(.caption, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(session.usage.totalCost > 0 ? theme.warm : theme.secondaryText)
                }
            }

            HStack(spacing: 8) {
                Label(session.formattedLastActivityDate, systemImage: "calendar")
                    .font(.system(.caption))
                    .foregroundStyle(theme.sessionTime)

                if session.isDesktopSession {
                    metadataDivider

                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.secondaryText.opacity(0.88))
                        .help(session.claudeDesktopAccountDisplaySummary ?? "Desktop session")
                }

                metadataDivider

                Text(session.modelDisplaySummary)
                    .font(.system(.caption))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }

            if previewLineCount > 0 {
                Text(session.preview)
                    .lineLimit(previewLineCount)
                    .font(.system(.subheadline))
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.leading, groupID == nil ? 12 : 28)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? theme.panelHighlight.opacity(0.96) : (isHovering ? theme.panelHighlight.opacity(0.5) : .clear))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isSelected ? theme.accent.opacity(0.55) : .clear, lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    private var titleColor: Color {
        theme.sessionTitleColor(for: session.titleSource)
    }

    private var metadataDivider: some View {
        Circle()
            .fill(theme.secondaryText.opacity(0.45))
            .frame(width: 3, height: 3)
    }
}

private struct SessionGroupRow: View {
    @Environment(\.claudeThemePalette) private var theme

    let group: SessionGroup
    let entryIndex: Int?
    let visibleEntryCount: Int
    let showsSessionCosts: Bool
    let isCollapsed: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onToggleDisclosure: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.accent)

                    Text(group.titleLabel)
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(theme.sessionTitleColor(for: group.titleSource))
                        .lineLimit(1)

                    if group.hasUserProvidedTitle {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(theme.userTitle)
                    }

                    Spacer(minLength: 0)

                    if showsSessionCosts {
                        Text(group.totalCost, format: .currency(code: "USD").precision(.fractionLength(2)))
                            .font(.system(.caption, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(group.totalCost > 0 ? theme.warm : theme.secondaryText)
                    }
                }

                HStack(spacing: 8) {
                    Label(group.formattedLastActivityDate, systemImage: "calendar")
                        .font(.system(.caption))
                        .foregroundStyle(theme.sessionTime)

                    metadataDivider

                    Text(group.sessionCountLabel)
                        .font(.system(.caption))
                        .foregroundStyle(theme.secondaryText)

                    Spacer(minLength: 0)
                }
            }
            .padding(.vertical, 10)
            .padding(.leading, 12)
            .padding(.trailing, 40)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? theme.panelHighlight.opacity(0.96) : (isHovering ? theme.panelHighlight.opacity(0.5) : .clear))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? theme.accent.opacity(0.55) : .clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            Button(action: onToggleDisclosure) {
                Image(systemName: isCollapsed ? "chevron.right.circle" : "chevron.down.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 12)
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    private var metadataDivider: some View {
        Circle()
            .fill(theme.secondaryText.opacity(0.45))
            .frame(width: 3, height: 3)
    }
}

private enum SessionPreviewLineCount: Int, CaseIterable, Identifiable {
    case titleOnly = 0
    case two = 2
    case three = 3
    case four = 4
    case five = 5
    case six = 6

    static let defaultValue = SessionPreviewLineCount.three.rawValue

    var id: Int { rawValue }

    var menuTitle: String {
        switch self {
        case .titleOnly:
            return "Title Only"
        default:
            return "\(rawValue) Lines"
        }
    }
}
