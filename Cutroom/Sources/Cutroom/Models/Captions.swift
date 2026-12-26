import Foundation

/// `02_work/<episode>/captions.json`, written by captions.py: the caption words as heard, in source-clip seconds.
struct HeardCaptions: Decodable, Equatable {
    struct Span: Decodable, Equatable {
        let a, b: Double
        let caption: String?          // the piece's hand-written `caption` it was heard with
        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            a = try c.decode(Double.self); b = try c.decode(Double.self); caption = try c.decode(String?.self)
        }
    }
    struct Block: Decodable, Equatable {
        let a, b: Double
        let text: String
        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            a = try c.decode(Double.self); b = try c.decode(Double.self); text = try c.decode(String.self)
        }
    }
    let done: [String: [Span]]
    let blocks: [String: [Block]]
    let fix: [String: String]
    /// The style's words per caption the blocks were made with; older files are one at a time.
    let per: Int?
    /// The sections heard again that the blocks were made with.
    let again: [HeardAgain]?

    static func load(_ url: URL) -> HeardCaptions? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    /// Whether every second of the piece has been listened to (same rule as captions.py `_uncovered`).
    func covers(_ p: SpeechPiece) -> Bool {
        if p.isSilent { return true }
        var gaps = [(EditDocument.round2(p.inT), EditDocument.round2(p.outT))]
        for s in done[p.src] ?? [] where s.caption == p.caption {
            gaps = gaps.flatMap { g in [(g.0, min(g.1, s.a)), (max(g.0, s.b), g.1)] }.filter { $0.1 - $0.0 > 0.02 }
        }
        return gaps.isEmpty
    }
}

/// One entry of edit.json's `heard_again`: a section of a clip whose words were replaced by another reading of the
/// sound. captions.py puts them in place of the heard ones, so spelling fixes and the style still apply.
struct HeardAgain: Codable, Equatable {
    struct Word: Codable, Equatable {
        let a, b: Double
        let text: String
        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            a = try c.decode(Double.self); b = try c.decode(Double.self); text = try c.decode(String.self)
        }
        func encode(to e: Encoder) throws {
            var c = e.unkeyedContainer()
            try c.encode(a); try c.encode(b); try c.encode(text)
        }
    }
    let src: String
    let a, b: Double
    let words: [Word]
    enum CodingKeys: String, CodingKey { case src, a = "in", b = "out", words }

    static func list(_ any: Any?) -> [HeardAgain] {
        guard let any, JSONSerialization.isValidJSONObject(any), let d = try? JSONSerialization.data(withJSONObject: any) else { return [] }
        return (try? JSONDecoder().decode([HeardAgain].self, from: d)) ?? []
    }

    var any: Any { ["src": src, "in": a, "out": b, "words": words.map { [$0.a, $0.b, $0.text] as [Any] }] as [String: Any] }
}

/// What `captions.py --again` answers: other ways the marked section can be heard.
struct SectionReadings: Decodable, Equatable {
    struct Reading: Decodable, Equatable { let text: String; let parts: [HeardAgain] }
    let readings: [Reading]
}

/// One entry of edit.json's `captions`: a caption the user changed, moved, hid or added. Times are source-clip
/// seconds, so it follows its footage. Kept apart from the heard words, so Claude and new renders can't undo it.
struct CaptionEdit: Equatable {
    var src: String
    var a: Double
    var b: Double
    var text: String
    var hidden = false
    /// The heard blocks it stands in for; empty = a word the user added.
    var covers: [[Double]] = []

    init(src: String, a: Double, b: Double, text: String, covers: [[Double]] = []) {
        self.src = src; self.a = Self.r(a); self.b = Self.r(b); self.text = text; self.covers = covers
    }

    init?(_ v: JSONValue) {
        guard case .object(let o) = v, let s = o["src"]?.string, let x = o["in"]?.double, let y = o["out"]?.double,
              let t = o["text"]?.string else { return nil }
        src = s; a = x; b = y; text = t
        hidden = o["hidden"] == .bool(true)
        if case .array(let c)? = o["covers"] {
            covers = c.compactMap { if case .array(let p) = $0, p.count == 2 { return p.compactMap(\.double) } else { return nil } }
                .filter { $0.count == 2 }
        }
    }

