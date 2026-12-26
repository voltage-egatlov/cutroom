import AppKit
import Observation

/// The open episode: its analysis, the speech pieces being cut, the delete shelf, undo, autosave and reload.
@Observable
final class EpisodeSession {
    enum Mode: String, CaseIterable { case cut = "Cut", review = "Review" }

    let name: String
    let ws: Workspace
    var analysis: Analysis?
    var pieces: [SpeechPiece] = []
    /// Pieces taken out of the cut (see ShelfItem); remembered between launches.
    var shelf: [ShelfItem] = []
    /// The shelf piece being played on its own, instead of the cut.
    var previewing: SpeechPiece.ID?
    /// Set while what's playing on its own is a line or b-roll clip.
    var previewClip: SpeechPiece?
    var overlays: [OverlayInfo] = []
    var hasEdit = false
    var loadError: String?
    var mode: Mode = .cut
    var selectedPiece: SpeechPiece.ID? { didSet { if selectedPiece != nil { selectedOverlay = nil; selectedCaption = nil } } }
    /// Selected picture/b-roll, as an index into `overlays`; only one of piece, overlay and caption is selected at a time.
    var selectedOverlay: Int? { didSet { if selectedOverlay != nil { selectedPiece = nil; selectedCaption = nil } } }
    /// The overlay whose popover is open. Closing it, however that happens, saves the description being typed.
    var editingOverlay: Int? { didSet { if editingOverlay != oldValue { saveNoteDraft() } } }
    @ObservationIgnored var noteDraft: NoteDraft?

    // Captions (see CaptionEditing.swift).
    /// The captions as they show on the cut.
    var captions: [PlacedCaption] = []
    /// The user's changes, from edit.json.
    private(set) var captionEdits: [CaptionEdit] = []
    @ObservationIgnored var heard: HeardCaptions?
    /// Sections the user had heard again, from edit.json.
    private(set) var heardAgain: [HeardAgain] = []
    /// The marked section, in timeline seconds (see CaptionSection.swift).
    var section: ClosedRange<Double>? { didSet { if section != oldValue { readings = nil; sectionError = nil } } }
    /// Other readings of the marked section, once it has been listened to.
    var readings: SectionReadings?
    var sectionError: String?
    @ObservationIgnored var sectionJob: Process?
    var hearingAgain = false
    private(set) var captionFix: [String: String] = [:]
    private(set) var accent: String?
    private(set) var style = VideoStyle()
    /// captions.py is listening to the cut.
    var listening = false
    var captionError: String?
    @ObservationIgnored var failedListen: String?
    /// Selected caption, by `PlacedCaption.id`.
    var selectedCaption: String? { didSet { if selectedCaption != nil { selectedPiece = nil; selectedOverlay = nil } } }
    /// The caption whose popover is open. Closing it saves what was typed.
    var editingCaption: String? {
        didSet { if let old = oldValue, old != editingCaption { saveCaptionDraft(closing: old) } }
    }
    @ObservationIgnored var captionDraft: CaptionDraft?
    /// Set to ask the timeline to scroll a piece into view; the timeline clears it.
    var revealPiece: SpeechPiece.ID?

    // Player <-> timeline coordination (timeline seconds on the cut).
    var playhead: Double = 0
    var isPlaying = false
    /// Set to ask the player to jump; the player clears it.
    var seekRequest: Double?
    /// Set to ask the review player to jump (QA timecodes); the review view clears it.
    var reviewSeekRequest: Double?
    /// Bumps whenever edit.json was reloaded from disk (Claude or the terminal changed it).
    var reloadCount = 0

    /// One undo step. Carries the overlays too, so undo brings back cutaways an edit dropped or moved.
    private struct Snapshot {
        let pieces: [SpeechPiece], shelf: [ShelfItem]
        let overlays: [JSONValue]     // from/to are positions in `pieces`
        let captions: [CaptionEdit], heardAgain: [HeardAgain]
    }
    @ObservationIgnored private var undoStack: [Snapshot] = []
    @ObservationIgnored private var redoStack: [Snapshot] = []
    @ObservationIgnored private var watcher: FileWatcher?
    /// True while Claude or a render is working on this episode: edits would clash with Claude's.
    @ObservationIgnored var isLocked: () -> Bool = { false }
    var reviewState = ReviewState.none
    /// When the post goes out, once it's scheduled.
    var scheduledFor: Date?
    var canUndo = false
    var canRedo = false

    init(name: String, ws: Workspace) {
        self.name = name
        self.ws = ws
        shelf = ShelfItem.load(ws.shelfURL(name))
        reload()
        refreshReviewState()
        watcher = FileWatcher(url: ws.editURL(name)) { [weak self] in self?.externalChange() }
    }

    var editURL: URL { ws.editURL(name) }
    var totalDuration: Double { pieces.reduce(0) { $0 + $1.duration } }
    func clipURL(_ src: String) -> URL? { analysis?.clipURL(src, root: ws.root) }
    func clip(_ src: String) -> Clip? { analysis?.clips[src] }

    /// Start time of each piece on the cut timeline.
    var starts: [Double] {
        var t = 0.0
        return pieces.map { p in defer { t += p.duration }; return t }
    }

    /// Is there a finished render, and is it of the cut as it stands? Cheap enough to poll.
    func refreshReviewState() {
        // Mid-job the video may still be checked and rendered again: keep the last state until it's over.
        if !isLocked() {
            let s = ReviewState.current(ws, name)
            if s != reviewState { reviewState = s }
        }
        let d = PostPlan.load(ws, name).flatMap { $0.isScheduled ? $0.when : nil }
        if d != scheduledFor { scheduledFor = d }
    }

