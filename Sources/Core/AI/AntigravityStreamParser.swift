import Foundation

/// Pure NDJSON event parser and CLI argument builder for Antigravity (`agy --output-format stream-json`).
/// Kept free of Process I/O so it can be deterministically unit-tested in `VesperCoreTests`.
public enum AntigravityStreamParser {
    public struct ParsedLine: Sendable, Equatable {
        public let events: [StreamEvent]
        public let errorMessage: String?

        public init(events: [StreamEvent] = [], errorMessage: String? = nil) {
            self.events = events
            self.errorMessage = errorMessage
        }
    }

    public static func buildCLIArguments(
        prompt: String,
        model: String,
        mode: String,
        resumeConversationID: String?
    ) -> [String] {
        var args: [String] = [
            "--output-format", "stream-json"
        ]
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedModel.isEmpty {
            args.append(contentsOf: ["--model", trimmedModel])
        }
        let trimmedMode = mode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedMode.isEmpty {
            args.append(contentsOf: ["--mode", trimmedMode])
        }
        if let cid = resumeConversationID?.trimmingCharacters(in: .whitespacesAndNewlines), !cid.isEmpty {
            args.append(contentsOf: ["--resume", cid])
        }
        // Attach prompt inline with `--print=` so flag ordering never misparses subsequent flags.
        args.append("--print=\(prompt)")
        return args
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
                    if let delta = step["text_delta"] as? String, !delta.isEmpty {
                        events.append(.contentDelta(delta))
                    }
                } else if stepType != "user_input", stepType != "system_message", !stepType.isEmpty {
                    let state = step["state"] as? String ?? ""
                    if state == "ACTIVE" || state == "RUNNING" {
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
                    return ParsedLine(events: events, errorMessage: err?.isEmpty == false ? err : "Antigravity 执行失败。")
                }
                if !alreadyEmittedText,
                   let response = result["response"] as? String,
                   !response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    events.append(.contentDelta(response))
                }
                if let usage = parseUsage(result["usage"] as? [String: Any]) {
                    events.append(.usage(usage))
                }
                events.append(.finished)
            }

        default:
            break
        }

        return ParsedLine(events: events)
    }

    private static func parseUsage(_ dict: [String: Any]?) -> TokenUsage? {
        guard let dict else { return nil }
        let input = dict["input_tokens"] as? Int ?? 0
        let output = dict["output_tokens"] as? Int ?? 0
        guard input > 0 || output > 0 else { return nil }
        return TokenUsage(promptTokens: input, completionTokens: output)
    }
}
