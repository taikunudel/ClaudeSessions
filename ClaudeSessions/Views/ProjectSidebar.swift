import SwiftUI

struct SessionMaintenanceRecommendation: Equatable {
    static let namingPromptThreshold = 0.90
    static let emptyCleanupPromptThreshold = 0.10

    let totalSessionCount: Int
    let untitledSessionCount: Int
    let discardableEmptySessionCount: Int
    let zeroUsageSessionCount: Int

    static func build(from sessions: [Session]) -> SessionMaintenanceRecommendation {
        SessionMaintenanceRecommendation(
            totalSessionCount: sessions.count,
            untitledSessionCount: sessions.filter { !$0.hasExplicitTitle }.count,
            discardableEmptySessionCount: sessions.filter(\.isDiscardableEmptySession).count,
            zeroUsageSessionCount: sessions.filter(\.isZeroUsageSession).count
        )
    }

    var hasMaintenanceActions: Bool {
        untitledSessionCount > 0 || discardableEmptySessionCount > 0 || zeroUsageSessionCount > 0
    }

    var shouldPromptForNaming: Bool {
        guard totalSessionCount > 0 else {
            return false
        }

        return Double(untitledSessionCount) / Double(totalSessionCount) >= Self.namingPromptThreshold
    }

    var shouldPromptForEmptyCleanup: Bool {
        guard totalSessionCount > 0, discardableEmptySessionCount > 0 else {
            return false
        }

        return Double(discardableEmptySessionCount) / Double(totalSessionCount) <= Self.emptyCleanupPromptThreshold
    }

    var maintenanceDescription: String {
        if shouldPromptForNaming && shouldPromptForEmptyCleanup {
            return "\(untitledSessionCount) untitled // \(discardableEmptySessionCount) empty"
        }

        if shouldPromptForNaming {
            return "\(untitledSessionCount) untitled // AI naming suggested"
        }

        if shouldPromptForEmptyCleanup {
            return "\(discardableEmptySessionCount) empty // cleanup suggested"
        }

        var components: [String] = []

        if untitledSessionCount > 0 {
            components.append("\(untitledSessionCount) untitled")
        }

        if zeroUsageSessionCount > 0 {
            components.append("\(zeroUsageSessionCount) zero-usage")
        }

        if discardableEmptySessionCount > 0 {
            components.append("\(discardableEmptySessionCount) empty")
        }

        return components.joined(separator: " // ")
    }
}

enum ProjectScopeSelection {
    static let allProjectsID = "__ALL_SESSIONS__"

    static func listSelection(from selectedProject: String?) -> String? {
        selectedProject ?? allProjectsID
    }

    static func selectedProject(from listSelection: String?) -> String? {
        guard let listSelection else {
            return nil
        }

        return listSelection == allProjectsID ? nil : listSelection
    }
}

