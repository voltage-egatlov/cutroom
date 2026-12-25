import CryptoKit
import Foundation

/// Whether the finished render matches the cut: none yet, ready to review, or out of date.
enum ReviewState {
    case none, ready, stale

    /// Written next to the render: which edit.json the app rendered, and into which MP4.
    private struct Record: Codable {
        let edit: String
        let mp4: Date
    }

    private static func recordURL(_ ws: Workspace, _ ep: String) -> URL {
        ws.renderDir(ep).appendingPathComponent("cutroom.json")
    }

    /// Hash of edit.json's content (formatting ignored), so undoing back to the rendered cut counts as unchanged.
    static func fingerprint(_ url: URL) -> String? {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d),
              let c = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return nil }
        return SHA256.hash(data: c).map { String(format: "%02x", $0) }.joined()
    }

    private static func date(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// notes.md changed after the last render: its newest instructions haven't made it into a video yet
    /// (for example because that Polish failed).
    static func hasUnusedNotes(_ ws: Workspace, _ ep: String) -> Bool {
        guard let notes = date(ws.notesURL(ep)) else { return false }
        return notes > lastRender(ws, ep) ?? .distantPast
    }

    static func lastRender(_ ws: Workspace, _ ep: String) -> Date? { date(ws.reviewMP4(ep)) }

    /// `fingerprint` is taken when the render starts, so a change made meanwhile still shows as out of date.
    static func recordRender(_ ws: Workspace, _ ep: String, fingerprint: String?) {
        guard let fingerprint, let mp4 = date(ws.reviewMP4(ep)) else { return }
        try? JSONEncoder().encode(Record(edit: fingerprint, mp4: mp4)).write(to: recordURL(ws, ep), options: .atomic)
    }

    static func current(_ ws: Workspace, _ ep: String) -> ReviewState {
        guard let mp4 = date(ws.reviewMP4(ep)) else { return .none }
        if let d = try? Data(contentsOf: recordURL(ws, ep)), let r = try? JSONDecoder().decode(Record.self, from: d),
           abs(r.mp4.timeIntervalSince(mp4)) < 1 {
            return r.edit == fingerprint(ws.editURL(ep)) ? .ready : .stale
        }
        // Rendered outside the app: go by which file is newer.
        return (date(ws.editURL(ep)) ?? .distantPast) <= mp4 ? .ready : .stale
    }
}
