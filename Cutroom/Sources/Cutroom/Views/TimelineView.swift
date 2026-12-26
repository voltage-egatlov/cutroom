import AppKit
import SwiftUI

/// Bottom pane: a time ruler (click or drag to move the playhead) over four lanes: captions (see CaptionLane), pictures, b-roll (see OverlayLane) and the clips, the cut as blocks in story order. Drag to reorder, drag an edge to trim (snaps to pauses,
/// ⌥ = free), ⌥-drag inside to slip, ⌫ shelves the selected piece. Every change goes through `session.edit`.
struct TimelineView: View {
    @Bindable var session: EpisodeSession

    @State private var zoom: Double = 24          // points per second
    @State private var op: DragOp?
    @State private var preview: [SpeechPiece]?   // local state while a drag is in progress
    @FocusState private var focused: Bool

    private let lead: CGFloat = 8
    private let blockHeight: CGFloat = 96
    private let minLen = EpisodeSession.minPiece
    private let snapRange = 0.3

    private struct DragOp {
        enum Kind { case move, slip, trimIn, trimOut }
        let id: SpeechPiece.ID
        let kind: Kind
        let base: SpeechPiece
    }

    private var display: [SpeechPiece] { preview ?? session.pieces }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                laneLabels
                Divider()
                GeometryReader { geo in
                    ScrollViewReader { scroller in
                        ScrollView(.horizontal) {
                            strip(minWidth: geo.size.width)
                                .frame(height: geo.size.height, alignment: .top)
                        }
                        .onChange(of: session.revealPiece) { _, id in
                            guard let id else { return }
                            scroller.scrollTo(id)
                            session.revealPiece = nil
                        }
                    }
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
    }

    // MARK: Header

