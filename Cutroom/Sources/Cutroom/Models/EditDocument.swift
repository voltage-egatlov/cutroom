import Foundation

/// One `speech` piece of edit.json: a stretch of a source clip in story order.
/// Keys the app doesn't edit (caption, silent, demo, ok, ok_why, denoise, fade_out…) ride along in `extra`.
struct SpeechPiece: Identifiable, Equatable {
    var id = UUID()
    var src: String
    var inT: Double
    var outT: Double
    var extra: [String: JSONValue] = [:]
    /// Index this piece had in edit.json when last loaded/saved; used to remap overlays' from/to on save.
    var origIndex: Int?

    var duration: Double { max(0, outT - inT) }
    var isSilent: Bool { extra["silent"] == .bool(true) }
    var caption: String? { if case .string(let s)? = extra["caption"] { return s } else { return nil } }
}

/// One entry of edit.json's `overlays`: a picture or b-roll laid over the talking shot, or a request for one.
struct OverlayInfo: Identifiable, Equatable {
    var id = 0                  // index in overlays
    var from = 0                // first covered speech piece
    var to = 0                  // last covered speech piece
    var start: Double?          // seconds into the `from` piece
    var end: Double?            // seconds into the `to` piece
    var broll: String?          // clip name
    var image: String?          // file, relative to the episode's work folder
    var offset = 0.0            // where in the b-roll clip it starts
    var want: String?           // "picture" | "broll": asked for in the app, not filled in yet
    var note = ""               // what it should show
    var mine = false            // placed or changed by hand
    var byClaude = false        // clip or picture chosen by Claude

    var isRequest: Bool { broll == nil && image == nil }
    var isPicture: Bool { image != nil || (broll == nil && want != "broll") }

    var title: String {
        if let broll { return Self.shortName(broll) }
        if !note.isEmpty { return note }
        if let image { return ((image as NSString).lastPathComponent as NSString).deletingPathExtension }
        return isPicture ? "Picture: Claude decides" : "B-roll: Claude picks"
    }

    /// "DJI_20261209223904_0477_D" → "Clip 0477"; other names stay as they are.
    static func shortName(_ clip: String) -> String {
        let parts = clip.split(separator: "_")
        return parts.count >= 3 && parts[0] == "DJI" ? "Clip \(parts[2])" : clip
    }
}

enum EditDocument {
    struct Loaded {
        var pieces: [SpeechPiece]
        var overlays: [OverlayInfo]
        /// The user's caption changes.
        var captions: [CaptionEdit]
        /// Sections the user had heard again.
        var heardAgain: [HeardAgain]
        /// Spelling fixes for the heard captions.
        var fix: [String: String]
        /// Caption colour, "#RRGGBB".
        var accent: String?
        var data: Data
    }

    /// Reads edit.json. `{"phrase": "P1-12"}` pieces are resolved to src/in/out through the analysis.
    static func load(_ url: URL, analysis: Analysis?) throws -> Loaded {
        let data = try Data(contentsOf: url)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let raw = (obj["speech"] as? [[String: Any]]) ?? []
        var pieces: [SpeechPiece] = []
        for (i, d) in raw.enumerated() {
            var src = d["src"] as? String
            var a = (d["in"] as? NSNumber)?.doubleValue
            var b = (d["out"] as? NSNumber)?.doubleValue
            if let pid = d["phrase"] as? String, let hit = analysis?.phrase(id: pid) {
                src = src ?? hit.clip; a = a ?? hit.phrase.in; b = b ?? hit.phrase.out
            }
            guard let s = src, let ia = a, let ob = b else { continue }
            var extra: [String: JSONValue] = [:]
            for (k, v) in d where !["src", "in", "out", "phrase"].contains(k) { extra[k] = JSONValue(any: v) }
            pieces.append(SpeechPiece(src: s, inT: ia, outT: ob, extra: extra, origIndex: i))
        }
        let ovs = remap(((obj["overlays"] as? [Any]) ?? []).map(JSONValue.init(any:)), to: pieces)
            .enumerated().map { k, v -> OverlayInfo in
                guard case .object(let o) = v else { return OverlayInfo(id: k) }
                let from = Int(o["from"]?.double ?? 0)
                return OverlayInfo(id: k, from: from, to: o["to"]?.double.map { Int($0) } ?? from,
                                   start: o["start"]?.double, end: o["end"]?.double,
                                   broll: o["broll"]?.string, image: o["image"]?.string,
                                   offset: o["offset"]?.double ?? 0,
                                   want: o["want"]?.string, note: o["note"]?.string ?? "",
                                   mine: o["mine"] == .bool(true), byClaude: o["by"] == .string("claude"))
            }
        return Loaded(pieces: pieces, overlays: ovs, captions: (obj["captions"] as? [Any] ?? []).compactMap { CaptionEdit(JSONValue(any: $0)) },
                      heardAgain: HeardAgain.list(obj["heard_again"]), fix: obj["fix"] as? [String: String] ?? [:], accent: obj["accent"] as? String, data: data)
    }

