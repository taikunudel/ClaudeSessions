import AppKit
import SwiftUI

struct ClaudeThemeColorValue: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(color: Color) {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.red = Double(nsColor.redComponent)
        self.green = Double(nsColor.greenComponent)
        self.blue = Double(nsColor.blueComponent)
        self.alpha = Double(nsColor.alphaComponent)
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    func cssRGBA(alpha overrideAlpha: Double? = nil) -> String {
        let resolvedAlpha = overrideAlpha ?? alpha
        return String(
            format: "rgba(%d, %d, %d, %.3f)",
            Int(round(red * 255)),
            Int(round(green * 255)),
            Int(round(blue * 255)),
            resolvedAlpha
        )
    }
}

enum ClaudeAppearanceMode: String, Codable, CaseIterable, Identifiable {
    case dark
    case light

    var id: String { rawValue }

    var preferredColorScheme: ColorScheme {
        switch self {
        case .dark:
            return .dark
        case .light:
            return .light
        }
    }

    var iconName: String {
        switch self {
        case .dark:
            return "moon.stars.fill"
        case .light:
            return "sun.max.fill"
        }
    }

    var toggleLabel: String {
        switch self {
        case .dark:
            return "Light Mode"
        case .light:
            return "Dark Mode"
        }
    }
}

enum ClaudePanelRole: String, Codable, CaseIterable, Identifiable {
    case sidebar
    case browser
    case detail

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sidebar:
            return "Left Panel"
        case .browser:
            return "Middle Panel"
        case .detail:
            return "Right Panel"
        }
    }
}

enum ClaudePanelSurfaceStyle: String, Codable, CaseIterable, Identifiable {
    case solid
    case frosted
    case liquidRegular
    case liquidClear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solid:
            return "Solid"
        case .frosted:
            return "Blur Glass"
        case .liquidRegular:
            return "Liquid"
        case .liquidClear:
            return "Liquid Clear"
        }
    }

    var effectLabel: String {
        switch self {
        case .solid:
            return "Density"
        case .frosted:
            return "Blur"
        case .liquidRegular, .liquidClear:
            return "Glass Tone"
        }
    }
}

struct ClaudePanelSurfaceSettings: Codable, Equatable {
    var style: ClaudePanelSurfaceStyle
    var transparency: Double
    var effectStrength: Double

    init(
        style: ClaudePanelSurfaceStyle,
        transparency: Double,
        effectStrength: Double
    ) {
        self.style = style
        self.transparency = Self.clamp(transparency)
        self.effectStrength = Self.clamp(effectStrength)
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}

struct ClaudePanelSurfaceConfiguration: Codable, Equatable {
    var sidebar: ClaudePanelSurfaceSettings
    var browser: ClaudePanelSurfaceSettings
    var detail: ClaudePanelSurfaceSettings

    static let `default` = ClaudePanelSurfaceConfiguration(
        sidebar: ClaudePanelSurfaceSettings(style: .frosted, transparency: 0.34, effectStrength: 0.55),
        browser: ClaudePanelSurfaceSettings(style: .solid, transparency: 0.12, effectStrength: 0.30),
        detail: ClaudePanelSurfaceSettings(style: .solid, transparency: 0.10, effectStrength: 0.30)
    )

    subscript(role: ClaudePanelRole) -> ClaudePanelSurfaceSettings {
        get {
            switch role {
            case .sidebar:
                return sidebar
            case .browser:
                return browser
            case .detail:
                return detail
            }
        }
        set {
            switch role {
            case .sidebar:
                sidebar = newValue
            case .browser:
                browser = newValue
            case .detail:
                detail = newValue
            }
        }
    }
}

struct ClaudeThemePalette: Codable, Equatable {
    var accentValue: ClaudeThemeColorValue
    var accentDeepValue: ClaudeThemeColorValue
    var accentSoftValue: ClaudeThemeColorValue
    var warmValue: ClaudeThemeColorValue
    var warmSoftValue: ClaudeThemeColorValue
    var primaryTextValue: ClaudeThemeColorValue
    var secondaryTextValue: ClaudeThemeColorValue
    var sessionIndexValue: ClaudeThemeColorValue
    var sessionTimeValue: ClaudeThemeColorValue
    var userTitleValue: ClaudeThemeColorValue
    var generatedTitleValue: ClaudeThemeColorValue
    var backgroundTopValue: ClaudeThemeColorValue
    var backgroundMiddleValue: ClaudeThemeColorValue
    var backgroundBottomValue: ClaudeThemeColorValue
    var panelFillValue: ClaudeThemeColorValue
    var panelHighlightValue: ClaudeThemeColorValue

