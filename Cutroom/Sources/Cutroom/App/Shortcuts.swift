import AppKit
import SwiftUI

/// Keyboard actions on the cut. Plain keys come from CutPlayer's key monitor (so they can stay out of text
/// fields); ⌘-letter shortcuts live on the menu items and buttons. Keep `ShortcutsSheet` in step with both.
extension EpisodeSession {
    /// Shortest piece a trim may leave (keeps out > in + 0.2).
    static let minPiece = 0.21

    /// Handles a key press in Cut mode. Returns false to let the key through.
    func handleKey(_ e: NSEvent) -> Bool {
        guard mode == .cut, !pieces.isEmpty, let w = e.window, !(w is NSPanel), !w.isSheet, w.attachedSheet == nil,
              !(w.firstResponder is NSTextView), !(w.firstResponder is NSTextField) else { return false }
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let dir: Int
        switch e.keyCode {
        case 49 where mods.isEmpty:                                     // space
            if previewing != nil { previewing = nil } else if !e.isARepeat { isPlaying.toggle() }
            return true
        case 51 where mods.isEmpty, 117 where mods.isEmpty:             // delete, forward delete
            if let c = selectedCaption, currentCaption != nil { hideCaption(c); return true }
            return deleteSelectedOverlay() || shelveSelected()
        case 36 where mods.isEmpty && currentCaption != nil, 76 where mods.isEmpty && currentCaption != nil:     // return
            editingCaption = selectedCaption
            return true
        case 53 where mods.isEmpty && section != nil:                   // esc
            stopHearing(); section = nil
            return true
        case 123: dir = -1                                              // left arrow
        case 124: dir = 1                                               // right arrow
        default:
            guard mods.isEmpty else { return false }
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "i": trimToPlayhead(start: true)
            case "o": trimToPlayhead(start: false)
            case "p": addOverlay(picture: true)
            case "b": addOverlay(picture: false)
            case "c": addCaption()
            case "r": markSection()
            case "," where currentCaption != nil: retimeCaption(selectedCaption!, .move, by: -1.0 / 30)
            case "." where currentCaption != nil: retimeCaption(selectedCaption!, .move, by: 1.0 / 30)
            case "j" where currentCaption != nil: mergeCaption(selectedCaption!)
            default: return false
            }
            return true
        }
        switch mods {
        case []: step(Double(dir) / 30)
        case .shift: step(Double(dir))
        case .option: if currentCaption != nil { selectCaptionNeighbour(dir) } else { selectNeighbour(dir) }
        case .command: moveSelected(dir)
        default: return false
        }
        return true
    }

    /// Moves the selected piece to the shelf.
    @discardableResult
    func shelveSelected() -> Bool {
        guard let i = selectedIndex else { return false }
        let own = EditDocument.overlays(editURL, for: pieces).filter { v in
            guard case .object(let o) = v else { return false }
            return o["from"]?.double == Double(i) && (o["to"]?.double ?? Double(i)) == Double(i)
        }
        edit { pieces, shelf in
            var p = pieces.remove(at: i)
            p.origIndex = nil
            shelf.append(ShelfItem(piece: p, after: i > 0 ? pieces[i - 1] : nil, index: i, overlays: own))
        }
        selectedPiece = nil
        return true
    }

    /// Puts a shelf piece back with its pictures and b-roll: at `index`, or where it came from.
    @discardableResult
    func unshelve(_ id: SpeechPiece.ID, at index: Int? = nil) -> Bool {
        guard let item = shelf.first(where: { $0.id == id }) else { return false }
        let i = min(index ?? item.home(in: pieces), pieces.count)
        edit(overlays: { EditDocument.insertOverlays($0, at: i, adding: item.overlays) }) { pieces, shelf in
            pieces.insert(item.piece, at: i)
            shelf.removeAll { $0.id == id }
        }
        guard pieces.indices.contains(i), pieces[i].id == id else { return false }     // locked
        if previewing == id { previewing = nil }
        select(i)
        return true
    }

    /// Jumps to where a line sits in the cut.
    func jump(to l: SpokenLine) {
        guard let i = pieces.firstIndex(where: { $0.src == l.src && min($0.outT, l.outT) - max($0.inT, l.inT) > 0.1 }) else { return }
        selectedPiece = pieces[i].id
        revealPiece = pieces[i].id
        seekRequest = starts[i] + max(0, l.inT - pieces[i].inT)
    }

    /// Adds a line to the cut: at `index`, or after the piece at the playhead.
    func addLine(_ l: SpokenLine, at index: Int? = nil) {
        let i = min(index ?? indexAtPlayhead.map { $0 + 1 } ?? 0, pieces.count)
        let p = SpeechPiece(src: l.src, inT: l.inT, outT: l.outT)
        previewing = nil
        edit { pieces, _ in pieces.insert(p, at: i) }
        guard pieces.indices.contains(i), pieces[i].id == p.id else { return }     // locked
        select(i)
    }

    /// Plays part of a clip on its own, or stops it.
    func play(_ name: String, _ a: Double, _ b: Double) {
        if previewing != nil, previewClip?.src == name, previewClip?.inT == a { previewing = nil; return }
        let p = SpeechPiece(src: name, inT: a, outT: b)
        previewClip = p
        previewing = p.id
    }

    func discardFromShelf(_ id: SpeechPiece.ID) {
        if previewing == id { previewing = nil }
        edit { _, shelf in shelf.removeAll { $0.id == id } }
    }

    /// Splits the piece under the playhead in two and selects the later half. Cutaways stay where they are.
    /// Beeps when either half would be too short.
    func splitAtPlayhead() {
        guard let i = indexAtPlayhead else { return }
        let p = pieces[i]
        // Same rounding as edit.json, so the halves still meet exactly and render as continuous speech.
        let t = EditDocument.round2(p.inT + currentTime - starts[i])
        guard t - p.inT >= Self.minPiece, p.outT - t >= Self.minPiece else { NSSound.beep(); return }
        var a = p, b = p
        a.outT = t
        b.inT = t
        b.id = UUID()
        b.origIndex = nil
        a.extra["fade_out"] = nil                // belongs to the end of the piece
        if let text = p.caption {
            let (x, y) = splitCaption(text, of: p, at: t)
            a.extra["caption"] = .string(x)
            b.extra["caption"] = .string(y)
        }
        edit(overlays: { EditDocument.splitOverlays($0, at: i, offset: t - p.inT) }) { pieces, _ in
            pieces.replaceSubrange(i...i, with: [a, b])
        }
        selectedPiece = b.id
    }

    /// Shares a hand-written caption between the halves by how many words were heard before the split.
    private func splitCaption(_ text: String, of p: SpeechPiece, at t: Double) -> (String, String) {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > 1 else { return (text, "") }
        let heard = (clip(p.src)?.words ?? []).filter { $0.start >= p.inT - 0.05 && $0.end <= p.outT + 0.05 }
        let share = heard.isEmpty ? (t - p.inT) / p.duration
            : Double(heard.filter { ($0.start + $0.end) / 2 < t }.count) / Double(heard.count)
        let n = min(max(1, Int((Double(words.count) * share).rounded())), words.count - 1)
        return (words[..<n].joined(separator: " "), words[n...].joined(separator: " "))
    }

    private var selectedIndex: Int? { pieces.firstIndex { $0.id == selectedPiece } }

    private var currentTime: Double { seekRequest ?? playhead }

    private var indexAtPlayhead: Int? {
        pieces.isEmpty ? nil : starts.lastIndex { $0 <= currentTime + 0.01 } ?? 0
    }

    private func step(_ dt: Double) {
        isPlaying = false
        seekRequest = min(max(0, currentTime + dt), totalDuration)
    }

    private func select(_ i: Int) {
        selectedPiece = pieces[i].id
        revealPiece = pieces[i].id
        seekRequest = starts[i]
    }

    private func selectNeighbour(_ dir: Int) {
        guard let i = selectedIndex ?? indexAtPlayhead else { return }
        select(min(max(0, i + dir), pieces.count - 1))
    }

    private func moveSelected(_ dir: Int) {
        guard let i = selectedIndex, pieces.indices.contains(i + dir) else { NSSound.beep(); return }
        edit { pieces, _ in pieces.swapAt(i, i + dir) }
        select(i + dir)
    }

    /// Cuts the selected piece's start or end to the playhead (the piece under the playhead if none is selected).
    /// Beeps when the playhead is outside the piece or too little would be left.
    private func trimToPlayhead(start: Bool) {
        guard let i = selectedIndex ?? indexAtPlayhead else { return }
        let p = pieces[i], pieceStart = starts[i]
        let offset = currentTime - pieceStart
        guard offset > -0.01, offset < p.duration + 0.01,
              (start ? p.duration - offset : offset) >= Self.minPiece else { NSSound.beep(); return }
        let t = p.inT + max(0, min(offset, p.duration))
        edit { pieces, _ in
            if start { pieces[i].inT = t } else { pieces[i].outT = t }
        }
        selectedPiece = p.id
        if start { seekRequest = pieceStart }
    }
}

