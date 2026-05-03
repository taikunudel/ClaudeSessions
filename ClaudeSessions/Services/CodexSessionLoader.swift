import Foundation
import os.log

enum CodexSessionLoader {
    private static let logger = Logger(subsystem: "com.theo.ClaudeSessions", category: "CodexSessionLoader")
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

    static func discoverSessionFilePaths(rootURL: URL = Agent.codex.defaultSessionsRoot) -> [String] {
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
            .filter { $0.pathExtension == "jsonl" && $0.lastPathComponent.hasPrefix("rollout-") }
            .map(\.path)
    }

    static func loadSessionMetadata(fromFileAtPath filePath: String) -> Session? {
        guard let lines = readLines(at: filePath), !lines.isEmpty else {
            return nil
        }

        guard let metaRecord = parseLine(lines[0]),
              metaRecord["type"] as? String == "session_meta",
              let payload = metaRecord["payload"] as? [String: Any],
              let sessionId = payload["id"] as? String else {
            return nil
        }

        let cwd = (payload["cwd"] as? String) ?? "~"
        let metaTimestamp = parseTimestamp(payload["timestamp"] as? String)
            ?? parseTimestamp(metaRecord["timestamp"] as? String)
            ?? Date()

        var lastActivity = metaTimestamp
        var firstUserText: String?
        var usageAccumulator = CodexUsageAccumulator()
        var primaryModel: String?

        for line in lines.dropFirst() {
            guard let record = parseLine(line) else { continue }
            if let ts = parseTimestamp(record["timestamp"] as? String), ts > lastActivity {
                lastActivity = ts
            }

            let topType = record["type"] as? String
            if topType == "response_item",
               let payload = record["payload"] as? [String: Any] {
                let payloadType = payload["type"] as? String
                if payloadType == "message",
                   firstUserText == nil,
                   (payload["role"] as? String) == "user",
                   let content = payload["content"] as? [[String: Any]] {
                    let combined = content
                        .compactMap { $0["text"] as? String }
                        .joined(separator: "\n\n")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !combined.isEmpty {
                        firstUserText = String(combined.prefix(500))
                    }
                }
            } else if topType == "turn_context",
                      let payload = record["payload"] as? [String: Any],
                      primaryModel == nil,
                      let model = payload["model"] as? String {
                primaryModel = model
            } else if topType == "event_msg",
                      let payload = record["payload"] as? [String: Any] {
                if let event = payload["event"] as? [String: Any],
                   (event["type"] as? String) == "token_count",
                   let info = event["info"] as? [String: Any] {
                    usageAccumulator.merge(info: info)
                } else if let info = payload["info"] as? [String: Any] {
                    usageAccumulator.merge(info: info)
                }
            }
        }

        let modelName = primaryModel ?? (payload["model_provider"] as? String) ?? "codex"
        let usage = usageAccumulator.makeUsageStats(modelName: modelName)
        let preview = firstUserText?.isEmpty == false ? firstUserText! : Session.placeholderPreview

        return Session(
            id: UUID(),
            sessionId: sessionId,
            projectPath: cwd,
            timestamp: metaTimestamp,
            lastActivityAt: lastActivity,
            preview: preview,
            slug: sessionId,
            filePath: filePath,
            usage: usage,
            agent: .codex
        )
    }

