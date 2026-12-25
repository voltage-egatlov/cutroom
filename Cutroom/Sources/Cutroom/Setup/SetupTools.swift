import AppKit

/// The Tools, Claude, Try it and Posting steps: everything that runs a command (see 07_scripts/setup.sh).
extension SetupModel {
    static let toolRows: [(id: String, name: String, why: String)] = (ProjectFolder.selfContained ? [] : [
        ("brew", "Homebrew", "installs the rest"),
    ]) + [
        ("video", "Video tools", "cuts and renders (ffmpeg)"),
        ("speech", "Speech to text", "hears what you say, on this Mac (whisper)"),
        ("model", "Speech model", "488 MB, once"),
        ("eyes", "Face and object finder", "keeps words off your face"),
    ]

    var toolsReady: Bool { Self.toolRows.allSatisfy { tools[$0.id] == true } }

    private func script(_ args: String) -> String { "bash 07_scripts/setup.sh " + args }

    /// Runs one command with a stage and a progress bar. One at a time.
    private func work(_ name: String, _ command: String, stage: String = "", onLine: ((String) -> Void)? = nil,
                      done: @escaping (Bool) -> Void) {
        guard working == nil else { return }
        working = name; workStage = stage; workProgress = nil; workError = nil
        var last = ""
        workProcess = Shell.run(command, cwd: ws.root, onLine: { [weak self] line in
            if let p = ProgressLine.parse(line) {
                self?.workProgress = p.fraction
                self?.workStage = p.stage
            } else {
                last = line
                onLine?(line)
            }
        }, completion: { [weak self] code in
            guard let self else { return }
            let cancelled = self.workProcess == nil
            self.working = nil; self.workProcess = nil; self.workProgress = nil
            if code != 0, !cancelled { self.workError = last.isEmpty ? "That didn't work (exit \(code))." : last }
            done(code == 0)
        })
    }

    func cancelWork() {
        let p = workProcess
        workProcess = nil
        p?.terminate()
    }

    // MARK: Tools

    func checkTools() {
        Shell.run(script("check"), cwd: ws.root, onLine: { [weak self] line in
            let w = line.split(separator: " ")
            if w.count == 2 { self?.tools[String(w[0])] = w[1] == "ok" }
        })
        let music = (try? FileManager.default.contentsOfDirectory(atPath: ws.root.appendingPathComponent("06_assets/music").path)) ?? []
        hasMusic = music.contains { n in [".mp3", ".wav", ".m4a", ".aac", ".flac"].contains { n.lowercased().hasSuffix($0) } }
    }

    func installTools() {
        work("tools", script("install"), stage: "Starting…") { [self] _ in checkTools() }
    }

    func getMusic() {
        work("music", script("music"), stage: "Downloading free tracks…") { [self] _ in checkTools() }
    }

    // MARK: Claude

    func checkClaude() {
        Shell.run("command -v claude >/dev/null", cwd: ws.root, completion: { [weak self] code in self?.claudeInstalled = code == 0 })
    }

    func installClaude() {
        work("claude", script("claude"), stage: "Installing Claude Code…") { [self] _ in checkClaude() }
    }

    private struct TestReply: Decodable { let word: String }

    /// A real answer from Claude, about a file in this folder: the sign-in, the plan and the folder all work.
    func testClaude() {
        guard working == nil else { return }
        working = "test"; workStage = "Asking Claude…"; workError = nil
        let word = ["maple", "copper", "lantern", "harbor", "velvet"].randomElement()!
        let file = ws.styleDir.appendingPathComponent("claude-test.txt")
        do {
            try FileManager.default.createDirectory(at: ws.styleDir, withIntermediateDirectories: true)
            try word.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            working = nil; workError = "Can't write in the project folder: \(error.localizedDescription)"
            return
        }
        workProcess = ClaudeRunner.ask("Read style/claude-test.txt and answer with the one word in it. Nothing else.",
                                       schema: #"{"type":"object","properties":{"word":{"type":"string"}},"required":["word"]}"#,
                                       ws: ws, model: "haiku") { [weak self] (r: Result<TestReply, ClaudeRunner.AskError>) in
            try? FileManager.default.removeItem(at: file)
            guard let self else { return }
            let cancelled = self.workProcess == nil
            self.working = nil; self.workProcess = nil
            switch r {
            case .success(let a) where a.word.lowercased().contains(word): self.claudeTested = true
            case .success: self.workError = "Claude answered, but couldn't read the test file."
            case .failure(let e): if !cancelled { self.workError = e.text }
            }
        }
    }

    // MARK: Try it

    private var sampleEdit: URL { ws.workDir("_sample").appendingPathComponent("edit.json") }
    private var sampleMP4: URL { ws.reviewMP4("_sample") }