    init(
        accentValue: ClaudeThemeColorValue,
        accentDeepValue: ClaudeThemeColorValue,
        accentSoftValue: ClaudeThemeColorValue,
        warmValue: ClaudeThemeColorValue,
        warmSoftValue: ClaudeThemeColorValue,
        primaryTextValue: ClaudeThemeColorValue,
        secondaryTextValue: ClaudeThemeColorValue,
        sessionIndexValue: ClaudeThemeColorValue,
        sessionTimeValue: ClaudeThemeColorValue,
        userTitleValue: ClaudeThemeColorValue,
        generatedTitleValue: ClaudeThemeColorValue,
        backgroundTopValue: ClaudeThemeColorValue,
        backgroundMiddleValue: ClaudeThemeColorValue,
        backgroundBottomValue: ClaudeThemeColorValue,
        panelFillValue: ClaudeThemeColorValue,
        panelHighlightValue: ClaudeThemeColorValue
    ) {
        self.accentValue = accentValue
        self.accentDeepValue = accentDeepValue
        self.accentSoftValue = accentSoftValue
        self.warmValue = warmValue
        self.warmSoftValue = warmSoftValue
        self.primaryTextValue = primaryTextValue
        self.secondaryTextValue = secondaryTextValue
        self.sessionIndexValue = sessionIndexValue
        self.sessionTimeValue = sessionTimeValue
        self.userTitleValue = userTitleValue
        self.generatedTitleValue = generatedTitleValue
        self.backgroundTopValue = backgroundTopValue
        self.backgroundMiddleValue = backgroundMiddleValue
        self.backgroundBottomValue = backgroundBottomValue
        self.panelFillValue = panelFillValue
        self.panelHighlightValue = panelHighlightValue
    }

    private enum CodingKeys: String, CodingKey {
        case accentValue
        case accentDeepValue
        case accentSoftValue
        case warmValue
        case warmSoftValue
        case primaryTextValue
        case secondaryTextValue
        case sessionIndexValue
        case sessionTimeValue
        case userTitleValue
        case generatedTitleValue
        case backgroundTopValue
        case backgroundMiddleValue
        case backgroundBottomValue
        case panelFillValue
        case panelHighlightValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        accentValue = try container.decode(ClaudeThemeColorValue.self, forKey: .accentValue)
        accentDeepValue = try container.decode(ClaudeThemeColorValue.self, forKey: .accentDeepValue)
        accentSoftValue = try container.decode(ClaudeThemeColorValue.self, forKey: .accentSoftValue)
        warmValue = try container.decode(ClaudeThemeColorValue.self, forKey: .warmValue)
        warmSoftValue = try container.decode(ClaudeThemeColorValue.self, forKey: .warmSoftValue)
        primaryTextValue = try container.decode(ClaudeThemeColorValue.self, forKey: .primaryTextValue)
        secondaryTextValue = try container.decode(ClaudeThemeColorValue.self, forKey: .secondaryTextValue)
        sessionIndexValue = try container.decodeIfPresent(ClaudeThemeColorValue.self, forKey: .sessionIndexValue) ?? accentValue
        sessionTimeValue = try container.decodeIfPresent(ClaudeThemeColorValue.self, forKey: .sessionTimeValue) ?? accentValue
        userTitleValue = try container.decodeIfPresent(ClaudeThemeColorValue.self, forKey: .userTitleValue) ?? accentValue
        generatedTitleValue = try container.decodeIfPresent(ClaudeThemeColorValue.self, forKey: .generatedTitleValue) ?? primaryTextValue
        backgroundTopValue = try container.decode(ClaudeThemeColorValue.self, forKey: .backgroundTopValue)
        backgroundMiddleValue = try container.decode(ClaudeThemeColorValue.self, forKey: .backgroundMiddleValue)
        backgroundBottomValue = try container.decode(ClaudeThemeColorValue.self, forKey: .backgroundBottomValue)
        panelFillValue = try container.decode(ClaudeThemeColorValue.self, forKey: .panelFillValue)
        panelHighlightValue = try container.decode(ClaudeThemeColorValue.self, forKey: .panelHighlightValue)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(accentValue, forKey: .accentValue)
        try container.encode(accentDeepValue, forKey: .accentDeepValue)
        try container.encode(accentSoftValue, forKey: .accentSoftValue)
        try container.encode(warmValue, forKey: .warmValue)
        try container.encode(warmSoftValue, forKey: .warmSoftValue)
        try container.encode(primaryTextValue, forKey: .primaryTextValue)
        try container.encode(secondaryTextValue, forKey: .secondaryTextValue)
        try container.encode(sessionIndexValue, forKey: .sessionIndexValue)
        try container.encode(sessionTimeValue, forKey: .sessionTimeValue)
        try container.encode(userTitleValue, forKey: .userTitleValue)
        try container.encode(generatedTitleValue, forKey: .generatedTitleValue)
        try container.encode(backgroundTopValue, forKey: .backgroundTopValue)
        try container.encode(backgroundMiddleValue, forKey: .backgroundMiddleValue)
        try container.encode(backgroundBottomValue, forKey: .backgroundBottomValue)
        try container.encode(panelFillValue, forKey: .panelFillValue)
        try container.encode(panelHighlightValue, forKey: .panelHighlightValue)
    }