/// Help ▸ Cutroom Help (⌘/), also the ? button under the episode list.
struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let groups: [(String, [(String, String)])] = [
        ("Playback", [
            ("Space", "Play / pause"),
            ("← →", "Back / forward one frame"),
            ("⇧← ⇧→", "Back / forward one second"),
        ]),
        ("Pieces", [
            ("⌥← ⌥→", "Select previous / next piece"),
            ("⌘← ⌘→", "Move the piece earlier / later"),
            ("⌘B", "Split at the playhead"),
            ("I", "Trim the start to the playhead"),
            ("O", "Trim the end to the playhead"),
            ("⌫", "Put the piece on the shelf"),
            ("⌘Z ⇧⌘Z", "Undo / redo"),
            ("⌘− ⌘+", "Zoom the timeline"),
        ]),
        ("Pictures and b-roll", [
            ("P", "Ask for a picture at the playhead"),
            ("B", "Add b-roll at the playhead"),
            ("⌫", "Delete the selected one"),
        ]),
        ("Captions", [
            ("C", "Add a word at the playhead"),
            ("↩", "Edit the selected word"),
            (", .", "Show it one frame earlier / later"),
            ("⌥← ⌥→", "Select the previous / next word"),
            ("J", "Join it with the next word"),
            ("⌫", "Hide it"),
            ("R", "Mark a section to listen to again"),
            ("⇧ drag", "Mark it yourself, over the captions"),
        ]),
        ("Episode", [
            ("⌘1 ⌘2", "Cut / Review"),
            ("⇧⌘P", "Polish"),
            ("⇧⌘S", "Schedule"),
            ("⌘L", "Show or hide the log"),
            ("⌘I", "Import clips"),
            ("⌘R", "Refresh, check Claude and Buffer"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Cutroom Help").font(.title2.bold())
                Text("Keyboard shortcuts").foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.0) { title, rows in
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    ForEach(rows, id: \.0) { keys, what in
                        HStack {
                            Text(what)
                            Spacer()
                            Text(keys).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
