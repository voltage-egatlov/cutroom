import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// State for the Import sheet. Shared so a drop on the sidebar can hand URLs to the sheet before it opens,
/// and so an analysis keeps reporting into the same place if the sheet is closed meanwhile.
@Observable
final class ImportModel {
    static let shared = ImportModel()
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    enum Phase: Equatable { case idle, copying, analyzing, failed }

    /// Dropped / picked folders and files, as given.
    var sources: [URL] = []
    /// Video files found in `sources` (folders searched recursively), in order.
    var clips: [URL] = []
    var date = Date()
    var slug = ""
    var phase: Phase = .idle
    var copyProgress: Double = 0
    var copyStage = ""
    var error: String?
    var failLog: [String] = []
    /// Set once the clips are in 01_raw; a failed analysis can then be retried without copying again.
    var copiedEpisode: String?

    var busy: Bool { phase == .copying || phase == .analyzing }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var episode: String { copiedEpisode ?? "\(Self.dayFormat.string(from: date))_\(Self.slugify(slug))" }

    static func slugify(_ s: String) -> String {
        let cleaned = s.lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
        var out = ""
        for ch in cleaned {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch) } else if !out.hasSuffix("-") { out.append("-") }
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    static func isVideo(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }

    func reset() {
        guard !busy else { return }
        sources = []; clips = []; slug = ""; date = Date()
        phase = .idle; copyProgress = 0; copyStage = ""; error = nil; failLog = []; copiedEpisode = nil
    }

    /// Adds dropped or picked URLs. A folder named like `2026-12-09_green-carabiner` pre-fills the name.
    func add(_ urls: [URL]) {
        guard !busy, copiedEpisode == nil else { return }
        let fm = FileManager.default
        for u in urls where !sources.contains(u) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                sources.append(u)
                let found = (fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?
                    .compactMap { $0 as? URL } ?? [])
                    .filter(Self.isVideo)
                    .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                for c in found where !clips.contains(c) { clips.append(c) }
                if slug.isEmpty { prefill(from: u.lastPathComponent) }
            } else if Self.isVideo(u) {
                sources.append(u)
                if !clips.contains(u) { clips.append(u) }
            }
        }
        error = nil
    }

    private func prefill(from folder: String) {
        var name = folder
        if name.range(of: #"^\d{4}-\d{2}-\d{2}[_-]"#, options: .regularExpression) != nil {
            if let d = Self.dayFormat.date(from: String(name.prefix(10))) { date = d }
            name = String(name.dropFirst(11))
        }
        slug = Self.slugify(name)
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.movie, .folder]
        panel.message = "Choose a folder of clips or the clip files (.mov, .mp4, .m4v)"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    /// Why Import can't run yet, or nil.
    func problem(_ ws: Workspace) -> String? {
        if copiedEpisode != nil { return nil }
        if clips.isEmpty { return "Add a folder or clip files." }
        if Self.slugify(slug).isEmpty { return "Name the item." }
        if FileManager.default.fileExists(atPath: ws.rawDir(episode).path) { return "01_raw/\(episode) already exists." }
        return nil
    }

    /// Copies the clips into 01_raw/<episode>/ (originals untouched), then runs analyze.py on it.
    func start(_ app: AppState) {
        guard !busy, problem(app.ws) == nil else { return }
        error = nil; failLog = []
        if copiedEpisode != nil { analyze(app); return }
        let ep = episode
        let dest = app.ws.rawDir(ep)
        let files = clips
        phase = .copying; copyProgress = 0; copyStage = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let sizes = files.map { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 0 }
            let total = max(1, sizes.reduce(0, +))
            var done = 0
            var used = Set<String>()
            do {
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                for (i, src) in files.enumerated() {
                    let name = Self.uniqueName(src.lastPathComponent, used: &used)
                    DispatchQueue.main.async { self.copyStage = "Copying \(i + 1) of \(files.count): \(name)" }
                    try fm.copyItem(at: src, to: dest.appendingPathComponent(name))
                    done += sizes[i]
                    let frac = Double(done) / Double(total)
                    DispatchQueue.main.async { self.copyProgress = frac }
                }
                DispatchQueue.main.async {
                    self.copiedEpisode = ep
                    self.analyze(app)
                }
            } catch {
                // Only the folder this import just created is removed, so the import can be retried.
                try? fm.removeItem(at: dest)
                DispatchQueue.main.async {
                    self.phase = .failed
                    self.error = "Copy failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private static func uniqueName(_ name: String, used: inout Set<String>) -> String {
        var candidate = name
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while used.contains(candidate.lowercased()) {
            candidate = "\(base)-\(n).\(ext)"; n += 1
        }
        used.insert(candidate.lowercased())
        return candidate
    }

    private func analyze(_ app: AppState) {
        let ep = episode
        guard let job = app.startJob("Import \(ep)") else {
            phase = .failed
            error = "Another job is running. Wait for it to finish, then retry."
            return
        }
        phase = .analyzing
        job.stage = "Analysing clips"
        job.progress = nil
        let cmd = "python3 07_scripts/pipeline/analyze.py \(Shell.quote("01_raw/\(ep)")) --progress"
        Shell.run(cmd, cwd: app.ws.root, job: job, onLine: { line in
            if let p = ProgressLine.parse(line) {
                job.progress = p.fraction
                job.stage = p.stage
            }
        }, completion: { code in
            job.finish(code: code)
            if code == 0 {
                self.phase = .idle
                self.copiedEpisode = nil
                self.reset()
                app.refreshEpisodes()
                app.selected = ep
                app.showImport = false
                if let s = app.session, !s.hasEdit { EpisodePipeline(app: app, session: s).firstCut() }
            } else {
                self.phase = .failed
                self.error = "Analysis failed (exit \(code)). The clips are in 01_raw/\(ep); fix the problem and retry."
                self.failLog = Array(job.log.suffix(15))
            }
        })
    }
}