    private var header: some View {
        let total = display.reduce(0) { $0 + $1.duration }
        return HStack(spacing: 8) {
            if session.section != nil {
                SectionBar(session: session)
            } else {
                Text("Timeline").font(.caption.bold())
                Text("\(display.count) pieces").font(.caption).foregroundStyle(.secondary)
                if session.isLocked() {
                    Label("Claude is working on this cut", systemImage: "lock.fill").font(.caption).foregroundStyle(.orange)
                }
                if session.listening {
                    ProgressView().controlSize(.mini)
                    Text("Listening for captions…").font(.caption).foregroundStyle(.secondary)
                } else if let e = session.captionError {
                    Label("Captions couldn't be made", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).help(e)
                }
                Button { session.splitAtPlayhead() } label: { Image(systemName: "scissors") }
                    .keyboardShortcut("b", modifiers: .command)
                    .help("Split at the playhead (⌘B)")
                    .disabled(session.pieces.isEmpty)
                Button { session.markSection() } label: { Image(systemName: "ear") }
                    .help("Mark a section here and listen to its captions again (R). ⇧-drag over the captions marks your own.")
                    .accessibilityLabel("Listen to a section again")
                    .disabled(session.captions.isEmpty || session.isLocked())
            }
            Spacer()
            Button { setZoom(zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                .keyboardShortcut("-", modifiers: .command)
                .help("Zoom out (⌘−)")
            Slider(value: $zoom, in: 4...300).frame(width: 120).controlSize(.small)
            Button { setZoom(zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                .keyboardShortcut("=", modifiers: .command)
                .help("Zoom in (⌘+)")
            Text(Self.format(total))
                .font(.system(.callout, design: .monospaced).weight(.semibold))
                .foregroundStyle(total > 45 ? Color.orange : Color.primary)
                .help(total > 45 ? "Longer than 45 s" : "Total length")
        }
        .frame(height: 22)         // the same with a section marked, so the lanes don't move
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func setZoom(_ z: Double) { zoom = min(300, max(4, z)) }

    static func format(_ t: Double) -> String {
        let m = Int(t) / 60
        return String(format: "%d:%04.1f", m, t - Double(m * 60))
    }

    // MARK: Strip

    private func strip(minWidth: CGFloat) -> some View {
        let pieces = display
        let z = CGFloat(zoom)
        let total = pieces.reduce(0) { $0 + $1.duration }
        let width = max(minWidth, lead * 2 + CGFloat(total) * z + 60)
        let height = blockHeight + 3 * (OverlayLane.height + 4) + TimeRuler.height + 4 + 12

        return ZStack(alignment: .topLeading) {
            // Empty area: click to move the playhead.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    focused = true
                    let t = Double((loc.x - lead) / z)
                    session.seekRequest = min(max(0, t), session.totalDuration)
                }

            VStack(alignment: .leading, spacing: 4) {
                TimeRuler(zoom: zoom, width: width - lead) { t in
                    focused = true
                    session.seekRequest = min(max(0, t), session.totalDuration)
                }
                CaptionLane(session: session, zoom: zoom, width: width - lead) { focused = true }
                lane(picture: true, width: width - lead)
                lane(picture: false, width: width - lead)
                HStack(spacing: 0) {
                    ForEach(pieces) { p in
                        block(p)
                    }
                }
                .frame(height: blockHeight)
            }
            .padding(.leading, lead)
            .padding(.top, 6)

            PlayheadLine(session: session, zoom: z, lead: lead, height: height)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .coordinateSpace(name: "strip")
        .dropDestination(for: String.self) { items, loc in
            handleDrop(items, x: loc.x)
        }
    }

    private func lane(picture: Bool, width: CGFloat) -> some View {
        OverlayLane(session: session, picture: picture, zoom: zoom, width: width) { focused = true }
    }

    /// Fixed names left of the lanes; + adds at the playhead.
    private var laneLabels: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(width: 1, height: TimeRuler.height)
            laneLabel("Captions", add: "Add a word at the playhead (C)") { session.addCaption() }
            laneLabel("Pictures", add: "Ask for a picture at the playhead (P)") { session.addOverlay(picture: true) }
            laneLabel("B-roll", add: "Add b-roll at the playhead (B)") { session.addOverlay(picture: false) }
            Text("Clips").font(.caption).frame(height: blockHeight)
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .padding(.horizontal, 6)
        .frame(width: 84, alignment: .leading)
    }

    private func laneLabel(_ name: String, add: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 2) {
            Text(name).font(.caption)
            Spacer(minLength: 0)
            Button(action: action) { Image(systemName: "plus.circle") }
                .buttonStyle(.borderless)
                .help(add)
                .accessibilityLabel(add)
                .disabled(session.pieces.isEmpty)
        }
        .frame(height: OverlayLane.height)
    }

    private func block(_ p: SpeechPiece) -> some View {
        PieceBlock(piece: p, clip: session.clip(p.src), url: session.clipURL(p.src),
                   zoom: CGFloat(zoom), selected: session.selectedPiece == p.id)
            .contentShape(Rectangle())
            .overlay(alignment: .leading) { edgeHandle(p.id, .trimIn) }
            .overlay(alignment: .trailing) { edgeHandle(p.id, .trimOut) }
            .gesture(bodyDrag(p.id))
            .onTapGesture {
                session.selectedPiece = p.id
                focused = true
            }
    }

    private func edgeHandle(_ id: SpeechPiece.ID, _ kind: DragOp.Kind) -> some View {
        Color.clear
            .frame(width: 6)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("strip"))
                    .onChanged { v in
                        if op == nil { begin(id, kind) }
                        updateTrim(dx: v.translation.width)
                    }
                    .onEnded { _ in commit() }
            )
    }

    private func bodyDrag(_ id: SpeechPiece.ID) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("strip"))
            .onChanged { v in
                if op == nil { begin(id, NSEvent.modifierFlags.contains(.option) ? .slip : .move) }
                guard let op else { return }
                switch op.kind {
                case .move:
                    var rest = session.pieces.filter { $0.id != op.id }
                    rest.insert(op.base, at: insertIndex(x: v.location.x, in: rest))
                    preview = rest
                case .slip:
                    let dur = session.clip(op.base.src)?.dur ?? .infinity
                    var d = -Double(v.translation.width) / zoom
                    d = max(d, -op.base.inT)
                    d = min(d, dur - op.base.outT)
                    var q = op.base
                    q.inT += d; q.outT += d
                    replace(q)
                default: break
                }
            }
            .onEnded { _ in commit() }
    }

    // MARK: Drag state

    private func begin(_ id: SpeechPiece.ID, _ kind: DragOp.Kind) {
        guard let base = session.pieces.first(where: { $0.id == id }) else { return }
        op = DragOp(id: id, kind: kind, base: base)
        session.selectedPiece = id
        focused = true
    }

    private func updateTrim(dx: CGFloat) {
        guard let op else { return }
        let clip = session.clip(op.base.src)
        let dur = clip?.dur ?? .infinity
        let free = NSEvent.modifierFlags.contains(.option)
        var q = op.base
        if op.kind == .trimIn {
            var t = op.base.inT + Double(dx) / zoom
            if !free { t = snap(t, clip) }
            q.inT = min(max(0, t), op.base.outT - minLen)
        } else if op.kind == .trimOut {
            var t = op.base.outT + Double(dx) / zoom
            if !free { t = snap(t, clip) }
            q.outT = max(min(dur, t), op.base.inT + minLen)
        } else { return }
        replace(q)
    }

    private func snap(_ t: Double, _ clip: Clip?) -> Double {
        guard let pts = clip?.snapPoints,
              let near = pts.min(by: { abs($0 - t) < abs($1 - t) }),
              abs(near - t) <= snapRange else { return t }
        return near
    }

    private func replace(_ q: SpeechPiece) {
        var arr = session.pieces
        if let i = arr.firstIndex(where: { $0.id == q.id }) { arr[i] = q }
        preview = arr
    }

    /// One undo step per gesture.
    private func commit() {
        if let p = preview, p != session.pieces {
            session.edit { pieces, _ in pieces = p }
        }
        preview = nil
        op = nil
    }

    /// Index a drop at content x lands on: before the first piece whose middle is right of x.
    private func insertIndex(x: CGFloat, in arr: [SpeechPiece]) -> Int {
        var left = lead
        for (i, p) in arr.enumerated() {
            let w = CGFloat(p.duration * zoom)
            if x < left + w / 2 { return i }
            left += w
        }
        return arr.count
    }

    // MARK: Drop

    private func handleDrop(_ items: [String], x: CGFloat) -> Bool {
        guard let item = items.first else { return false }
        let idx = insertIndex(x: x, in: session.pieces)
        if item.hasPrefix("line:") {
            let f = item.dropFirst("line:".count).split(separator: "|", maxSplits: 2)
            guard f.count == 3, let a = Double(f[0]), let b = Double(f[1]) else { return false }
            session.addLine(SpokenLine(src: String(f[2]), inT: a, outT: b, text: ""), at: idx)
            return true
        }
        if item.hasPrefix("shelf:"), let id = UUID(uuidString: String(item.dropFirst("shelf:".count))) {
            return session.unshelve(id, at: idx)
        }
        for (kind, picture) in [("broll:", false), ("image:", true)] where item.hasPrefix(kind) {
            return session.addFromShelf(String(item.dropFirst(kind.count)), picture: picture, at: Double((x - lead) / CGFloat(zoom)))
        }
        return false
    }
}

/// Its own view, so playing redraws only this line and not every block.
private struct PlayheadLine: View {
    let session: EpisodeSession
    let zoom: CGFloat
    let lead: CGFloat
    let height: CGFloat

    var body: some View {
        Rectangle()
            .fill(Color.red)
            .frame(width: 1.5, height: height)
            .overlay(alignment: .top) {
                Image(systemName: "arrowtriangle.down.fill").font(.system(size: 9)).foregroundStyle(.red).fixedSize()
            }
            .offset(x: lead + CGFloat(session.playhead) * zoom)
            .allowsHitTesting(false)
    }
}
