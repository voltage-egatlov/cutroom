import Foundation

/// One row of `00_ideas/item-backlog.md` (Item | Hook | How I got it | Status | Posted).
struct BacklogRow {
    let item: String
    let status: String
    /// The "Posted" column: a post date ("Dec 4") or, before posting, the outfit worn ("navy tee").
    let posted: String

    var postedIsDate: Bool { Backlog.looksLikeDate(posted) }
}

enum Backlog {
    static func load(_ url: URL) -> [BacklogRow] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var rows: [BacklogRow] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("|") else { continue }
            let cells = l.split(separator: "|", omittingEmptySubsequences: false)
                .dropFirst().dropLast()
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 5 else { continue }
            let item = cells[0]
            if item.isEmpty || item == "Item" || item.allSatisfy({ $0 == "-" || $0 == ":" }) { continue }
            rows.append(BacklogRow(item: item, status: cells[3].lowercased(), posted: cells[4]))
        }
        return rows
    }

    /// Changes "scheduled" to "posted" for these items; nothing else in the file changes.
    static func markPosted(_ items: [String], in text: String) -> (text: String, marked: [String]) {
        let names = Set(items.map { $0.lowercased() })
        var marked: [String] = []
        let new = text.mapLines { line in
            var cells = line.components(separatedBy: "|")
            guard cells.count >= 7, cells[0].allSatisfy(\.isWhitespace) else { return line }
            let item = cells[1].trimmingCharacters(in: .whitespaces)
            guard names.contains(item.lowercased()), cells[4].trimmingCharacters(in: .whitespaces).lowercased() == "scheduled" else { return line }
            cells[4] = " posted "
            marked.append(item)
            return cells.joined(separator: "|")
        }
        return (new, marked)
    }

    /// Words that don't identify an object on their own.
    static let stopWords: Set<String> = ["the", "a", "an", "to", "of", "and", "my", "in", "on", "for", "with", "v1", "v2", "v3"]

    /// Lowercased words with apostrophes removed and other punctuation as separators ("It's" → "its", "ATH-M30x" → "ath", "m30x").
    static func words(_ s: String) -> [String] {
        let cleaned = s.lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
        return cleaned.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
    }

    static func meaningful(_ s: String) -> Set<String> {
        Set(words(s).filter { !stopWords.contains($0) && !$0.allSatisfy(\.isNumber) })
    }

    /// Best backlog row for an item slug by shared meaningful words; nil when nothing is shared.
    static func match(slug: String, in rows: [BacklogRow]) -> BacklogRow? {
        let sw = meaningful(slug)
        var best: (row: BacklogRow, score: Double)?
        for r in rows {
            let rw = meaningful(r.item)
            let shared = sw.intersection(rw).count
            guard shared > 0 else { continue }
            // Shared words first; ties go to the row with fewer extra words.
            let score = Double(shared) - Double(rw.count) * 0.01
            if best == nil || score > best!.score { best = (r, score) }
        }
        return best?.row
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    static func looksLikeDate(_ s: String) -> Bool {
        let w = words(s)
        guard !w.isEmpty else { return false }
        if w.count <= 3, let first = w.first, months.contains(where: { first.hasPrefix($0) }),
           w.dropFirst().allSatisfy({ $0.allSatisfy(\.isNumber) }), w.count > 1 { return true }
        // 2026-12-04, 12/4, 12/4/26
        return s.range(of: #"^\d{1,4}[-/.]\d{1,2}([-/.]\d{1,4})?$"#, options: .regularExpression) != nil
    }
}
