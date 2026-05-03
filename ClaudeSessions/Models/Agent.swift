import Foundation

enum Agent: String, Codable, CaseIterable, Hashable, Identifiable {
    case claude
    case codex
    case openclaw

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .openclaw: return "OpenClaw"
        }
    }

    var iconName: String {
        switch self {
        case .claude: return "sparkle"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .openclaw: return "pawprint.fill"
        }
    }

    var defaultSessionsRoot: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch self {
        case .claude:
            return home.appendingPathComponent(".claude/projects", isDirectory: true)
        case .codex:
            return home.appendingPathComponent(".codex/archived_sessions", isDirectory: true)
        case .openclaw:
            return home.appendingPathComponent(".openclaw/agents/main/sessions", isDirectory: true)
        }
    }

    var supportsRename: Bool {
        // v1: only Claude supports in-app rename (in-place metadata writes); Codex/OpenClaw are read-only.
        self == .claude
    }

    var supportsRecycleBin: Bool {
        self == .claude
    }

    var supportsBuiltInPricing: Bool {
        // Claude pricing is hardcoded in ModelPricingCatalog. Codex/OpenClaw vary by provider/model
        // and aren't priced in v1 (UI shows $0.00 for those).
        self == .claude
    }

    var resumeBinaryName: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .openclaw: return "openclaw"
        }
    }

    var resumeFlag: String {
        switch self {
        case .claude: return "--resume"
        case .codex: return "resume"
        case .openclaw: return "chat --resume"
        }
    }
}
