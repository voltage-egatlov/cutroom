import SwiftUI

/// One speech piece on the timeline: thumbnail, first words, waveform, look-away shading.
struct PieceBlock: View {
    let piece: SpeechPiece
    let clip: Clip?
    let url: URL?
    let zoom: CGFloat
    let selected: Bool

    @State private var thumb: CGImage?
    @State private var peaks: [Float]?

    private var width: CGFloat { max(2, CGFloat(piece.duration) * zoom) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        ZStack(alignment: .topLeading) {
            shape.fill(piece.isSilent ? Color.gray.opacity(0.15) : Color.accentColor.opacity(0.2))
            awayShading
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    if let thumb {
                        Image(decorative: thumb, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: thumbWidth, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                    }
                    Text(Self.label(piece, clip))
                        .font(.caption2)
                        .italic(piece.isSilent)
                        .foregroundStyle(piece.isSilent ? .secondary : .primary)
                        .lineLimit(3)
                }
                .padding(4)
                Spacer(minLength: 0)
                if let peaks, !peaks.isEmpty {
                    WaveformView(peaks: peaks, from: piece.inT, to: piece.outT).frame(height: 22)
                }
            }
            shape.strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.4),
                               style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: piece.isSilent ? [4, 3] : []))
            // The length, as its own layer: a note on the whole block would hide the one on the red.
            Color.clear.contentShape(Rectangle()).help(TimelineView.format(piece.duration))
            awayNotes
        }
        .frame(width: max(1, width - 2))
        .clipShape(shape)
        .padding(.horizontal, 1)
        .task(id: "\(url?.path ?? "")@\((piece.inT * 10).rounded())") {
            // Short wait so a trim drag doesn't request a frame for every step.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let url else { return }
            let img = await MediaCache.shared.thumbnail(url: url, at: piece.inT)
            if !Task.isCancelled { thumb = img }
        }
        .task(id: url) {
            guard let url, clip?.audio != false else { return }
            peaks = await MediaCache.shared.peaks(for: url)
        }
    }

    private var thumbWidth: CGFloat {
        guard let c = clip, c.h > 0 else { return 25 }
        return min(78, 44 * CGFloat(c.w) / CGFloat(c.h))
    }

    /// Red-ish shading where the speaker looks away (clip.away spans inside in…out).
    private var awayShading: some View {
        awaySpans { Rectangle().fill(Color.red.opacity(0.28)) }
    }

    /// On top of the words and waveform, so the note shows wherever the pointer is over the red.
    private var awayNotes: some View {
        awaySpans {
            Color.clear.contentShape(Rectangle())
                .help("Looking away from the camera here. Only a hint: the red isn't in the video.")
        }
    }

    private func awaySpans<V: View>(@ViewBuilder _ mark: @escaping () -> V) -> some View {
        ForEach(Array((clip?.away ?? []).enumerated()), id: \.offset) { _, span in
            if span.count == 2 {
                let a = max(span[0], piece.inT), b = min(span[1], piece.outT)
                if b > a {
                    mark()
                        .frame(width: CGFloat(b - a) * zoom)
                        .frame(maxHeight: .infinity)
                        .offset(x: CGFloat(a - piece.inT) * zoom)
                }
            }
        }
    }

    /// First few words of the piece (from the clip's words in in…out), else its caption.
    static func label(_ p: SpeechPiece, _ clip: Clip?) -> String {
        let words = (clip?.words ?? []).filter { $0.start >= p.inT - 0.05 && $0.end <= p.outT + 0.05 }
        if !words.isEmpty {
            let first = words.prefix(6).map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            return words.count > 6 ? first + "…" : first
        }
        if let c = p.caption, !c.isEmpty { return c }
        return p.isSilent ? "silent" : p.src
    }
}
