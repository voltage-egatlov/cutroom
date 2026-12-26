import AppKit
import SwiftUI

/// The captions lane: one block per word as it shows on screen. Click to edit the word, drag to move it, drag an edge
/// to change its timing, double-click empty space to add one, ⌫ hides. ⇧-drag (or drag over empty space) marks a section
/// to listen to again. Small pink marks are hidden words: click to bring back.
struct CaptionLane: View {
    @Bindable var session: EpisodeSession
    let zoom: Double
    let width: CGFloat
    let focus: () -> Void

    @State private var drag: (id: String, a: Double, b: Double)?
    @State private var marking: ClosedRange<Double>?

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.primary.opacity(0.05))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { p in
                    focus()
                    session.addCaption(at: Double(p.x) / zoom)
                }
                .onTapGesture { p in
                    focus()
                    session.selectedCaption = nil
                    session.seekRequest = min(max(0, Double(p.x) / zoom), session.totalDuration)
                }
                .gesture(DragGesture(minimumDistance: 4).onChanged(mark).onEnded(endMark))
                .help("Double-click to add a word here. Drag to mark a section to listen to again.")
            ForEach(session.captions) { c in
                let s = drag?.id == c.id ? (a: drag!.a, b: drag!.b) : (a: c.start, b: c.end)
                block(c)
                    .frame(width: max(2, CGFloat((s.b - s.a) * zoom) - 1), height: OverlayLane.height)
                    .offset(x: CGFloat(s.a * zoom))
            }
            ForEach(session.hiddenCaptions, id: \.edit) { h in
                Capsule().fill(Color.pink)
                    .frame(width: 10, height: 5)
                    .contentShape(Rectangle().inset(by: -3))
                    .offset(x: CGFloat(h.at * zoom), y: OverlayLane.height - 5)
                    .onTapGesture { focus(); session.unhideCaption(h.edit) }
                    .help("Hidden: \(h.text). Click to bring it back.")
                    .accessibilityLabel("Hidden caption \(h.text)")
            }
        }
        .overlay(alignment: .topLeading) { sectionMark }
        .coordinateSpace(name: "captions")
        .frame(width: width, height: OverlayLane.height, alignment: .topLeading)
        .highPriorityGesture(DragGesture(minimumDistance: 4).modifiers(.shift).onChanged(mark).onEnded(endMark))
        .popover(isPresented: Binding(get: { editing != nil }, set: { if !$0 { session.editingCaption = nil } }),
                 attachmentAnchor: .rect(.rect(anchor)), arrowEdge: .top) {
            if let c = editing { CaptionEditor(session: session, caption: c).id(c.id) }
        }
    }

    // MARK: Section

    private func span(_ v: DragGesture.Value) -> (Double, Double) {
        (Double(v.startLocation.x) / zoom, Double(v.location.x) / zoom)
    }

    private func mark(_ v: DragGesture.Value) {
        guard !session.hearingAgain else { return }
        let (a, b) = span(v)
        marking = max(0, min(a, b))...max(0, max(a, b))
    }

    private func endMark(_ v: DragGesture.Value) {
        guard marking != nil else { return }
        marking = nil
        focus()
        session.markSection(span(v).0, span(v).1)
    }

    /// The marked section, with an edge to drag at each end.
    @ViewBuilder private var sectionMark: some View {
        if let s = marking ?? session.section {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.orange.opacity(0.22))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.orange, lineWidth: 2))
                .allowsHitTesting(false)
                .overlay(alignment: .leading) { sectionEdge(start: true) }
                .overlay(alignment: .trailing) { sectionEdge(start: false) }
                .frame(width: max(4, CGFloat((s.upperBound - s.lowerBound) * zoom)), height: OverlayLane.height)
                .offset(x: CGFloat(s.lowerBound * zoom))
                .accessibilityElement()
                .accessibilityLabel("Marked section")
        }
    }

    private func sectionEdge(start: Bool) -> some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("captions"))
                .onChanged { v in
                    guard !session.hearingAgain, let s = session.section else { return }
                    let t = max(0, Double(v.location.x) / zoom)
                    marking = start ? min(t, s.upperBound - 0.1)...s.upperBound : s.lowerBound...max(t, s.lowerBound + 0.1)
                }
                .onEnded { _ in
                    guard let m = marking else { return }
                    marking = nil
                    focus()
                    session.trimSection(m, start: start)
                })
    }

    private var editing: PlacedCaption? { session.captions.first { $0.id == session.editingCaption } }

    private var anchor: CGRect {
        guard let c = editing else { return .zero }
        return CGRect(x: c.start * zoom, y: 0, width: max(2, (c.end - c.start) * zoom), height: OverlayLane.height)
    }

    private func block(_ c: PlacedCaption) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3)
        let selected = session.selectedCaption == c.id
        let color = c.edit == nil ? Color.gray : Color.purple
        return Color.clear
            .overlay(alignment: .leading) { Text(c.text).font(.caption2).lineLimit(1).fixedSize().padding(.leading, 3) }
            .background(shape.fill(color.opacity(c.edit == nil ? 0.22 : 0.4)))
            .overlay(shape.strokeBorder(selected ? Color.accentColor : color.opacity(0.6), lineWidth: selected ? 2 : 0.5))
            .clipShape(shape)
            .contentShape(Rectangle())
            .gesture(gesture(c, .move))
            .onTapGesture { open(c) }
            .overlay(alignment: .leading) { edge(c, .left) }
            .overlay(alignment: .trailing) { edge(c, .right) }
            .help(c.edit == nil ? c.text : "\(c.text), changed by you")
            .accessibilityElement()
            .accessibilityLabel("Caption \(c.text)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(c) }
    }

    private func open(_ c: PlacedCaption) {
        focus()
        session.selectedCaption = c.id
        session.seekRequest = c.start
        session.editingCaption = c.id
    }

    /// Grab areas shrink on narrow blocks so there's always a middle to click.
    private func edge(_ c: PlacedCaption, _ kind: EpisodeSession.CaptionDrag) -> some View {
        Color.clear
            .frame(width: min(5, CGFloat((c.end - c.start) * zoom) / 4))
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(gesture(c, kind))
    }

    private func gesture(_ c: PlacedCaption, _ kind: EpisodeSession.CaptionDrag) -> some Gesture {
        DragGesture(minimumDistance: kind == .move ? 4 : 1, coordinateSpace: .named("strip"))
            .onChanged { v in
                let t = session.timing(c, kind, by: Double(v.translation.width) / zoom)
                drag = (c.id, t.a, t.b)
            }
            .onEnded { v in
                drag = nil
                session.retimeCaption(c.id, kind, by: Double(v.translation.width) / zoom)
                focus()
            }
    }
}

