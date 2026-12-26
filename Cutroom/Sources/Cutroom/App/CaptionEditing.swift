import AppKit

/// Changing captions. What was heard stays in captions.json; every change becomes a `CaptionEdit` in edit.json.
extension EpisodeSession {
    /// Shortest time a caption may show.
    static let minCaption = 0.1
    /// Stands for a word just added, until something is typed.
    static let newCaption = "…"

    /// Text typed in the popover, not saved yet.
    struct CaptionDraft { let id: String; let text: String; let everywhere: Bool }

    /// Called when the popover closes. A new word nobody typed anything for goes away again.
    func saveCaptionDraft(closing id: String) {
        let d = captionDraft
        captionDraft = nil
        if let d, d.id == id, !d.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { setCaptionText(id, d.text, everywhere: d.everywhere) }
        else if captions.contains(where: { $0.id == id && $0.text == Self.newCaption }) { undo() }
    }

    var currentCaption: Int? { captions.firstIndex { $0.id == selectedCaption } }

    func caption(at t: Double) -> PlacedCaption? { captions.last { $0.start <= t + 0.001 && t < $0.end } }

    // MARK: Listening

    /// Has captions.py listen to parts of the cut it hasn't heard. Runs in the background and never touches edit.json.
    func listenIfNeeded() {
        guard analysis != nil, !pieces.isEmpty, !isLocked(), !listening else { return }
        let key = listenKey
        guard key != failedListen, !captionsUpToDate else { return }
        listening = true
        captionError = nil
        var last = ""
        Shell.run("python3 07_scripts/pipeline/captions.py \(Shell.quote("02_work/\(name)/edit.json"))", cwd: ws.root,
                  onLine: { last = $0 }, completion: { [weak self] code in
            guard let self else { return }
            listening = false
            heard = HeardCaptions.load(ws.captionsURL(name))
            placeCaptions()
            if code != 0 {
                failedListen = key           // don't retry until the cut changes
                captionError = last.isEmpty ? "exit \(code)" : last
            }
        })
    }

    var captionsUpToDate: Bool {
        guard let heard else { return pieces.allSatisfy(\.isSilent) }
        return heard.fix == captionFix && heard.per ?? 1 == style.captions.words && heard.again ?? [] == heardAgain
            && pieces.allSatisfy(heard.covers)
    }

    private var listenKey: String {
        pieces.map { "\($0.src)|\($0.inT)|\($0.outT)|\($0.caption ?? "-")" }.joined(separator: ",") + "\(captionFix)\(style.captions.words)\(heardAgain)"
    }

    func placeCaptions() {
        let new = PlacedCaption.place(pieces, heard: heard, edits: captionEdits)
        if new != captions { captions = new }
    }

    // MARK: Changes

    /// The caption as a change that can be altered: its own entry, or a new one standing in for the heard block.
    private func entry(_ c: PlacedCaption) -> CaptionEdit {
        var covers = [[c.clipIn, c.clipOut]]
        if let e = c.edit, captionEdits.indices.contains(e) { covers = captionEdits[e].covers }
        return CaptionEdit(src: c.src, a: clipTime(c.start, c), b: clipTime(c.end, c), text: c.text, covers: covers)
    }

    /// Timeline → clip seconds, kept inside the caption's piece (one that ends with its piece lingers by itself).
    private func clipTime(_ t: Double, _ c: PlacedCaption) -> Double {
        let p = pieces[c.piece]
        return CaptionEdit.r(min(max(p.inT + t - starts[c.piece], p.inT), p.outT))
    }

    private func put(_ list: inout [CaptionEdit], _ c: PlacedCaption, _ new: CaptionEdit) {
        if let e = c.edit, list.indices.contains(e) { list[e] = new } else { list.append(new) }
    }

    /// Selects the change that now sits at clip time `a` of the same piece.
    private func selectCaption(piece: Int, src: String, near a: Double) {
        let hits = captions.filter { $0.src == src && $0.edit != nil && abs($0.clipIn - a) < 0.002 }
        selectedCaption = (hits.first { $0.piece == piece } ?? hits.first)?.id
    }