    static let terminalDefault = ClaudeThemePalette(
        accentValue: ClaudeThemeColorValue(red: 0.46, green: 0.67, blue: 0.98),
        accentDeepValue: ClaudeThemeColorValue(red: 0.27, green: 0.49, blue: 0.90),
        accentSoftValue: ClaudeThemeColorValue(red: 0.21, green: 0.25, blue: 0.33),
        warmValue: ClaudeThemeColorValue(red: 0.96, green: 0.74, blue: 0.47),
        warmSoftValue: ClaudeThemeColorValue(red: 0.29, green: 0.24, blue: 0.18),
        primaryTextValue: ClaudeThemeColorValue(red: 0.95, green: 0.96, blue: 0.99),
        secondaryTextValue: ClaudeThemeColorValue(red: 0.65, green: 0.70, blue: 0.78),
        sessionIndexValue: ClaudeThemeColorValue(red: 0.58, green: 0.70, blue: 0.92),
        sessionTimeValue: ClaudeThemeColorValue(red: 0.58, green: 0.70, blue: 0.92),
        userTitleValue: ClaudeThemeColorValue(red: 0.46, green: 0.67, blue: 0.98),
        generatedTitleValue: ClaudeThemeColorValue(red: 0.95, green: 0.96, blue: 0.99),
        backgroundTopValue: ClaudeThemeColorValue(red: 0.09, green: 0.10, blue: 0.14),
        backgroundMiddleValue: ClaudeThemeColorValue(red: 0.09, green: 0.10, blue: 0.14),
        backgroundBottomValue: ClaudeThemeColorValue(red: 0.09, green: 0.10, blue: 0.14),
        panelFillValue: ClaudeThemeColorValue(red: 0.19, green: 0.20, blue: 0.26, alpha: 0.58),
        panelHighlightValue: ClaudeThemeColorValue(red: 0.23, green: 0.24, blue: 0.31, alpha: 0.76)
    )

    static let paperDefault = ClaudeThemePalette(
        accentValue: ClaudeThemeColorValue(red: 0.24, green: 0.45, blue: 0.89),
        accentDeepValue: ClaudeThemeColorValue(red: 0.17, green: 0.34, blue: 0.75),
        accentSoftValue: ClaudeThemeColorValue(red: 0.88, green: 0.92, blue: 0.98),
        warmValue: ClaudeThemeColorValue(red: 0.83, green: 0.58, blue: 0.22),
        warmSoftValue: ClaudeThemeColorValue(red: 0.98, green: 0.93, blue: 0.85),
        primaryTextValue: ClaudeThemeColorValue(red: 0.15, green: 0.18, blue: 0.24),
        secondaryTextValue: ClaudeThemeColorValue(red: 0.40, green: 0.45, blue: 0.54),
        sessionIndexValue: ClaudeThemeColorValue(red: 0.24, green: 0.45, blue: 0.89),
        sessionTimeValue: ClaudeThemeColorValue(red: 0.24, green: 0.45, blue: 0.89),
        userTitleValue: ClaudeThemeColorValue(red: 0.24, green: 0.45, blue: 0.89),
        generatedTitleValue: ClaudeThemeColorValue(red: 0.15, green: 0.18, blue: 0.24),
        backgroundTopValue: ClaudeThemeColorValue(red: 0.94, green: 0.95, blue: 0.97),
        backgroundMiddleValue: ClaudeThemeColorValue(red: 0.94, green: 0.95, blue: 0.97),
        backgroundBottomValue: ClaudeThemeColorValue(red: 0.94, green: 0.95, blue: 0.97),
        panelFillValue: ClaudeThemeColorValue(red: 1.00, green: 1.00, blue: 1.00, alpha: 0.88),
        panelHighlightValue: ClaudeThemeColorValue(red: 0.89, green: 0.92, blue: 0.97, alpha: 0.98)
    )

    private var usesLightSurfaces: Bool {
        backgroundMiddleValue.red + backgroundMiddleValue.green + backgroundMiddleValue.blue > 1.8
    }

    var accent: Color { accentValue.color }
    var accentDeep: Color { accentDeepValue.color }
    var accentSoft: Color { accentSoftValue.color }
    var warm: Color { warmValue.color }
    var warmSoft: Color { warmSoftValue.color }
    var primaryText: Color { primaryTextValue.color }
    var secondaryText: Color { secondaryTextValue.color }
    var sessionIndex: Color { sessionIndexValue.color }
    var sessionTime: Color { sessionTimeValue.color }
    var userTitle: Color { userTitleValue.color }
    var generatedTitle: Color { generatedTitleValue.color }
    var backgroundBase: Color { backgroundMiddleValue.color }
    var panelFill: Color { panelFillValue.color }
    var panelHighlight: Color { panelHighlightValue.color }
    var subtleBorder: Color { usesLightSurfaces ? Color.black.opacity(0.08) : Color.white.opacity(0.10) }
    var brightBorder: Color { usesLightSurfaces ? Color.black.opacity(0.14) : Color.white.opacity(0.17) }
    var shadow: Color { usesLightSurfaces ? Color.black.opacity(0.08) : Color.black.opacity(0.18) }

