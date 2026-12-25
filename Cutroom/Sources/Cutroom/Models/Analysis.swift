import Foundation

/// `02_work/<episode>/analysis.json`, written by analyze.py.
struct Analysis: Decodable {
    let episode: String
    let src_dir: String
    let clips: [String: Clip]

    /// Clip names in analyze.py order (sorted file names), so phrase IDs P<n>-k line up: n = index + 1.
    var clipNames: [String] { clips.keys.sorted() }

    func clipURL(_ name: String, root: URL) -> URL? {
        guard let c = clips[name] else { return nil }
        return root.appendingPathComponent(src_dir).appendingPathComponent(c.file)
    }

    func phrase(id: String) -> (clip: String, phrase: Phrase)? {
        for (name, c) in clips { if let p = c.phrases.first(where: { $0.id == id }) { return (name, p) } }
        return nil
    }
}

struct Clip: Decodable {
    let w: Int
    let h: Int
    let dur: Double
    let hdr: Bool
    let audio: Bool
    let file: String
    let kind: String              // "talk" | "broll"
    let words: [Word]
    let phrases: [Phrase]
    private let away_: [[Double]]?
    /// Look-away spans [a, b] in clip seconds (older episodes have none).
    var away: [[Double]] { away_ ?? [] }
    let voiced: [[Double]]?       // voiced regions [a, b] (new in analyze.py; older episodes lack it)

    enum CodingKeys: String, CodingKey { case w, h, dur, hdr, audio, file, kind, words, phrases, voiced, away_ = "away" }

    var isTalk: Bool { kind == "talk" }

    /// Times a trim edge may snap to: pause boundaries. Uses `voiced` when present, else phrase in/out
    /// (phrases are voiced regions padded by analyze.py, so they are a good fallback).
    var snapPoints: [Double] {
        let spans = voiced ?? phrases.map { [$0.in, $0.out] }
        return spans.flatMap { $0 }.sorted()
    }
}

/// One whisper word: [start, end, text] in the JSON.
struct Word: Decodable {
    let start: Double
    let end: Double
    let text: String
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        start = try c.decode(Double.self)
        end = try c.decode(Double.self)
        text = try c.decode(String.self)
    }
}

struct Phrase: Decodable, Identifiable {
    let id: String     // "P<clip#>-<n>"
    let `in`: Double
    let out: Double
    let text: String
}