struct ProjectSidebar: View {
    @EnvironmentObject var store: SessionStore
    @EnvironmentObject var themeStore: ClaudeThemeStore
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.claudeWindowChromeMetrics) private var chrome
    @Binding var selectedProject: String?
    let scopeSummary: SessionScopeSummary
    let toggleSidebar: () -> Void
    @State private var activeAlert: SidebarAlert?
    @State private var showsThemeEditor = false
    @State private var showsRecycleBin = false
    @State private var hoveredAction: SidebarActionControl?
    @AppStorage("librarySidebarMeasuredWidth") private var sidebarMeasuredWidth = 290.0
    @AppStorage("selectedAgent") private var selectedAgentRaw: String = Agent.claude.rawValue

    private var selectedAgent: Agent {
        Agent(rawValue: selectedAgentRaw) ?? .claude
    }

    private var agentSessions: [Session] {
        store.sessions.filter { $0.agent == selectedAgent }
    }

    private var agentProjects: [String: [Session]] {
        Dictionary(grouping: agentSessions, by: { $0.projectPath })
    }

    var sortedProjects: [(name: String, count: Int)] {
        agentProjects.map { projectPath, sessions in
            (
                name: projectPath,
                count: sessions.count
            )
        }
        .sorted { lhs, rhs in
            if lhs.count == rhs.count {
                return lhs.name < rhs.name
            }
            return lhs.count > rhs.count
        }
    }

    var totalProjects: Int {
        agentProjects.count
    }

    private var totalAgentSessionCount: Int {
        agentSessions.count
    }

    private var namedSessionCount: Int {
        scopeSummary.scopedSessions.filter(\.hasUserProvidedTitle).count
    }

    private var discardableEmptySessionCount: Int {
        maintenanceRecommendation.discardableEmptySessionCount
    }

    private var zeroUsageSessionCount: Int {
        maintenanceRecommendation.zeroUsageSessionCount
    }

    private var untitledSessionCount: Int {
        maintenanceRecommendation.untitledSessionCount
    }

    private var maintenanceRecommendation: SessionMaintenanceRecommendation {
        SessionMaintenanceRecommendation.build(from: store.sessions)
    }

    private var scopeCardEyebrow: String {
        selectedProject == nil ? "Library" : "Folder"
    }

    private var scopeCardTitle: String {
        guard let selectedProject else {
            return "All Sessions"
        }

        if selectedProject == "~" {
            return "~"
        }

        let lastPathComponent = (selectedProject as NSString).lastPathComponent
        return lastPathComponent.isEmpty ? selectedProject : lastPathComponent
    }

    private var scopeCardSubtitle: String {
        if let selectedProject {
            return selectedProject
        }

        return totalProjects == 1 ? "1 folder indexed" : "\(totalProjects) folders indexed"
    }

    private var maintenanceButtonHelpText: String {
        if let progress = store.titleGenerationProgress {
            return progress.statusText
        }

        if maintenanceRecommendation.hasMaintenanceActions {
            return "Session actions: \(maintenanceRecommendation.maintenanceDescription)"
        }

        return "No session maintenance actions available"
    }

    private func title(for action: SidebarActionControl) -> String {
        switch action {
        case .sidebarToggle:
            return "Hide"
        case .theme:
            return "Theme"
        case .appearance:
            return themeStore.appearanceMode.toggleLabel
        case .maintenance:
            return store.titleGenerationProgress == nil ? "Maintain" : "Naming"
        case .recycleBin:
            return "Recycle Bin"
        case .rescan:
            return store.isLoading ? "Scanning" : "Rescan"
        }
    }

    private func setHoveredAction(_ action: SidebarActionControl, isHovering: Bool) {
        withAnimation(.easeInOut(duration: 0.18)) {
            if isHovering {
                hoveredAction = action
            } else if hoveredAction == action {
                hoveredAction = nil
            }
        }
    }

    private var sidebarActionsRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 8) {
                Button(action: { showsThemeEditor = true }) {
                    SidebarToolbarActionLabel {
                        Image(systemName: "paintpalette")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(hoveredAction == .theme ? theme.accent : theme.primaryText)
                    }
                }
                .buttonStyle(.plain)
                .onHover { isHovering in
                    setHoveredAction(.theme, isHovering: isHovering)
                }
                .help("Adjust theme colors and markdown size")

                Button(action: themeStore.toggleAppearanceMode) {
                    SidebarToolbarActionLabel {
                        Image(systemName: themeStore.appearanceMode == .dark ? "sun.max.fill" : "moon.stars.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(hoveredAction == .appearance ? theme.accent : theme.primaryText)
                    }
                }
                .buttonStyle(.plain)
                .onHover { isHovering in
                    setHoveredAction(.appearance, isHovering: isHovering)
                }
                .help("Switch to \(themeStore.appearanceMode.toggleLabel)")

                maintenanceButton

                Button(action: store.loadSessions) {
                    SidebarToolbarActionLabel {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(store.isLoading ? theme.secondaryText : (hoveredAction == .rescan ? theme.accent : theme.primaryText))
                    }
                }
                .buttonStyle(.plain)
                .onHover { isHovering in
                    setHoveredAction(.rescan, isHovering: isHovering)
                }
                .help(store.isLoading ? "Scanning sessions…" : "Rescan sessions")
                .disabled(store.isLoading)

                Spacer(minLength: 0)

                Button(action: { showsRecycleBin = true }) {
                    SidebarToolbarActionLabel {
                        Image(systemName: "trash")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(hoveredAction == .recycleBin ? theme.warm : theme.secondaryText)
                    }
                }
                .buttonStyle(.plain)
                .onHover { isHovering in
                    setHoveredAction(.recycleBin, isHovering: isHovering)
                }
                .help(
                    store.recycledSessions.isEmpty
                        ? "Recycle Bin"
                        : "Recycle Bin (\(store.recycledSessions.count))"
                )
            }

            HStack(alignment: .top, spacing: 8) {
                hoverLabelSlot(for: .theme)
                hoverLabelSlot(for: .appearance)
                hoverLabelSlot(for: .maintenance)
                hoverLabelSlot(for: .rescan)

                Spacer(minLength: 0)

                hoverLabelSlot(for: .recycleBin)
            }
            .frame(height: 13)
        }
    }

    private var agentPicker: some View {
        Picker("Agent", selection: Binding(
            get: { selectedAgent },
            set: { newValue in
                selectedAgentRaw = newValue.rawValue
                selectedProject = nil
            }
        )) {
            ForEach(Agent.allCases) { agent in
                Text(agent.displayName).tag(agent)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .padding(.horizontal, 4)
    }

    private var sidebarContent: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                sidebarActionsRow

                agentPicker

                SidebarScopeSummaryView(
                    eyebrow: scopeCardEyebrow,
                    title: scopeCardTitle,
                    subtitle: scopeCardSubtitle,
                    totalSessionCount: scopeSummary.scopeCount,
                    visibleSessionCount: scopeSummary.visibleCount,
                    namedSessionCount: namedSessionCount,
                    totalProjectCount: totalProjects,
                    isAllProjects: selectedProject == nil
                )

                if let scanProgress = store.scanProgress {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(scanProgress.statusText)
                                .font(.system(.caption, weight: .semibold))
                                .foregroundStyle(theme.accent)

                            Spacer(minLength: 8)

                            if let fractionCompleted = scanProgress.fractionCompleted {
                                Text(fractionCompleted, format: .percent.precision(.fractionLength(0)))
                                    .font(.system(.caption, weight: .semibold))
                                    .foregroundStyle(theme.secondaryText)
                                    .monospacedDigit()
                            }
                        }

                        if let fractionCompleted = scanProgress.fractionCompleted {
                            ProgressView(value: fractionCompleted)
                                .tint(theme.accent)
                                .controlSize(.small)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .tint(theme.accent)
                        }

                        Text(scanProgress.detailText)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.secondaryText)
                            .monospacedDigit()
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(theme.panelFill.opacity(0.72))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(theme.subtleBorder.opacity(0.8), lineWidth: 1)
                    )
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 0)

            List {
                Button(action: { selectedProject = nil }) {
                    ProjectSummaryRow(
                        title: "All \(selectedAgent.displayName) Sessions",
                        count: totalAgentSessionCount,
                        iconName: "tray.full",
                        iconTint: theme.accent,
                        isSelected: selectedProject == nil
                    )
                }
                .buttonStyle(.plain)
                .sidebarRowStyle()

                if store.isLoading && store.sessions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ProgressView()
                        Text("Scanning Claude sessions...")
                            .font(.system(.subheadline, design: .monospaced).weight(.medium))
                        Text("This can take a few seconds on the first load.")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(theme.secondaryText)
                    }
                    .padding(14)
                    .claudePanel(cornerRadius: 14)
                    .sidebarRowStyle()
                } else {
                    Section {
                        ForEach(sortedProjects, id: \.name) { project in
                            Button(action: { selectedProject = project.name }) {
                                ProjectSummaryRow(
                                    title: project.name,
                                    count: project.count,
                                    iconName: "folder",
                                    iconTint: theme.accent,
                                    isSelected: selectedProject == project.name
                                )
                            }
                            .buttonStyle(.plain)
                            .sidebarRowStyle()
                        }
                    } header: {
                        Text("Index")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.secondaryText)
                            .textCase(.uppercase)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.clear)
        }
        .padding(.leading, 12)
        .padding(.trailing, 12)
        .padding(.bottom, 12)
        .padding(.top, chrome.topBandHeight + chrome.panelHeaderTopPadding)
        .frame(minWidth: 260)
        .background(sidebarWidthReader)
    }

    var body: some View {
        SidebarSurface {
            sidebarContent
        }
        .sheet(isPresented: $showsThemeEditor) {
            ClaudeThemeEditorSheet()
                .environmentObject(themeStore)
                .environment(\.claudeThemePalette, themeStore.palette)
        }
        .sheet(isPresented: $showsRecycleBin) {
            RecycleBinSheet(
                restoreItem: restoreRecycledSession,
                deleteNow: permanentlyDeleteRecycledSession
            )
            .environmentObject(store)
            .environment(\.claudeThemePalette, theme)
        }
        .alert(item: $activeAlert) { alert in
            switch alert {
            case .namingError(let message):
                return Alert(
                    title: Text("Unable to Name Sessions"),
                    message: Text(message),
                    dismissButton: .default(Text("OK"))
                )

            case .error(let message):
                return Alert(
                    title: Text("Unable to Update Sessions"),
                    message: Text(message),
                    dismissButton: .default(Text("OK"))
                )
            }
        }
    }

    private func autoNameUntitledSessions() {
        guard store.titleGenerationProgress == nil else {
            return
        }

        Task { @MainActor in
            do {
                let result = try await store.autoNameUntitledSessions()
                if result.namedCount == 0 {
                    activeAlert = .namingError(
                        "No unnamed sessions could be titled from the available transcript content."
                    )
                }
            } catch {
                activeAlert = .namingError(error.localizedDescription)
            }
        }
    }

    private func deleteDiscardableSessions() {
        do {
            _ = try store.deleteDiscardableEmptySessions()
        } catch {
            activeAlert = .error(error.localizedDescription)
        }
    }

    private func deleteZeroUsageSessions() {
        do {
            _ = try store.deleteZeroUsageSessions()
        } catch {
            activeAlert = .error(error.localizedDescription)
        }
    }

    private func restoreRecycledSession(_ recycledSession: RecycledSession) {
        do {
            try store.restoreRecycledSession(recycledSession)
        } catch {
            activeAlert = .error(error.localizedDescription)
        }
    }

    private func permanentlyDeleteRecycledSession(_ recycledSession: RecycledSession) {
        do {
            try store.permanentlyDeleteRecycledSession(recycledSession)
        } catch {
            activeAlert = .error(error.localizedDescription)
        }
    }
}

