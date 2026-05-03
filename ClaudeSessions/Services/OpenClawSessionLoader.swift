import Foundation
import os.log

enum OpenClawSessionLoader {
    private static let logger = Logger(subsystem: "com.theo.ClaudeSessions", category: "OpenClawSessionLoader")
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let isoFormatterNoFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func discoverSessionFilePaths(rootURL: URL = Agent.openclaw.defaultSessionsRoot) -> [String] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: rootURL.path) else {
            return []
        }

        guard let entries = try? fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return entries
            .filter { url in
                let name = url.lastPathComponent
                guard !name.hasPrefix("."), name != "sessions.json" else { return false }
                return name.hasSuffix(".jsonl") || name.contains(".jsonl.reset.")
            }
            .map(\.path)
    }

    static func loadSessionMetadata(fromFileAtPath filePath: String) -> Session? {
        guard let lines = readLines(at: filePath), !lines.isEmpty else {
            return nil
        }

        guard let sessionRecord = parseLine(lines[0]),
              (sessionRecord["type"] as? String) == "session",
              let baseSessionId = sessionRecord["id"] as? String else {
            return nil
        }

        let cwd = (sessionRecord["cwd"] as? String) ?? "~"
        let metaTimestamp = parseTimestamp(sessionRecord["timestamp"] as? String) ?? Date()

        var lastActivity = metaTimestamp
        var firstUserText: String?
        var modelBreakdowns: [String: ModelUsageBreakdown] = [:]
        var primaryModel: String?

        for line in lines.dropFirst() {
            guard let record = parseLine(line) else { continue }
            let topType = record["type"] as? String

            if topType == "model_change",
               let modelId = record["modelId"] as? String {
                primaryModel = modelId
                continue
            }

            if topType != "message" { continue }

            if let ts = parseTimestamp(record["timestamp"] as? String), ts > lastActivity {
                lastActivity = ts
            }

            guard let inner = record["message"] as? [String: Any] else { continue }
            let role = (inner["role"] as? String) ?? "user"
            let content = (inner["content"] as? [[String: Any]]) ?? []

            if firstUserText == nil, role == "user" {
                let combined = content
                    .compactMap { $0["text"] as? String }
                    .joined(separator: "\n\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !combined.isEmpty {
                    firstUserText = String(combined.prefix(500))
                }
            }

            if let usageDict = inner["usage"] as? [String: Any] {
                let modelName = (inner["model"] as? String) ?? primaryModel ?? "openclaw"
                accumulateUsage(into: &modelBreakdowns, modelName: modelName, usage: usageDict)
            }
        }

        let usage = UsageStats(modelBreakdowns: Array(modelBreakdowns.values))
        let preview = firstUserText?.isEmpty == false ? firstUserText! : Session.placeholderPreview

        let (effectiveSessionId, continuedFrom, slug) = parseSessionIdentity(
            from: filePath,
            baseSessionId: baseSessionId
        )

        return Session(
            id: UUID(),
            sessionId: effectiveSessionId,
            projectPath: cwd,
            timestamp: metaTimestamp,
            lastActivityAt: lastActivity,
            preview: preview,
            slug: slug,
            continuedFromSessionID: continuedFrom,
            filePath: filePath,
            usage: usage,
            agent: .openclaw
        )
    }

    static func loadConversation(fromFileAtPath filePath: String) -> [Message] {
        guard let lines = readLines(at: filePath) else {
            return []
        }

        var messages: [Message] = []

        for line in lines {
            guard let record = parseLine(line) else { continue }
            guard (record["type"] as? String) == "message",
                  let inner = record["message"] as? [String: Any] else {
                continue
            }

            let role = (inner["role"] as? String) ?? "user"
            let content = (inner["content"] as? [[String: Any]]) ?? []
            let timestamp = parseTimestamp(record["timestamp"] as? String)

            var blocks: [ContentBlock] = []
            for item in content {
                guard let itemType = item["type"] as? String else { continue }
                switch itemType {
                case "text":
                    if let text = item["text"] as? String,
                       !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        blocks.append(.text(text))
                    }
                case "thinking":
                    if let thinking = item["thinking"] as? String,
                       !thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        blocks.append(.thinking(thinking))
                    }
                case "toolCall":
                    let name = (item["name"] as? String) ?? "tool"
                    let argsAny = item["arguments"]
                    blocks.append(.toolUse(ToolUse(
                        name: name,
                        input: parseToolArgumentsAny(argsAny)
                    )))
                default:
                    continue
                }
            }

            guard !blocks.isEmpty else { continue }

            let normalizedRole: String
            switch role {
            case "developer", "system":
                normalizedRole = "user"
            default:
                normalizedRole = role
            }

            messages.append(Message(
                role: normalizedRole,
                timestamp: timestamp,
                contentBlocks: blocks
            ))
        }

        return messages
    }

    private static func parseSessionIdentity(
        from filePath: String,
        baseSessionId: String
    ) -> (sessionId: String, continuedFromSessionID: String?, slug: String) {
        let fileName = (filePath as NSString).lastPathComponent
        if let resetRange = fileName.range(of: ".jsonl.reset.") {
            let suffix = String(fileName[resetRange.upperBound...])
            let resetTag = suffix.replacingOccurrences(of: ".", with: "-")
            let derivedId = "\(baseSessionId)-reset-\(resetTag)"
            return (derivedId, baseSessionId, baseSessionId)
        }
        return (baseSessionId, nil, baseSessionId)
    }

    private static func accumulateUsage(
        into breakdowns: inout [String: ModelUsageBreakdown],
        modelName: String,
        usage: [String: Any]
    ) {
        let inputTokens = intValue(usage["input"])
        let outputTokens = intValue(usage["output"])
        let cacheReadTokens = intValue(usage["cacheRead"])
        let cacheWriteTokens = intValue(usage["cacheWrite"])

        if let existing = breakdowns[modelName] {
            breakdowns[modelName] = ModelUsageBreakdown(
                modelName: modelName,
                inputTokens: existing.inputTokens + inputTokens,
                outputTokens: existing.outputTokens + outputTokens,
                cacheReadInputTokens: existing.cacheReadInputTokens + cacheReadTokens,
                cacheCreation5mInputTokens: existing.cacheCreation5mInputTokens + cacheWriteTokens,
                cacheCreation1hInputTokens: existing.cacheCreation1hInputTokens
            )
        } else {
            breakdowns[modelName] = ModelUsageBreakdown(
                modelName: modelName,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                cacheReadInputTokens: cacheReadTokens,
                cacheCreation5mInputTokens: cacheWriteTokens,
                cacheCreation1hInputTokens: 0
            )
        }
    }

    private static func intValue(_ any: Any?) -> Int {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let n = Int(s) { return n }
        return 0
    }

    private static func readLines(at filePath: String) -> [String]? {
        guard let contents = try? String(contentsOfFile: filePath, encoding: .utf8) else {
            return nil
        }
        return contents
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
    }

    private static func parseLine(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    private static func parseTimestamp(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return isoFormatter.date(from: value) ?? isoFormatterNoFraction.date(from: value)
    }

    private static func parseToolArgumentsAny(_ value: Any?) -> [String: String] {
        if let dict = value as? [String: Any] {
            var result: [String: String] = [:]
            for (key, v) in dict {
                if let s = v as? String {
                    result[key] = s
                } else if let n = v as? NSNumber {
                    result[key] = n.stringValue
                } else if let b = v as? Bool {
                    result[key] = b ? "true" : "false"
                } else if JSONSerialization.isValidJSONObject(v),
                          let data = try? JSONSerialization.data(withJSONObject: v),
                          let s = String(data: data, encoding: .utf8) {
                    result[key] = s
                } else {
                    result[key] = String(describing: v)
                }
            }
            return result
        }
        if let str = value as? String {
            return ["input": str]
        }
        return [:]
    }
}
