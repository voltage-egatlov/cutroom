import AppKit
import Foundation
import Observation

@Observable
final class AppState {
    var ws = Workspace.saved
    var episodes: [EpisodeInfo] = []
    var selected: String? { didSet { if selected != oldValue { openSelected() } } }
    var session: EpisodeSession?
    var showImport = false
    /// The current background job (import/analyze, first cut, Polish, Schedule). One at a time.
    var job: Job?
    var showLog = false
    var showShortcuts = false
    /// Shown as an alert.
    var message: String?
    /// Claude's proposed post, waiting for approval.
    var postPlan: PostPlan?

    let connections = Connections()
    /// The setup wizard, while it's open (it takes the whole window).
    var setup: SetupModel?

    init() {
        refreshEpisodes()
        connections.checkClaude(ws)
        offerSetup()
    }

    func refreshEpisodes() {
        PostPlan.zone = VideoStyle.load(ws).zone
        episodes = EpisodeScanner.scan(ws)
    }

    func openSelected() {
        guard let n = selected else { session = nil; return }
        let s = EpisodeSession(name: n, ws: ws)
        s.isLocked = { [weak self] in self?.job.map { $0.running && $0.episode == n } ?? false }
        session = s
    }

    /// Starts a job unless one is already running. Returns nil when busy.
    func startJob(_ title: String, episode: String? = nil) -> Job? {
        if let j = job, j.running { return nil }
        let j = Job(title: title, episode: episode)
        job = j
        return j
    }

    func chooseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose the Cutroom project folder (the one with install.sh in it)"
        if panel.runModal() == .OK, let url = panel.url {
            UserDefaults.standard.set(url.path, forKey: Workspace.rootKey)
            ws = Workspace(root: url)
            selected = nil
            refreshEpisodes()
            setup?.stop()
            setup = nil
            offerSetup()
        }
    }
}
