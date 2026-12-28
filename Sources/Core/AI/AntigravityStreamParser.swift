import Foundation

/// Pure NDJSON event parser and CLI argument builder for Antigravity (`agy --output-format stream-json`).
/// Kept free of Process I/O so it can be deterministically unit-tested in `VesperCoreTests`.
public enum AntigravityStreamParser {
    public struct ParsedLine: Sendable, Equatable {
        public let events: [StreamEvent]
        public let errorMessage: String?
        public let isResultEvent: Bool

        public init(
            events: [StreamEvent] = [],
            errorMessage: String? = nil,
            isResultEvent: Bool = false
        ) {
            self.events = events
            self.errorMessage = errorMessage
            self.isResultEvent = isResultEvent
        }
    }

    public static func buildCLIArguments(
        prompt: String,
        model: String,
        mode: String,
        resumeConversationID: String?,
        agentName: String? = nil,
        disableSlashCommands: Bool = false,
        sessionSettingsJSON: String? = nil,
        useStreamingStdin: Bool = false
    ) -> [String] {
        var args: [String] = []
        if useStreamingStdin {
            args.append(contentsOf: ["--input-format", "stream-json"])
        }
        args.append(contentsOf: ["--output-format", "stream-json"])

        if let agent = agentName?.trimmingCharacters(in: .whitespacesAndNewlines), !agent.isEmpty {
            args.append(contentsOf: ["--agent", agent])
        }
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedModel.isEmpty {
            args.append(contentsOf: ["--model", trimmedModel])
        }
        let trimmedMode = mode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedMode.isEmpty {
            args.append(contentsOf: ["--mode", trimmedMode])
        }
        if disableSlashCommands {
            args.append("--disable-slash-commands")
        }
        if let settings = sessionSettingsJSON?.trimmingCharacters(in: .whitespacesAndNewlines), !settings.isEmpty {
            args.append(contentsOf: ["--settings", settings])
        }
        if let cid = resumeConversationID?.trimmingCharacters(in: .whitespacesAndNewlines), !cid.isEmpty {
            args.append(contentsOf: ["--resume", cid])
        }
        if !useStreamingStdin {
            // Attach prompt inline with `--print=` so flag ordering never misparses subsequent flags.
            args.append("--print=\(prompt)")
        }
        return args
    }

    public static func encodeStreamInputPrompt(_ prompt: String) -> Data? {
        let payload: [String: Any] = [
            "event": "user",
            "message": [
                "content": prompt
            ]
        ]
        guard var data = try? JSONSerialization.data(withJSONObject: payload) else {
            return nil
        }
        data.append(0x0A) // newline delimiter
        return data
    }

    public static func parseNDJSONLine(_ line: String, alreadyEmittedText: Bool = false) -> ParsedLine {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = obj["event"] as? String else {
            return ParsedLine()
        }

        var events: [StreamEvent] = []

        switch event {
        case "init":
            if let cid = obj["conversation_id"] as? String, !cid.isEmpty {
                events.append(.externalSessionID(cid))
            }

        case "step_update":
            if let step = obj["step_update"] as? [String: Any] {
                if let cid = step["conversation_id"] as? String, !cid.isEmpty {
                    events.append(.externalSessionID(cid))
                }
                let stepType = step["step_type"] as? String ?? ""

                if let thought = step["thought_delta"] as? String, !thought.isEmpty {
                    events.append(.reasoningDelta(thought))
                }

                if stepType == "agent_response" {
                    if let rawDelta = step["text_delta"] as? String, !rawDelta.isEmpty {
                        let cleaned = AntigravityComputerUseProfile.stripProtocolDirectives(rawDelta)
                        if !cleaned.isEmpty {
                            events.append(.contentDelta(cleaned))
                        }
                    }
                } else if stepType != "user_input",
                          stepType != "system_message",
                          stepType != "error_message",
                          !stepType.isEmpty {
                    let rawState = (step["state"] as? String ?? "").uppercased()
                    if let activity = parseToolActivity(step: step, rawState: rawState) {
                        events.append(.toolActivity(activity))
                        if activity.state == .running {
                            events.append(.reasoningDelta("• \(activity.title)\n"))
                        }
                    } else if rawState == "ACTIVE" || rawState == "RUNNING" {
                        let toolName = (step["tool_name"] as? String) ?? stepType
                        events.append(.reasoningDelta("[\(toolName)]\n"))
                    }
                }

                if let usage = parseUsage(step["usage"] as? [String: Any]) {
                    events.append(.usage(usage))
                }
            }

        case "result":
            if let result = obj["result"] as? [String: Any] {
                if let cid = result["conversation_id"] as? String, !cid.isEmpty {
                    events.append(.externalSessionID(cid))
                }
                let status = (result["status"] as? String ?? "").uppercased()
                if status == "ERROR" {
                    let err = (result["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    return ParsedLine(
                        events: events,
                        errorMessage: err?.isEmpty == false ? err : "Antigravity 执行失败。",
                        isResultEvent: true
                    )
                }
                if !alreadyEmittedText,
                   let rawResponse = result["response"] as? String {
                    let cleaned = AntigravityComputerUseProfile.stripProtocolDirectives(rawResponse)
                    if !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        events.append(.contentDelta(cleaned))
                    }
                }
                if let usage = parseUsage(result["usage"] as? [String: Any]) {
                    events.append(.usage(usage))
                }
                events.append(.finished)
                return ParsedLine(events: events, isResultEvent: true)
            }

        default:
            break
        }

        return ParsedLine(events: events)
    }

