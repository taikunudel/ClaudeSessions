import AppKit
import SwiftUI
import WebKit
import CryptoKit

struct MessageBubble: View {
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.claudeTranscriptFontSize) private var transcriptFontSize
    @State private var isHoveringMessage = false
    @State private var didCopyMessage = false

    let message: Message
    let renderWidth: CGFloat
    var showHeader = true
    var isLastInGroup = true
    var isExpanded = true
    var agent: Agent = .claude
    var onToggleExpansion: (() -> Void)? = nil
    var isToolUseExpanded: (Int) -> Bool = { _ in true }
    var toolRunCacheKey: (([ToolUse]) -> String)? = nil
    var toolRunSummary: ((String) -> String?)? = nil
    var isToolRunLoading: ((String) -> Bool)? = nil
    var isToolRunExpanded: ((String) -> Bool)? = nil
    var onToggleToolRun: ((String) -> Void)? = nil
    var messageSummary: String? = nil
    var isMessageBodyExpanded: Bool = true
    var onToggleMessageBody: (() -> Void)? = nil

    private var isUser: Bool {
        message.role == "user"
    }

    private var promptSymbol: String {
        isUser ? "$" : ">"
    }

    private var roleTint: Color {
        isUser ? theme.accent : theme.warm
    }

    private var roleTitle: String {
        isUser ? "user prompt" : "\(agent.rawValue)@session"
    }

    private var timestampLabel: String? {
        guard let timestamp = message.timestamp else {
            return nil
        }

        return timestamp.formatted(date: .abbreviated, time: .shortened)
    }

    private var headerLine: String {
        guard let timestampLabel else {
            return roleTitle
        }

        return "\(roleTitle) [\(timestampLabel)]"
    }

    private var headerTint: Color {
        isUser ? theme.accent : theme.secondaryText
    }

    private var dividerTint: Color {
        isUser ? theme.accent.opacity(0.55) : theme.subtleBorder.opacity(0.5)
    }

    private var gutterTint: Color {
        isUser ? theme.accent.opacity(0.65) : .clear
    }

    private var rowFill: Color {
        isUser ? theme.accent.opacity(0.045) : .clear
    }

    private var promptBadge: String? {
        isUser ? "PROMPT" : nil
    }

    private var isCollapsed: Bool {
        message.isAutoCollapsible && !isExpanded
    }

    private var showsActionRow: Bool {
        isHoveringMessage || didCopyMessage
    }

    private var expansionActionTitle: String {
        isCollapsed ? "Expand" : "Collapse"
    }

    private var expansionActionSymbol: String {
        isCollapsed ? "arrow.down.left.and.arrow.up.right" : "arrow.up.left.and.arrow.down.right"
    }

    private var copyActionTitle: String {
        didCopyMessage ? "Copied" : "Copy"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if showHeader {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(promptSymbol)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(roleTint)

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let promptBadge {
                            Text(promptBadge)
                                .font(.system(.caption2, design: .monospaced).weight(.bold))
                                .foregroundStyle(theme.accent)
                        }

                        Text(headerLine)
                            .font(.system(.caption, design: .monospaced).weight(.medium))
                            .foregroundStyle(headerTint)
                    }

                    Spacer(minLength: 0)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                if !isUser, let summary = messageSummary {
                    // Assistant message with summary — show summary row as toggle
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            onToggleMessageBody?()
                        }
                    }) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: isMessageBodyExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(theme.secondaryText)
                                .frame(width: 12)
                                .padding(.top, 3)

                            Text(summary)
                                .font(.system(size: transcriptFontSize, design: .monospaced))
                                .foregroundStyle(theme.primaryText.opacity(0.65))
                                .lineLimit(isMessageBodyExpanded ? nil : 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isMessageBodyExpanded {
                        ForEach(Array(contentGroups.enumerated()), id: \.offset) { _, group in
                            groupView(group)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                } else if !isUser {
                    // Assistant message without summary — always show full
                    ForEach(Array(contentGroups.enumerated()), id: \.offset) { _, group in
                        groupView(group)
                    }
                } else {
                    // User message — always show full
                    ForEach(Array(contentGroups.enumerated()), id: \.offset) { _, group in
                        groupView(group)
                    }
                }
            }
            .padding(.leading, 18)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, showHeader ? 8 : 2)
        .padding(.bottom, isLastInGroup ? 8 : 2)
        .padding(.horizontal, 8)
        .background(alignment: .leading) {
            Rectangle()
                .fill(rowFill)
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(gutterTint)
                .frame(width: 2)
                .padding(.top, showHeader ? 4 : 0)
                .padding(.bottom, isLastInGroup ? 4 : 0)
        }
        .overlay(alignment: .bottomLeading) {
            if isLastInGroup {
                Rectangle()
                    .fill(dividerTint)
                    .frame(height: 1)
                    .padding(.leading, 18)
            }
        }
        .overlay(alignment: .topTrailing) {
            if showsActionRow {
                actionRow
                    .padding(.top, 4)
                    .padding(.trailing, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering in
            isHoveringMessage = isHovering
        }
        .animation(.easeInOut(duration: 0.16), value: showsActionRow)
    }

    private var actionRow: some View {
        HStack(spacing: 6) {
            if message.isAutoCollapsible {
                Button(action: toggleExpansion) {
                    hoverActionLabel(
                        title: expansionActionTitle,
                        systemImage: expansionActionSymbol,
                        tint: theme.primaryText
                    )
                }
                .buttonStyle(.plain)
                .help(expansionActionTitle)
                .accessibilityLabel(expansionActionTitle)
            }

            Button(action: copyMessageToPasteboard) {
                hoverActionLabel(
                    title: copyActionTitle,
                    systemImage: didCopyMessage ? "checkmark" : "doc.on.doc",
                    tint: didCopyMessage ? theme.accent : theme.primaryText
                )
            }
            .buttonStyle(.plain)
            .help("Copy message")
            .accessibilityLabel("Copy message")
        }
    }

    private func hoverActionLabel(title: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))

            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .claudeButtonFootprint(minWidth: 68, height: 24)
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func toggleExpansion() {
        guard message.isAutoCollapsible else {
            return
        }

        onToggleExpansion?()
    }

    private func copyMessageToPasteboard() {
        let copied = SessionResumeLauncher.copyToPasteboard(message.plainTextContent)
        didCopyMessage = copied

        guard copied else {
            return
        }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            didCopyMessage = false
        }
    }

    // MARK: - Tool run grouping

    private enum ContentGroup {
        case single(block: ContentBlock, index: Int)
        case toolRun(toolUses: [(index: Int, toolUse: ToolUse)], cacheKey: String)
        case mergedToolSection(
            allToolUses: [(index: Int, toolUse: ToolUse)],
            interleavedBlocks: [(block: ContentBlock, index: Int)],
            cacheKey: String
        )
    }

    private var contentGroups: [ContentGroup] {
        guard let keyFn = toolRunCacheKey else {
            return message.contentBlocks.enumerated().map { .single(block: $0.element, index: $0.offset) }
        }

        // Collect all tool uses and find the range they span
        var allToolUses: [(index: Int, toolUse: ToolUse)] = []
        for (index, block) in message.contentBlocks.enumerated() {
            if case .toolUse(let t) = block {
                allToolUses.append((index: index, toolUse: t))
            }
        }

        // If 0 or 1 tool calls, use the simple approach
        guard allToolUses.count > 1,
              let firstToolIndex = allToolUses.first?.index,
              let lastToolIndex = allToolUses.last?.index else {
            // Fall back to original consecutive grouping for 0-1 tool calls
            var result: [ContentGroup] = []
            var batch: [(index: Int, toolUse: ToolUse)] = []

            func flush() {
                guard !batch.isEmpty else { return }
                defer { batch.removeAll() }
                result.append(.toolRun(toolUses: batch, cacheKey: keyFn(batch.map(\.toolUse))))
            }

            for (index, block) in message.contentBlocks.enumerated() {
                if case .toolUse(let t) = block {
                    batch.append((index: index, toolUse: t))
                } else {
                    flush()
                    result.append(.single(block: block, index: index))
                }
            }
            flush()
            return result
        }

        // Multiple tool calls: merge all into one section
        var result: [ContentGroup] = []

        // Add non-tool blocks before the first tool call
        for index in 0..<firstToolIndex {
            result.append(.single(block: message.contentBlocks[index], index: index))
        }

        // Collect interleaved blocks (text between tool calls)
        var interleavedBlocks: [(block: ContentBlock, index: Int)] = []
        for index in firstToolIndex...lastToolIndex {
            let block = message.contentBlocks[index]
            if case .toolUse = block {
                // already in allToolUses
            } else {
                interleavedBlocks.append((block: block, index: index))
            }
        }

        // Create merged section
        result.append(.mergedToolSection(
            allToolUses: allToolUses,
            interleavedBlocks: interleavedBlocks,
            cacheKey: keyFn(allToolUses.map(\.toolUse))
        ))

        // Add non-tool blocks after the last tool call
        for index in (lastToolIndex + 1)..<message.contentBlocks.count {
            result.append(.single(block: message.contentBlocks[index], index: index))
        }

        return result
    }

    @ViewBuilder
    private func groupView(_ group: ContentGroup) -> some View {
        switch group {
        case .single(let block, let index):
            blockView(block, blockIndex: index)
        case .toolRun(let toolUses, let cacheKey):
            toolRunView(toolUses: toolUses, cacheKey: cacheKey)
        case .mergedToolSection(let allToolUses, let interleavedBlocks, let cacheKey):
            mergedToolSectionView(
                allToolUses: allToolUses,
                interleavedBlocks: interleavedBlocks,
                cacheKey: cacheKey
            )
        }
    }

    @ViewBuilder
    private func toolRunView(toolUses: [(index: Int, toolUse: ToolUse)], cacheKey: String) -> some View {
        let expanded = isToolRunExpanded?(cacheKey) ?? false
        let loading = isToolRunLoading?(cacheKey) ?? false
        let summary = toolRunSummary?(cacheKey)
        let count = toolUses.count

        VStack(alignment: .leading, spacing: 0) {
            Button(action: { onToggleToolRun?(cacheKey) }) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.warm)
                        .frame(width: 12)

                    if loading && summary == nil {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(theme.warm)
                    } else {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(theme.warm)
                    }

                    Group {
                        if let summary {
                            Text(summary)
                        } else if loading {
                            Text("summarizing \(count) tool call\(count == 1 ? "" : "s")…")
                        } else {
                            Text("\(count) tool call\(count == 1 ? "" : "s")")
                        }
                    }
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if count > 1 {
                        Text("↓ \(count)")
                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            .foregroundStyle(theme.warm.opacity(0.7))
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(toolUses, id: \.index) { item in
                        terminalBlock(label: "tool \(item.toolUse.name)", tint: theme.warm) {
                            ClaudeJustifiedText(
                                text: item.toolUse.displayText,
                                fontSize: NSFont.preferredFont(forTextStyle: .callout).pointSize,
                                textColor: NSColor(theme.primaryText),
                                lineSpacing: 3
                            )
                        }
                    }
                }
                .padding(.top, 6)
            }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) {
            Rectangle().fill(theme.warm.opacity(0.28)).frame(width: 1)
        }
    }

    @ViewBuilder
    private func mergedToolSectionView(
        allToolUses: [(index: Int, toolUse: ToolUse)],
        interleavedBlocks: [(block: ContentBlock, index: Int)],
        cacheKey: String
    ) -> some View {
        let expanded = isToolRunExpanded?(cacheKey) ?? false
        let loading = isToolRunLoading?(cacheKey) ?? false
        let summary = toolRunSummary?(cacheKey)
        let count = allToolUses.count

        VStack(alignment: .leading, spacing: 0) {
            Button(action: { onToggleToolRun?(cacheKey) }) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.warm)
                        .frame(width: 12)

                    if loading && summary == nil {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(theme.warm)
                    } else {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(theme.warm)
                    }

                    Text("\(count) tool call\(count == 1 ? "" : "s")")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(allToolUses, id: \.index) { item in
                        terminalBlock(label: "tool \(item.toolUse.name)", tint: theme.warm) {
                            ClaudeJustifiedText(
                                text: item.toolUse.displayText,
                                fontSize: NSFont.preferredFont(forTextStyle: .callout).pointSize,
                                textColor: NSColor(theme.primaryText),
                                lineSpacing: 3
                            )
                        }
                    }

                    if !interleavedBlocks.isEmpty {
                        ForEach(interleavedBlocks.indices, id: \.self) { i in
                            let entry = interleavedBlocks[i]
                            blockView(entry.block, blockIndex: entry.index)
                        }
                    }
                }
                .padding(.top, 6)
            }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) {
            Rectangle().fill(theme.warm.opacity(0.28)).frame(width: 1)
        }
    }

    // MARK: - Block rendering

    @ViewBuilder
    private func blockView(_ block: ContentBlock, blockIndex: Int) -> some View {
        switch block {
        case .text(let text):
            TranscriptTextBlock(
                text: text,
                palette: theme,
                transcriptFontSize: transcriptFontSize,
                renderWidth: textRenderWidth
            )

        case .toolUse(let toolUse):
            terminalBlock(label: "tool \(toolUse.name)", tint: theme.warm) {
                if isToolUseExpanded(blockIndex) {
                    ClaudeJustifiedText(
                        text: toolUse.displayText,
                        fontSize: NSFont.preferredFont(forTextStyle: .callout).pointSize,
                        textColor: NSColor(theme.primaryText),
                        lineSpacing: 3
                    )
                } else {
                    Text(toolUse.collapsedPreviewText)
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .foregroundStyle(theme.secondaryText)
                }
            }

        case .thinking(let thinking):
            ThinkingBlockView(
                thinking: thinking,
                theme: theme,
                transcriptFontSize: transcriptFontSize
            )
        }
    }

    private func terminalBlock<Content: View>(
        label: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(tint)
                .textCase(.uppercase)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(tint.opacity(0.28))
                .frame(width: 1)
        }
    }

    private var textRenderWidth: CGFloat {
        max(320, renderWidth - 34)
    }
}

