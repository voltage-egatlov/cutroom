import AppKit

/// Editing the picture and b-roll lanes. An overlay is one entry of edit.json's `overlays`. One without a file or
/// clip yet is a request: `"want": "picture"` or `"broll"`, plus an optional `"note"`; Claude fills it in on Polish
/// and render.py skips it until then. Everything touched here gets `"mine": true` so Claude leaves it in place.
extension EpisodeSession {
    /// A description typed in the popover, not saved yet.
    struct NoteDraft {
        let overlay: Int
        let text: String
        /// Drop the current picture and ask for a new one.
        let replacePicture: Bool
    }

    func saveNoteDraft() {
        guard let d = noteDraft else { return }
        noteDraft = nil
        let text = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
        updateOverlay(d.overlay) { o in
            o["note"] = text.isEmpty ? nil : .string(text)
            if d.replacePicture { o["image"] = nil; o["want"] = .string("picture") }
        }
    }

    static let minOverlay = 0.5

    /// Where an overlay sits on the cut, in timeline seconds.
    func span(_ o: OverlayInfo) -> (a: Double, b: Double) {
        guard pieces.indices.contains(o.from), pieces.indices.contains(o.to) else { return (0, 0) }
        let st = starts
        return (st[o.from] + (o.start ?? 0), st[o.to] + (o.end ?? pieces[o.to].duration))
    }

    /// Free room around `t` in one lane, between its neighbours. `skip` = the overlay being moved.
    func room(picture: Bool, around t: Double, skip: Int? = nil) -> (lo: Double, hi: Double) {
        var lo = 0.0, hi = totalDuration
        for o in overlays where o.isPicture == picture && o.id != skip {
            let s = span(o)
            if s.a <= t { lo = max(lo, s.b) } else { hi = min(hi, s.a) }
        }
        return (lo, hi)
    }

    /// Adds a 3-second request at `t` (the playhead by default) and opens it. Beeps when that spot is taken.
    func addOverlay(picture: Bool, at t: Double? = nil) {
        guard !pieces.isEmpty else { return }
        editingOverlay = nil                 // saves an open description first
        let t = min(max(0, t ?? seekRequest ?? playhead), totalDuration)
        let r = room(picture: picture, around: t)
        // Near the end of the free room, back up rather than add a sliver.
        let a = max(r.lo, min(t, r.hi - 1)), b = min(r.hi, a + 3)
        guard t >= r.lo - 0.01, b - a >= Self.minOverlay else { NSSound.beep(); return }
        var new: [String: JSONValue] = ["want": .string(picture ? "picture" : "broll"), "mine": .bool(true)]
        if picture { new["style"] = .string("card") }
        place(&new, a, b)
        var at: Int?
        editOverlays { ovs in
            let out = sorted(ovs + [.object(new)], track: ovs.count)
            at = out.index
            return out.list
        }
        selectedOverlay = at
        editingOverlay = at
    }

    /// Puts a b-roll clip or picture from the shelf at `t` (the playhead by default). On top of an open request in that
    /// lane it fills the request in; elsewhere it takes up to 3 seconds of free room. Beeps when the spot is taken.
    @discardableResult
    func addFromShelf(_ name: String, picture: Bool, at t: Double? = nil) -> Bool {
        guard !pieces.isEmpty else { return false }
        editingOverlay = nil
        let t = min(max(0, t ?? seekRequest ?? playhead), totalDuration)
        previewing = nil
        func fill(_ o: inout [String: JSONValue]) {
            o["want"] = nil
            if picture { o["image"] = .string(name); o["style"] = o["style"] ?? .string("card") }
            else { o["broll"] = .string(name); o["offset"] = .number(0) }
        }
        if let open = overlays.first(where: { o in
            let s = span(o)
            return o.isRequest && o.isPicture == picture && s.a <= t && t < s.b
        }) {
            updateOverlay(open.id, fill)
            selectedOverlay = open.id
            return true
        }
        let r = room(picture: picture, around: t)
        let length = picture ? 3 : min(3, clip(name)?.dur ?? 3)
        let a = max(r.lo, min(t, r.hi - 1)), b = min(r.hi, a + length)
        guard t >= r.lo - 0.01, b - a >= Self.minOverlay else { NSSound.beep(); return false }
        var new: [String: JSONValue] = ["mine": .bool(true)]
        fill(&new)
        place(&new, a, b)
        var at: Int?
        let count = overlays.count
        editOverlays { ovs in
            let out = sorted(ovs + [.object(new)], track: ovs.count)
            at = out.index
            return out.list
        }
        guard overlays.count == count + 1 else { return false }       // locked
        selectedOverlay = at
        return true
    }

    /// Changes one overlay's own settings (clip, offset, note).
    func updateOverlay(_ id: Int, _ change: (inout [String: JSONValue]) -> Void) {
        editOverlays { ovs in
            guard ovs.indices.contains(id), case .object(let old) = ovs[id] else { return ovs }
            var o = old
            change(&o)
            guard o != old else { return ovs }
            o["mine"] = .bool(true)
            o["by"] = nil                    // no longer what Claude chose
            var out = ovs
            out[id] = .object(o)
            return out
        }
    }

    /// Moves or trims an overlay to a…b on the timeline.
    func moveOverlay(_ id: Int, to a: Double, _ b: Double) {
        var at: Int?
        editOverlays { ovs in
            guard ovs.indices.contains(id), case .object(var o) = ovs[id] else { return ovs }
            place(&o, a, b)
            o["mine"] = .bool(true)
            var out = ovs
            out[id] = .object(o)
            let s = sorted(out, track: id)
            at = s.index
            return s.list
        }
        selectedOverlay = at
    }

    @discardableResult
    func deleteSelectedOverlay() -> Bool {
        guard let id = selectedOverlay, overlays.indices.contains(id) else { return false }
        noteDraft = nil
        editingOverlay = nil
        selectedOverlay = nil
        editOverlays { ovs in
            var out = ovs
            if out.indices.contains(id) { out.remove(at: id) }
            return out
        }
        return true
    }

    /// Writes a…b as from/start and to/end. A missing end means "to the end of the piece", so it follows trims.
    private func place(_ o: inout [String: JSONValue], _ a: Double, _ b: Double) {
        let st = starts
        let f = st.lastIndex { $0 <= a + 0.005 } ?? 0
        let t = max(f, st.lastIndex { $0 < b - 0.005 } ?? 0)
        let s = EditDocument.round2(max(0, a - st[f])), e = EditDocument.round2(b - st[t])
        o["from"] = .number(Double(f)); o["to"] = .number(Double(t))
        o["start"] = s > 0 ? .number(s) : nil
        o["end"] = e < pieces[t].duration - 0.02 ? .number(e) : nil
    }

    /// Overlays in time order (render.py expects that), and where the tracked one ended up.
    private func sorted(_ ovs: [JSONValue], track: Int) -> (list: [JSONValue], index: Int?) {
        let st = starts
        func start(_ v: JSONValue) -> Double {
            guard case .object(let o) = v, let f = o["from"]?.double, st.indices.contains(Int(f)) else { return 0 }
            return st[Int(f)] + (o["start"]?.double ?? 0)
        }
        let order = ovs.indices.sorted { (start(ovs[$0]), $0) < (start(ovs[$1]), $1) }
        return (order.map { ovs[$0] }, order.firstIndex(of: track))
    }
}