    var htmlForeground: String { primaryTextValue.cssRGBA() }
    var htmlSecondary: String { secondaryTextValue.cssRGBA() }
    var htmlAccent: String { accentValue.cssRGBA() }
    var htmlAccentSoft: String { accentValue.cssRGBA(alpha: 0.14) }
    var htmlBorder: String { accentValue.cssRGBA(alpha: 0.18) }
    var htmlQuoteBackground: String { accentValue.cssRGBA(alpha: 0.05) }
    var htmlTableHeaderBackground: String { accentValue.cssRGBA(alpha: 0.07) }
    var htmlCodeBackground: String { panelFillValue.cssRGBA(alpha: 0.92) }
    var htmlStrong: String { primaryTextValue.cssRGBA(alpha: 1) }
    var htmlEmphasis: String { primaryTextValue.cssRGBA(alpha: 0.85) }
    var htmlInlineCode: String { accentValue.cssRGBA(alpha: 0.92) }
}

enum ClaudeTheme {
    static let defaultPalette = ClaudeThemePalette.terminalDefault
    static let lightPalette = ClaudeThemePalette.paperDefault
    static let defaultPanelSurfaceConfiguration = ClaudePanelSurfaceConfiguration.default
    static let defaultTranscriptFontSize = 15.0
    static let minimumTranscriptFontSize = 8.0
    static let maximumTranscriptFontSize = 26.0
    static let transcriptFontStep = 1.0

    static func defaultPalette(for appearanceMode: ClaudeAppearanceMode) -> ClaudeThemePalette {
        switch appearanceMode {
        case .dark:
            return defaultPalette
        case .light:
            return lightPalette
        }
    }

    static func detailFontScale(for transcriptFontSize: Double) -> Double {
        transcriptFontSize / defaultTranscriptFontSize
    }
}

@MainActor
final class ClaudeThemeStore: ObservableObject {
    private static let darkPaletteDefaultsKey = "ClaudeThemePalette.dark"
    private static let lightPaletteDefaultsKey = "ClaudeThemePalette.light"
    private static let appearanceModeDefaultsKey = "ClaudeThemeAppearanceMode"
    private static let panelSurfaceConfigurationDefaultsKey = "ClaudeThemePanelSurfaceConfiguration"
    private static let transcriptFontSizeDefaultsKey = "ClaudeThemeTranscriptFontSize"
    private let userDefaults: UserDefaults

    @Published private var darkPaletteStorage: ClaudeThemePalette {
        didSet {
            persistPalette(
                darkPaletteStorage,
                key: Self.darkPaletteDefaultsKey,
                defaultPalette: ClaudeTheme.defaultPalette(for: .dark)
            )
        }
    }

    @Published private var lightPaletteStorage: ClaudeThemePalette {
        didSet {
            persistPalette(
                lightPaletteStorage,
                key: Self.lightPaletteDefaultsKey,
                defaultPalette: ClaudeTheme.defaultPalette(for: .light)
            )
        }
    }

    @Published var appearanceMode: ClaudeAppearanceMode {
        didSet {
            persistAppearanceMode()
        }
    }

    @Published var panelSurfaceConfiguration: ClaudePanelSurfaceConfiguration {
        didSet {
            persistPanelSurfaceConfiguration()
        }
    }

    @Published var transcriptFontSize: Double {
        didSet {
            let clampedValue = Self.clampedFontSize(transcriptFontSize)
            if clampedValue != transcriptFontSize {
                transcriptFontSize = clampedValue
                return
            }
            persistTranscriptFontSize()
        }
    }

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        self.darkPaletteStorage = Self.loadPalette(
            from: userDefaults,
            key: Self.darkPaletteDefaultsKey,
            defaultPalette: ClaudeTheme.defaultPalette(for: .dark)
        )
        self.lightPaletteStorage = Self.loadPalette(
            from: userDefaults,
            key: Self.lightPaletteDefaultsKey,
            defaultPalette: ClaudeTheme.defaultPalette(for: .light)
        )
        self.appearanceMode = ClaudeAppearanceMode(
            rawValue: userDefaults.string(forKey: Self.appearanceModeDefaultsKey) ?? ""
        ) ?? .dark
        self.panelSurfaceConfiguration = Self.loadPanelSurfaceConfiguration(from: userDefaults)

        if userDefaults.object(forKey: Self.transcriptFontSizeDefaultsKey) != nil {
            self.transcriptFontSize = Self.clampedFontSize(
                userDefaults.double(forKey: Self.transcriptFontSizeDefaultsKey)
            )
        } else {
            self.transcriptFontSize = ClaudeTheme.defaultTranscriptFontSize
        }
    }

    var palette: ClaudeThemePalette {
        switch appearanceMode {
        case .dark:
            return darkPaletteStorage
        case .light:
            return lightPaletteStorage
        }
    }

    var hasCustomPalette: Bool {
        palette != ClaudeTheme.defaultPalette(for: appearanceMode)
    }

    var hasCustomTranscriptFontSize: Bool {
        transcriptFontSize != ClaudeTheme.defaultTranscriptFontSize
    }

    var hasCustomPanelSurfaces: Bool {
        panelSurfaceConfiguration != ClaudeTheme.defaultPanelSurfaceConfiguration
    }