private struct SidebarSurface<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .claudePanelSurface(.sidebar)
    }
}

private extension ProjectSidebar {
    var sidebarWidthReader: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear {
                    updateSidebarMeasuredWidth(proxy.size.width)
                }
                .onChange(of: proxy.size.width) { newWidth in
                    updateSidebarMeasuredWidth(newWidth)
                }
        }
    }

    func updateSidebarMeasuredWidth(_ width: CGFloat) {
        let roundedWidth = Double(width.rounded(.up))
        guard roundedWidth >= 1, roundedWidth != sidebarMeasuredWidth else {
            return
        }

        sidebarMeasuredWidth = roundedWidth
    }

    @ViewBuilder
    func hoverLabelSlot(for action: SidebarActionControl) -> some View {
        Text(hoveredAction == action ? title(for: action) : "")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(theme.secondaryText)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(width: 28)
            .opacity(hoveredAction == action ? 1 : 0)
            .animation(.easeInOut(duration: 0.18), value: hoveredAction)
    }

    @ViewBuilder
    var maintenanceButton: some View {
        if let progress = store.titleGenerationProgress {
            SidebarToolbarActionLabel {
                ProgressView()
                    .controlSize(.small)
                    .tint(theme.accent)
            }
            .onHover { isHovering in
                setHoveredAction(.maintenance, isHovering: isHovering)
            }
                .help(progress.statusText)
        } else {
            Menu {
                if untitledSessionCount > 0 {
                    Button(action: autoNameUntitledSessions) {
                        Label("Name Untitled (\(untitledSessionCount))", systemImage: "sparkles")
                    }
                }

                if zeroUsageSessionCount > 0 {
                    Button(role: .destructive, action: deleteZeroUsageSessions) {
                        Label("Move Zero Usage to Bin (\(zeroUsageSessionCount))", systemImage: "trash")
                    }
                }

                if discardableEmptySessionCount > 0 {
                    Button(role: .destructive, action: deleteDiscardableSessions) {
                        Label("Move Empty to Bin (\(discardableEmptySessionCount))", systemImage: "trash")
                    }
                }
            } label: {
                SidebarToolbarActionLabel {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(
                            !maintenanceRecommendation.hasMaintenanceActions
                                ? theme.secondaryText
                                : (hoveredAction == .maintenance ? theme.accent : theme.primaryText)
                        )
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!maintenanceRecommendation.hasMaintenanceActions)
            .onHover { isHovering in
                setHoveredAction(.maintenance, isHovering: isHovering)
            }
            .help(maintenanceButtonHelpText)
        }
    }
}

