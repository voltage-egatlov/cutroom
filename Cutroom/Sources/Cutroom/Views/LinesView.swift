import SwiftUI

/// What was said, one sentence per row. Click a line that's in the cut to jump there, any other to hear it.
/// + adds it after the piece at the playhead, or drag it onto the timeline.
struct LinesView: View {
    @Bindable var session: EpisodeSession
    @AppStorage("linesUnusedOnly") private var unusedOnly = false
    @State private var lines: [SpokenLine] = []

    var body: some View {
        let use = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0.use(in: session.pieces)) })
        let usedGroups = Set(lines.filter { use[$0.id] != .no }.map(\.group))
        let shown = lines.filter { !unusedOnly || use[$0.id] != .yes }
        let clips = Set(lines.map(\.src)).sorted()
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if !session.shelf.isEmpty {
                    heading("Taken out of the cut", "")
                    ForEach(session.shelf.reversed()) { RemovedRow(session: session, item: $0) }        // newest on top
                }
                HStack {
                    heading("What you said", "\(use.values.filter { $0 == .no }.count) of \(lines.count) not in the cut")
                    Spacer()
                    Toggle("Unused only", isOn: $unusedOnly).toggleStyle(.checkbox).font(.caption)
                }
                if lines.isEmpty {
                    Text(session.analysis == nil ? "Import clips first." : "No talking in these clips.").foregroundStyle(.secondary)
                }
                ForEach(clips, id: \.self) { clip in
                    if clips.count > 1 {
                        Text(OverlayInfo.shortName(clip)).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 6)
                    }
                    ForEach(shown.filter { $0.src == clip }) { l in
                        LineRow(session: session, line: l, use: use[l.id] ?? .no, otherTakeUsed: usedGroups.contains(l.group))
                    }
                }
            }
            .padding(10)
        }
        .task(id: session.reloadCount) { lines = session.analysis.map(SpokenLine.all) ?? [] }
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.callout.bold())
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct LineRow: View {
    let session: EpisodeSession
    let line: SpokenLine
    let use: SpokenLine.Use
    let otherTakeUsed: Bool

    private var playing: Bool {
        session.previewing != nil && session.previewClip?.src == line.src && session.previewClip?.inT == line.inT
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                if use == .yes { session.jump(to: line) } else { session.play(line.src, line.inT, line.outT) }
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: use == .yes ? "checkmark.circle.fill" : playing ? "stop.circle.fill" : "play.circle")
                        .font(.system(size: 16))
                        .foregroundStyle(use == .yes ? Color.green : playing ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.text).font(.callout).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(use == .yes ? .secondary : .primary)
                        details.font(.caption)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .help(use == .yes ? "In the cut: click to jump there" : playing ? "Stop" : "Play this line")
            if use != .yes {
                Button { session.addLine(line) } label: { Image(systemName: "plus.circle.fill").font(.system(size: 16)).foregroundStyle(.white, Color.accentColor) }
                    .help("Add after the piece at the playhead")
                    .accessibilityLabel("Add line")
            }
        }
        .buttonStyle(.plain)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 5)
            .fill(playing ? Color.accentColor.opacity(0.25) : Color.primary.opacity(use == .yes ? 0 : 0.06)))
        .draggable("line:\(line.inT)|\(line.outT)|\(line.src)")
    }

    private var details: Text {
        var parts = [Text(String(format: "%.0f s", max(1, line.duration))).foregroundStyle(.secondary)]
        if line.takes > 1 { parts.append(Text("take \(line.take) of \(line.takes)").foregroundStyle(.secondary)) }
        if use == .partly { parts.append(Text("partly in the cut").foregroundStyle(.green)) }
        if use == .no, otherTakeUsed { parts.append(Text("another take is in the cut").foregroundStyle(.green)) }
        if line.looksAway { parts.append(Text("looks away").foregroundStyle(.orange)) }
        return parts.dropFirst().reduce(parts[0]) { Text("\($0)\(Text(" · ").foregroundStyle(.secondary))\($1)") }
    }
}
