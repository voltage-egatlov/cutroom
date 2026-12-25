import Foundation

/// One row in the episode list.
struct EpisodeInfo: Identifiable, Hashable {
    var id: String { name }
    let name: String              // folder name, YYYY-MM-DD_item-slug
    var status: String            // filmed | edited | scheduled | posted (from the backlog when matched)
    var outfit: String?
    var item: String?             // backlog item name, when matched
    var postDate: String? = nil   // backlog "Posted" column when it holds a date

    /// The YYYY-MM-DD prefix, if the name has one.
    var date: String? {
        let p = name.prefix(10)
        return p.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil ? String(p) : nil
    }

    /// The part after the date: "green-carabiner".
    var slug: String {
        guard date != nil else { return name }
        return String(name.dropFirst(10).drop(while: { $0 == "_" || $0 == "-" }))
    }

    /// Backlog item name, or the slug made readable ("green-carabiner" → "Green carabiner").
    var title: String {
        if let item { return item }
        let s = slug.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

enum EpisodeScanner {
    static func isSkipped(_ name: String) -> Bool {
        name.hasPrefix(".") || name.hasPrefix("_") || name.lowercased().contains("unsorted")
    }

    /// Every episode folder in 02_work/ (and 01_raw/ folders not analysed yet), newest first,
    /// with status and outfit from the item backlog when the folder matches a row.
    static func scan(_ ws: Workspace) -> [EpisodeInfo] {
        let fm = FileManager.default
        var names = Set<String>()
        for dir in [ws.workRoot, ws.rawRoot] {
            let items = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            for n in items where !isSkipped(n) {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: dir.appendingPathComponent(n).path, isDirectory: &isDir), isDir.boolValue { names.insert(n) }
            }
        }
        let rows = Backlog.load(ws.backlog)
        return names.sorted(by: >).map { n in
            var info = EpisodeInfo(name: n, status: "filmed", outfit: nil, item: nil)
            if let row = Backlog.match(slug: info.slug, in: rows) {
                info.item = row.item
                switch row.status {
                case "edited", "scheduled", "posted": info.status = row.status
                default: info.status = "filmed"   // idea, notes, filmed
                }
                if !row.posted.isEmpty {
                    if row.postedIsDate { info.postDate = row.posted } else { info.outfit = row.posted }
                }
            } else {
                info.status = fm.fileExists(atPath: ws.reviewMP4(n).path) ? "edited" : "filmed"
            }
            return info
        }
    }
}