private enum SidebarActionControl: Hashable {
    case sidebarToggle
    case theme
    case appearance
    case maintenance
    case recycleBin
    case rescan
}

private enum SidebarAlert: Identifiable {
    case namingError(String)
    case error(String)

    var id: String {
        switch self {
        case .namingError(let message):
            return "naming-error-\(message)"
        case .error(let message):
            return "error-\(message)"
        }
    }
}

private struct ProjectSummaryRow: View {
    @Environment(\.claudeThemePalette) private var theme

    let title: String
    let count: Int
    let iconName: String
    let iconTint: Color
    let isSelected: Bool

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: iconName)
                        .font(.system(.caption, weight: .semibold))
                        .foregroundStyle(iconTint)

                    Text(title)
                        .font(.system(.body, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Text(count == 1 ? "1 session" : "\(count) sessions")
                    .font(.system(.caption))
                    .foregroundStyle(theme.secondaryText)
            }

            Spacer(minLength: 8)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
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
}

private struct SidebarScopeSummaryView: View {
    @Environment(\.claudeThemePalette) private var theme

    let eyebrow: String
    let title: String
    let subtitle: String
    let totalSessionCount: Int
    let visibleSessionCount: Int
    let namedSessionCount: Int
    let totalProjectCount: Int
    let isAllProjects: Bool

