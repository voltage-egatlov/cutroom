import Foundation

/// Turns one line of `claude -p --output-format stream-json --verbose` output into readable log lines.
enum StreamJSON {
    struct Parsed {
        var lines: [String] = []
        /// True for the final `result` event.
        var isResult = false
        /// The result event reported an error (`is_error` or an `error_*` subtype).
        var isError = false
    }

    static func parse(_ raw: String) -> Parsed {
        var out = Parsed()
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else {
            out.lines = [raw]
            return out
        }
        switch type {
        case "assistant":
            let content = (obj["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            for block in content {
                switch block["type"] as? String {
                case "text":
                    if let t = block["text"] as? String {
                        out.lines += t.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
                    }
                case "tool_use":
                    let name = block["name"] as? String ?? "tool"
                    out.lines.append("→ \(name): \(summary(block["input"]))")
                default: break
                }
            }
        case "result":
            out.isResult = true
            let subtype = obj["subtype"] as? String ?? ""
            out.isError = (obj["is_error"] as? Bool ?? false) || subtype.hasPrefix("error")
            var line = out.isError ? "Claude stopped with an error (\(subtype))" : "Claude finished"
            if let ms = obj["duration_ms"] as? Double { line += String(format: " in %.0f s", ms / 1000) }
            if let cost = obj["total_cost_usd"] as? Double { line += String(format: ", $%.2f", cost) }
            out.lines.append(line)
            if let r = obj["result"] as? String, !r.isEmpty {
                out.lines += r.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
            }
        default:
            break  // system/init, user (tool results), etc. stay out of the log
        }
        return out
    }

    /// First ~120 characters of a tool's input, preferring the field that says what it does.
    static func summary(_ input: Any?) -> String {
        var s = ""
        if let d = input as? [String: Any] {
            for key in ["command", "file_path", "pattern", "query", "url", "skill", "path", "prompt"] {
                if let v = d[key] as? String { s = v; break }
            }
            if s.isEmpty, let j = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]) {
                s = String(decoding: j, as: UTF8.self)
            }
        }
        s = s.replacingOccurrences(of: "\n", with: " ")
        return s.count > 120 ? String(s.prefix(120)) + "…" : s
    }
}
