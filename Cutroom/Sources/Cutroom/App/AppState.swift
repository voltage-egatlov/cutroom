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
    /// How to sign in to Claude Code, or give an API key.
    var showSignIn = false
    /// Shown as an alert.
    var message: String?
    /// Claude's proposed post, waiting for approval.
    var postPlan: PostPlan?

    let connections = Connections()
    /// The setup wizard, while it's open (it takes the whole window).
    var setup: SetupModel?

    /// A downloaded app that hasn't been given a folder yet (or whose folder is gone).
    var needsFolder = false

    init() {
        if ProjectFolder.selfContained {
            guard UserDefaults.standard.string(forKey: Workspace.rootKey) != nil, FileManager.default.fileExists(atPath: ws.root.path) else {
                needsFolder = true
                return
            }
            do { try ProjectFolder.update(ws.root) } catch { message = "Couldn't update the project folder: \(error.localizedDescription)" }
        }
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

    static func pickFolder(_ message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }

    func chooseRoot() {
        guard let u = Self.pickFolder(ProjectFolder.selfContained ? "Choose your project folder, or a place for a new one"
                                                                  : "Choose the Cutroom project folder (the one with install.sh in it)") else { return }
        open(ProjectFolder.selfContained ? ProjectFolder.place(for: u) : u)
    }

    /// Makes `root` the project folder, filling it in when it's new.
    func open(_ root: URL) {
        do { try ProjectFolder.update(root) } catch {
            message = "Couldn't set up that folder: \(error.localizedDescription)"
            return
        }
        UserDefaults.standard.set(root.path, forKey: Workspace.rootKey)
        needsFolder = false
        ws = Workspace(root: root)
        selected = nil
        refreshEpisodes()
        connections.checkClaude(ws)
        setup?.stop()
        setup = nil
        offerSetup()
    }
}
