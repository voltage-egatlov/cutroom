import Foundation
import Observation

/// The setup wizard. It works on a draft in `style/draft` and only replaces `style/style.json` and `rules.md` at the end
/// (the old ones go to `style/old`). Progress is saved, so closing the wizard loses nothing.
@Observable
final class SetupModel {
    enum Step: Int, CaseIterable, Codable {
        case tools, claude, videos, look, tune, sample, posting, rules
        var name: String {
            ["Tools", "Claude", "Your videos", "Your look", "Make it yours", "Try it", "Posting", "Your style"][rawValue]
        }
    }

    struct Answers: Codable, Equatable {
        var about = ""
        var screen = "Me, talking"
        var length = "30 seconds"
        var never: [String] = []
        var feel = ""
    }

    /// A look Claude suggested.
    struct Look: Codable, Equatable, Identifiable {
        var id: String { name }
        var name: String
        var why: String
        var sample: String
        var style: VideoStyle
        var pace: Int?
        /// The whole rules.md for this look, before the answers are added.
        var rules: String
    }

    struct Message: Codable, Equatable { var mine: Bool; var text: String }

    private struct Saved: Codable {
        var step: Step
        var seen: Int
        var answers: Answers
        var looks: [Look]
        var picked: String?
        var base: String
        var pace: Int?
        var added: [[String]]
        var removed: [String]
        var claudeTested: Bool
    }

    let ws: Workspace
    /// There was a finished style before this run.
    let hadStyle: Bool

    var step = Step.tools { didSet { seen = max(seen, step.rawValue); save() } }
    var seen = 0
    var answers = Answers() { didSet { if answers != oldValue { save() } } }

    // The look being made.
    var style = VideoStyle() { didSet { if style != oldValue { save() } } }
    var looks: [Look] = []
    var picked: String?
    /// 0 calm, 1 steady, 2 quick; nil = as the rules say.
    var pace: Int? {
        didSet {
            guard pace != oldValue else { return }
            // Chosen again after its rule was removed by hand.
            if let pace { removed.removeAll { StyleRules(text: $0).contains(Self.paces[pace]) } }
            save()
        }
    }
    /// rules.md as the look (or the user's own file) has it; the rest is applied on top, so answers can still change.
    @ObservationIgnored private var base = ""
    private var added: [[String]] = []        // [section, rule]
    private var removed: [String] = []
    var chat: [Message] = []

    // Claude at work on the look.
    var asking = false
    var askError: String?
    @ObservationIgnored var askProcess: Process?
    /// Pictures and frames of videos the user likes.
    var likes: [URL] = []

    // Tools, Claude, test cut, posting: see the extensions.
    var tools: [String: Bool] = [:]
    var working: String?
    var workStage = ""
    var workProgress: Double?
    var workError: String?
    @ObservationIgnored var workProcess: Process?
    var hasMusic = false
    var claudeInstalled: Bool?
    var claudeTested = false { didSet { save() } }
    var bufferReady: Bool?
    var storageReady: Bool?
    var clipName: String?
    var sampleCut = false
    var sampleVideo: URL?
    /// Bumps with every new test video, so the player loads it.
    var sampleRound = 0
    @ObservationIgnored var sampleLook: String?

    @ObservationIgnored private var loading = true

