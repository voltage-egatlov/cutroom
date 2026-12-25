import Foundation

/// One sentence said to camera, with the pauses around it trimmed off.
struct SpokenLine: Identifiable, Equatable {
    enum Use: Equatable { case no, partly, yes }

    let src: String
    let inT: Double
    let outT: Double
    let text: String
    var looksAway = false
    /// Which try this is when the same sentence was said more than once.
    var take = 1
    var takes = 1
    /// Groups the tries of one sentence.
    var group = 0

    var id: String { "\(src)@\(inT)" }
    var duration: Double { outT - inT }

    /// Every sentence of the talking clips, in the order they were filmed.
    static func all(_ a: Analysis) -> [SpokenLine] {
        var out: [SpokenLine] = []
        for name in a.clipNames { if let c = a.clips[name], c.isTalk { out += lines(c, name) } }
        var words: [Set<String>] = [], groups: [[Int]] = []
        for (i, l) in out.enumerated() {
            let w = Set(Backlog.words(l.text))
            words.append(w)
            // The same sentence again: most words shared. Very short ones ("Here you go") say too little to tell.
            let g = w.count < 3 ? nil : groups.firstIndex { g in
                g.contains { k in Double(w.intersection(words[k]).count) >= 0.7 * Double(w.union(words[k]).count) }
            }
            if let g { groups[g].append(i) } else { groups.append([i]) }
        }
        for (n, g) in groups.enumerated() {
            for (k, i) in g.enumerated() { out[i].take = k + 1; out[i].takes = g.count; out[i].group = n }
        }
        return out
    }

    private static func lines(_ c: Clip, _ name: String) -> [SpokenLine] {
        var groups: [[Word]] = [], cur: [Word] = []
        for w in c.words {
            if let last = cur.last, w.start - last.end > 1.5 { groups.append(cur); cur = [] }
            cur.append(w)
            let t = w.text.trimmingCharacters(in: CharacterSet(charactersIn: "\"”’ "))
            if t.hasSuffix(".") || t.hasSuffix("?") || t.hasSuffix("!") { groups.append(cur); cur = [] }
        }
        if !cur.isEmpty { groups.append(cur) }
        let voiced = (c.voiced ?? c.phrases.map { [$0.in, $0.out] }).filter { $0.count == 2 }
        // Whisper sometimes leaves out all punctuation: break long stretches where the voice pauses.
        let pauses = zip(voiced, voiced.dropFirst()).map { ($0[1], $1[0]) }.filter { $0.1 - $0.0 >= 0.35 }
        groups = groups.flatMap { g -> [[Word]] in
            guard g[g.count - 1].end - g[0].start > 12 else { return [g] }
            var parts: [[Word]] = [], part: [Word] = []
            for (i, w) in g.enumerated() {
                if let first = part.first, w.start - first.start >= 5, g.count - i >= 3,
                   pauses.contains(where: { $0.0 - 0.15 <= w.start && w.start <= $0.1 + 0.15 }) { parts.append(part); part = [] }
                part.append(w)
            }
            return parts + [part]
        }
        return groups.compactMap { g in
            let text = g.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            // Whisper stretches words over the pauses next to them: start and end with the voice.
            var a = g[0].start, b = g[g.count - 1].end
            if let r = voiced.first(where: { $0[1] > a + 0.1 }), r[0] < b { a = max(a, r[0]) }
            if let r = voiced.last(where: { $0[0] < b - 0.1 }), r[1] > a { b = min(b, r[1]) }
            a = EditDocument.round2(max(0, a - 0.1)); b = EditDocument.round2(min(c.dur, b + 0.15))
            guard !text.isEmpty, b - a >= 0.3 else { return nil }
            let away = c.away.filter { $0.count == 2 }.reduce(0) { $0 + max(0, min(b, $1[1]) - max(a, $1[0])) }
            return SpokenLine(src: name, inT: a, outT: b, text: text, looksAway: away > 0.25 * (b - a))
        }
    }

    /// How much of it is in the cut.
    func use(in pieces: [SpeechPiece]) -> Use {
        let covered = pieces.filter { $0.src == src && !$0.isSilent }.reduce(0) { $0 + max(0, min(outT, $1.outT) - max(inT, $1.inT)) }
        let share = covered / duration
        return share > 0.75 ? .yes : share > 0.2 ? .partly : .no
    }
}