    /// New text. `everywhere` also changes the same words in every other caption of the cut.
    func setCaptionText(_ id: String, _ text: String, everywhere: Bool = false) {
        guard let c = captions.first(where: { $0.id == id }) else { return }
        let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { hideCaption(id); return }
        guard text != c.text else { return }
        let selected = selectedCaption == id
        var e = entry(c); e.text = text
        editCaptions { list in
            put(&list, c, e)
            guard everywhere, let re = try? NSRegularExpression(
                pattern: "(?<![\\w'’])" + NSRegularExpression.escapedPattern(for: c.text) + "(?![\\w'’])", options: .caseInsensitive) else { return }
            for o in captions where o.id != id {
                let new = re.stringByReplacingMatches(in: o.text, range: NSRange(o.text.startIndex..., in: o.text),
                                                      withTemplate: NSRegularExpression.escapedTemplate(for: text))
                if new != o.text { var x = entry(o); x.text = new; put(&list, o, x) }
            }
        }
        if selected { selectCaption(piece: c.piece, src: c.src, near: e.a) }
    }

    /// How many other captions "everywhere" would change.
    func sameCaptions(_ c: PlacedCaption) -> Int {
        guard let re = try? NSRegularExpression(
            pattern: "(?<![\\w'’])" + NSRegularExpression.escapedPattern(for: c.text) + "(?![\\w'’])", options: .caseInsensitive) else { return 0 }
        return captions.filter { $0.id != c.id && re.firstMatch(in: $0.text, range: NSRange($0.text.startIndex..., in: $0.text)) != nil }.count
    }

    /// Hides a heard word; removes one the user added.
    func hideCaption(_ id: String) {
        guard let c = captions.first(where: { $0.id == id }) else { return }
        var e = entry(c)
        editCaptions { list in
            if e.covers.isEmpty, let k = c.edit { list.remove(at: k) } else { e.hidden = true; put(&list, c, e) }
        }
        editingCaption = nil
        selectedCaption = nil
    }

    /// Drops the user's change, so the caption is as heard again (also undoes a merge or split it came from).
    func resetCaption(_ id: String) {
        guard let c = captions.first(where: { $0.id == id }), let k = c.edit else { return }
        let mine = captionEdits[k], covers = mine.covers
        editingCaption = nil
        editCaptions { list in
            list.removeAll { e in
                e.src == c.src && (e == mine || e.covers.contains { x in covers.contains { $0[0] < x[1] && x[0] < $0[1] } })
            }
        }
        selectedCaption = nil
    }

    /// Hidden captions of the cut and where they'd be on the timeline.
    var hiddenCaptions: [(edit: Int, at: Double, text: String)] {
        let st = starts
        return captionEdits.enumerated().compactMap { k, e in
            guard e.hidden else { return nil }
            let m = (e.a + e.b) / 2
            return pieces.firstIndex { $0.src == e.src && $0.inT <= m && m < $0.outT }.map { (k, st[$0] + e.a - pieces[$0].inT, e.text) }
        }
    }

    func unhideCaption(_ k: Int) {
        guard captionEdits.indices.contains(k) else { return }
        editCaptions { $0[k].hidden = false }
    }

    /// Joins the caption with the next one of the same piece.
    func canMerge(_ id: String) -> Bool { mergePartner(id) != nil }

    private func mergePartner(_ id: String) -> (PlacedCaption, PlacedCaption)? {
        guard let i = captions.firstIndex(where: { $0.id == id }), i + 1 < captions.count,
              captions[i + 1].piece == captions[i].piece else { return nil }
        return (captions[i], captions[i + 1])
    }

    func mergeCaption(_ id: String) {
        guard let (c, d) = mergePartner(id) else { NSSound.beep(); return }
        let x = entry(c), y = entry(d)
        let e = CaptionEdit(src: c.src, a: x.a, b: y.b, text: x.text + " " + y.text, covers: x.covers + y.covers.filter { !x.covers.contains($0) })
        editCaptions { list in
            for k in [c.edit, d.edit].compactMap({ $0 }).sorted(by: >) { list.remove(at: k) }
            list.append(e)
        }
        selectCaption(piece: c.piece, src: c.src, near: e.a)
    }

    /// Splits a caption of several words after its first `count` words; time is shared by length.
    func splitCaption(_ id: String, after count: Int) {
        guard let c = captions.first(where: { $0.id == id }) else { return }
        let words = c.text.split(separator: " ").map(String.init)
        guard count > 0, count < words.count, c.end - c.start >= 2 * Self.minCaption else { NSSound.beep(); return }
        let x = entry(c)
        let first = words[..<count].joined(separator: " "), rest = words[count...].joined(separator: " ")
        let share = Double(first.count) / Double(first.count + rest.count)
        let m = min(max(x.a + (x.b - x.a) * share, x.a + Self.minCaption), x.b - Self.minCaption)
        // Both halves stand in for the same heard words, so neither brings them back on its own.
        editCaptions { list in
            put(&list, c, CaptionEdit(src: c.src, a: x.a, b: m, text: first, covers: x.covers))
            list.append(CaptionEdit(src: c.src, a: m, b: x.b, text: rest, covers: x.covers))
        }
        selectCaption(piece: c.piece, src: c.src, near: x.a)
    }

