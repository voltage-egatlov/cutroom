import AppKit
import AVFoundation
import SwiftUI

/// Review mode: the finished draft (04_review/<ep>_edit.mp4) beside its QA report.
struct ReviewView: View {
    @Bindable var session: EpisodeSession
    @State private var player = AVPlayer()
    @State private var loadedDate: Date?
    @State private var hasMP4 = false
    @State private var report: QAReport?
    @State private var reportDate: Date?
    @State private var sheet: NSImage?
    @State private var polish: [PolishItem] = []

    private var mp4: URL { session.ws.reviewMP4(session.name) }
    private var qaURL: URL { session.ws.renderDir(session.name).appendingPathComponent("qa.txt") }
    private var sheetURL: URL { session.ws.renderDir(session.name).appendingPathComponent("qa_broll.jpg") }

    var body: some View {
        Group {
            if hasMP4 {
                HStack(spacing: 0) {
                    PlayerLayerView(player: player, controls: true)
                        .aspectRatio(9.0 / 16.0, contentMode: .fit)
                        .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                        .padding(8)
                    Divider()
                    reportPane.frame(minWidth: 300, maxWidth: 420)
                }
            } else {
                ContentUnavailableView("Nothing rendered yet. Press Polish.", systemImage: "film.stack")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            // Re-check every couple of seconds: Polish rewrites the MP4 and qa.txt in place.
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onChange(of: session.reviewSeekRequest) { _, t in
            guard let t else { return }
            seek(t)
            session.reviewSeekRequest = nil
        }
        .onDisappear { player.pause() }
    }

    private var reportPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if session.reviewState == .stale {
                    Label("You changed the cut since this was rendered. Press Polish to update it.",
                          systemImage: "exclamationmark.circle.fill").foregroundStyle(.yellow)
                }
                if !polish.isEmpty {
                    Text("What Claude did").font(.headline)
                    ForEach(polish) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: p.done ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(p.done ? Color.green : Color.orange)
                                .accessibilityLabel(p.done ? "Done" : "Not done")
                            Text(p.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.callout)
                    }
                }
                if let r = report {
                    Text(r.warningCount == 0 ? "QA: no warnings" : "QA: \(r.warningCount) warning(s)")
                        .font(.headline)
                        .foregroundStyle(r.warningCount == 0 ? Color.secondary : Color.orange)
                    ForEach(r.lines) { l in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: l.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle")
                                .foregroundStyle(l.isWarning ? Color.orange : Color.secondary)
                            Text(l.text)
                                .foregroundStyle(l.isWarning ? Color.primary : Color.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let t = l.time { jumpButton(t) }
                        }
                        .font(.callout)
                    }
                    if !r.story.isEmpty {
                        Text("Story").font(.headline).padding(.top, 4)
                        ForEach(r.story) { s in
                            Button { seek(s.time) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(formatTimecode(s.time)).monospacedDigit().foregroundStyle(.secondary)
                                    Text("[\(s.piece)]").foregroundStyle(.tertiary)
                                    Text(s.text).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .font(.callout)
                            .help("Jump to \(formatTimecode(s.time))")
                        }
                    }
                } else {
                    Text("No QA report yet").foregroundStyle(.secondary)
                }
                if let img = sheet {
                    Text("B-roll sheet").font(.headline).padding(.top, 4)
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .onTapGesture { NSWorkspace.shared.open(sheetURL) }
                        .help("Open in Preview")
                }
            }
            .padding(12)
        }
    }

    private func jumpButton(_ t: Double) -> some View {
        Button(formatTimecode(t)) { seek(t) }
            .buttonStyle(.link)
            .monospacedDigit()
            .help("Jump to \(formatTimecode(t))")
    }

    private func seek(_ t: Double) {
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private static func modDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Reloads the MP4 / QA report / b-roll sheet when their modification dates change.
    private func refresh() {
        let d = Self.modDate(mp4)
        hasMP4 = d != nil
        if d != loadedDate {
            loadedDate = d
            player.replaceCurrentItem(with: d == nil ? nil : AVPlayerItem(url: mp4))
        }
        let q = Self.modDate(qaURL)
        if q != reportDate {
            reportDate = q
            report = q == nil ? nil : QAReport.load(qaURL)
            sheet = NSImage(contentsOf: sheetURL)
        }
        let p = PolishItem.load(session.ws.polishURL(session.name))
        if p.map(\.text) != polish.map(\.text) || p.map(\.done) != polish.map(\.done) { polish = p }
    }
}