    /// Writes `pieces` as the `speech` array, keeping every other key as it is on disk.
    /// `overlays`, when given, is written as is (its from/to must already be positions in `pieces`);
    /// otherwise the ones on disk go through `remap`. Returns the bytes written (to ignore our own write in the watcher).
    @discardableResult
    static func save(_ url: URL, pieces: [SpeechPiece], overlays: [JSONValue]? = nil, captions: [CaptionEdit]? = nil,
                     heardAgain: [HeardAgain]? = nil) throws -> Data {
        var obj: [String: Any] = [:]
        if let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { obj = o }
        let old = (obj["overlays"] as? [Any])?.map(JSONValue.init(any:))
        let ovs = overlays ?? remap(old ?? [], to: pieces)
        if old != nil || !ovs.isEmpty { obj["overlays"] = ovs.map(\.any) }
        if let captions { obj["captions"] = captions.isEmpty ? nil : captions.map(\.json.any) }
        if let heardAgain { obj["heard_again"] = heardAgain.isEmpty ? nil : heardAgain.map(\.any) }
        obj["speech"] = pieces.map { p -> [String: Any] in
            var d: [String: Any] = ["src": p.src, "in": round2(p.inT), "out": round2(p.outT)]
            for (k, v) in p.extra { d[k] = v.any }
            return d
        }
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
        return data
    }

    /// The overlays exactly as listed on disk.
    static func overlayList(_ url: URL) -> [JSONValue] {
        guard let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let ovs = o["overlays"] as? [Any] else { return [] }
        return ovs.map(JSONValue.init(any:))
    }

