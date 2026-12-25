import Foundation

/// render.py's qa.txt, parsed: header, WARN / signed-off lines, the story piece by piece, the b-roll sheet path.
struct QAReport {
    struct Line: Identifiable {
        let id: Int
        let text: String
        let isWarning: Bool
        let time: Double?
    }

    struct StoryLine: Identifiable {
        let id: Int
        let time: Double
        let piece: Int
        let text: String
    }

    var header = ""
    var lines: [Line] = []
    var story: [StoryLine] = []
    var brollSheet: String?

    var warningCount: Int { lines.filter(\.isWarning).count }

    static func load(_ url: URL) -> QAReport? {
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return parse(s)
    }

    static func parse(_ s: String) -> QAReport {
        var r = QAReport()
        var inStory = false
        for (n, raw) in s.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if n == 0 && line.hasPrefix("QA ") { r.header = line; continue }
            if inStory, raw.hasPrefix(" "), let m = raw.firstMatch(of: storyRx),
               let t = seconds(String(m.1), String(m.2)), let i = Int(m.3) {
                r.story.append(StoryLine(id: r.story.count, time: t, piece: i, text: String(m.4)))
                continue
            }
            inStory = false
            if line.hasPrefix("WARN") {
                r.lines.append(Line(id: r.lines.count, text: dropTag(line, "WARN"), isWarning: true, time: atTime(line)))
            } else if line.hasPrefix("ok ") {
                r.lines.append(Line(id: r.lines.count, text: dropTag(line, "ok"), isWarning: false, time: atTime(line)))
            } else if line.hasPrefix("story (") {
                inStory = true
            } else if line.hasPrefix("b-roll sheet:") {
                r.brollSheet = line.dropFirst("b-roll sheet:".count).trimmingCharacters(in: .whitespaces)
            }
        }
        return r
    }

    private static let storyRx = try! Regex(#"^\s+(\d+):(\d+(?:\.\d+)?)\s+\[(\d+)\]\s*(.*)$"#,
                                            as: (Substring, Substring, Substring, Substring, Substring).self)
    private static let atRx = try! Regex(#"at (\d+):(\d+(?:\.\d+)?)"#, as: (Substring, Substring, Substring).self)

    private static func dropTag(_ line: String, _ tag: String) -> String {
        String(line.dropFirst(tag.count)).trimmingCharacters(in: .whitespaces)
    }

    /// First "at M:SS.s" in a line, in seconds.
    static func atTime(_ line: String) -> Double? {
        guard let m = line.firstMatch(of: atRx) else { return nil }
        return seconds(String(m.1), String(m.2))
    }

    private static func seconds(_ m: String, _ s: String) -> Double? {
        guard let mm = Double(m), let ss = Double(s) else { return nil }
        return mm * 60 + ss
    }
}

/// M:SS.s, like the pipeline prints.
func formatTimecode(_ t: Double) -> String {
    let t = max(0, t.isFinite ? t : 0)
    let m = Int(t) / 60
    return String(format: "%d:%04.1f", m, t - Double(m * 60))
}