    var json: JSONValue {
        var o: [String: JSONValue] = ["src": .string(src), "in": .number(a), "out": .number(b), "text": .string(text),
                                      "covers": .array(covers.map { .array($0.map(JSONValue.number)) })]
        if hidden { o["hidden"] = .bool(true) }
        return .object(o)
    }

    static func r(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }
}

/// A caption as it shows on the cut.
struct PlacedCaption: Identifiable, Equatable {
    let piece: Int
    let src: String
    var start: Double                 // timeline seconds
    var end: Double
    let text: String
    /// Index in the user's changes; nil = as heard.
    let edit: Int?
    /// The heard block's own times (or the change's), in clip seconds.
    let clipIn, clipOut: Double

    var id: String { "\(piece)|\(src)|\(clipIn)" }

    /// Mirrors `place` in captions.py: change both together.
    static func place(_ pieces: [SpeechPiece], heard: HeardCaptions?, edits: [CaptionEdit]) -> [PlacedCaption] {
        var out: [PlacedCaption] = []
        var linger: [Bool] = []
        var start = 0.0
        for (i, p) in pieces.enumerated() {
            let end = start + p.duration
            defer { start = end }
            if p.isSilent { continue }
            let own = edits.enumerated().filter { $0.element.src == p.src }
            let covers = own.flatMap { $0.element.covers }
            var items: [(Double, Double, String, Int?)] = (heard?.blocks[p.src] ?? []).filter { b in
                let m = (b.a + b.b) / 2
                return !covers.contains { $0[0] <= m && m < $0[1] }
            }.map { ($0.a, $0.b, $0.text, nil) }
            items += own.filter { !$0.element.hidden }.map { ($0.element.a, $0.element.b, $0.element.text, $0.offset) }
            let joinedIn = i > 0 && pieces[i - 1].src == p.src && abs(pieces[i - 1].outT - p.inT) < 1e-3
            let joinedOut = i + 1 < pieces.count && pieces[i + 1].src == p.src && abs(pieces[i + 1].inT - p.outT) < 1e-3
            for (a, b, text, edit) in items {
                let m = (a + b) / 2
                guard p.inT <= m, m < p.outT else { continue }      // belongs to the piece that holds its middle
                let t0 = start + a - p.inT, t1 = start + b - p.inT
                // Automatic ones, and changed ones that run to the end of their piece, may linger past it (below).
                linger.append(edit == nil || b >= p.outT - 0.02)
                out.append(PlacedCaption(piece: i, src: p.src, start: joinedIn ? t0 : max(t0, start),
                                         end: joinedOut ? t1 : min(t1, end), text: text, edit: edit, clipIn: a, clipOut: b))
            }
        }
        let order = out.indices.sorted { (out[$0].start, $0) < (out[$1].start, $1) }
        out = order.map { out[$0] }
        linger = order.map { linger[$0] }
        for k in out.indices {
            let last = k + 1 == out.count
            let next = last ? start : out[k + 1].start
            if linger[k] {        // stay up until the next word if it's close, else linger a moment
                out[k].end = !last && next - out[k].end < 0.4 ? next : out[k].end + 0.15
            }
            out[k].end = min(out[k].end, next)
            out[k].start = max(0, out[k].start)
        }
        // Nothing flashes by: a short one takes a moment from a neighbour that has it to spare. The user's own timing stays.
        let short = 0.2, room = 0.25, shift = 0.1
        for k in out.indices where out[k].edit == nil && out[k].end - out[k].start > 0.01 {
            if k + 1 < out.count, out[k + 1].edit == nil, abs(out[k + 1].start - out[k].end) < 1e-6 {
                let d = min(short - (out[k].end - out[k].start), shift, out[k + 1].end - out[k + 1].start - room)
                if d > 0 { out[k].end += d; out[k + 1].start += d }
            }
            if k > 0, out[k - 1].edit == nil, abs(out[k - 1].end - out[k].start) < 1e-6 {
                let d = min(short - (out[k].end - out[k].start), shift, out[k - 1].end - out[k - 1].start - room)
                if d > 0 { out[k].start -= d; out[k - 1].end -= d }
            }
        }
        return out.filter { $0.end - $0.start > 0.01 }
    }
}