    init(ws: Workspace) {
        self.ws = ws
        let fm = FileManager.default
        hadStyle = fm.fileExists(atPath: ws.styleURL.path)
        VideoStyle.registerFonts(ws.fonts)
        let own = hadStyle ? ws.styleDir : ws.styleTemplate
        style = VideoStyle.read(own.appendingPathComponent("style.json")) ?? VideoStyle()
        base = (try? String(contentsOf: own.appendingPathComponent("rules.md"), encoding: .utf8)) ?? "# My style\n"
        if let d = try? Data(contentsOf: ws.setupURL), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            answers = s.answers; looks = s.looks; picked = s.picked; base = s.base; pace = s.pace
            added = s.added; removed = s.removed; claudeTested = s.claudeTested; seen = s.seen; step = s.step
            if let draft = VideoStyle.read(ws.draftDir.appendingPathComponent("style.json")) { style = draft }
        }
        likes = ((try? fm.contentsOfDirectory(at: likesDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") }
        loading = false
        checkSample()
        checkTools()
        checkClaude()
        checkPosting()
    }

    var likesDir: URL { ws.styleDir.appendingPathComponent("likes") }

    // MARK: Rules

    static let paces = ["Few, smooth cuts. Keep natural pauses.",
                        "Cut out long pauses, keep short ones.",
                        "Quick cuts. Trim every pause."]

    /// rules.md as it will be saved.
    var rules: StyleRules {
        var r = StyleRules(text: base)
        // A finished style already says all this, so the answers only count for a new look.
        if !hadStyle || picked != nil {
            if !answers.about.isEmpty { r.add("The videos: " + answers.about, to: "Feel") }
            if !answers.feel.isEmpty { r.add("They should feel: " + answers.feel, to: "Feel") }
            r.add("On screen most of the time: \(answers.screen.lowercased()).", to: "Story")
            if answers.length != "Depends" { r.add("Aim for \(answers.length).", to: "Story") }
            for n in answers.never { r.add("Never: \(n.lowercased()).", to: "Never") }
        }
        if let pace {
            for p in Self.paces { r.remove(p) }
            r.add(Self.paces[pace], to: "Cuts", first: true)
        }
        for x in removed { r.remove(x) }
        for a in added where a.count == 2 { r.add(a[1], to: a[0]) }
        return r
    }

    func addRule(_ text: String, to section: String = "Also") {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        removed.removeAll { StyleRules(text: "- " + $0).contains(t) }
        added.append([section, t])
        save()
    }

    func removeRule(_ line: String) {
        if let i = pace, StyleRules(text: line).contains(Self.paces[i]) { pace = nil }
        added.removeAll { StyleRules(text: "- " + $0[1]).contains(line) }
        removed.append(line)
        save()
    }

    /// Starts over from a look; what was changed by hand before belonged to the last one.
    func pick(_ look: Look) {
        guard picked != look.name else { return }
        let zone = style.timezone
        picked = look.name
        style = look.style
        style.timezone = zone
        base = look.rules
        pace = look.pace
        added = []; removed = []
        chat = []
        save()
    }

    // MARK: Saving

    func save() {
        guard !loading else { return }
        let s = Saved(step: step, seen: seen, answers: answers, looks: looks, picked: picked, base: base, pace: pace,
                      added: added, removed: removed, claudeTested: claudeTested)
        do {
            try FileManager.default.createDirectory(at: ws.draftDir, withIntermediateDirectories: true)
            try JSONEncoder().encode(s).write(to: ws.setupURL, options: .atomic)
            try style.write(ws.draftDir.appendingPathComponent("style.json"))
            try rules.text.write(to: ws.draftDir.appendingPathComponent("rules.md"), atomically: true, encoding: .utf8)
        } catch { askError = "Couldn't save: \(error.localizedDescription)" }
    }

    /// Makes the draft the style of every video from now on.
    func finish() throws {
        save()
        let fm = FileManager.default
        if hadStyle {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd_HHmmss"
            let old = ws.styleDir.appendingPathComponent("old/\(f.string(from: Date()))")
            try fm.createDirectory(at: old, withIntermediateDirectories: true)
            for u in [ws.styleURL, ws.rulesURL] where fm.fileExists(atPath: u.path) {
                try fm.copyItem(at: u, to: old.appendingPathComponent(u.lastPathComponent))
            }
        }
        if picked != nil, let n = picked { style.name = n } else if !hadStyle { style.name = "My style" }
        try style.write(ws.styleURL)
        try rules.text.write(to: ws.rulesURL, atomically: true, encoding: .utf8)
        try? fm.removeItem(at: ws.setupURL)
        try? fm.removeItem(at: ws.draftDir)
        stop()
        loading = true          // nothing may write the draft again
    }

    /// Something in the draft differs from the saved style.
    var changed: Bool {
        !hadStyle || style != VideoStyle.read(ws.styleURL) || rules.text != (try? String(contentsOf: ws.rulesURL, encoding: .utf8))
    }

    /// Forgets the draft; the saved style stays.
    func discard() {
        stop()
        loading = true
        try? FileManager.default.removeItem(at: ws.setupURL)
        try? FileManager.default.removeItem(at: ws.draftDir)
    }

    func stop() {
        askProcess?.terminate()
        workProcess?.terminate()
    }

    // MARK: Moving on

    /// Why Continue is off, or nil.
    var blocked: String? {
        switch step {
        case .tools: return toolsReady ? nil : "Install the missing tools first."
        case .claude: return claudeTested ? nil : "Run the test to go on."
        default: return nil
        }
    }

    func next() { if let s = Step(rawValue: step.rawValue + 1) { step = s } }
    func back() { if let s = Step(rawValue: step.rawValue - 1) { step = s } }
}

extension AppState {
    /// Opens setup by itself when this folder has no style yet.
    func offerSetup() {
        if ws.isProject, !FileManager.default.fileExists(atPath: ws.styleURL.path) { startSetup() }
    }

    func startSetup() {
        guard setup == nil else { return }
        guard ws.isProject else {
            message = "This folder isn't a Cutroom project. Choose the folder you got from GitHub (the one with install.sh in it)."
            return
        }
        setup = SetupModel(ws: ws)
    }

    func closeSetup() {
        if let s = setup, s.hadStyle, !s.changed { s.discard() } else { setup?.stop() }
        setup = nil
        connections.checkClaude(ws)
        refreshEpisodes()
        session?.reload()
    }

    func finishSetup() {
        guard let s = setup else { return }
        do { try s.finish() } catch { message = "Couldn't save your style: \(error.localizedDescription)"; return }
        closeSetup()
        if episodes.isEmpty { showImport = true }
    }
}
