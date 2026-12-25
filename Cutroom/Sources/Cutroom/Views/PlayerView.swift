import AppKit
import AVFoundation
import SwiftUI

/// Centre of Cut mode: plays the cut straight from the source clips (an AVComposition, no render), 9:16.
struct PlayerView: View {
    @Environment(AppState.self) private var app
    @Bindable var session: EpisodeSession
    @State private var model = CutPlayer()
    @State private var showSafeZone = false

    /// What the composition depends on (ignores ids/origIndex that change on every save).
    private var cutKey: [String] {
        ["\(session.previewing?.uuidString ?? "cut")"] + session.pieces.map { "\($0.src)|\($0.inT)|\($0.outT)" }
    }

    var body: some View {
        VStack(spacing: 8) {
            if session.pieces.isEmpty && session.previewing == nil {
                ContentUnavailableView {
                    Label("No cut yet", systemImage: "film")
                } description: {
                    Text(session.isLocked() ? "Claude is making the first cut." : "Claude makes the first cut, then you change it here.")
                } actions: {
                    Button("Make the first cut") { EpisodePipeline(app: app, session: session).firstCut() }
                        .disabled(app.job?.running ?? false || session.analysis == nil || session.hasEdit)
                }
            } else {
                PlayerLayerView(player: model.player)
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .overlay { if session.previewing == nil { CaptionPreview(session: session) } }
                    .overlay { if showSafeZone { SafeZoneOverlay() } }
                    .overlay(alignment: .top) {
                        if session.previewing != nil {
                            Text("Not the cut: just this clip").font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.regularMaterial, in: Capsule()).padding(8)
                        }
                    }
                    .overlay(alignment: .top) {
                        if let e = model.error { Text(e).font(.caption).foregroundStyle(.red).padding(6) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 12) {
                    Button {
                        if session.previewing != nil { session.previewing = nil } else { session.isPlaying.toggle() }
                    } label: {
                        Image(systemName: session.isPlaying ? "pause.fill" : "play.fill").frame(width: 16)
                    }
                    .help("Play / pause (Space)")
                    Text("\(formatTimecode(session.playhead)) / \(formatTimecode(session.totalDuration))")
                        .monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    Toggle(isOn: $showSafeZone) { Image(systemName: "rectangle.dashed") }
                        .toggleStyle(.button)
                        .help("Show the caption safe zone (900x1400)")
                }
                .padding(.horizontal, 10)
            }
        }
        .padding(.vertical, 8)
        .task(id: cutKey) {
            // Debounce: a newer edit cancels this task before it builds.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await model.rebuild(session)
        }
        .onChange(of: session.isPlaying) { _, playing in model.setPlaying(playing) }
        .onChange(of: session.seekRequest) { _, t in
            guard let t else { return }
            session.previewing = nil
            model.seek(t)
            session.playhead = t
            session.seekRequest = nil
        }
        .onChange(of: session.previewing) { old, new in
            // The rebuild (task above) loads what plays next; don't let the old one run on meanwhile.
            if old != new { model.stop() }
        }
        .onAppear { model.attach(session) }
        .onDisappear { model.detach() }
    }
}

/// The caption at the playhead, about where the render puts it. The render may move it off the object or switch its colour.
private struct CaptionPreview: View {
    let session: EpisodeSession

    /// Under a picture or b-roll the words sit lower; on the talking shot they go above the head.
    private func covered(_ t: Double) -> Bool {
        session.overlays.contains { o in
            let s = session.span(o)
            return !o.isRequest && s.a - 0.05 <= t && t < s.b
        }
    }

    var body: some View {
        GeometryReader { g in
            if let c = session.caption(at: session.playhead) {
                CaptionText(style: session.style, text: c.text, accent: session.accent, scale: g.size.height / 1920)
                    .position(x: g.size.width / 2,
                              y: (session.style.captions.place == "low" ? 1400 : covered(c.start) ? 430 : 260) * g.size.height / 1920)
            }
        }
        .allowsHitTesting(false)
    }
}

/// One caption drawn in a style, at `scale` = shown height / 1920.
struct CaptionText: View {
    let style: VideoStyle
    let text: String
    /// The object's colour, for a style that takes it from there.
    var accent: String?
    let scale: Double

