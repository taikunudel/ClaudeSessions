import Foundation

struct Message: Identifiable, Hashable {
    static let autoCollapseCharacterLimit = 1_400
    static let autoCollapseLineLimit = 18
    static let collapsedPreviewCharacterLimit = 900
    static let collapsedPreviewLineLimit = 10

    let id: UUID
    let role: String // "user" or "assistant"
    let timestamp: Date?
    let contentBlocks: [ContentBlock]

    init(id: UUID = UUID(), role: String, timestamp: Date? = nil, contentBlocks: [ContentBlock]) {
        self.id = id
        self.role = role
        self.timestamp = timestamp
        self.contentBlocks = contentBlocks
    }

    var plainTextContent: String {
        contentBlocks
            .compactMap(Self.blockText(_:))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    var textContent: String {
        contentBlocks
            .compactMap { block in
                guard case .text(let text) = block else {
                    return nil
                }

                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            .joined(separator: "\n\n")
    }

    var toolUseBlockIndices: [Int] {
        contentBlocks.enumerated().compactMap { index, block in
            guard case .toolUse = block else {
                return nil
            }
            return index
        }
    }

    var hasToolUseBlocks: Bool {
        !toolUseBlockIndices.isEmpty
    }

    var toolUses: [ToolUse] {
        contentBlocks.compactMap { block in
            guard case .toolUse(let toolUse) = block else {
                return nil
            }

            return toolUse
        }
    }

    var hasTextBlocks: Bool {
        !textContent.isEmpty
    }

    var isAutoCollapsible: Bool {
        false
    }

    var collapsedPreviewText: String {
        let content = plainTextContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            return ""
        }

        let allLines = content.components(separatedBy: .newlines)
        let lineLimitedText = Array(allLines.prefix(Self.collapsedPreviewLineLimit))
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let wasLineTrimmed = allLines.count > Self.collapsedPreviewLineLimit
        let previewText = clipped(
            lineLimitedText,
            maxCharacters: Self.collapsedPreviewCharacterLimit
        )
        let wasCharacterTrimmed = previewText.count < lineLimitedText.count

        guard wasLineTrimmed || wasCharacterTrimmed else {
            return previewText
        }

        return previewText.hasSuffix("...") ? previewText : previewText + "..."
    }

    private static func blockText(_ block: ContentBlock) -> String? {
        switch block {
        case .text(let text):
            return text
        case .toolUse(let toolUse):
            return "TOOL \(toolUse.name)\n\(toolUse.displayText)"
        case .thinking(let thinking):
            return "THINKING\n\(thinking)"
        }
    }

    private func clipped(_ value: String, maxCharacters: Int) -> String {
        guard value.count > maxCharacters else {
            return value
        }

        let cutoffIndex = value.index(value.startIndex, offsetBy: maxCharacters)
        let prefix = value[..<cutoffIndex]

        if let lastWhitespace = prefix.lastIndex(where: \.isWhitespace) {
            return String(prefix[..<lastWhitespace]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return String(prefix).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum ContentBlock: Hashable {
    case text(String)
    case toolUse(ToolUse)
    case thinking(String)
}

struct ToolUse: Hashable {
    let name: String
    let input: [String: String] // Simplified for display purposes

    var displayText: String {
        var lines = ["[\(name)]"]
        for (key, value) in input.sorted(by: { $0.key < $1.key }) {
            let truncated = value.count > 100 ? String(value.prefix(100)) + "..." : value
            lines.append("\(key): \(truncated)")
        }
        return lines.joined(separator: "\n")
    }

    var collapsedPreviewText: String {
        "[\(name)]"
    }

    var summaryPromptText: String {
        var lines = [name]
        for (key, value) in input.sorted(by: { $0.key < $1.key }).prefix(6) {
            let clippedValue = value.count > 220 ? String(value.prefix(220)) + "..." : value
            lines.append("\(key): \(clippedValue)")
        }
        return lines.joined(separator: "\n")
    }
}
