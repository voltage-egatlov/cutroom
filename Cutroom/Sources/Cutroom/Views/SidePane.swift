import SwiftUI

/// Right of the player: what was said, or the b-roll and pictures. Remembers which one was open.
struct SidePane: View {
    @Bindable var session: EpisodeSession
    @AppStorage("sidePane") private var pane = "lines"

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $pane) {
                Text("Lines").tag("lines")
                Text("B-roll & pictures").tag("media")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            Divider()
            if pane == "media" { MediaView(session: session) } else { LinesView(session: session) }
        }
        // A piece just taken out of the cut should be easy to find.
        .onChange(of: session.shelf.count) { old, new in if new > old { pane = "lines" } }
    }
}

/// The episode's b-roll clips and pictures.
/// Click to play or select, + adds at the playhead, or drag onto the timeline. What isn't used yet comes first.
struct MediaView: View {
    @Bindable var session: EpisodeSession
    @State private var pictures: [String] = []

    private let columns = [GridItem(.adaptive(minimum: 82, maximum: 120), spacing: 8)]

    var body: some View {
        let used = Set(session.overlays.compactMap { $0.broll ?? $0.image })
        let clips = (session.analysis?.clips ?? [:]).filter { !$0.value.isTalk }.keys.sorted()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section("B-roll", clips.isEmpty ? "none in this episode" : count(clips, used)) {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(ordered(clips, used), id: \.self) { tile(OverlayInfo(broll: $0), used: used.contains($0)) }
                    }
                }
                section("Pictures", pictures.isEmpty ? "none yet. Claude finds them during Polish" : count(pictures, used)) {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(ordered(pictures, used), id: \.self) { tile(OverlayInfo(image: $0), used: used.contains($0)) }
                    }
                }
            }
            .padding(10)
        }
        // Claude adds pictures while it works; every reload looks again.
        .task(id: session.reloadCount) { pictures = Self.findPictures(session) }
    }

    static func findPictures(_ s: EpisodeSession) -> [String] {
        let dir = s.ws.workDir(s.name).appendingPathComponent("img")
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { !$0.hasPrefix(".") && ["jpg", "jpeg", "png", "webp", "heic"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted().map { "img/" + $0 }
    }

    private func ordered(_ names: [String], _ used: Set<String>) -> [String] {
        names.filter { !used.contains($0) } + names.filter { used.contains($0) }
    }

    private func count(_ names: [String], _ used: Set<String>) -> String {
        let n = names.filter { !used.contains($0) }.count
        return n == 0 ? "all used" : "\(n) not used yet"
    }

    private func section<C: View>(_ title: String, _ detail: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.callout.bold())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            content()
        }
    }

    private func tile(_ o: OverlayInfo, used: Bool) -> some View {
        let name = o.broll ?? o.image ?? ""
        let playing = o.broll != nil && session.previewClip?.src == o.broll && session.previewing != nil
        let shape = RoundedRectangle(cornerRadius: 5)
        return VStack(alignment: .leading, spacing: 2) {
            OverlayThumb(session: session, overlay: o)
                .aspectRatio(o.broll == nil ? 1 : 3.0 / 4, contentMode: .fit)
                .overlay {
                    if o.broll != nil {
                        Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 13)).foregroundStyle(.white)
                            .padding(7).background(.black.opacity(0.45), in: Circle())
                    }
                }
                .overlay(alignment: .topLeading) {
                    if used {
                        Text("used").font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.regularMaterial, in: Capsule()).padding(4)
                    }
                }
                .opacity(used ? 0.55 : 1)
                .clipShape(shape)
                .overlay(shape.strokeBorder(playing ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(shape)
                .onTapGesture { if let b = o.broll, let c = session.clip(b) { session.play(b, 0, c.dur) } }
                .overlay(alignment: .bottomTrailing) {
                    Button { session.addFromShelf(name, picture: o.broll == nil) } label: {
                        Image(systemName: "plus.circle.fill").font(.system(size: 18)).foregroundStyle(.white, Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                    .help("Add at the playhead")
                    .accessibilityLabel("Add \(o.title)")
                }
            HStack(spacing: 4) {
                Text(o.title.replacingOccurrences(of: "Clip ", with: "")).lineLimit(1)
                Spacer(minLength: 0)
                if let b = o.broll, let c = session.clip(b) {
                    Text(TimelineView.format(c.dur)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .font(.caption2)
        }
        .draggable((o.broll == nil ? "image:" : "broll:") + name)
        .help(o.broll == nil ? "Drag onto the timeline, or + to add it at the playhead"
              : "Click to play. Drag onto the timeline, or + to add it at the playhead")
    }
}

/// A piece taken out of the cut.
struct RemovedRow: View {
    let session: EpisodeSession
    let item: ShelfItem

    var body: some View {
        let playing = session.previewing == item.id
        HStack(spacing: 8) {
            Button { session.previewing = playing ? nil : item.id } label: {
                HStack(spacing: 8) {
                    OverlayThumb(session: session, overlay: OverlayInfo(broll: item.piece.src, offset: item.piece.inT))
                        .frame(width: 34, height: 46)
                        .overlay {
                            Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 10)).foregroundStyle(.white)
                                .padding(5).background(.black.opacity(0.45), in: Circle())
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(words).lineLimit(2).multilineTextAlignment(.leading)
                        Text(String(format: "%.1f s", item.piece.duration)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .help(playing ? "Stop" : "Play this piece")
            Button { session.unshelve(item.id) } label: { Image(systemName: "arrow.uturn.right") }
                .help("Put it back where it was")
                .accessibilityLabel("Put back")
            Button { session.discardFromShelf(item.id) } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }
                .help("Remove from the shelf (⌘Z undoes it; the footage is never deleted)")
                .accessibilityLabel("Remove from shelf")
        }
        .buttonStyle(.plain)
        .font(.caption)
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 5)
            .fill(playing ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12)))
        .draggable("shelf:\(item.id.uuidString)")
    }

    /// What's said in it, counting words cut in half.
    private var words: String {
        let p = item.piece
        let said = (session.clip(p.src)?.words ?? []).filter { $0.start < p.outT - 0.05 && $0.end > p.inT + 0.05 }
            .map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        return said.isEmpty ? "No words" : "“\(said)”"
    }
}