    var body: some View {
        let s = style.captions
        let edge = (Color(hex: s.outline) ?? .white).opacity(s.plate == nil ? 0.7 : 0)
        Text(s.upper ? text.uppercased() : text)
            .font(Font(style.captionFont(scale: scale)))
            .foregroundStyle(Color(hex: accent) ?? Color(hex: s.color) ?? Color(red: 0.2, green: 0.25, blue: 0.3))
            .shadow(color: edge, radius: 1.5 * scale)
            .shadow(color: edge, radius: 1)
            .fixedSize()
            .scaleEffect(x: (s.stretch.first ?? 100) / 100, y: (s.stretch.last ?? 100) / 100)
            .background { if let p = Color(hex: s.plate) { Rectangle().fill(p).padding(.horizontal, -14 * scale) } }
    }
}

extension Color {
    /// "#RRGGBB"
    init?(hex: String?) {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

/// Centred 900x1400 outline inside the 1080x1920 frame: where captions must stay.
private struct SafeZoneOverlay: View {
    var body: some View {
        GeometryReader { g in
            Rectangle()
                .stroke(Color.yellow.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                .frame(width: g.size.width * 900 / 1080, height: g.size.height * 1400 / 1920)
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .allowsHitTesting(false)
    }
}

/// Owns the AVPlayer, its observers and the key monitor (see Shortcuts.swift); mirrors state into the session.
@Observable
final class CutPlayer {
    let player = AVPlayer()
    var error: String?

    @ObservationIgnored private weak var session: EpisodeSession?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var rateObserver: NSKeyValueObservation?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var endObserver: Any?
    /// The loaded item is a shelf piece, so its time isn't the cut's playhead.
    @ObservationIgnored private var showsPreview = false

    func attach(_ s: EpisodeSession) {
        session = s
        player.actionAtItemEnd = .pause
        if timeObserver == nil {
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30),
                                                          queue: .main) { [weak self] t in
                guard let s = self?.session, s.previewing == nil, self?.showsPreview == false, t.seconds.isFinite, abs(s.playhead - t.seconds) > 0.001 else { return }
                s.playhead = t.seconds
            }
        }
        if rateObserver == nil {
            rateObserver = player.observe(\.rate) { [weak self] p, _ in
                let playing = p.rate != 0
                DispatchQueue.main.async {
                    if let s = self?.session, s.isPlaying != playing { s.isPlaying = playing }
                }
            }
        }
        if endObserver == nil {
            endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                                 object: nil, queue: .main) { [weak self] n in
                guard let self, self.showsPreview, n.object as? AVPlayerItem === self.player.currentItem else { return }
                self.session?.previewing = nil
            }
        }
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                self?.session?.handleKey(e) == true ? nil : e
            }
        }
    }

    func detach() {
        player.pause()
        if let t = timeObserver { player.removeTimeObserver(t) }
        timeObserver = nil
        rateObserver?.invalidate()
        rateObserver = nil
        if let k = keyMonitor { NSEvent.removeMonitor(k) }
        keyMonitor = nil
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
        endObserver = nil
        session?.previewing = nil
        session?.isPlaying = false
    }

    func stop() {
        player.pause()
        session?.isPlaying = false
    }

    func setPlaying(_ playing: Bool) {
        if playing {
            // At the end: start over.
            if let item = player.currentItem, item.duration.isNumeric,
               player.currentTime() >= item.duration - CMTime(value: 1, timescale: 30) {
                player.seek(to: .zero)
            }
            if player.rate == 0 { player.play() }
        } else if player.rate != 0 {
            player.pause()
        }
    }

    func seek(_ t: Double) {
        player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Rebuilds the composition from the session's pieces, keeping the playhead and play state.
    @MainActor
    func rebuild(_ s: EpisodeSession) async {
        let preview = s.shelf.first { $0.id == s.previewing }?.piece
            ?? (s.previewClip?.id == s.previewing ? s.previewClip : nil)
        let source = preview.map { [$0] } ?? s.pieces
        let segments = source.compactMap { p in
            s.clipURL(p.src).map { CompositionBuilder.Segment(url: $0, inT: p.inT, outT: p.outT) }
        }
        let keep = s.playhead
        let wasPlaying = s.isPlaying
        do {
            let item = try await CompositionBuilder.build(segments)
            guard !Task.isCancelled else { return }
            error = segments.count < source.count ? "Some clips are missing" : nil
            showsPreview = preview != nil
            player.replaceCurrentItem(with: item)
            guard let item else { return }
            if preview != nil { player.play(); return }
            let dur = try await item.asset.load(.duration).seconds
            seek(min(keep, max(0, dur - 0.05)))
            if wasPlaying { player.play() }
        } catch is CancellationError {
        } catch {
            self.error = "Could not load the cut: \(error.localizedDescription)"
        }
    }
}
