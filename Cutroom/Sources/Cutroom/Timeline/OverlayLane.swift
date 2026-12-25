import AppKit
import SwiftUI

/// One lane above the clips: pictures or b-roll. Double-click empty space to add, click a block to edit it,
/// drag to move, drag an edge to change its length, ⌫ deletes.
struct OverlayLane: View {
    @Bindable var session: EpisodeSession
    let picture: Bool
    let zoom: Double
    let width: CGFloat
    let focus: () -> Void

    static let height: CGFloat = 26

    private enum Kind { case move, left, right }
    @State private var drag: (id: Int, a: Double, b: Double)?

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.primary.opacity(0.05))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { p in
                    focus()
                    session.addOverlay(picture: picture, at: Double(p.x) / zoom)
                }
                .onTapGesture { p in
                    focus()
                    session.selectedOverlay = nil
                    session.seekRequest = min(max(0, Double(p.x) / zoom), session.totalDuration)
                }
                .help(picture ? "Double-click to ask for a picture here" : "Double-click to add b-roll here")
            ForEach(session.overlays.filter { $0.isPicture == picture }) { o in
                let s = drag?.id == o.id ? (a: drag!.a, b: drag!.b) : session.span(o)
                if s.b > s.a {
                    block(o)
                        .frame(width: max(8, CGFloat((s.b - s.a) * zoom) - 2), height: Self.height)
                        .offset(x: CGFloat(s.a * zoom) + 1)
                }
            }
        }
        .frame(width: width, height: Self.height, alignment: .topLeading)
    }

    private func block(_ o: OverlayInfo) -> some View {
        OverlayBlock(session: session, overlay: o, selected: session.selectedOverlay == o.id)
            .contentShape(Rectangle())
            .gesture(gesture(o, .move))
            .onTapGesture {
                focus()
                session.selectedOverlay = o.id
                session.editingOverlay = o.id
            }
            .overlay(alignment: .leading) { edge(o, .left) }
            .overlay(alignment: .trailing) { edge(o, .right) }
            .popover(isPresented: Binding(get: { session.editingOverlay == o.id },
                                          set: { if !$0, session.editingOverlay == o.id { session.editingOverlay = nil } }),
                     arrowEdge: .top) {
                OverlayEditor(session: session, overlay: o)
            }
    }

    private func edge(_ o: OverlayInfo, _ kind: Kind) -> some View {
        Color.clear
            .frame(width: 6)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(gesture(o, kind))
    }

    private func gesture(_ o: OverlayInfo, _ kind: Kind) -> some Gesture {
        DragGesture(minimumDistance: kind == .move ? 4 : 1, coordinateSpace: .named("strip"))
            .onChanged { v in
                let s = session.span(o)
                let r = session.room(picture: picture, around: s.a, skip: o.id)
                // Overlays that already touch or overlap a neighbour keep the room they have.
                let lo = min(r.lo, s.a), hi = max(r.hi, s.b)
                let d = Double(v.translation.width) / zoom
                switch kind {
                case .move:
                    let m = min(max(d, lo - s.a), hi - s.b)
                    drag = (o.id, s.a + m, s.b + m)
                case .left: drag = (o.id, max(lo, min(s.a + d, s.b - EpisodeSession.minOverlay)), s.b)
                case .right: drag = (o.id, s.a, min(hi, max(s.b + d, s.a + EpisodeSession.minOverlay)))
                }
            }
            .onEnded { _ in
                if let d = drag { session.moveOverlay(d.id, to: d.a, d.b) }
                drag = nil
                focus()
            }
    }
}

private struct OverlayBlock: View {
    let session: EpisodeSession
    let overlay: OverlayInfo
    let selected: Bool

    var body: some View {
        let color: Color = overlay.isPicture ? .orange : .teal
        let shape = RoundedRectangle(cornerRadius: 4)
        HStack(spacing: 4) {
            if overlay.isRequest {
                Image(systemName: overlay.isPicture ? "photo.badge.plus" : "film").font(.system(size: 10))
            } else {
                OverlayThumb(session: session, overlay: overlay).frame(width: 20, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            }
            Text(overlay.title).font(.caption2).lineLimit(1)
            Spacer(minLength: 0)
            if overlay.byClaude {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 11))
                    .foregroundStyle(.white, .green)
                    .accessibilityLabel("Added by Claude")
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(shape.fill(color.opacity(overlay.isRequest ? 0.15 : 0.4)))
        .overlay(shape.strokeBorder(selected ? Color.accentColor : color.opacity(0.8),
                                    style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: overlay.isRequest ? [4, 3] : [])))
        .clipShape(shape)
        .help(overlay.byClaude ? "\(overlay.title), added by Claude" : overlay.title)
    }
}

/// The picture, or the b-roll frame at `offset` (default: where the overlay starts in the clip).
struct OverlayThumb: View {
    let session: EpisodeSession
    var overlay: OverlayInfo
    @State private var image: CGImage?