    var hasCustomSettings: Bool {
        hasCustomPalette || hasCustomTranscriptFontSize || hasCustomPanelSurfaces
    }

    func binding(for keyPath: WritableKeyPath<ClaudeThemePalette, ClaudeThemeColorValue>) -> Binding<Color> {
        Binding(
            get: { self.palette[keyPath: keyPath].color },
            set: { self.updatePalette(ClaudeThemeColorValue(color: $0), for: keyPath) }
        )
    }

    var transcriptFontSizeBinding: Binding<Double> {
        Binding(
            get: { self.transcriptFontSize },
            set: { self.transcriptFontSize = Self.clampedFontSize($0) }
        )
    }

    func panelSurfaceStyleBinding(for role: ClaudePanelRole) -> Binding<ClaudePanelSurfaceStyle> {
        Binding(
            get: { self.panelSurfaceConfiguration[role].style },
            set: { newStyle in
                self.updatePanelSurface(role: role) { $0.style = newStyle }
            }
        )
    }

    func panelTransparencyBinding(for role: ClaudePanelRole) -> Binding<Double> {
        Binding(
            get: { self.panelSurfaceConfiguration[role].transparency },
            set: { newValue in
                self.updatePanelSurface(role: role) { $0.transparency = min(max(newValue, 0), 1) }
            }
        )
    }

    func panelEffectStrengthBinding(for role: ClaudePanelRole) -> Binding<Double> {
        Binding(
            get: { self.panelSurfaceConfiguration[role].effectStrength },
            set: { newValue in
                self.updatePanelSurface(role: role) { $0.effectStrength = min(max(newValue, 0), 1) }
            }
        )
    }

    func reset() {
        switch appearanceMode {
        case .dark:
            darkPaletteStorage = ClaudeTheme.defaultPalette(for: .dark)
        case .light:
            lightPaletteStorage = ClaudeTheme.defaultPalette(for: .light)
        }
        panelSurfaceConfiguration = ClaudeTheme.defaultPanelSurfaceConfiguration
        transcriptFontSize = ClaudeTheme.defaultTranscriptFontSize
    }

    func toggleAppearanceMode() {
        appearanceMode = appearanceMode == .dark ? .light : .dark
    }

    func increaseTranscriptFontSize() {
        transcriptFontSize += ClaudeTheme.transcriptFontStep
    }

    func decreaseTranscriptFontSize() {
        transcriptFontSize -= ClaudeTheme.transcriptFontStep
    }

    func resetTranscriptFontSize() {
        transcriptFontSize = ClaudeTheme.defaultTranscriptFontSize
    }

    private func updatePalette(
        _ value: ClaudeThemeColorValue,
        for keyPath: WritableKeyPath<ClaudeThemePalette, ClaudeThemeColorValue>
    ) {
        let apply: (inout ClaudeThemePalette) -> Void = { palette in
            if keyPath == \ClaudeThemePalette.backgroundTopValue ||
                keyPath == \ClaudeThemePalette.backgroundMiddleValue ||
                keyPath == \ClaudeThemePalette.backgroundBottomValue {
                palette.backgroundTopValue = value
                palette.backgroundMiddleValue = value
                palette.backgroundBottomValue = value
            } else {
                palette[keyPath: keyPath] = value
            }
        }

        switch appearanceMode {
        case .dark:
            apply(&darkPaletteStorage)
        case .light:
            apply(&lightPaletteStorage)
        }
    }

    private func persistPalette(
        _ palette: ClaudeThemePalette,
        key: String,
        defaultPalette: ClaudeThemePalette
    ) {
        if palette == defaultPalette {
            userDefaults.removeObject(forKey: key)
            return
        }

        guard let data = try? JSONEncoder().encode(palette) else {
            return
        }

        userDefaults.set(data, forKey: key)
    }

    private func persistAppearanceMode() {
        if appearanceMode == .dark {
            userDefaults.removeObject(forKey: Self.appearanceModeDefaultsKey)
            return
        }

        userDefaults.set(appearanceMode.rawValue, forKey: Self.appearanceModeDefaultsKey)
    }

    private func updatePanelSurface(
        role: ClaudePanelRole,
        mutate: (inout ClaudePanelSurfaceSettings) -> Void
    ) {
        var configuration = panelSurfaceConfiguration
        var settings = configuration[role]
        mutate(&settings)
        configuration[role] = settings
        panelSurfaceConfiguration = configuration
    }

    private func persistPanelSurfaceConfiguration() {
        if panelSurfaceConfiguration == ClaudeTheme.defaultPanelSurfaceConfiguration {
            userDefaults.removeObject(forKey: Self.panelSurfaceConfigurationDefaultsKey)
            return
        }

        guard let data = try? JSONEncoder().encode(panelSurfaceConfiguration) else {
            return
        }

        userDefaults.set(data, forKey: Self.panelSurfaceConfigurationDefaultsKey)
    }