    private var summaryStatLine: String {
        let trailingMetric = isAllProjects
            ? "Folders \(totalProjectCount)"
            : "Named \(namedSessionCount)"
        return "Total \(totalSessionCount) • Visible \(visibleSessionCount) • \(trailingMetric)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)

            Text(summaryStatLine)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.secondaryText)
                .monospacedDigit()
                .lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SidebarToolbarActionLabel<Icon: View>: View {
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        HStack(spacing: 0) {
            icon()
                .frame(width: 14, height: 14, alignment: .center)
        }
        .claudeButtonFootprint(width: 28, height: 28)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct RecycleBinSheet: View {
    @EnvironmentObject var store: SessionStore
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.dismiss) private var dismiss

    let restoreItem: (RecycledSession) -> Void
    let deleteNow: (RecycledSession) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recycle Bin")
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                    Text("Deleted sessions stay here for 30 days unless you remove them now.")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                }

                Spacer()

                Text("\(store.recycledSessions.count)")
                    .font(.system(.headline, design: .monospaced).weight(.semibold))
                    .foregroundStyle(store.recycledSessions.isEmpty ? theme.secondaryText : theme.warm)
            }

            if store.recycledSessions.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "trash.slash")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(theme.secondaryText)

                    Text("Recycle bin is empty")
                        .font(.system(.title3, design: .monospaced).weight(.semibold))

                    Text("Move a session to Delete and it will stay recoverable here for 30 days.")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .claudePanel(cornerRadius: 14)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(store.recycledSessions) { recycledSession in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .top, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(recycledSession.titleLabel)
                                            .font(.system(.body, design: .monospaced).weight(.semibold))
                                            .foregroundStyle(theme.primaryText)
                                            .lineLimit(1)

                                        Text(recycledSession.projectPath)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(theme.secondaryText)
                                            .lineLimit(1)

                                        Text(
                                            "deleted \(recycledSession.formattedDeletedAt) // expires \(recycledSession.formattedExpiresAt)"
                                        )
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(theme.secondaryText)
                                        .lineLimit(1)
                                    }

                                    Spacer(minLength: 12)

                                    VStack(alignment: .trailing, spacing: 8) {
                                        Text(recycledSession.remainingLabel())
                                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                                            .foregroundStyle(theme.warm)

                                        HStack(spacing: 8) {
                                            Button("Restore") {
                                                restoreItem(recycledSession)
                                            }
                                            .buttonStyle(.plain)
                                            .claudeButtonFootprint(width: 92)

                                            Button("Delete Now", role: .destructive) {
                                                deleteNow(recycledSession)
                                            }
                                            .buttonStyle(.plain)
                                            .claudeButtonFootprint(width: 92)
                                        }
                                        .font(.system(.caption, design: .monospaced))
                                    }
                                }

                                if recycledSession.preview != Session.placeholderPreview {
                                    Text(recycledSession.preview)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(theme.secondaryText)
                                        .lineLimit(2)
                                }
                            }
                            .padding(14)
                            .claudePanel(cornerRadius: 14)
                        }
                    }
                }
            }

            HStack {
                Spacer()

                Button("Close") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .claudeButtonFootprint(width: 92)
                .keyboardShortcut(.defaultAction)
            }
            .font(.system(.body, design: .monospaced))
        }
        .padding(18)
        .frame(width: 760, height: 560)
        .background(theme.backgroundMiddleValue.color)
    }
}

private extension View {
    func sidebarToolbarChrome(theme: ClaudeThemePalette) -> some View {
        frame(width: 28, height: 28)
    }

    func sidebarToolbarButtonChrome(theme: ClaudeThemePalette) -> some View {
        padding(.horizontal, 10)
            .frame(height: 28)
    }
}

private extension View {
    func sidebarRowStyle() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}