    /// Puts the user's caption changes back if a Claude run altered them. Returns true if it had to.
    static func keepCaptions(_ url: URL, _ mine: [CaptionEdit], _ again: [HeardAgain]) throws -> Bool {
        guard var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
              (obj["captions"] as? [Any] ?? []).map({ CaptionEdit(JSONValue(any: $0)) }) != mine.map(Optional.some)
                || HeardAgain.list(obj["heard_again"]) != again else { return false }
        obj["heard_again"] = again.isEmpty ? nil : again.map(\.any)
        obj["captions"] = mine.isEmpty ? nil : mine.map(\.json.any)
        try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: url, options: .atomic)
        return true
    }

    /// Puts `"by": "claude"` on every filled overlay that wasn't there, filled the same way, before Claude ran.
    static func markClaudeWork(_ url: URL, before: [JSONValue]) throws {
        func content(_ v: JSONValue) -> String? {
            guard case .object(let o) = v else { return nil }
            return (o["broll"]?.string ?? o["image"]?.string).map { "\($0)@\(o["offset"]?.double ?? 0)" }
        }
        var known = before.filter { v in
            guard case .object(let o) = v else { return false }
            return o["by"] == nil
        }.compactMap(content)
        let new = overlayList(url).map { v -> JSONValue in
            guard case .object(var o) = v, let c = content(v) else { return v }
            if let i = known.firstIndex(of: c) { known.remove(at: i); o["by"] = nil } else { o["by"] = .string("claude") }
            return .object(o)
        }
        guard new != overlayList(url),
              var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else { return }
        obj["overlays"] = new.map(\.any)
        try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: url, options: .atomic)
    }

    /// The overlays on disk, with from/to as positions in `pieces`.
    static func overlays(_ url: URL, for pieces: [SpeechPiece]) -> [JSONValue] {
        remap(overlayList(url), to: pieces)
    }

    /// Moves overlays to their pieces' new positions; an overlay whose pieces were deleted
    /// (or now run backwards) is dropped.
    private static func remap(_ ovs: [JSONValue], to pieces: [SpeechPiece]) -> [JSONValue] {
        var newIndex: [Int: Int] = [:]
        for (n, p) in pieces.enumerated() { if let o = p.origIndex { newIndex[o] = n } }
        return ovs.compactMap { v in
            guard case .object(var o) = v else { return nil }
            let f = o["from"]?.double.map { Int($0) } ?? 0
            let t = o["to"]?.double.map { Int($0) } ?? f
            guard let nf = newIndex[f], let nt = newIndex[t], nf <= nt else { return nil }
            o["from"] = .number(Double(nf)); o["to"] = .number(Double(nt))
            return .object(o)
        }
    }

    /// Overlays after piece `i` is split `offset` seconds in: every one keeps its place on the timeline.
    static func splitOverlays(_ ovs: [JSONValue], at i: Int, offset: Double) -> [JSONValue] {
        ovs.map { v in
            guard case .object(var o) = v else { return v }
            let f = o["from"]?.double.map { Int($0) } ?? 0
            let t = o["to"]?.double.map { Int($0) } ?? f
            var nf = f, nt = t
            if f > i { nf += 1 } else if f == i, let s = o["start"]?.double, s >= offset {
                nf += 1; o["start"] = .number(round2(s - offset))
            }
            if t > i { nt += 1 } else if t == i {
                if let e = o["end"]?.double {
                    if e > offset { nt += 1; o["end"] = .number(round2(e - offset)) }
                } else { nt += 1 }                      // no end = to the end of the piece
            }
            o["from"] = .number(Double(nf)); o["to"] = .number(Double(nt))
            return .object(o)
        }
    }

    /// Overlays after a piece is inserted at `i`, bringing its own `adding` along.
    static func insertOverlays(_ ovs: [JSONValue], at i: Int, adding: [JSONValue]) -> [JSONValue] {
        var out = ovs.map { v -> JSONValue in
            guard case .object(var o) = v else { return v }
            let f = Int(o["from"]?.double ?? 0), t = o["to"]?.double.map { Int($0) } ?? f
            o["from"] = .number(Double(f >= i ? f + 1 : f)); o["to"] = .number(Double(t >= i ? t + 1 : t))
            return .object(o)
        }
        let own = adding.compactMap { v -> JSONValue? in
            guard case .object(var o) = v else { return nil }
            o["from"] = .number(Double(i)); o["to"] = .number(Double(i))
            return .object(o)
        }
        let at = out.firstIndex { v in
            guard case .object(let o) = v else { return false }
            return (o["from"]?.double ?? 0) > Double(i)
        } ?? out.count
        out.insert(contentsOf: own, at: at)          // keeps them in time order
        return out
    }

    static func round2(_ x: Double) -> Double { (x * 100).rounded() / 100 }
}

/// Minimal JSON value so unknown piece keys survive a round trip and pieces stay Equatable.
indirect enum JSONValue: Equatable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(any v: Any) {
        switch v {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .bool(n.boolValue) } else { self = .number(n.doubleValue) }
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(a.map(JSONValue.init(any:)))
        case let d as [String: Any]: self = .object(d.mapValues(JSONValue.init(any:)))
        default: self = .null
        }
    }

    var string: String? { if case .string(let s) = self { return s } else { return nil } }
    var double: Double? { if case .number(let n) = self { return n } else { return nil } }

    var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? Int(n) as Any : n
        case .string(let s): return s
        case .array(let a): return a.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        }
    }
}