    private func persistTranscriptFontSize() {
        if transcriptFontSize == ClaudeTheme.defaultTranscriptFontSize {
            userDefaults.removeObject(forKey: Self.transcriptFontSizeDefaultsKey)
            return
        }

        userDefaults.set(transcriptFontSize, forKey: Self.transcriptFontSizeDefaultsKey)
    }

    private static func clampedFontSize(_ value: Double) -> Double {
        min(max(value, ClaudeTheme.minimumTranscriptFontSize), ClaudeTheme.maximumTranscriptFontSize)
    }

    private static func loadPalette(
        from userDefaults: UserDefaults,
        key: String,
        defaultPalette: ClaudeThemePalette
    ) -> ClaudeThemePalette {
        guard
            let data = userDefaults.data(forKey: key),
            let palette = try? JSONDecoder().decode(ClaudeThemePalette.self, from: data)
        else {
            return defaultPalette
        }

        return palette
    }

    private static func loadPanelSurfaceConfiguration(from userDefaults: UserDefaults) -> ClaudePanelSurfaceConfiguration {
        guard
            let data = userDefaults.data(forKey: Self.panelSurfaceConfigurationDefaultsKey),
            let configuration = try? JSONDecoder().decode(ClaudePanelSurfaceConfiguration.self, from: data)
        else {
            return ClaudeTheme.defaultPanelSurfaceConfiguration
        }

        return configuration
    }
}

private struct ClaudeThemePaletteKey: EnvironmentKey {
    static let defaultValue = ClaudeTheme.defaultPalette
}

extension EnvironmentValues {
    var claudeThemePalette: ClaudeThemePalette {
        get { self[ClaudeThemePaletteKey.self] }
        set { self[ClaudeThemePaletteKey.self] = newValue }
    }
}

private struct ClaudeTranscriptFontSizeKey: EnvironmentKey {
    static let defaultValue = ClaudeTheme.defaultTranscriptFontSize
}

extension EnvironmentValues {
    var claudeTranscriptFontSize: Double {
        get { self[ClaudeTranscriptFontSizeKey.self] }
        set { self[ClaudeTranscriptFontSizeKey.self] = newValue }
    }
}

private struct ClaudeDetailFontScaleKey: EnvironmentKey {
    static let defaultValue = 1.0
}

extension EnvironmentValues {
    var claudeDetailFontScale: Double {
        get { self[ClaudeDetailFontScaleKey.self] }
        set { self[ClaudeDetailFontScaleKey.self] = newValue }
    }
}

private struct ClaudePanelSurfaceConfigurationKey: EnvironmentKey {
    static let defaultValue = ClaudeTheme.defaultPanelSurfaceConfiguration
}

extension EnvironmentValues {
    var claudePanelSurfaceConfiguration: ClaudePanelSurfaceConfiguration {
        get { self[ClaudePanelSurfaceConfigurationKey.self] }
        set { self[ClaudePanelSurfaceConfigurationKey.self] = newValue }
    }
}

struct ClaudePanelSurfaceBackground: View {
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.claudePanelSurfaceConfiguration) private var configuration

    let role: ClaudePanelRole
    var extendIntoTopSafeArea = false

    private var settings: ClaudePanelSurfaceSettings {
        configuration[role]
    }

    var body: some View {
        Group {
            if extendIntoTopSafeArea {
                surfaceBody
                    .ignoresSafeArea(.container, edges: .top)
            } else {
                surfaceBody
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var surfaceBody: some View {
        ZStack {
            switch settings.style {
            case .solid:
                Rectangle()
                    .fill(theme.backgroundBase.opacity(solidOpacity))

            case .frosted:
                ClaudeVisualEffectBackground(material: frostedMaterial)
                    .opacity(materialOpacity)
                    .overlay(theme.backgroundBase.opacity(surfaceTintOpacity))

            case .liquidRegular, .liquidClear:
                if #available(macOS 26.0, *) {
                    ClaudeLiquidGlassBackground(
                        style: settings.style == .liquidClear ? .clear : .regular,
                        tintColor: liquidTintColor
                    )
                    .opacity(materialOpacity)
                } else {
                    ClaudeVisualEffectBackground(material: frostedMaterial)
                        .opacity(materialOpacity)
                        .overlay(theme.backgroundBase.opacity(surfaceTintOpacity * 0.9))
                }
            }
        }
    }

    private var solidOpacity: Double {
        switch role {
        case .sidebar:
            return min(max(0.90 - (settings.transparency * 0.96), 0.01), 0.90)
        case .browser, .detail:
            return 1 - (settings.transparency * 0.78)
        }
    }

    private var surfaceTintOpacity: Double {
        switch role {
        case .sidebar:
            let base = (1 - settings.transparency) * 0.12
            return min(max(base, 0), 0.12)
        case .browser, .detail:
            let base = 0.08 + ((1 - settings.transparency) * 0.30)
            return min(max(base, 0.04), 0.42)
        }
    }

    private var materialOpacity: Double {
        switch role {
        case .sidebar:
            return min(max(0.06 + ((1 - settings.transparency) * 0.94), 0.06), 1)
        case .browser, .detail:
            return 1
        }
    }

    private var liquidTintColor: NSColor? {
        let alpha: Double
        switch role {
        case .sidebar:
            alpha = min(max((1 - settings.transparency) * (0.03 + settings.effectStrength * 0.07), 0), 0.08)
        case .browser, .detail:
            alpha = min(max((1 - settings.transparency) * (0.12 + settings.effectStrength * 0.24), 0), 0.45)
        }

        guard alpha > 0.001 else {
            return nil
        }

        return NSColor(theme.backgroundBase).withAlphaComponent(alpha)
    }

    private var frostedMaterial: NSVisualEffectView.Material {
        switch role {
        case .sidebar:
            if settings.transparency > 0.82 {
                return .underWindowBackground
            }
            switch settings.effectStrength {
            case ..<0.34:
                return .underWindowBackground
            case ..<0.67:
                return .sidebar
            default:
                return .hudWindow
            }
        case .browser:
            switch settings.effectStrength {
            case ..<0.34:
                return .underPageBackground
            case ..<0.67:
                return .headerView
            default:
                return .windowBackground
            }
        case .detail:
            switch settings.effectStrength {
            case ..<0.34:
                return .underPageBackground
            case ..<0.67:
                return .windowBackground
            default:
                return .hudWindow
            }
        }
    }
}

private struct ClaudeVisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = .behindWindow
        nsView.state = .active
    }
}

