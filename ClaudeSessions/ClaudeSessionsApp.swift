import AppKit
import SwiftUI

struct ClaudeWindowChromeMetrics {
    let topBandHeight: CGFloat
    let trafficLightClearanceLeading: CGFloat
    let topBandControlTopInset: CGFloat
    let panelHeaderTopPadding: CGFloat

    static let `default` = ClaudeWindowChromeMetrics(
        topBandHeight: 46,
        trafficLightClearanceLeading: 86,
        topBandControlTopInset: 5,
        panelHeaderTopPadding: 8
    )
}

private struct ClaudeWindowChromeMetricsKey: EnvironmentKey {
    static let defaultValue = ClaudeWindowChromeMetrics.default
}

extension EnvironmentValues {
    var claudeWindowChromeMetrics: ClaudeWindowChromeMetrics {
        get { self[ClaudeWindowChromeMetricsKey.self] }
        set { self[ClaudeWindowChromeMetricsKey.self] = newValue }
    }
}

@main
struct ClaudeSessionsApp: App {
    @StateObject private var store = SessionStore()
    @StateObject private var themeStore = ClaudeThemeStore()
    private let chromeMetrics = ClaudeWindowChromeMetrics.default

    var body: some Scene {
        WindowGroup {
            ContentView()
                .overlay(alignment: .topLeading) {
                    ClaudeWindowConfigurator()
                        .frame(width: 0, height: 0)
                }
                .environmentObject(store)
                .environmentObject(themeStore)
                .environment(\.claudeThemePalette, themeStore.palette)
                .environment(\.claudePanelSurfaceConfiguration, themeStore.panelSurfaceConfiguration)
                .environment(\.claudeTranscriptFontSize, themeStore.transcriptFontSize)
                .environment(\.claudeWindowChromeMetrics, chromeMetrics)
                .preferredColorScheme(themeStore.appearanceMode.preferredColorScheme)
                .frame(minWidth: 1040, minHeight: 500)
                .task {
                    TranscriptHTMLWebViewRuntime.shared.prewarmIfNeeded()
                }
        }
        .defaultSize(width: 1200, height: 700)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .toolbar) {
                Divider()

                Button("Increase Detail Text Size") {
                    themeStore.increaseTranscriptFontSize()
                }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(themeStore.transcriptFontSize >= ClaudeTheme.maximumTranscriptFontSize)

                Button("Decrease Detail Text Size") {
                    themeStore.decreaseTranscriptFontSize()
                }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(themeStore.transcriptFontSize <= ClaudeTheme.minimumTranscriptFontSize)

                Button("Reset Detail Text Size") {
                    themeStore.resetTranscriptFontSize()
                }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(themeStore.transcriptFontSize == ClaudeTheme.defaultTranscriptFontSize)
            }
        }
    }
}

final class TitleBarDragView: NSView {
    private static let titleBarHeight: CGFloat = 46

    private var preZoomFrame: NSRect?

    override func mouseDown(with event: NSEvent) {
        guard let window else {
            super.mouseDown(with: event)
            return
        }

        if event.clickCount == 2 {
            if let savedFrame = preZoomFrame {
                // Restore to previous size
                window.setFrame(savedFrame, display: true, animate: true)
                preZoomFrame = nil
            } else {
                // Maximize to screen visible frame
                preZoomFrame = window.frame
                if let screen = window.screen {
                    window.setFrame(screen.visibleFrame, display: true, animate: true)
                }
            }
            return
        }

        window.performDrag(with: event)
    }

    /// Region where the sidebar toggle button lives (set from SwiftUI)
    static var sidebarToggleExclusionRect: NSRect = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        let titleBarRect = NSRect(
            x: 0,
            y: bounds.height - Self.titleBarHeight,
            width: bounds.width,
            height: Self.titleBarHeight
        )

        guard titleBarRect.contains(localPoint) else {
            return nil
        }

        guard let window, let contentView = window.contentView else {
            return self
        }

        let windowPoint = convert(localPoint, to: nil)
        let contentPoint = contentView.convert(windowPoint, from: nil)

        // Don't intercept clicks on traffic light buttons
        for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = window.standardWindowButton(buttonType) {
                let buttonFrame = button.convert(button.bounds, to: contentView)
                if buttonFrame.contains(contentPoint) {
                    return nil
                }
            }
        }

        // Don't intercept clicks on the sidebar toggle button area
        // The rect is in window content coordinates (origin top-left in SwiftUI terms)
        // Convert to NSView coordinates (origin bottom-left)
        if Self.sidebarToggleExclusionRect != .zero {
            let flippedRect = NSRect(
                x: Self.sidebarToggleExclusionRect.origin.x,
                y: bounds.height - Self.sidebarToggleExclusionRect.origin.y - Self.sidebarToggleExclusionRect.height,
                width: Self.sidebarToggleExclusionRect.width,
                height: Self.sidebarToggleExclusionRect.height
            )
            if flippedRect.contains(localPoint) {
                return nil
            }
        }

        return self
    }
}

private struct ClaudeWindowConfigurator: NSViewRepresentable {
    private static let trafficLightLeadingInset: CGFloat = 18

    final class Coordinator {
        weak var configuredWindow: NSWindow?
        var titleBarDragView: TitleBarDragView?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = nsView.window else {
                return
            }

            if context.coordinator.configuredWindow !== window {
                context.coordinator.configuredWindow = window
                window.title = ""
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.styleMask.insert(.fullSizeContentView)
                window.isMovableByWindowBackground = false
                window.standardWindowButton(.closeButton)?.isHidden = false
                window.standardWindowButton(.miniaturizeButton)?.isHidden = false
                window.standardWindowButton(.zoomButton)?.isHidden = false

                if let themeFrame = window.contentView?.superview {
                    let dragView = TitleBarDragView()
                    dragView.translatesAutoresizingMaskIntoConstraints = false
                    themeFrame.addSubview(dragView, positioned: .above, relativeTo: nil)
                    NSLayoutConstraint.activate([
                        dragView.leadingAnchor.constraint(equalTo: themeFrame.leadingAnchor),
                        dragView.trailingAnchor.constraint(equalTo: themeFrame.trailingAnchor),
                        dragView.topAnchor.constraint(equalTo: themeFrame.topAnchor),
                        dragView.bottomAnchor.constraint(equalTo: themeFrame.bottomAnchor),
                    ])
                    context.coordinator.titleBarDragView = dragView
                }
            }

            repositionTrafficLights(in: window)
        }
    }

    private static let trafficLightTopInset: CGFloat = 7

    private func repositionTrafficLights(in window: NSWindow) {
        guard
            let closeButton = window.standardWindowButton(.closeButton),
            let miniaturizeButton = window.standardWindowButton(.miniaturizeButton),
            let zoomButton = window.standardWindowButton(.zoomButton)
        else {
            return
        }

        let buttons = [closeButton, miniaturizeButton, zoomButton]
        let spacing = miniaturizeButton.frame.minX - closeButton.frame.maxX
        var nextX = Self.trafficLightLeadingInset

        for button in buttons {
            var frame = button.frame
            frame.origin.x = nextX
            // Move traffic lights down to align with the sidebar toggle button
            frame.origin.y -= Self.trafficLightTopInset
            button.setFrameOrigin(frame.origin)
            nextX += frame.width + spacing
        }
    }
}