    private func refuseIfLocked() -> Bool {
        guard isLocked() else { return false }
        NSSound.beep()
        return true
    }

    func reload() {
        loadError = nil
        if let d = try? Data(contentsOf: ws.analysisURL(name)) {
            do { analysis = try JSONDecoder().decode(Analysis.self, from: d) } catch { loadError = "analysis.json: \(error)" }
        } else { analysis = nil }
        hasEdit = FileManager.default.fileExists(atPath: editURL.path)
        heard = HeardCaptions.load(ws.captionsURL(name))
        style = VideoStyle.load(ws)
        failedListen = nil
        guard hasEdit else { pieces = []; overlays = []; captionEdits = []; heardAgain = []; captions = []; return }
        do {
            let l = try EditDocument.load(editURL, analysis: analysis)
            pieces = l.pieces
            overlays = l.overlays
            captionEdits = l.captions; heardAgain = l.heardAgain; captionFix = l.fix; accent = l.accent
            placeCaptions()
        } catch { loadError = "edit.json: \(error)" }
        reloadCount += 1
    }

    private func externalChange() {
        // Claude or the terminal changed edit.json: take the file as the truth.
        undoStack.removeAll(); redoStack.removeAll(); updateUndoFlags()
        deselectOverlay()
        captionDraft = nil; editingCaption = nil; selectedCaption = nil; section = nil
        reload()
    }

    /// The one way views change the cut: records undo, applies, autosaves edit.json.
    /// `overlays` turns the current overlays into the new ones; without it they follow their pieces.
    func edit(overlays: (([JSONValue]) -> [JSONValue])? = nil,
              _ change: (inout [SpeechPiece], inout [ShelfItem]) -> Void) {
        if refuseIfLocked() { return }
        let before = snapshot()
        var p = pieces, s = shelf
        change(&p, &s)
        guard p != pieces || s != shelf else { return }
        captionDraft = nil; editingCaption = nil; section = nil
        undoStack.append(before); redoStack.removeAll()
        pieces = p; shelf = s
        deselectOverlay()                    // its index may change
        updateUndoFlags()
        save(overlays: overlays?(before.overlays))
    }

    /// Same as `edit`, for changes to the picture and b-roll lanes only.
    func editOverlays(_ change: ([JSONValue]) -> [JSONValue]) {
        if refuseIfLocked() { return }
        let before = snapshot()
        let new = change(before.overlays)
        guard new != before.overlays else { return }
        undoStack.append(before); redoStack.removeAll()
        updateUndoFlags()
        save(overlays: new)
    }

    /// Same, for the user's caption changes.
    func editCaptions(_ change: (inout [CaptionEdit]) -> Void) { editCaptions { c, _ in change(&c) } }

    /// Same, for changes that also touch the sections heard again.
    func editCaptions(_ change: (inout [CaptionEdit], inout [HeardAgain]) -> Void) {
        if refuseIfLocked() { return }
        let before = snapshot()
        var c = captionEdits, h = heardAgain
        change(&c, &h)
        guard c != captionEdits || h != heardAgain else { return }
        undoStack.append(before); redoStack.removeAll()
        updateUndoFlags()
        captionEdits = c; heardAgain = h
        save(overlays: before.overlays)
    }

    private func deselectOverlay() { noteDraft = nil; selectedOverlay = nil; editingOverlay = nil }

    private func snapshot() -> Snapshot {
        Snapshot(pieces: pieces, shelf: shelf, overlays: EditDocument.overlays(editURL, for: pieces),
                 captions: captionEdits, heardAgain: heardAgain)
    }

    private func restore(_ s: Snapshot) {
        deselectOverlay()
        captionDraft = nil; editingCaption = nil; selectedCaption = nil; section = nil
        pieces = s.pieces; shelf = s.shelf; captionEdits = s.captions; heardAgain = s.heardAgain
        updateUndoFlags()
        save(overlays: s.overlays)
        listenIfNeeded()          // the words of a section heard again may have to go back
    }

    func undo() {
        guard !refuseIfLocked(), let prev = undoStack.popLast() else { return }
        redoStack.append(snapshot())
        restore(prev)
    }

    func redo() {
        guard !refuseIfLocked(), let next = redoStack.popLast() else { return }
        undoStack.append(snapshot())
        restore(next)
    }

    private func updateUndoFlags() { canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty }

    /// Autosave: writes `speech`, keeps every other key, writes `overlays` or remaps the ones on disk.
    /// Then the saved order becomes the new baseline for overlay remapping.
    private func save(overlays newOverlays: [JSONValue]? = nil) {
        if let id = previewing, id != previewClip?.id, !shelf.contains(where: { $0.id == id }) { previewing = nil }
        guard hasEdit || !pieces.isEmpty else { return }
        do {
            try EditDocument.save(editURL, pieces: pieces, overlays: newOverlays, captions: captionEdits, heardAgain: heardAgain)
            watcher?.resync(editURL)
            hasEdit = true
            try ShelfItem.save(shelf, to: ws.shelfURL(name))
            // Re-read overlays (some may have been dropped) and rebase origIndex to the new positions.
            pieces = pieces.enumerated().map { n, p in var q = p; q.origIndex = n; return q }
            if let l = try? EditDocument.load(editURL, analysis: analysis) { overlays = l.overlays }
            placeCaptions()
            refreshReviewState()
        } catch { loadError = "could not save the cut: \(error.localizedDescription)" }
    }
}