private struct ThinkingBlockView: View {
    let thinking: String
    let theme: ClaudeThemePalette
    let transcriptFontSize: Double

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: { withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() } }) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: 12)

                    Text("thinking")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(theme.secondaryText)
                        .textCase(.uppercase)

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                ClaudeJustifiedText(
                    text: thinking,
                    fontSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize,
                    textColor: NSColor(theme.secondaryText),
                    lineSpacing: 3
                )
                .padding(.top, 6)
                .padding(.leading, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(theme.secondaryText.opacity(0.2))
                .frame(width: 1)
        }
    }
}

private struct TranscriptTextBlock: View {
    let text: String
    let palette: ClaudeThemePalette
    let transcriptFontSize: Double
    let renderWidth: CGFloat
    @State private var contentHeight: CGFloat = 28

    private var richTextHTML: String? {
        guard TranscriptRichTextRenderer.shouldRenderRichText(text) else {
            return nil
        }

        return TranscriptHTMLDocumentCache.shared.htmlDocument(
            for: text,
            palette: palette,
            fontSize: transcriptFontSize
        )
    }

    private var roundedRenderWidth: CGFloat {
        max(1, ceil(renderWidth))
    }

    private var cachedHeight: CGFloat? {
        guard let richTextHTML else {
            return nil
        }

        return TranscriptHTMLLayoutCache.shared.height(
            for: richTextHTML,
            width: roundedRenderWidth
        )
    }

