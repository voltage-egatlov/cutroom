import Foundation

/// `02_work/<episode>/post.json`. Claude proposes `captions`, `when`, `why` and `upcoming`; the app adds `approved`;
/// Claude then writes each Buffer post id into `posts` as it is created.
struct PostPlan: Identifiable {
    struct Upcoming: Identifiable {
        let id: Int
        let what: String
        let when: Date?
    }

    /// The style's posting time zone, wherever this Mac is. Read again whenever the episode list is.
    static var zone = VideoStyle.load(.saved).zone

    /// "ET" for New York, "PT" for Los Angeles, … else the usual short name.
    static var zoneName: String {
        ["America/New_York": "ET", "America/Chicago": "CT", "America/Denver": "MT", "America/Los_Angeles": "PT"][zone.identifier]
            ?? zone.abbreviation() ?? zone.identifier
    }

    static func display(_ d: Date) -> String {
        var f = Date.FormatStyle.dateTime.weekday().month().day().hour().minute()
        f.timeZone = zone
        return d.formatted(f) + " " + zoneName
    }

    let episode: String
    var captions: [String] = []
    /// The approved time once there is one, else the proposed one.
    var when: Date?
    var why = ""
    var upcoming: [Upcoming] = []
    var posts: [String: String] = [:]
    var error: String?

    var id: String { episode }
    var isScheduled: Bool { posts["tiktok"] != nil && posts["instagram"] != nil }

    private static func json(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    static func date(_ s: Any?) -> Date? {
        guard let s = s as? String else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions.insert(.withFractionalSeconds)
        return f.date(from: s)
    }

    static func load(_ ws: Workspace, _ ep: String) -> PostPlan? {
        guard let o = json(ws.postURL(ep)) else { return nil }
        var p = PostPlan(episode: ep)
        p.captions = (o["captions"] as? [String] ?? []).filter { !$0.isEmpty }
        p.when = date((o["approved"] as? [String: Any])?["when"]) ?? date(o["when"])
        p.why = o["why"] as? String ?? ""
        p.upcoming = (o["upcoming"] as? [[String: Any]] ?? []).enumerated().map {
            Upcoming(id: $0, what: $1["what"] as? String ?? "?", when: date($1["when"]))
        }
        p.posts = (o["posts"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? String).flatMap { $0.isEmpty ? nil : $0 } }
        p.error = (o["error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return p.error == nil && p.captions.isEmpty ? nil : p
    }

    static func approve(_ ws: Workspace, _ ep: String, caption: String, when: Date) throws {
        var o = json(ws.postURL(ep)) ?? [:]
        let f = ISO8601DateFormatter()
        f.timeZone = zone
        o["approved"] = ["caption": caption, "when": f.string(from: when)]
        o["error"] = nil
        try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: ws.postURL(ep), options: .atomic)
    }
}

/// `02_work/<episode>/polish.json`: what Claude did, and what it couldn't.
struct PolishItem: Decodable, Identifiable {
    let text: String
    let done: Bool
    var id: String { text }

    static func load(_ url: URL) -> [PolishItem] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([PolishItem].self, from: $0) } ?? []
    }
}
