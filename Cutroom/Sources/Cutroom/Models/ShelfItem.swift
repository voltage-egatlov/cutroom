import Foundation

/// A piece taken out of the cut, with what's needed to put it back: its old neighbour, its position and the pictures
/// and b-roll that sat on it. Kept in `02_work/<episode>/shelf.json`, apart from edit.json, so Claude can't lose it.
struct ShelfItem: Identifiable, Equatable {
    var piece: SpeechPiece
    /// The piece that came before it; nil = it was first.
    var after: SpeechPiece?
    var index: Int
    /// Overlays that lay entirely on this piece.
    var overlays: [JSONValue] = []

    var id: SpeechPiece.ID { piece.id }

    /// Right after its old neighbour if that's still in the cut (even trimmed or split), else at its old position.
    func home(in pieces: [SpeechPiece]) -> Int {
        guard let a = after else { return 0 }
        let related = pieces.indices.filter { pieces[$0].src == a.src && pieces[$0].inT < a.outT && pieces[$0].outT > a.inT }
        // The part that holds the neighbour's old end (the later half of a split); else what's left of it.
        let ends = related.filter { pieces[$0].outT >= a.outT - 0.01 }
        // The same footage can be in the cut twice: take the one nearest the old spot.
        let best = (ends.isEmpty ? related : ends).min { abs($0 + 1 - index) < abs($1 + 1 - index) }
        return best.map { $0 + 1 } ?? min(index, pieces.count)
    }

    private static func json(_ p: SpeechPiece) -> JSONValue {
        .object(["src": .string(p.src), "in": .number(EditDocument.round2(p.inT)), "out": .number(EditDocument.round2(p.outT)),
                 "extra": .object(p.extra)])
    }

    private static func piece(_ v: JSONValue?) -> SpeechPiece? {
        guard case .object(let o)? = v, let s = o["src"]?.string, let a = o["in"]?.double, let b = o["out"]?.double else { return nil }
        var extra: [String: JSONValue] = [:]
        if case .object(let e)? = o["extra"] { extra = e }
        return SpeechPiece(src: s, inT: a, outT: b, extra: extra)
    }

    static func load(_ url: URL) -> [ShelfItem] {
        guard let d = try? Data(contentsOf: url), let raw = try? JSONSerialization.jsonObject(with: d) as? [Any] else { return [] }
        return raw.compactMap { r in
            guard case .object(let o) = JSONValue(any: r), let p = piece(o["piece"]) else { return nil }
            var ovs: [JSONValue] = []
            if case .array(let a)? = o["overlays"] { ovs = a }
            return ShelfItem(piece: p, after: piece(o["after"]), index: Int(o["index"]?.double ?? 0), overlays: ovs)
        }
    }

    static func save(_ items: [ShelfItem], to url: URL) throws {
        if items.isEmpty && !FileManager.default.fileExists(atPath: url.path) { return }
        let raw = items.map { i -> Any in
            var o: [String: JSONValue] = ["piece": json(i.piece), "index": .number(Double(i.index)), "overlays": .array(i.overlays)]
            if let a = i.after { o["after"] = json(a) }
            return JSONValue.object(o).any
        }
        try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: url, options: .atomic)
    }
}
