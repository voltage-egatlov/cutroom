import Foundation

/// `style/rules.md` as a list of rules ("- …" lines under "## Section" headings). Everything else in the file stays as it is.
struct StyleRules: Equatable {
    var text: String

    struct Rule: Identifiable, Equatable {
        /// The whole line in the file.
        let line: String
        let section: String
        var id: String { section + "\n" + line }
        /// Without the dash and the bold marks.
        var shown: String { String(line.drop { $0 == " " }.dropFirst(2)).replacingOccurrences(of: "**", with: "") }
    }

    var rules: [Rule] {
        var section = "", out: [Rule] = []
        for l in text.components(separatedBy: "\n") {
            if l.hasPrefix("## ") { section = String(l.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
            else if Self.isRule(l) { out.append(Rule(line: l, section: section)) }
        }
        return out
    }

    private static func isRule(_ l: String) -> Bool { l.drop { $0 == " " }.hasPrefix("- ") }

    /// Same rule, whatever the dash, bold marks, case and spacing.
    private static func key(_ s: String) -> String {
        let t = isRule(s) ? String(s.drop { $0 == " " }.dropFirst(2)) : s
        return t.replacingOccurrences(of: "**", with: "").lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func contains(_ rule: String) -> Bool { rules.contains { Self.key($0.line) == Self.key(rule) } }

    mutating func remove(_ rule: String) {
        text = text.components(separatedBy: "\n").filter { !(Self.isRule($0) && Self.key($0) == Self.key(rule)) }.joined(separator: "\n")
    }

    /// Adds a rule at the end (or start) of its section, making the section if needed.
    mutating func add(_ rule: String, to section: String, first: Bool = false) {
        let clean = rule.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, !contains(clean) else { return }
        let line = Self.isRule(clean) ? clean : "- " + clean
        var lines = text.components(separatedBy: "\n")
        while lines.last?.isEmpty == true { lines.removeLast() }
        let head = lines.firstIndex { $0.hasPrefix("## ") && $0.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased() == section.lowercased() }
        if let head {
            var end = lines[(head + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.count
            while end > head + 1, lines[end - 1].isEmpty { end -= 1 }
            let at = first ? (lines[head...].firstIndex(where: Self.isRule).map { min($0, end) } ?? end) : end
            lines.insert(line, at: at)
        } else if section == "Feel", let top = lines.firstIndex(where: { $0.hasPrefix("## ") }) {
            lines.insert(contentsOf: ["## Feel", line, ""], at: top)      // sets the tone for the rest
        } else {
            lines += ["", "## \(section)", line]
        }
        text = lines.joined(separator: "\n") + "\n"
    }
}