@available(macOS 26.0, *)
private struct ClaudeLiquidGlassBackground: NSViewRepresentable {
    let style: NSGlassEffectView.Style
    let tintColor: NSColor?

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = style
        view.tintColor = tintColor
        view.cornerRadius = 0
        return view
    }

    func updateNSView(_ nsView: NSGlassEffectView, context: Context) {
        nsView.style = style
        nsView.tintColor = tintColor
        nsView.cornerRadius = 0
    }
}

struct ClaudeStatPill: View {
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.claudeDetailFontScale) private var detailFontScale

    let label: String
    let value: String
    var tint: Color? = nil
    var emphasized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: scaledSize(11, minimum: 10, maximum: 16), weight: .medium))
                .foregroundStyle(theme.secondaryText)

            Text(value)
                .font(
                    .system(
                        size: scaledSize(emphasized ? 17 : 15, minimum: 12, maximum: emphasized ? 24 : 22),
                        weight: .semibold
                    )
                )
                .monospacedDigit()
                .foregroundStyle(tint ?? (emphasized ? theme.accent : theme.primaryText))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.panelFill.opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(theme.subtleBorder, lineWidth: 1)
        )
    }

    private func scaledSize(_ base: CGFloat, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        let scaled = base * CGFloat(detailFontScale)
        return Swift.min(Swift.max(scaled, minimum), maximum)
    }
}

struct ClaudeBackdrop: View {
    @Environment(\.claudeThemePalette) private var theme

    var body: some View {
        theme.backgroundBase
        .ignoresSafeArea()
    }
}

private struct ClaudePanelModifier: ViewModifier {
    @Environment(\.claudeThemePalette) private var theme

    let highlighted: Bool
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(highlighted ? theme.panelHighlight : theme.panelFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(highlighted ? theme.brightBorder : theme.subtleBorder, lineWidth: 1)
            )
            .shadow(
                color: theme.shadow,
                radius: highlighted ? 8 : 2,
                x: 0,
                y: highlighted ? 4 : 1
            )
    }
}