    var body: some View {
        Group {
            if let richTextHTML {
                TranscriptHTMLWebView(
                    html: richTextHTML,
                    baseURL: TranscriptRichTextRenderer.baseURL,
                    renderWidth: roundedRenderWidth,
                    contentHeight: $contentHeight
                )
                .frame(height: max(contentHeight, cachedHeight ?? 28))
                .onAppear(perform: applyCachedHeightIfNeeded)
                .onChange(of: cachedHeight) { _ in
                    applyCachedHeightIfNeeded()
                }
            } else {
                ClaudeJustifiedText(
                    text: text,
                    fontSize: transcriptFontSize,
                    textColor: NSColor(palette.primaryText),
                    lineSpacing: 3
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func applyCachedHeightIfNeeded() {
        guard let cachedHeight else {
            return
        }

        guard abs(contentHeight - cachedHeight) > 1 else {
            return
        }

        contentHeight = cachedHeight
    }
}

struct ClaudeJustifiedText: NSViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let textColor: NSColor
    let lineSpacing: CGFloat

    func makeNSView(context: Context) -> NSTextView {
        let textView = NSTextView(frame: .zero)
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = CGSize(width: 1, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineBreakMode = .byWordWrapping
        textView.usesFindPanel = false
        textView.insertionPointColor = .clear
        applyContent(to: textView)
        return textView
    }

    func updateNSView(_ textView: NSTextView, context: Context) {
        applyContent(to: textView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView textView: NSTextView, context: Context) -> CGSize? {
        let targetWidth = max(proposal.width ?? textView.bounds.width, 1)
        guard let textContainer = textView.textContainer,
              let layoutManager = textView.layoutManager else {
            return CGSize(width: targetWidth, height: 24)
        }

        textContainer.containerSize = CGSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)

        let usedRect = layoutManager.usedRect(for: textContainer)
        let height = ceil(usedRect.height + (textView.textContainerInset.height * 2))
        return CGSize(width: targetWidth, height: max(24, height))
    }

    private func applyContent(to textView: NSTextView) {
        guard textView.textStorage?.string != text || textView.font?.pointSize != fontSize else {
            return
        }

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .justified
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.hyphenationFactor = 0.9
        paragraphStyle.lineSpacing = lineSpacing
        paragraphStyle.baseWritingDirection = .natural

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: textColor,
            .paragraphStyle: paragraphStyle
        ]

        let attributedText = NSAttributedString(string: text, attributes: attributes)
        textView.textStorage?.setAttributedString(attributedText)
    }
}

struct TranscriptRichTextRenderer {
    static let markdownScriptName = "marked.min.js"
    static let sanitizerScriptName = "purify.min.js"
    static let mathScriptName = TranscriptMathRenderer.localScriptName
    private static let markdownPatterns: [NSRegularExpression] = {
        [
            #"(?m)^\s{0,3}#{1,6}\s+\S+"#,
            #"(?m)^\s*[-*+]\s+\S+"#,
            #"(?m)^\s*\d+\.\s+\S+"#,
            #"(?m)^\s*>\s+\S+"#,
            #"(?m)^```"#,
            #"`[^`\n]+`"#,
            #"\*\*[^*\n]+\*\*"#,
            #"__[^_\n]+__"#,
            #"\[[^\]]+\]\([^)]+\)"#,
            #"(?m)^\|.+\|$"#
        ].compactMap { try? NSRegularExpression(pattern: $0) }
    }()
    private static let latexFenceRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"(?s)```(?:latex|tex|math)\s*(.*?)\s*```"#)
    }()

    static var baseURL: URL? {
        Bundle.main.resourceURL
    }

    static func shouldRenderRichText(_ text: String) -> Bool {
        containsMarkdownSyntax(text) || TranscriptMathRenderer.containsMathSyntax(text)
    }

    static func preloadableTexts(from messages: [Message]) -> [String] {
        var seenTexts = Set<String>()
        var orderedTexts: [String] = []

        for message in messages {
            for block in message.contentBlocks {
                guard case .text(let text) = block else {
                    continue
                }

                guard shouldRenderRichText(text), seenTexts.insert(text).inserted else {
                    continue
                }

                orderedTexts.append(text)
            }

            guard message.isAutoCollapsible else {
                continue
            }

            let collapsedPreviewText = message.collapsedPreviewText
            guard
                shouldRenderRichText(collapsedPreviewText),
                seenTexts.insert(collapsedPreviewText).inserted
            else {
                continue
            }

            orderedTexts.append(collapsedPreviewText)
        }

        return orderedTexts
    }

    static func containsMarkdownSyntax(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return markdownPatterns.contains { regex in
            regex.firstMatch(in: text, options: [], range: range) != nil
        }
    }

    static func htmlDocument(
        for text: String,
        palette: ClaudeThemePalette = ClaudeTheme.defaultPalette,
        fontSize: Double = ClaudeTheme.defaultTranscriptFontSize
    ) -> String {
        let markdownSource = preparedMarkdownSource(from: text)
        let encodedMarkdown = Data(markdownSource.utf8).base64EncodedString()
        let baseFontSize = Int(fontSize.rounded())

        return """
        <!doctype html>
        <html>
        <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <style>
                :root {
                    color-scheme: dark;
                    --fg: \(palette.htmlForeground);
                    --muted: \(palette.htmlSecondary);
                    --accent: \(palette.htmlAccent);
                    --accent-soft: \(palette.htmlAccentSoft);
                    --border: \(palette.htmlBorder);
                    --code-bg: \(palette.htmlCodeBackground);
                    --quote-bg: \(palette.htmlQuoteBackground);
                    --warm: \(palette.warmValue.cssRGBA());
                }

                html, body {
                    margin: 0;
                    padding: 0;
                    background: transparent;
                    overflow: hidden;
                }

                body {
                    color: var(--fg);
                    font-family: ui-monospace, "SF Mono", Menlo, Monaco, Consolas, monospace;
                    font-size: \(baseFontSize)px;
                    line-height: 1.62;
                    -webkit-font-smoothing: antialiased;
                    text-align: justify;
                    text-justify: inter-word;
                }

                #content {
                    white-space: normal;
                    overflow-wrap: anywhere;
                    word-break: break-word;
                }

                #content > :first-child {
                    margin-top: 0;
                }

                #content > :last-child {
                    margin-bottom: 0;
                }

                h1, h2, h3, h4, h5, h6 {
                    margin: 0.3em 0 0.65em;
                    color: var(--accent);
                    font-weight: 700;
                    line-height: 1.28;
                }

                h1 { font-size: 1.45em; }
                h2 { font-size: 1.28em; }
                h3 { font-size: 1.15em; }

                p, ul, ol, pre, table, blockquote {
                    margin: 0 0 0.85em;
                }

                ul, ol {
                    padding-left: 1.35em;
                }

                li + li {
                    margin-top: 0.2em;
                }

                a {
                    color: var(--accent);
                    text-decoration: none;
                    border-bottom: 1px dotted var(--border);
                }

                strong {
                    color: \(palette.htmlStrong);
                    font-weight: 800;
                }

                em {
                    color: \(palette.htmlEmphasis);
                }

                code {
                    font-family: inherit;
                    font-size: 0.94em;
                }

                :not(pre) > code {
                    padding: 0.12em 0.35em;
                    border-radius: 4px;
                    background: var(--accent-soft);
                    color: \(palette.htmlInlineCode);
                }

                pre {
                    padding: 0.9em 1em;
                    border-radius: 10px;
                    background: var(--code-bg);
                    border: 1px solid var(--border);
                    box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.02);
                    overflow-x: auto;
                }

                pre code {
                    display: block;
                    white-space: pre;
                    color: \(palette.htmlForeground);
                }

                pre, code, h1, h2, h3, h4, h5, h6, th {
                    text-align: left;
                }

                blockquote {
                    padding: 0.7em 0.9em;
                    border-left: 2px solid var(--accent);
                    background: var(--quote-bg);
                    color: \(palette.htmlEmphasis);
                }

                hr {
                    border: 0;
                    border-top: 1px solid var(--border);
                    margin: 1em 0;
                }

                table {
                    width: 100%;
                    border-collapse: collapse;
                    font-size: 0.95em;
                }

                th, td {
                    padding: 0.5em 0.65em;
                    border: 1px solid var(--border);
                    text-align: left;
                    vertical-align: top;
                }

                th {
                    color: var(--accent);
                    font-weight: 700;
                    background: \(palette.htmlTableHeaderBackground);
                }

                .mjx-container {
                    margin: 0.15em 0;
                }
            </style>
            <script>
                const markdownBase64 = "\(encodedMarkdown)";

                function decodeBase64UTF8(value) {
                    const binary = atob(value);
                    const bytes = Uint8Array.from(binary, character => character.charCodeAt(0));
                    return new TextDecoder().decode(bytes);
                }

                function postHeight() {
                    const content = document.getElementById('content');
                    const height = content
                        ? Math.max(content.scrollHeight, content.offsetHeight, 24)
                        : Math.max(document.documentElement.scrollHeight, 24);
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.height) {
                        window.webkit.messageHandlers.height.postMessage(height);
                    }
                }

                function scheduleHeightPost() {
                    window.requestAnimationFrame(() => window.requestAnimationFrame(postHeight));
                }

                window.MathJax = {
                    tex: {
                        inlineMath: [['$', '$'], ['\\\\(', '\\\\)']],
                        displayMath: [['$$', '$$'], ['\\\\[', '\\\\]']],
                        processEscapes: true
                    },
                    svg: {
                        fontCache: 'global'
                    }
                };

                async function renderMarkdown() {
                    const markdown = decodeBase64UTF8(markdownBase64);
                    const renderedHTML = marked.parse(markdown, { gfm: true, breaks: true });
                    const sanitizedHTML = DOMPurify.sanitize(renderedHTML, { USE_PROFILES: { html: true } });
                    const container = document.getElementById('content');
                    container.innerHTML = sanitizedHTML;

                    if (window.MathJax && window.MathJax.typesetPromise) {
                        await window.MathJax.typesetPromise([container]);
                    }

                    scheduleHeightPost();
                }

                window.addEventListener('load', () => {
                    renderMarkdown().catch(scheduleHeightPost);
                });
                window.addEventListener('resize', scheduleHeightPost);

                if (window.ResizeObserver) {
                    new ResizeObserver(scheduleHeightPost).observe(document.documentElement);
                }
            </script>
            <script defer src="\(markdownScriptName)"></script>
            <script defer src="\(sanitizerScriptName)"></script>
            <script defer src="\(mathScriptName)"></script>
        </head>
        <body>
            <div id="content"></div>
        </body>
        </html>
        """
    }

    private static func preparedMarkdownSource(from text: String) -> String {
        let normalizedText = replaceLatexFences(in: text)
        return TranscriptMathRenderer.renderableText(for: normalizedText) ?? normalizedText
    }

    private static func replaceLatexFences(in text: String) -> String {
        guard let regularExpression = latexFenceRegex else {
            return text
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var result = text

        for match in regularExpression.matches(in: text, options: [], range: range).reversed() {
            guard let matchRange = Range(match.range(at: 1), in: text),
                  let fullRange = Range(match.range, in: result) else {
                continue
            }

            let latexBody = text[matchRange].trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = "\\[\n\(latexBody)\n\\]"
            result.replaceSubrange(fullRange, with: replacement)
        }

        return result
    }
}

final class TranscriptHTMLDocumentCache {
    static let shared = TranscriptHTMLDocumentCache()

    private let cache = NSCache<NSString, NSString>()
    private let lock = NSLock()

    private init() {
        cache.countLimit = 512
    }

    func htmlDocument(
        for text: String,
        palette: ClaudeThemePalette,
        fontSize: Double
    ) -> String {
        let cacheKey = key(for: text, palette: palette, fontSize: fontSize)

        lock.lock()
        if let cachedHTML = cache.object(forKey: cacheKey) {
            lock.unlock()
            return cachedHTML as String
        }
        lock.unlock()

        let html = TranscriptRichTextRenderer.htmlDocument(
            for: text,
            palette: palette,
            fontSize: fontSize
        )

        lock.lock()
        cache.setObject(html as NSString, forKey: cacheKey)
        lock.unlock()
        return html
    }

    func preload(
        texts: [String],
        palette: ClaudeThemePalette,
        fontSize: Double
    ) {
        for text in texts {
            _ = htmlDocument(for: text, palette: palette, fontSize: fontSize)
        }
    }

    private func key(
        for text: String,
        palette: ClaudeThemePalette,
        fontSize: Double
    ) -> NSString {
        let roundedFontSize = String(format: "%.3f", fontSize)
        return "\(roundedFontSize)|\(palette.transcriptHTMLCacheSignature)|\(text)" as NSString
    }
}

final class TranscriptHTMLLayoutCache {
    static let shared = TranscriptHTMLLayoutCache()

    private let cache = NSCache<NSString, NSNumber>()
    private let lock = NSLock()
    private let persistenceQueue = DispatchQueue(
        label: "com.theo.ClaudeSessions.TranscriptHTMLLayoutCache.persistence",
        qos: .utility
    )
    private var pendingPersistWorkItem: DispatchWorkItem?
    private var persistedEntries: [String: PersistedTranscriptHTMLLayoutCacheEntry] = [:]
    private let persistentURL: URL?

    private static let maxPersistedEntryCount = 12_000

    private init() {
        cache.countLimit = 1_024
        persistentURL = Self.makePersistentCacheURL()
        loadPersistedEntries()
    }

    func height(for html: String, width: CGFloat) -> CGFloat? {
        let cacheKey = key(for: html, width: width)

        lock.lock()
        defer { lock.unlock() }

        guard let cachedHeight = cache.object(forKey: cacheKey) else {
            guard let persistedEntry = persistedEntries[cacheKey as String] else {
                return nil
            }

            let cachedHeight = NSNumber(value: persistedEntry.height)
            cache.setObject(cachedHeight, forKey: cacheKey)
            return CGFloat(truncating: cachedHeight)
        }

        return CGFloat(truncating: cachedHeight)
    }

    func store(height: CGFloat, for html: String, width: CGFloat) {
        let cacheKey = key(for: html, width: width)
        let normalizedHeight = max(28, ceil(height))

        lock.lock()
        cache.setObject(NSNumber(value: Double(normalizedHeight)), forKey: cacheKey)
        persistedEntries[cacheKey as String] = PersistedTranscriptHTMLLayoutCacheEntry(
            height: Double(normalizedHeight),
            storedAt: Date()
        )
        trimPersistedEntriesIfNeededLocked()
        schedulePersistLocked()
        lock.unlock()
    }

    private func key(for html: String, width: CGFloat) -> NSString {
        let normalizedWidth = Int(max(1, ceil(width)))
        let rawKey = Data("\(normalizedWidth)|\(html)".utf8)
        let digest = SHA256.hash(data: rawKey)
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        return hash as NSString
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
            let fileManager = FileManager.default
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601

            let envelope = PersistedTranscriptHTMLLayoutCacheEnvelope(
                version: PersistedTranscriptHTMLLayoutCacheEnvelope.currentVersion,
                entries: entries
            )

            do {
                let data = try encoder.encode(envelope)
                try fileManager.createDirectory(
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
                PersistedTranscriptHTMLLayoutCacheEnvelope.self,
                from: data
            )

            guard envelope.version == PersistedTranscriptHTMLLayoutCacheEnvelope.currentVersion else {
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
            .appendingPathComponent("transcript-layout-cache.json")
    }
}

private struct PersistedTranscriptHTMLLayoutCacheEnvelope: Codable {
    static let currentVersion = 1

    let version: Int
    let entries: [String: PersistedTranscriptHTMLLayoutCacheEntry]
}

private struct PersistedTranscriptHTMLLayoutCacheEntry: Codable {
    let height: Double
    let storedAt: Date
}

private extension ClaudeThemePalette {
    var transcriptHTMLCacheSignature: String {
        [
            accentValue.cacheSignature,
            accentDeepValue.cacheSignature,
            accentSoftValue.cacheSignature,
            warmValue.cacheSignature,
            warmSoftValue.cacheSignature,
            primaryTextValue.cacheSignature,
            secondaryTextValue.cacheSignature,
            sessionTimeValue.cacheSignature,
            userTitleValue.cacheSignature,
            generatedTitleValue.cacheSignature,
            backgroundTopValue.cacheSignature,
            backgroundMiddleValue.cacheSignature,
            backgroundBottomValue.cacheSignature,
            panelFillValue.cacheSignature,
            panelHighlightValue.cacheSignature
        ].joined(separator: "|")
    }
}

private extension ClaudeThemeColorValue {
    var cacheSignature: String {
        String(format: "%.5f,%.5f,%.5f,%.5f", red, green, blue, alpha)
    }
}

struct TranscriptMathRenderer {
    static let localScriptName = "tex-svg.js"
    private static let latexFenceRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"(?s)^```(?:latex|tex|math)\s*(.*?)\s*```$"#)
    }()

    static var baseURL: URL? {
        Bundle.main.resourceURL
    }

    static func containsMathSyntax(_ text: String) -> Bool {
        renderableText(for: text) != nil
    }

    static func htmlDocument(
        for text: String,
        palette: ClaudeThemePalette = ClaudeTheme.defaultPalette,
        fontSize: Double = ClaudeTheme.defaultTranscriptFontSize
    ) -> String {
        let escapedText = escapeHTML(renderableText(for: text) ?? text)
        let baseFontSize = Int(fontSize.rounded())

        return """
        <!doctype html>
        <html>
        <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <style>
                :root {
                    color-scheme: dark;
                }

                html, body {
                    margin: 0;
                    padding: 0;
                    background: transparent;
                    overflow: hidden;
                }

                body {
                    color: \(palette.htmlForeground);
                    font-family: ui-monospace, "SF Mono", Menlo, Monaco, Consolas, monospace;
                    font-size: \(baseFontSize)px;
                    line-height: 1.62;
                    -webkit-font-smoothing: antialiased;
                    text-align: justify;
                    text-justify: inter-word;
                }

                #content {
                    white-space: pre-wrap;
                    overflow-wrap: anywhere;
                    word-break: break-word;
                }

                .mjx-container {
                    margin: 0.15em 0;
                }
            </style>
            <script>
                function postHeight() {
                    const content = document.getElementById('content');
                    const height = content
                        ? Math.max(content.scrollHeight, content.offsetHeight, 24)
                        : Math.max(document.documentElement.scrollHeight, 24);
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.height) {
                        window.webkit.messageHandlers.height.postMessage(height);
                    }
                }

                function scheduleHeightPost() {
                    window.requestAnimationFrame(() => window.requestAnimationFrame(postHeight));
                }

                window.MathJax = {
                    tex: {
                        inlineMath: [['$', '$'], ['\\\\(', '\\\\)']],
                        displayMath: [['$$', '$$'], ['\\\\[', '\\\\]']],
                        processEscapes: true
                    },
                    svg: {
                        fontCache: 'global'
                    },
                    startup: {
                        pageReady: () => {
                            return MathJax.startup.defaultPageReady().then(() => {
                                scheduleHeightPost();
                            });
                        }
                    }
                };

                window.addEventListener('load', scheduleHeightPost);
                window.addEventListener('resize', scheduleHeightPost);
                document.addEventListener('readystatechange', scheduleHeightPost);

                if (window.ResizeObserver) {
                    new ResizeObserver(scheduleHeightPost).observe(document.documentElement);
                }
            </script>
            <script defer src="\(localScriptName)"></script>
        </head>
        <body>
            <div id="content">\(escapedText)</div>
        </body>
        </html>
        """
    }

    static func renderableText(for text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        if containsExplicitMathDelimiters(trimmed) || hasInlineDollarMath(trimmed) {
            return trimmed
        }

        if let fencedLatex = unwrapLatexFence(from: trimmed) {
            return wrapDisplayMathIfNeeded(fencedLatex)
        }

        if looksLikeStandaloneLatex(trimmed) {
            return wrapDisplayMathIfNeeded(trimmed)
        }

        if let lineWrappedMath = wrapStandaloneMathLines(in: trimmed) {
            return lineWrappedMath
        }

        return nil
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func containsExplicitMathDelimiters(_ text: String) -> Bool {
        text.contains(#"\("#) ||
            text.contains(#"\["#) ||
            text.contains(#"\begin{"#) ||
            text.contains("$$")
    }

    private static func unwrapLatexFence(from text: String) -> String? {
        guard let regularExpression = latexFenceRegex else {
            return nil
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard
            let match = regularExpression.firstMatch(in: text, options: [], range: range),
            let fencedRange = Range(match.range(at: 1), in: text)
        else {
            return nil
        }

        return String(text[fencedRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func wrapDisplayMathIfNeeded(_ text: String) -> String {
        guard
            !containsExplicitMathDelimiters(text),
            !hasInlineDollarMath(text)
        else {
            return text
        }

        return #"\["# + "\n" + text + "\n" + #"\]"#
    }

    private static func wrapStandaloneMathLines(in text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var didWrapLine = false

        let wrappedLines = lines.map { line in
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            guard
                !trimmedLine.isEmpty,
                !containsExplicitMathDelimiters(trimmedLine),
                !hasInlineDollarMath(trimmedLine),
                looksLikeFormulaLine(trimmedLine)
            else {
                return line
            }

            didWrapLine = true
            return #"\["# + "\n" + trimmedLine + "\n" + #"\]"#
        }

        return didWrapLine ? wrappedLines.joined(separator: "\n") : nil
    }

    private static func hasInlineDollarMath(_ text: String) -> Bool {
        var openingDollarIndex: String.Index?
        var currentIndex = text.startIndex

        while currentIndex < text.endIndex {
            defer { currentIndex = text.index(after: currentIndex) }

            guard text[currentIndex] == "$", isUnescapedDollar(in: text, at: currentIndex) else {
                continue
            }

            if let existingOpeningDollarIndex = openingDollarIndex {
                let contentStart = text.index(after: existingOpeningDollarIndex)
                let content = text[contentStart..<currentIndex]
                if looksLikeInlineMath(content) {
                    return true
                }
                openingDollarIndex = nil
            } else {
                openingDollarIndex = currentIndex
            }
        }

        return false
    }

    private static func isUnescapedDollar(in text: String, at index: String.Index) -> Bool {
        var slashCount = 0
        var cursor = index

        while cursor > text.startIndex {
            let previousIndex = text.index(before: cursor)
            guard text[previousIndex] == "\\" else {
                break
            }
            slashCount += 1
            cursor = previousIndex
        }

        return slashCount.isMultiple(of: 2)
    }

    private static func looksLikeInlineMath(_ content: Substring) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }

        let mathMarkers = ["\\", "=", "^", "_", "{", "}", "+", "-", "*", "/"]
        return mathMarkers.contains { marker in
            trimmed.contains(marker)
        }
    }

    private static func looksLikeStandaloneLatex(_ text: String) -> Bool {
        guard containsLatexCommand(text) else {
            return false
        }

        let nonEmptyLines = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard !nonEmptyLines.isEmpty else {
            return false
        }

        let formulaLineCount = nonEmptyLines.filter(looksLikeFormulaLine).count
        return formulaLineCount * 2 >= nonEmptyLines.count
    }

    private static func looksLikeFormulaLine(_ line: String) -> Bool {
        guard containsLatexCommand(line) else {
            return false
        }

        let proseWordCount = line.split(whereSeparator: { !$0.isLetter }).count
        return proseWordCount <= 12 || line.contains("=") || line.contains("^") || line.contains("_")
    }

    private static func containsLatexCommand(_ text: String) -> Bool {
        let commands = [
            "alpha", "beta", "gamma", "delta", "theta", "lambda", "mu", "sigma", "pi",
            "frac", "sum", "int", "prod", "sqrt", "left", "right", "cdot", "times",
            "mathbb", "mathbf", "mathrm", "mathcal", "hat", "bar", "vec", "partial",
            "nabla", "neq", "leq", "geq", "approx", "infty", "begin", "end"
        ]

        return commands.contains { command in
            text.contains("\\\(command)")
        }
    }
}

private struct TranscriptHTMLWebView: NSViewRepresentable {
    let html: String
    let baseURL: URL?
    let renderWidth: CGFloat
    @Binding var contentHeight: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> TranscriptHTMLContainerView {
        let contentController = WKUserContentController()
        contentController.add(context.coordinator, name: "height")

        let configuration = TranscriptHTMLWebViewRuntime.shared.makeConfiguration(
            contentController: contentController
        )

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = false
        webView.allowsBackForwardNavigationGestures = false
        if let scrollView = webView.subviews.compactMap({ $0 as? NSScrollView }).first {
            scrollView.drawsBackground = false
            scrollView.hasVerticalScroller = false
            scrollView.hasHorizontalScroller = false
            scrollView.autohidesScrollers = true
        }
        let containerView = TranscriptHTMLContainerView(webView: webView)
        webView.loadHTMLString(html, baseURL: baseURL)
        context.coordinator.lastHTML = html
        return containerView
    }

    func updateNSView(_ containerView: TranscriptHTMLContainerView, context: Context) {
        guard context.coordinator.lastHTML != html else {
            return
        }

        context.coordinator.lastHTML = html
        let webView = containerView.webView
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    static func dismantleNSView(_ containerView: TranscriptHTMLContainerView, coordinator: Coordinator) {
        let webView = containerView.webView
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "height")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: TranscriptHTMLWebView
        var lastHTML = ""

        init(parent: TranscriptHTMLWebView) {
            self.parent = parent
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.name == "height" else {
                return
            }

            if let value = message.body as? Double {
                updateHeight(CGFloat(value))
            } else if let value = message.body as? NSNumber {
                updateHeight(CGFloat(truncating: value))
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(
                "(function(){ var c = document.getElementById('content'); return c ? Math.max(c.scrollHeight, c.offsetHeight, 24) : Math.max(document.documentElement.scrollHeight, 24); })()"
            ) { [weak self] result, _ in
                if let value = result as? Double {
                    self?.updateHeight(CGFloat(value))
                } else if let value = result as? NSNumber {
                    self?.updateHeight(CGFloat(truncating: value))
                }
            }
        }

        private func updateHeight(_ proposedHeight: CGFloat) {
            let clampedHeight = max(28, ceil(proposedHeight))
            TranscriptHTMLLayoutCache.shared.store(
                height: clampedHeight,
                for: parent.html,
                width: parent.renderWidth
            )
            DispatchQueue.main.async {
                guard abs(self.parent.contentHeight - clampedHeight) > 1 else {
                    return
                }

                self.parent.contentHeight = clampedHeight
            }
        }
    }
}

final class TranscriptHTMLWebViewRuntime {
    static let shared = TranscriptHTMLWebViewRuntime()

    private let websiteDataStore = WKWebsiteDataStore.default()
    private let processPool = WKProcessPool()
    private var prewarmWebView: WKWebView?
    private var didPrewarm = false

    private init() {}

    func makeConfiguration(contentController: WKUserContentController) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.processPool = processPool
        configuration.websiteDataStore = websiteDataStore
        configuration.userContentController = contentController
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        return configuration
    }

    func prewarmIfNeeded() {
        if Thread.isMainThread {
            prewarmIfNeededOnMainThread()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.prewarmIfNeededOnMainThread()
            }
        }
    }

    private func prewarmIfNeededOnMainThread() {
        guard !didPrewarm else {
            return
        }

        didPrewarm = true

        let configuration = makeConfiguration(contentController: WKUserContentController())
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground")
        webView.loadHTMLString(
            TranscriptHTMLDocumentCache.shared.htmlDocument(
                for: "# preload\n\n- warm markdown runtime\n\n```latex\n\\\\frac{1}{2}\n```",
                palette: ClaudeTheme.defaultPalette,
                fontSize: ClaudeTheme.defaultTranscriptFontSize
            ),
            baseURL: TranscriptRichTextRenderer.baseURL
        )
        prewarmWebView = webView
    }
}

@MainActor
final class TranscriptHTMLLayoutPreloader: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    static let shared = TranscriptHTMLLayoutPreloader()

    private let contentController = WKUserContentController()
    private lazy var webView: WKWebView = {
        let configuration = TranscriptHTMLWebViewRuntime.shared.makeConfiguration(
            contentController: contentController
        )
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = false
        webView.allowsBackForwardNavigationGestures = false
        return webView
    }()

    private var pendingContinuation: CheckedContinuation<CGFloat, Never>?
    private var latestMeasuredHeight: CGFloat = 28
    private var settleTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?

    override init() {
        super.init()
        contentController.add(self, name: "height")
    }

    func preload(
        htmlDocuments: [String],
        baseURL: URL?,
        width: CGFloat
    ) async {
        let roundedWidth = max(1, ceil(width))

        for html in htmlDocuments {
            guard !Task.isCancelled else {
                return
            }

            guard TranscriptHTMLLayoutCache.shared.height(for: html, width: roundedWidth) == nil else {
                continue
            }

            let measuredHeight = await measure(
                html: html,
                baseURL: baseURL,
                width: roundedWidth
            )

            TranscriptHTMLLayoutCache.shared.store(
                height: measuredHeight,
                for: html,
                width: roundedWidth
            )
        }
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "height" else {
            return
        }

        if let value = message.body as? Double {
            latestMeasuredHeight = max(28, ceil(CGFloat(value)))
        } else if let value = message.body as? NSNumber {
            latestMeasuredHeight = max(28, ceil(CGFloat(truncating: value)))
        }

        scheduleFinish()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript(
            "Math.max(document.body.scrollHeight, document.documentElement.scrollHeight, 24)"
        ) { [weak self] result, _ in
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }

                if let value = result as? Double {
                    self.latestMeasuredHeight = max(28, ceil(CGFloat(value)))
                } else if let value = result as? NSNumber {
                    self.latestMeasuredHeight = max(28, ceil(CGFloat(truncating: value)))
                }

                self.scheduleFinish()
            }
        }
    }

    private func measure(
        html: String,
        baseURL: URL?,
        width: CGFloat
    ) async -> CGFloat {
        cancelPendingTasks()
        latestMeasuredHeight = 28
        webView.frame = NSRect(x: 0, y: 0, width: width, height: 28)

        return await withCheckedContinuation { continuation in
            pendingContinuation = continuation
            webView.loadHTMLString(html, baseURL: baseURL)

            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.finishIfNeeded()
            }
        }
    }

    private func scheduleFinish() {
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            self?.finishIfNeeded()
        }
    }

    private func finishIfNeeded() {
        guard let pendingContinuation else {
            return
        }

        self.pendingContinuation = nil
        cancelPendingTasks()
        pendingContinuation.resume(returning: latestMeasuredHeight)
    }

    private func cancelPendingTasks() {
        settleTask?.cancel()
        settleTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
    }
}

private struct TranscriptConversationSnapshot: Hashable {
    let filePath: String
    let fileSize: UInt64
    let modificationTimeInterval: TimeInterval
    let agent: Agent

    static func resolve(
        for session: Session,
        fileManager: FileManager = .default
    ) -> TranscriptConversationSnapshot {
        resolve(filePath: session.filePath, agent: session.agent, fileManager: fileManager)
    }

    static func resolve(
        filePath: String,
        agent: Agent = .claude,
        fileManager: FileManager = .default
    ) -> TranscriptConversationSnapshot {
        let attributes = (try? fileManager.attributesOfItem(atPath: filePath)) ?? [:]
        let fileSize = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let modificationTimeInterval = (attributes[.modificationDate] as? Date)?
            .timeIntervalSinceReferenceDate ?? 0

        return TranscriptConversationSnapshot(
            filePath: filePath,
            fileSize: fileSize,
            modificationTimeInterval: modificationTimeInterval,
            agent: agent
        )
    }
}

private struct TranscriptPrerenderRenderSignature: Hashable {
    let cacheKey: String

    init(
        palette: ClaudeThemePalette,
        fontSize: Double,
        renderWidth: CGFloat
    ) {
        let roundedWidth = Int(max(1, ceil(renderWidth)))
        let roundedFontSize = String(format: "%.3f", fontSize)
        cacheKey = "\(roundedFontSize)|\(roundedWidth)|\(palette.transcriptHTMLCacheSignature)"
    }
}

private struct TranscriptConversationPrerenderJob {
    let session: Session
    let snapshot: TranscriptConversationSnapshot
    let palette: ClaudeThemePalette
    let fontSize: Double
    let renderWidth: CGFloat
    let renderSignature: TranscriptPrerenderRenderSignature
}

actor TranscriptConversationPrerenderer {
    static let shared = TranscriptConversationPrerenderer()

    private static let maximumCachedConversationCount = 32

    private var cachedConversations: [TranscriptConversationSnapshot: [Message]] = [:]
    private var cachedConversationOrder: [TranscriptConversationSnapshot] = []
    private var inFlightConversationLoads: [TranscriptConversationSnapshot: Task<[Message], Never>] = [:]
    private var preparedRenderSignatures: [TranscriptConversationSnapshot: Set<String>] = [:]
    private var queuedRenderSignatures: [TranscriptConversationSnapshot: Set<String>] = [:]
    private var pendingJobs: [TranscriptConversationPrerenderJob] = []
    private var workerTask: Task<Void, Never>?

    func conversation(for session: Session) async -> [Message] {
        let snapshot = TranscriptConversationSnapshot.resolve(for: session)
        return await conversation(for: snapshot)
    }

    func markPrepared(
        for session: Session,
        palette: ClaudeThemePalette,
        fontSize: Double,
        renderWidth: CGFloat
    ) {
        let snapshot = TranscriptConversationSnapshot.resolve(for: session)
        let renderSignature = TranscriptPrerenderRenderSignature(
            palette: palette,
            fontSize: fontSize,
            renderWidth: renderWidth
        )

        purgeStaleState(forFilePath: snapshot.filePath, keeping: snapshot)
        preparedRenderSignatures[snapshot, default: []].insert(renderSignature.cacheKey)
        queuedRenderSignatures[snapshot]?.remove(renderSignature.cacheKey)
        if queuedRenderSignatures[snapshot]?.isEmpty == true {
            queuedRenderSignatures.removeValue(forKey: snapshot)
        }
    }

    func enqueuePreload(
        for sessions: [Session],
        palette: ClaudeThemePalette,
        fontSize: Double,
        renderWidth: CGFloat,
        prioritizedProjectPath: String? = nil,
        prioritizedSessionID: String? = nil
    ) {
        let renderSignature = TranscriptPrerenderRenderSignature(
            palette: palette,
            fontSize: fontSize,
            renderWidth: renderWidth
        )

        for session in orderedSessions(
            from: sessions,
            prioritizedProjectPath: prioritizedProjectPath,
            prioritizedSessionID: prioritizedSessionID
        ) {
            let snapshot = TranscriptConversationSnapshot.resolve(for: session)
            purgeStaleState(forFilePath: snapshot.filePath, keeping: snapshot)

            if preparedRenderSignatures[snapshot, default: []].contains(renderSignature.cacheKey) {
                continue
            }

            var queuedSignatures = queuedRenderSignatures[snapshot, default: []]
            guard queuedSignatures.insert(renderSignature.cacheKey).inserted else {
                continue
            }

            queuedRenderSignatures[snapshot] = queuedSignatures
            pendingJobs.append(
                TranscriptConversationPrerenderJob(
                    session: session,
                    snapshot: snapshot,
                    palette: palette,
                    fontSize: fontSize,
                    renderWidth: max(1, ceil(renderWidth)),
                    renderSignature: renderSignature
                )
            )
        }

        startWorkerIfNeeded()
    }

    private func conversation(for snapshot: TranscriptConversationSnapshot) async -> [Message] {
        if let cachedConversation = cachedConversation(for: snapshot) {
            return cachedConversation
        }

        if let inFlightLoad = inFlightConversationLoads[snapshot] {
            return await inFlightLoad.value
        }

        let filePath = snapshot.filePath
        let agent = snapshot.agent
        let loadTask = Task.detached(priority: .utility) { () -> [Message] in
            switch agent {
            case .claude:
                return SessionStore.loadConversation(fromFileAtPath: filePath)
            case .codex:
                return CodexSessionLoader.loadConversation(fromFileAtPath: filePath)
            case .openclaw:
                return OpenClawSessionLoader.loadConversation(fromFileAtPath: filePath)
            }
        }
        inFlightConversationLoads[snapshot] = loadTask

        let loadedConversation = await loadTask.value
        inFlightConversationLoads.removeValue(forKey: snapshot)
        storeConversation(loadedConversation, for: snapshot)
        return loadedConversation
    }

    private func cachedConversation(
        for snapshot: TranscriptConversationSnapshot
    ) -> [Message]? {
        guard let cachedConversation = cachedConversations[snapshot] else {
            return nil
        }

        cachedConversationOrder.removeAll { $0 == snapshot }
        cachedConversationOrder.append(snapshot)
        return cachedConversation
    }

    private func storeConversation(
        _ conversation: [Message],
        for snapshot: TranscriptConversationSnapshot
    ) {
        purgeStaleState(forFilePath: snapshot.filePath, keeping: snapshot)
        cachedConversations[snapshot] = conversation
        cachedConversationOrder.removeAll { $0 == snapshot }
        cachedConversationOrder.append(snapshot)
        trimConversationCacheIfNeeded()
    }

    private func trimConversationCacheIfNeeded() {
        while cachedConversationOrder.count > Self.maximumCachedConversationCount {
            let evictedSnapshot = cachedConversationOrder.removeFirst()
            cachedConversations.removeValue(forKey: evictedSnapshot)
        }
    }

    private func purgeStaleState(
        forFilePath filePath: String,
        keeping currentSnapshot: TranscriptConversationSnapshot
    ) {
        let staleSnapshots = Set(
            cachedConversations.keys
                .filter { $0.filePath == filePath && $0 != currentSnapshot }
            + preparedRenderSignatures.keys
                .filter { $0.filePath == filePath && $0 != currentSnapshot }
            + queuedRenderSignatures.keys
                .filter { $0.filePath == filePath && $0 != currentSnapshot }
            + inFlightConversationLoads.keys
                .filter { $0.filePath == filePath && $0 != currentSnapshot }
        )

        guard !staleSnapshots.isEmpty else {
            return
        }

        for snapshot in staleSnapshots {
            cachedConversations.removeValue(forKey: snapshot)
            preparedRenderSignatures.removeValue(forKey: snapshot)
            queuedRenderSignatures.removeValue(forKey: snapshot)
            inFlightConversationLoads.removeValue(forKey: snapshot)
        }

        cachedConversationOrder.removeAll { staleSnapshots.contains($0) }
    }

    private func orderedSessions(
        from sessions: [Session],
        prioritizedProjectPath: String?,
        prioritizedSessionID: String?
    ) -> [Session] {
        var seenFilePaths = Set<String>()
        let uniqueSessions = sessions.filter { seenFilePaths.insert($0.filePath).inserted }

        return uniqueSessions.sorted { lhs, rhs in
            let lhsPrioritizedSession = lhs.sessionId == prioritizedSessionID
            let rhsPrioritizedSession = rhs.sessionId == prioritizedSessionID
            if lhsPrioritizedSession != rhsPrioritizedSession {
                return lhsPrioritizedSession && !rhsPrioritizedSession
            }

            let lhsPrioritizedProject = lhs.projectPath == prioritizedProjectPath
            let rhsPrioritizedProject = rhs.projectPath == prioritizedProjectPath
            if lhsPrioritizedProject != rhsPrioritizedProject {
                return lhsPrioritizedProject && !rhsPrioritizedProject
            }

            if lhs.lastActivityAt != rhs.lastActivityAt {
                return lhs.lastActivityAt > rhs.lastActivityAt
            }

            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp > rhs.timestamp
            }

            return lhs.sessionId < rhs.sessionId
        }
    }

    private func startWorkerIfNeeded() {
        guard workerTask == nil else {
            return
        }

        workerTask = Task(priority: .utility) { [self] in
            await runWorker()
        }
    }

    private func runWorker() async {
        while let job = dequeueJob() {
            if Task.isCancelled {
                complete(job, prepared: false)
                continue
            }

            let latestSnapshot = TranscriptConversationSnapshot.resolve(filePath: job.session.filePath, agent: job.session.agent)
            if latestSnapshot != job.snapshot {
                complete(job, prepared: false)
                enqueuePreload(
                    for: [job.session],
                    palette: job.palette,
                    fontSize: job.fontSize,
                    renderWidth: job.renderWidth,
                    prioritizedProjectPath: job.session.projectPath,
                    prioritizedSessionID: job.session.sessionId
                )
                continue
            }

            let loadedConversation = await conversation(for: latestSnapshot)
            let texts = TranscriptRichTextRenderer.preloadableTexts(from: loadedConversation)

            if !texts.isEmpty {
                let htmlDocuments = await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .utility).async {
                        continuation.resume(
                            returning: texts.map {
                                TranscriptHTMLDocumentCache.shared.htmlDocument(
                                    for: $0,
                                    palette: job.palette,
                                    fontSize: job.fontSize
                                )
                            }
                        )
                    }
                }

                if !Task.isCancelled {
                    await TranscriptHTMLLayoutPreloader.shared.preload(
                        htmlDocuments: htmlDocuments,
                        baseURL: TranscriptRichTextRenderer.baseURL,
                        width: job.renderWidth
                    )
                }
            }

            complete(job, prepared: !Task.isCancelled)
        }

        workerTask = nil
        if !pendingJobs.isEmpty {
            startWorkerIfNeeded()
        }
    }

    private func dequeueJob() -> TranscriptConversationPrerenderJob? {
        guard !pendingJobs.isEmpty else {
            return nil
        }

        return pendingJobs.removeFirst()
    }

    private func complete(
        _ job: TranscriptConversationPrerenderJob,
        prepared: Bool
    ) {
        queuedRenderSignatures[job.snapshot]?.remove(job.renderSignature.cacheKey)
        if queuedRenderSignatures[job.snapshot]?.isEmpty == true {
            queuedRenderSignatures.removeValue(forKey: job.snapshot)
        }

        if prepared {
            preparedRenderSignatures[job.snapshot, default: []].insert(job.renderSignature.cacheKey)
        }
    }
}

private final class TranscriptHTMLContainerView: NSView {
    let webView: WKWebView

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)

        webView.translatesAutoresizingMaskIntoConstraints = false
        let scrollPassthroughView = ScrollPassthroughView()
        scrollPassthroughView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(webView)
        addSubview(scrollPassthroughView)

        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollPassthroughView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollPassthroughView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollPassthroughView.topAnchor.constraint(equalTo: topAnchor),
            scrollPassthroughView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class ScrollPassthroughView: NSView {
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard NSApp.currentEvent?.type == .scrollWheel else {
            return nil
        }

        return self
    }

    override func scrollWheel(with event: NSEvent) {
        if let ancestorScrollView = ancestorScrollView() {
            ancestorScrollView.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    private func ancestorScrollView() -> NSScrollView? {
        var currentView = superview

        while let view = currentView {
            if let scrollView = view as? NSScrollView {
                return scrollView
            }
            currentView = view.superview
        }

        return nil
    }
}