/// Popover for one caption: its text, and joining, splitting, hiding or restoring it.
private struct CaptionEditor: View {
    let session: EpisodeSession
    let caption: PlacedCaption
    @State private var text: String
    @State private var everywhere = false
    @FocusState private var focused: Bool

    init(session: EpisodeSession, caption: PlacedCaption) {
        self.session = session
        self.caption = caption
        _text = State(initialValue: caption.text == EpisodeSession.newCaption ? "" : caption.text)
    }

    private var words: [String] { caption.text.split(separator: " ").map(String.init) }

    var body: some View {
        let same = session.sameCaptions(caption)
        VStack(alignment: .leading, spacing: 10) {
            Text("Caption").font(.headline)
            TextField("What it says", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { session.editingCaption = nil }
            if same > 0 {
                Toggle("Also change the \(same) other\(same == 1 ? "" : "s") that say\(same == 1 ? "s" : "") this", isOn: $everywhere)
            }
            HStack {
                Button("Join with next") { saved { session.mergeCaption($0) } }
                    .disabled(!session.canMerge(caption.id))
                if words.count == 2 {
                    Button("Split") { saved { session.splitCaption($0, after: 1) } }
                } else if words.count > 2 {
                    Menu("Split after") {
                        ForEach(1..<words.count, id: \.self) { n in
                            Button(words[n - 1]) { saved { session.splitCaption($0, after: n) } }
                        }
                    }
                    .fixedSize()
                }
            }
            Button("Listen to this part again…") {
                session.selectedCaption = caption.id
                saved { _ in session.markSection() }
            }
            if let e = caption.edit, session.captionEdits.indices.contains(e), !session.captionEdits[e].covers.isEmpty {
                Button("Put back as heard") { act { session.resetCaption(caption.id) } }
            }
            HStack {
                Button(isAdded ? "Delete" : "Hide", role: .destructive) { act { if caption.text != EpisodeSession.newCaption { session.hideCaption(caption.id) } } }
                Spacer()
                Button("Done") { session.editingCaption = nil }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { focused = true }
        .onChange(of: text) { draft() }
        .onChange(of: everywhere) { draft() }
    }

    private var isAdded: Bool {
        caption.edit.map { session.captionEdits.indices.contains($0) && session.captionEdits[$0].covers.isEmpty } ?? false
    }

    private func draft() { session.captionDraft = .init(id: caption.id, text: text, everywhere: everywhere) }

    /// Saves what was typed first, so joining or splitting keeps it.
    private func saved(_ change: (String) -> Void) {
        session.selectedCaption = caption.id
        session.saveCaptionDraft(closing: caption.id)
        if let id = session.selectedCaption { change(id) }
        session.editingCaption = nil
    }

    /// Drops unsaved typing, acts, closes.
    private func act(_ change: () -> Void) {
        session.captionDraft = nil
        change()
        session.captionDraft = nil
        session.editingCaption = nil
    }
}