struct ClaudeThemeEditorSheet: View {
    @EnvironmentObject private var themeStore: ClaudeThemeStore
    @Environment(\.claudeThemePalette) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.claudePanelSurfaceConfiguration) private var panelSurfaceConfiguration

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Theme")
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                    Text("Adjust the full app palette. Changes apply immediately.")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                }

                Spacer()

                Button("Reset") {
                    themeStore.reset()
                }
                .buttonStyle(.plain)
                .claudeButtonFootprint(width: 64)
                .disabled(!themeStore.hasCustomSettings)

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .claudeButtonFootprint(width: 64)
            }
            .padding(18)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    themeSection(
                        title: "Accent",
                        rows: [
                            ("Accent", \ClaudeThemePalette.accentValue),
                            ("Accent Deep", \ClaudeThemePalette.accentDeepValue),
                            ("Accent Soft", \ClaudeThemePalette.accentSoftValue),
                            ("Warm", \ClaudeThemePalette.warmValue),
                            ("Warm Soft", \ClaudeThemePalette.warmSoftValue)
                        ]
                    )

                    themeSection(
                        title: "Text",
                        rows: [
                            ("Primary Text", \ClaudeThemePalette.primaryTextValue),
                            ("Secondary Text", \ClaudeThemePalette.secondaryTextValue)
                        ]
                    )

                    themeSection(
                        title: "Session Meta",
                        rows: [
                            ("Index", \ClaudeThemePalette.sessionIndexValue),
                            ("Time", \ClaudeThemePalette.sessionTimeValue),
                            ("Named by Me", \ClaudeThemePalette.userTitleValue),
                            ("Generated", \ClaudeThemePalette.generatedTitleValue)
                        ]
                    )

                    typographySection

                    themeSection(
                        title: "Surfaces",
                        rows: [
                            ("Background", \ClaudeThemePalette.backgroundMiddleValue),
                            ("Panel Fill", \ClaudeThemePalette.panelFillValue),
                            ("Panel Highlight", \ClaudeThemePalette.panelHighlightValue)
                        ]
                    )

                    panelMaterialsSection
                }
                .padding(18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 460, height: 760)
        .background(theme.backgroundMiddleValue.color)
    }

    private func themeSection(
        title: String,
        rows: [(String, WritableKeyPath<ClaudeThemePalette, ClaudeThemeColorValue>)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(theme.secondaryText)

            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                ThemeColorControl(
                    label: row.0,
                    color: themeStore.binding(for: row.1)
                )
            }
        }
    }

    private var typographySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TYPOGRAPHY")
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(theme.secondaryText)

            ThemeSliderControl(
                label: "Detail Text Size",
                value: themeStore.transcriptFontSizeBinding,
                range: ClaudeTheme.minimumTranscriptFontSize...ClaudeTheme.maximumTranscriptFontSize
            )
        }
    }

    private var panelMaterialsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PANEL MATERIALS")
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(theme.secondaryText)

            Text("Apple’s current macOS guidance favors system materials and uses Liquid Glass sparingly for navigational surfaces.")
                .font(.system(.caption))
                .foregroundStyle(theme.secondaryText)

            ForEach(ClaudePanelRole.allCases) { role in
                PanelSurfaceControlCard(
                    role: role,
                    style: themeStore.panelSurfaceStyleBinding(for: role),
                    transparency: themeStore.panelTransparencyBinding(for: role),
                    effectStrength: themeStore.panelEffectStrengthBinding(for: role)
                )
            }
        }
    }
}

private struct ThemeColorControl: View {
    @Environment(\.claudeThemePalette) private var theme

    let label: String
    @Binding var color: Color

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(.body, design: .monospaced))

            Spacer()

            ColorPicker("", selection: $color, supportsOpacity: true)
                .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.panelHighlight.opacity(0.6))
        )
    }
}

private struct ThemeSliderControl: View {
    @Environment(\.claudeThemePalette) private var theme

    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label)
                    .font(.system(.body, design: .monospaced))

                Spacer()

                Text("\(Int(value.rounded())) pt")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .monospacedDigit()
            }

            Slider(value: $value, in: range, step: 1)
                .tint(theme.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.panelHighlight.opacity(0.6))
        )
    }
}

private struct PanelSurfaceControlCard: View {
    @Environment(\.claudeThemePalette) private var theme

    let role: ClaudePanelRole
    @Binding var style: ClaudePanelSurfaceStyle
    @Binding var transparency: Double
    @Binding var effectStrength: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(role.title)
                    .font(.system(.body, weight: .semibold))

                Spacer()

                Picker(role.title, selection: $style) {
                    Text("Solid").tag(ClaudePanelSurfaceStyle.solid)
                    Text("Blur Glass").tag(ClaudePanelSurfaceStyle.frosted)
                    Text("Liquid").tag(ClaudePanelSurfaceStyle.liquidRegular)
                    Text("Liquid Clear").tag(ClaudePanelSurfaceStyle.liquidClear)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 132)
            }

            surfaceSliderRow(
                label: "Transparency",
                value: $transparency,
                text: "\(Int((transparency * 100).rounded()))%"
            )

            surfaceSliderRow(
                label: style.effectLabel,
                value: $effectStrength,
                text: "\(Int((effectStrength * 100).rounded()))%"
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.panelHighlight.opacity(0.6))
        )
    }

    private func surfaceSliderRow(label: String, value: Binding<Double>, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(theme.secondaryText)

                Spacer()

                Text(text)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .monospacedDigit()
            }

            Slider(value: value, in: 0...1)
                .tint(theme.accent)
        }
    }
}

extension View {
    @ViewBuilder
    func claudeButtonFootprint(
        width: CGFloat? = nil,
        minWidth: CGFloat = 44,
        height: CGFloat = 28,
        alignment: Alignment = .center
    ) -> some View {
        if let width {
            frame(width: width, height: height, alignment: alignment)
        } else {
            frame(minWidth: minWidth, minHeight: height, alignment: alignment)
        }
    }

    func claudePanel(highlighted: Bool = false, cornerRadius: CGFloat = 22) -> some View {
        modifier(ClaudePanelModifier(highlighted: highlighted, cornerRadius: cornerRadius))
    }

    func claudePanelSurface(
        _ role: ClaudePanelRole,
        extendIntoTopSafeArea: Bool = false
    ) -> some View {
        background(
            ClaudePanelSurfaceBackground(
                role: role,
                extendIntoTopSafeArea: extendIntoTopSafeArea
            )
        )
    }
}


extension ClaudeThemePalette {
    func sessionTitleColor(for source: SessionTitleSource) -> Color {
        switch source {
        case .userNamed:
            userTitle
        case .modelNamed, .generated:
            generatedTitle
        case .placeholder:
            secondaryText
        }
    }
}
