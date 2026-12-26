import AppKit

/// Marking a section of the cut and having its captions heard again. captions.py answers with other readings of the
/// sound; the one the user picks goes in edit.json's `heard_again`, so undo and renders treat it like any other change.
extension EpisodeSession {
    /// Shortest section worth listening to.
    static let minSection = 0.3

    /// Marks `a`...`b` (timeline seconds, any order), widened to whole captions.
    func markSection(_ a: Double, _ b: Double) {
        guard !hearingAgain, !pieces.isEmpty else { return }
        var lo = max(0, min(a, b)), hi = min(totalDuration, max(a, b))
        for c in captions where c.start < hi - 0.01 && c.end > lo + 0.01 { lo = min(lo, c.start); hi = max(hi, c.end) }
        guard hi - lo >= Self.minSection else { NSSound.beep(); return }
        editingCaption = nil
        selectedCaption = nil; selectedPiece = nil; selectedOverlay = nil
        section = lo...hi
    }

    /// Marks around the selected caption, or around the playhead.
    func markSection() {
        let c = currentCaption.map { captions[$0] }
        let t = min(max(0, seekRequest ?? playhead), totalDuration)
        let a = max(0, (c?.start ?? t) - 1)
        markSection(a, max((c?.end ?? t) + 1, a + 2))
    }

    /// After one edge was dragged: a caption that's more than half outside is let go, so a section can also shrink.
    func trimSection(_ r: ClosedRange<Double>, start: Bool) {
        var lo = r.lowerBound, hi = r.upperBound
        if start, let c = captions.first(where: { $0.start < lo && lo < $0.end }), lo > (c.start + c.end) / 2 { lo = c.end }
        if !start, let c = captions.first(where: { $0.start < hi && hi < $0.end }), hi < (c.start + c.end) / 2 { hi = c.start }
        markSection(lo, hi)
    }

    func inSection(_ c: PlacedCaption) -> Bool {
        section.map { c.start < $0.upperBound - 0.01 && c.end > $0.lowerBound + 0.01 } ?? false
    }

    /// What the section's captions say now.
    var sectionText: String { captions.filter(inSection).map(\.text).joined(separator: " ") }

    /// How many captions the user changed in it; a new reading replaces those too.
    var sectionChanges: Int { captions.filter { inSection($0) && $0.edit != nil }.count }

    /// The section as stretches of the source clips.
    func sectionParts() -> [(src: String, a: Double, b: Double)] {
        guard let s = section else { return [] }
        let st = starts
        return pieces.enumerated().compactMap { i, p in
            let lo = max(s.lowerBound, st[i]), hi = min(s.upperBound, st[i] + p.duration)
            guard !p.isSilent, hi - lo > 0.05 else { return nil }
            var a = p.inT + lo - st[i], b = p.inT + hi - st[i]
            // At a caption, the heard time counts: on screen it lingers, or gave a moment to its neighbour.
            let mine = captions.filter { $0.piece == i && inSection($0) }
            if let c = mine.first, c.start <= lo + 0.02 { a = c.clipIn }
            if let c = mine.last, c.end >= hi - 0.02 { b = c.clipOut }
            for c in mine {
                guard let e = c.edit, captionEdits.indices.contains(e) else { continue }
                for x in captionEdits[e].covers { a = min(a, x[0]); b = max(b, x[1]) }
            }
            a = max(a, p.inT); b = min(b, p.outT)
            return b > a ? (p.src, CaptionEdit.r(a), CaptionEdit.r(b)) : nil
        }
    }

    /// `names`: words it should know, typed by the user.
    func hearSectionAgain(names: String) {
        let parts = sectionParts()
        guard !isLocked(), !hearingAgain, let marked = section, !parts.isEmpty,
              let json = try? JSONSerialization.data(withJSONObject: parts.map { [$0.src, $0.a, $0.b] as [Any] }) else { NSSound.beep(); return }
        hearingAgain = true
        readings = nil; sectionError = nil
        var answer: SectionReadings?, last = ""
        let hint = names.trimmingCharacters(in: .whitespacesAndNewlines)
        sectionJob = Shell.run("exec python3 07_scripts/pipeline/captions.py \(Shell.quote("02_work/\(name)/edit.json")) --again "
                               + Shell.quote(String(decoding: json, as: UTF8.self)) + (hint.isEmpty ? "" : " " + Shell.quote(hint)),
                               cwd: ws.root, onLine: { line in
            last = line
            if let r = try? JSONDecoder().decode(SectionReadings.self, from: Data(line.utf8)) { answer = r }
        }, completion: { [weak self] code in
            guard let self else { return }
            hearingAgain = false
            sectionJob = nil
            guard section == marked else { return }        // let go, or the cut changed meanwhile
            if let answer { readings = answer } else { sectionError = last.isEmpty ? "exit \(code)" : last }
        })
    }

    func stopHearing() { sectionJob?.terminate() }

    /// Puts a reading in place of the section's captions, the user's own changes there included.
    func useReading(_ r: SectionReadings.Reading) {
        func inside(_ src: String, _ a: Double, _ b: Double) -> Bool {
            r.parts.contains { $0.src == src && $0.a <= (a + b) / 2 && (a + b) / 2 < $0.b }
        }
        editCaptions { list, again in
            list.removeAll { e in inside(e.src, e.a, e.b) || e.covers.contains { inside(e.src, $0[0], $0[1]) } }
            again.removeAll { g in r.parts.contains { $0.src == g.src && $0.a <= g.a && g.b <= $0.b } }
            again += r.parts
        }
        section = nil
        listenIfNeeded()
    }
}