    var body: some View {
        Color.gray.opacity(0.2)
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
            }
            .clipped()
            .task(id: "\(overlay.broll ?? overlay.image ?? "")@\(overlay.offset)") {
                if let b = overlay.broll {
                    guard let url = session.clipURL(b) else { image = nil; return }
                    let img = await MediaCache.shared.thumbnail(url: url, at: overlay.offset)
                    if !Task.isCancelled { image = img }
                } else if let f = overlay.image {
                    let url = session.ws.workDir(session.name).appendingPathComponent(f)
                    image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                }
            }
    }
}

/// Popover for one overlay: what the picture should show, or which b-roll clip to use and from where.
private struct OverlayEditor: View {
    let session: EpisodeSession
    let overlay: OverlayInfo
    @State private var note: String
    @State private var offset: Double
    @State private var askAgain = false
    @FocusState private var noteFocused: Bool

    init(session: EpisodeSession, overlay: OverlayInfo) {
        self.session = session
        self.overlay = overlay
        _note = State(initialValue: overlay.note)
        _offset = State(initialValue: overlay.offset)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if overlay.isPicture { picture } else { broll }
            HStack {
                Button("Delete", role: .destructive) {
                    session.selectedOverlay = overlay.id
                    session.deleteSelectedOverlay()
                }
                Spacer()
                Button("Done") { session.editingOverlay = nil }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { if overlay.isRequest && overlay.isPicture { noteFocused = true } }
        .onChange(of: note) { _, text in
            session.noteDraft = .init(overlay: overlay.id, text: text, replacePicture: askAgain)
        }
    }

    @ViewBuilder private var picture: some View {
        if overlay.isRequest || askAgain {
            Text("Picture here").font(.headline)
            TextField("What to show, e.g. Micro Center store", text: $note)
                .textFieldStyle(.roundedBorder)
                .focused($noteFocused)
                .onSubmit { session.editingOverlay = nil }
            Text("Claude finds the picture when you press Polish. Leave it empty to let Claude decide.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text(overlay.title).font(.headline).lineLimit(2)
            OverlayThumb(session: session, overlay: overlay).frame(height: 150)
            Button("Ask for a different picture") {
                askAgain = true
                noteFocused = true
                session.noteDraft = .init(overlay: overlay.id, text: note, replacePicture: true)
            }
        }
    }

    @ViewBuilder private var broll: some View {
        let clips = (session.analysis?.clips ?? [:]).filter { !$0.value.isTalk }.sorted { $0.key < $1.key }
        Text("B-roll here").font(.headline)
        ScrollView {
            VStack(spacing: 2) {
                row(nil, title: "Let Claude choose", detail: "", chosen: overlay.broll == nil)
                ForEach(clips, id: \.key) { name, clip in
                    row(name, title: OverlayInfo.shortName(name), detail: TimelineView.format(clip.dur),
                        chosen: overlay.broll == name)
                }
            }
        }
        .frame(height: min(220, CGFloat(clips.count + 1) * 50))
        if clips.isEmpty {
            Text("This episode has no b-roll clips.").font(.caption).foregroundStyle(.secondary)
        }
        if let b = overlay.broll, let dur = session.clip(b)?.dur {
            let len = { let s = session.span(overlay); return s.b - s.a }()
            HStack(spacing: 10) {
                OverlayThumb(session: session, overlay: at(offset)).frame(width: 54, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start in the clip: \(TimelineView.format(offset))").font(.caption).monospacedDigit()
                    Slider(value: $offset, in: 0...max(0.1, dur - 0.5)) { editing in
                        if !editing {
                            session.updateOverlay(overlay.id) { $0["offset"] = .number(EditDocument.round2(offset)) }
                        }
                    }
                    if dur - offset < len - 0.05 {
                        Text("The clip ends early, so it will be slowed down.").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
        } else {
            TextField("Optional: what to show, e.g. close-up of the dial", text: $note)
                .textFieldStyle(.roundedBorder)
                .onSubmit { session.editingOverlay = nil }
        }
    }

    private func at(_ t: Double) -> OverlayInfo { var o = overlay; o.offset = t; return o }

    private func row(_ name: String?, title: String, detail: String, chosen: Bool) -> some View {
        Button {
            offset = 0
            session.updateOverlay(overlay.id) { o in
                guard o["broll"] != name.map(JSONValue.string) else { return }
                o["broll"] = name.map(JSONValue.string)
                o["want"] = name == nil ? .string("broll") : nil
                o["offset"] = name == nil ? nil : .number(0)
                o["sound"] = nil                      // belonged to the old clip
            }
        } label: {
            HStack {
                if let name {
                    OverlayThumb(session: session, overlay: OverlayInfo(broll: name)).frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                } else {
                    Image(systemName: "sparkles").frame(width: 44, height: 44)
                }
                Text(title)
                Spacer()
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "checkmark").opacity(chosen ? 1 : 0)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(chosen ? 0.2 : 0)))
        }
        .buttonStyle(.plain)
    }
}