    private static func parseToolActivity(step: [String: Any], rawState: String) -> ToolActivityEvent? {
        let state: ToolActivityEvent.State
        switch rawState {
        case "ACTIVE", "RUNNING":
            state = .running
        case "DONE", "COMPLETED":
            state = .done
        case "ERROR", "FAILED":
            state = .error
        default:
            return nil
        }

        let stepIndex = step["step_index"] as? Int
        let baseToolName = (step["tool_name"] as? String) ?? (step["step_type"] as? String) ?? "tool"
        let toolInfo = step["tool_info"] as? [String: Any]
        let params = toolInfo?["parameters"] as? [String: Any]
        let duration = step["duration_seconds"] as? Double

        let serverName = (params?["ServerName"] as? String) ?? ""
        let mcpToolName = (params?["ToolName"] as? String) ?? ""
        let arguments = params?["Arguments"] as? [String: Any]

        let resolvedToolName: String
        if baseToolName == "call_mcp_tool", !serverName.isEmpty {
            resolvedToolName = mcpToolName.isEmpty ? serverName : "\(serverName).\(mcpToolName)"
        } else {
            resolvedToolName = baseToolName
        }

        let isComputerUse = serverName == "codex-plus-cu"
            || serverName == "codex-plus-browser"
            || baseToolName.hasPrefix("browser_")
            || baseToolName == "open_browser_url"
            || baseToolName == "read_browser_page"
            || baseToolName == "click_browser_pixel"
            || baseToolName == "capture_browser_screenshot"

        let title = resolveActivityTitle(
            baseToolName: baseToolName,
            serverName: serverName,
            mcpToolName: mcpToolName,
            params: params,
            arguments: arguments
        )

        let screenshotPath = extractScreenshotPath(
            baseToolName: baseToolName,
            params: params,
            toolInfo: toolInfo
        )

        let id = stepIndex.map { "step-\($0)" } ?? "\(resolvedToolName)-\(title)"
        return ToolActivityEvent(
            id: id,
            toolName: resolvedToolName,
            title: title,
            isComputerUse: isComputerUse,
            state: state,
            durationSeconds: duration,
            screenshotPath: screenshotPath
        )
    }

    private static func extractScreenshotPath(
        baseToolName: String,
        params: [String: Any]?,
        toolInfo: [String: Any]?
    ) -> String? {
        if baseToolName == "read_file",
           let path = params?["Path"] as? String {
            let lower = path.lowercased()
            if lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".png") || lower.hasSuffix(".webp") {
                return path
            }
        }
        if let output = toolInfo?["output"] as? String,
           let range = output.range(of: #"file://(/[^\s\]"']+\.(?:jpg|jpeg|png|webp))"#, options: [.regularExpression, .caseInsensitive]) {
            let matched = String(output[range])
            return matched.replacingOccurrences(of: "file://", with: "")
        }
        return nil
    }

    private static func resolveActivityTitle(
        baseToolName: String,
        serverName: String,
        mcpToolName: String,
        params: [String: Any]?,
        arguments: [String: Any]?
    ) -> String {
        if let explicitTitle = (arguments?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicitTitle.isEmpty {
            return explicitTitle
        }
        if let summary = (params?["toolSummary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            return summary
        }
        if serverName == "codex-plus-cu" {
            if mcpToolName == "js_reset" {
                return "先理顺一下操控环境喔"
            }
            if let code = arguments?["code"] as? String {
                if code.contains("getApp(") { return "先去看看目标应用窗口呢" }
                if code.contains("createBrowserTab(") { return "帮你打开新的浏览器标签页喔" }
                if code.contains("getTab(") { return "定位一下浏览器里的标签页呢" }
                if code.contains("getState(") { return "先扫一眼桌面和窗口状态喔" }
            }
            return "正在帮你操作界面呢"
        }
        if baseToolName == "read_file" {
            if let path = params?["Path"] as? String {
                let name = URL(fileURLWithPath: path).lastPathComponent
                if name == "output.txt" { return "顺手翻一下刚才的界面信息呢" }
                return "看一眼 \(name) 的内容喔"
            }
            return "看一眼文件内容喔"
        }
        if baseToolName == "run_command" {
            return "顺手跑一条本地小命令喔"
        }
        return baseToolName
    }

    private static func parseUsage(_ dict: [String: Any]?) -> TokenUsage? {
        guard let dict else { return nil }
        let input = dict["input_tokens"] as? Int ?? 0
        let output = dict["output_tokens"] as? Int ?? 0
        guard input > 0 || output > 0 else { return nil }
        return TokenUsage(promptTokens: input, completionTokens: output)
    }
}