    /// Adds a word at `t` (the playhead by default), in the free time there, and opens it for typing.
    func addCaption(at t: Double? = nil) {
        guard !pieces.isEmpty else { return }
        let t = min(max(0, t ?? seekRequest ?? playhead), totalDuration)
        guard let i = starts.lastIndex(where: { $0 <= t + 0.001 }) else { return }
        let p = pieces[i], s = starts[i]
        // On top of a word: take its second half. Otherwise fill up to the next one, half a second at most.
        let on = caption(at: t)
        let next = captions.first { $0.start > t + 0.001 }?.start ?? totalDuration
        let a = min(t, s + p.duration - Self.minCaption), b = min(next, s + p.duration, a + 0.5)
        guard !p.isSilent, b - a >= Self.minCaption - 0.001, on.map({ a - $0.start >= Self.minCaption }) ?? true else { NSSound.beep(); return }
        let e = CaptionEdit(src: p.src, a: p.inT + a - s, b: p.inT + b - s, text: Self.newCaption)
        editCaptions { list in
            if let on { var x = entry(on); x.b = clipTime(a, on); put(&list, on, x) }
            list.append(e)
        }
        selectCaption(piece: i, src: p.src, near: e.a)
        editingCaption = selectedCaption
    }

    // MARK: Timing

    enum CaptionDrag { case move, left, right }

    /// Where a drag or nudge of `d` seconds would put a caption. It stays inside its piece and between its neighbours;
    /// `next` = the new start of the caption after it, when that one has to give way.
    func timing(_ c: PlacedCaption, _ kind: CaptionDrag, by d: Double) -> (a: Double, b: Double, next: Double?) {
        guard let i = captions.firstIndex(where: { $0.id == c.id }), pieces.indices.contains(c.piece) else { return (c.start, c.end, nil) }
        let lo = max(starts[c.piece], i > 0 ? captions[i - 1].start + Self.minCaption : 0)
        let hi = starts[c.piece] + pieces[c.piece].duration
        let next = i + 1 < captions.count ? captions[i + 1] : nil
        let touches = next.map { $0.start - c.end < 0.005 } ?? false
        func left() -> Double { max(min(lo, c.start), min(c.start + d, c.end - Self.minCaption)) }
        switch kind {
        case .left: return (left(), c.end, nil)
        case .move where touches: return (left(), c.end, nil)     // the next word keeps its place, so only the start can move
        case .move:
            let room = min(hi, next?.start ?? hi)
            let m = min(max(d, min(lo, c.start) - c.start), max(room, c.end) - c.end)
            return (c.start + m, c.end + m, nil)
        case .right:
            // Pushes the next word's start along when it's in the same piece.
            let room = next.map { $0.piece == c.piece ? $0.end - Self.minCaption : $0.start } ?? hi
            let b = max(c.start + Self.minCaption, min(c.end + d, max(min(hi, room), c.end)))
            guard let next, next.piece == c.piece, b > next.start + 0.001 else { return (c.start, b, nil) }
            return (c.start, b, b)
        }
    }

    func retimeCaption(_ id: String, _ kind: CaptionDrag, by d: Double) {
        guard let i = captions.firstIndex(where: { $0.id == id }) else { return }
        let c = captions[i], t = timing(c, kind, by: d)
        guard abs(t.a - c.start) > 0.0005 || abs(t.b - c.end) > 0.0005 else { return }
        var e = entry(c)
        e.a = clipTime(t.a, c); e.b = clipTime(t.b, c)
        editCaptions { list in
            put(&list, c, e)
            if let n = t.next, i + 1 < captions.count {
                let after = captions[i + 1]
                var x = entry(after); x.a = clipTime(n, after); put(&list, after, x)
            }
        }
        selectCaption(piece: c.piece, src: c.src, near: e.a)
    }

    /// Selects the previous or next caption and jumps to it.
    func selectCaptionNeighbour(_ dir: Int) {
        guard let i = currentCaption, captions.indices.contains(i + dir) else { return }
        selectedCaption = captions[i + dir].id
        seekRequest = captions[i + dir].start
    }
}
