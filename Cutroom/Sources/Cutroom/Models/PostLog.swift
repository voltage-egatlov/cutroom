import Foundation

/// `08_published/log.csv`: one row per post. A row waiting to go out has "scheduled <date> <time> <zone>; buffer <id>" in its notes.
enum PostLog {
    private static let scheduled = #"scheduled \d{4}-\d{2}-\d{2} \d{1,2}:\d{2} [A-Z][A-Za-z0-9+:-]*"#

    /// Buffer ids of the posts still marked scheduled.
    static func pending(_ csv: String) -> [String] {
        csv.split(whereSeparator: \.isNewline).compactMap { isPending(String($0)) ? bufferID(String($0)) : nil }
    }

    private static func isPending(_ line: String) -> Bool { line.range(of: scheduled, options: .regularExpression) != nil }

    private static func bufferID(_ line: String) -> String? {
        line.range(of: #"buffer [0-9a-f]{24}"#, options: .regularExpression).map { String(line[$0].dropFirst(7)) }
    }

    /// Fills in the sent time and link of posts that went out. Every other line stays exactly as it is.
    static func apply(_ posts: [Connections.Post], to csv: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = PostPlan.zone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return csv.mapLines { line in
            guard isPending(line), let id = bufferID(line),
                  let p = posts.first(where: { $0.id == id }), p.status.lowercased() == "sent", let sent = PostPlan.date(p.time) else { return line }
            var c = fields(line)
            guard c.count > 7 else { return line }
            if c[7].isEmpty, let link = p.link, var u = URLComponents(string: link), u.scheme == "https",
               ["tiktok.com", "www.tiktok.com", "instagram.com", "www.instagram.com"].contains(u.host ?? "") {
                u.query = nil                       // tracking
                c[7] = u.string ?? ""
            }
            for i in c.indices where isPending(c[i]) {
                c[i] = c[i].replacingOccurrences(of: scheduled, with: "sent \(f.string(from: sent)) \(PostPlan.zoneName)", options: .regularExpression)
            }
            return c.map(quoted).joined(separator: ",")
        }
    }

    /// Items whose logged posts have all gone out.
    static func finished(_ csv: String) -> [String] {
        var open = Set<String>(), items: [String] = []
        for line in csv.split(whereSeparator: \.isNewline).map(String.init) where bufferID(line) != nil {
            let c = fields(line)
            guard c.count > 2, !c[2].isEmpty else { continue }
            if isPending(line) { open.insert(c[2]) }
            if !items.contains(c[2]) { items.append(c[2]) }
        }
        return items.filter { !open.contains($0) }
    }

    /// Writes what Buffer says into the log and the backlog. Returns the items newly marked posted.
    static func update(_ ws: Workspace, _ posts: [Connections.Post]) throws -> [String] {
        let old = try String(contentsOf: ws.postLog, encoding: .utf8)
        let csv = apply(posts, to: old)
        if csv != old { try csv.write(to: ws.postLog, atomically: true, encoding: .utf8) }
        let before = try String(contentsOf: ws.backlog, encoding: .utf8)
        let (text, marked) = Backlog.markPosted(finished(csv), in: before)
        if text != before { try text.write(to: ws.backlog, atomically: true, encoding: .utf8) }
        return marked
    }

    static func fields(_ line: String) -> [String] {
        var out = [""], inside = false
        for ch in line {
            if ch == "\"" {
                // A doubled quote inside quotes is a quote: closing and reopening adds it back.
                if !inside, out[out.count - 1].isEmpty == false { out[out.count - 1].append(ch) }
                inside.toggle()
            } else if ch == ",", !inside { out.append("") } else { out[out.count - 1].append(ch) }
        }
        return out
    }

    private static func quoted(_ s: String) -> String {
        s.contains(where: { $0 == "," || $0 == "\"" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }
}

extension String {
    /// Changes the text line by line and keeps every line ending as it is (log.csv has Windows ones).
    func mapLines(_ change: (String) -> String) -> String {
        var out = "", line = ""
        for ch in self {
            if ch.isNewline { out += change(line); out.append(ch); line = "" } else { line.append(ch) }
        }
        return line.isEmpty ? out : out + change(line)
    }
}