    /// What a test video depends on.
    private var lookKey: String {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return (try? e.encode(style)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    /// The look has changed since the test video was made.
    var sampleOld: Bool { sampleVideo != nil && sampleLook != nil && sampleLook != lookKey }

    func checkSample() {
        let fm = FileManager.default
        sampleCut = fm.fileExists(atPath: sampleEdit.path)
        if sampleCut, fm.fileExists(atPath: sampleMP4.path) { sampleVideo = sampleMP4 }
    }

    /// Clip → its first minute → what's said → Claude picks ten seconds → rendered in the draft look.
    func makeSample(_ clip: URL) {
        clipName = clip.lastPathComponent
        sampleCut = false; sampleVideo = nil
        work("sample", script("sample \(Shell.quote(clip.path))"), stage: "Copying the first minute…") { [self] ok in
            guard ok else { return }
            work("sample", "python3 07_scripts/pipeline/analyze.py style/sample/_sample --progress", stage: "Listening to the clip…") { [self] ok in
                if ok { cutSample() }
            }
        }
    }

    private struct Cut: Decodable {
        struct Piece: Codable { let src: String; let `in`: Double; let out: Double }
        let speech: [Piece]
    }

    func cutSample() {
        guard working == nil else { return }
        save()
        working = "sample"; workStage = "Claude is cutting…"; workProgress = nil; workError = nil
        let prompt = "Read 02_work/_sample/transcript.md, a transcript with in and out times in seconds, and style/draft/rules.md, how this person"
            + " wants their videos cut. Choose about ten seconds (8 to 15) that stand on their own as a small test video in that style:"
            + " the strongest line first, whole sentences, no false starts, nothing marked LOOKS AWAY. Return the pieces in order."
            + " src is the clip's name exactly as in its heading (\"clip\"). Use the transcript's own in and out times where you can,"
            + " and only cut in pauses."
        let schema = #"{"type":"object","properties":{"speech":{"type":"array","minItems":1,"items":{"type":"object","properties":{"src":{"type":"string"},"in":{"type":"number"},"out":{"type":"number"}},"required":["src","in","out"]}}},"required":["speech"]}"#
        workProcess = ClaudeRunner.ask(prompt, schema: schema, ws: ws) { [weak self] (r: Result<Cut, ClaudeRunner.AskError>) in
            guard let self else { return }
            let cancelled = self.workProcess == nil
            self.working = nil; self.workProcess = nil
            switch r {
            case .failure(let e): if !cancelled { self.workError = e.text }
            case .success(let cut):
                let pieces = cut.speech.filter { $0.src == "clip" && $0.in >= 0 && $0.out > $0.in + 0.2 }
                guard !pieces.isEmpty else { self.workError = "Claude found nothing to use. Try a clip with more talking."; return }
                do {
                    let speech = pieces.map { ["src": $0.src, "in": $0.in, "out": $0.out] as [String: Any] }
                    let d = try JSONSerialization.data(withJSONObject: ["speech": speech, "overlays": []], options: .prettyPrinted)
                    try d.write(to: self.sampleEdit, options: .atomic)
                } catch { self.workError = error.localizedDescription; return }
                self.sampleCut = true
                self.renderSample()
            }
        }
    }

    func renderSample() {
        save()
        let look = lookKey
        work("sample", "CUTROOM_STYLE=style/draft python3 07_scripts/pipeline/render.py 02_work/_sample/edit.json --no-qa --progress",
             stage: "Rendering…") { [self] ok in
            guard ok else { return }
            sampleLook = look
            sampleVideo = sampleMP4
            sampleRound += 1
        }
    }

    // MARK: Posting

    func checkPosting() {
        checkBuffer()
        checkStorage()
    }

    private func checkBuffer(then: (() -> Void)? = nil) {
        var out = ""
        Shell.run("claude mcp get buffer", cwd: ws.root, onLine: { out += $0 }) { [weak self] _ in
            self?.bufferReady = out.contains("Connected")
            then?()
        }
    }

    private func checkStorage() {
        var state = ""
        Shell.run(script("storage-check"), cwd: ws.root, onLine: { state = $0 }) { [weak self] _ in self?.storageReady = state == "ready" }
    }

    func connectBuffer() {
        // Claude Code only signs in to a connector from a terminal; `script` stands in for one.
        let cmd = "claude mcp get buffer >/dev/null 2>&1 || claude mcp add --transport http buffer https://mcp.buffer.com/mcp || exit 1; "
            + "exec script -q /dev/null claude mcp login buffer"
        work("buffer", cmd, stage: "Finish in your browser…") { [self] ok in
            checkBuffer { [self] in
                if bufferReady == true { workError = nil }
                else if ok { workError = "Buffer isn't connected yet. Try again." }
                else if workError != nil { workError = "The Buffer sign-in didn't finish. Try again." }
            }
        }
    }

    func setUpStorage() {
        work("storage", script("storage"), stage: "Starting…", onLine: { line in
            // Vercel prints its sign-in page instead of opening it.
            if let r = line.range(of: #"https://vercel\.com/oauth/device\?\S+"#, options: .regularExpression),
               let u = URL(string: String(line[r])) { NSWorkspace.shared.open(u) }
        }) { [self] _ in checkStorage() }
    }
}