    static func loadConversation(fromFileAtPath filePath: String) -> [Message] {
        guard let lines = readLines(at: filePath) else {
            return []
        }

        var messages: [Message] = []
        var pendingAssistantBlocks: [ContentBlock] = []
        var pendingAssistantTimestamp: Date?

        func flushPendingAssistant() {
            guard !pendingAssistantBlocks.isEmpty else { return }
            messages.append(Message(
                role: "assistant",
                timestamp: pendingAssistantTimestamp,
                contentBlocks: pendingAssistantBlocks
            ))
            pendingAssistantBlocks = []
            pendingAssistantTimestamp = nil
        }

        for line in lines {
            guard let record = parseLine(line) else { continue }
            guard (record["type"] as? String) == "response_item",
                  let payload = record["payload"] as? [String: Any] else {
                continue
            }

            let timestamp = parseTimestamp(record["timestamp"] as? String)
            let payloadType = payload["type"] as? String

            switch payloadType {
            case "message":
                let role = (payload["role"] as? String) ?? "user"
                let content = (payload["content"] as? [[String: Any]]) ?? []
                let textBlocks: [ContentBlock] = content.compactMap { item in
                    guard let text = item["text"] as? String,
                          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        return nil
                    }
                    return .text(text)
                }

                if role == "assistant" {
                    pendingAssistantTimestamp = pendingAssistantTimestamp ?? timestamp
                    pendingAssistantBlocks.append(contentsOf: textBlocks)
                    flushPendingAssistant()
                } else {
                    flushPendingAssistant()
                    let normalizedRole: String
                    switch role {
                    case "developer", "system":
                        normalizedRole = "user"
                    default:
                        normalizedRole = role
                    }
                    if !textBlocks.isEmpty {
                        messages.append(Message(
                            role: normalizedRole,
                            timestamp: timestamp,
                            contentBlocks: textBlocks
                        ))
                    }
                }

            case "function_call":
                let name = (payload["name"] as? String) ?? "tool"
                let argsString = payload["arguments"] as? String ?? "{}"
                let input = parseToolArgumentsString(argsString)
                pendingAssistantTimestamp = pendingAssistantTimestamp ?? timestamp
                pendingAssistantBlocks.append(.toolUse(ToolUse(name: name, input: input)))

            case "custom_tool_call":
                let name = (payload["name"] as? String) ?? "custom_tool"
                let inputAny = payload["input"]
                let input = parseToolArgumentsAny(inputAny)
                pendingAssistantTimestamp = pendingAssistantTimestamp ?? timestamp
                pendingAssistantBlocks.append(.toolUse(ToolUse(name: name, input: input)))

            case "web_search_call":
                if let action = payload["action"] as? [String: Any],
                   let query = action["query"] as? String {
                    pendingAssistantTimestamp = pendingAssistantTimestamp ?? timestamp
                    pendingAssistantBlocks.append(.toolUse(ToolUse(
                        name: "web_search",
                        input: ["query": query]
                    )))
                }

            case "reasoning":
                if let summaries = payload["summary"] as? [[String: Any]] {
                    let combined = summaries
                        .compactMap { $0["text"] as? String }
                        .joined(separator: "\n\n")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !combined.isEmpty {
                        pendingAssistantTimestamp = pendingAssistantTimestamp ?? timestamp
                        pendingAssistantBlocks.append(.thinking(combined))
                    }
                }

            default:
                continue
            }
        }

        flushPendingAssistant()
        return messages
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

    private static func parseToolArgumentsString(_ argsString: String) -> [String: String] {
        guard let data = argsString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["arguments": argsString]
        }
        return stringifyDict(object)
    }

    private static func parseToolArgumentsAny(_ value: Any?) -> [String: String] {
        if let dict = value as? [String: Any] {
            return stringifyDict(dict)
        }
        if let str = value as? String {
            return ["input": str]
        }
        return [:]
    }

    private static func stringifyDict(_ dict: [String: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in dict {
            if let s = value as? String {
                result[key] = s
            } else if let n = value as? NSNumber {
                result[key] = n.stringValue
            } else if let b = value as? Bool {
                result[key] = b ? "true" : "false"
            } else if JSONSerialization.isValidJSONObject(value),
                      let data = try? JSONSerialization.data(withJSONObject: value),
                      let s = String(data: data, encoding: .utf8) {
                result[key] = s
            } else {
                result[key] = String(describing: value)
            }
        }
        return result
    }
}

private struct CodexUsageAccumulator {
    var inputTokens = 0
    var outputTokens = 0
    var cacheReadInputTokens = 0
    var cacheCreationInputTokens = 0

    mutating func merge(info: [String: Any]) {
        let candidates: [[String: Any]] = [
            info["last_token_usage"] as? [String: Any],
            info["total_token_usage"] as? [String: Any],
            info
        ].compactMap { $0 }

        for usage in candidates {
            inputTokens = max(inputTokens, intValue(usage["input_tokens"]))
            outputTokens = max(outputTokens, intValue(usage["output_tokens"]))
            cacheReadInputTokens = max(cacheReadInputTokens, intValue(usage["cached_input_tokens"]))
            cacheCreationInputTokens = max(cacheCreationInputTokens, intValue(usage["cache_creation_input_tokens"]))
        }
    }

    private func intValue(_ any: Any?) -> Int {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let n = Int(s) { return n }
        return 0
    }

    func makeUsageStats(modelName: String) -> UsageStats {
        guard inputTokens + outputTokens + cacheReadInputTokens + cacheCreationInputTokens > 0 else {
            return .zero
        }
        return UsageStats(modelBreakdowns: [
            ModelUsageBreakdown(
                modelName: modelName,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                cacheReadInputTokens: cacheReadInputTokens,
                cacheCreation5mInputTokens: cacheCreationInputTokens,
                cacheCreation1hInputTokens: 0
            )
        ])
    }
}
