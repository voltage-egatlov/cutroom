import Foundation

/// The app's Claude flows for one episode: first cut → (user edits) → Polish (Claude → render → QA fix rounds)
/// → (user reviews) → Schedule (Claude proposes a caption and time → user approves → Claude schedules in Buffer).
/// Each runs as one `Job`; any failing step stops the chain, marks the job failed and opens the log drawer.
final class EpisodePipeline {
    static let maxFixRounds = 2

    let app: AppState
    let session: EpisodeSession
    private var job: Job!

    init(app: AppState, session: EpisodeSession) {
        self.app = app
        self.session = session
    }

    private var ep: String { session.name }
    private var ws: Workspace { session.ws }

    private func tell(_ message: String) { app.message = message }

    // MARK: First cut

    /// Runs by itself after an import; the empty player offers it for older episodes without a cut.
    func firstCut() {
        guard let j = app.startJob("First cut: \(ep)", episode: ep) else { return }
        job = j
        job.stage = "Claude: making the first cut…"
        ClaudeRunner.run(prompt: ClaudeRunner.draftPrompt(ep), ws: ws, job: job) { [self] code in
            guard code == 0 else { return fail(code) }
            session.reload()
            done()
        }
    }

    // MARK: Polish

    /// Claude fills in the lanes' requests and finishes the edit, then the app renders and checks it.
    /// `instructions` are saved to notes.md first. The caller's button is off while a job runs.
    func polish(instructions: String) {
        session.editingOverlay = nil         // saves a description or caption still being typed
        session.editingCaption = nil
        if FileManager.default.fileExists(atPath: ws.busyURL(ep).path) {
            return tell("A render is already running for \(ep). Wait for it to finish, then try again.")
        }
        guard app.job?.running != true else { return }
        let text = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, !saveNote(text) { return }
        guard let j = app.startJob("Polish: \(ep)", episode: ep) else { return }
        job = j
        job.stage = "Claude: polishing…"
        try? FileManager.default.removeItem(at: ws.polishURL(ep))     // last polish's checklist
        let new = ReviewState.hasUnusedNotes(ws, ep)
        claude(ClaudeRunner.polishPrompt(ep, hasNewNotes: new, since: ReviewState.lastRender(ws, ep)), round: 0)
    }

    /// One Claude pass over edit.json, then a render. Whatever Claude added or filled in gets its check mark.
    private func claude(_ prompt: String, round: Int) {
        let before = EditDocument.overlayList(ws.editURL(ep))
        let captions = (try? EditDocument.load(ws.editURL(ep), analysis: nil))?.captions
        ClaudeRunner.run(prompt: prompt, ws: ws, job: job) { [self] code in
            guard code == 0 else { return fail(code) }
            // Polish always ends by writing its checklist. Without it, rendering would pass off the old cut as polished.
            guard FileManager.default.fileExists(atPath: ws.polishURL(ep).path) else {
                tell("Claude stopped without saving its work, so nothing was rendered. The log says why.")
                return fail(1)
            }
            do {
                if let captions, try EditDocument.keepCaptions(ws.editURL(ep), captions) {
                    job.append("Put your own caption changes back the way you left them.")
                }
                try EditDocument.markClaudeWork(ws.editURL(ep), before: before)
            } catch {
                job.append("Could not mark Claude's work: \(error.localizedDescription)")
            }
            session.reload()
            render(round: round)
        }
    }

    private func render(round: Int) {
        job.stage = "Rendering…"
        job.progress = 0
        var busy = false
        let rendered = ReviewState.fingerprint(ws.editURL(ep))
        let rel = "02_work/\(ep)/edit.json"
        let cmd = "python3 07_scripts/pipeline/render.py \(Shell.quote(rel)) --progress"
        job.append("$ \(cmd)")
        Shell.run(cmd, cwd: ws.root, job: job, onLine: { [self] line in
            if line.hasPrefix("BUSY:") { busy = true }
            if let p = ProgressLine.parse(line) {
                job.progress = p.fraction
                job.stage = "Rendering: \(p.stage)"
            }
        }, completion: { [self] code in
            if busy || code == 3 {
                tell("A render is already running for \(ep). Wait for it to finish, then try again.")
                return fail(code == 0 ? 3 : code)
            }
            guard code == 0 else { return fail(code) }
            let warns = qaWarnings()
            if warns.isEmpty || round >= Self.maxFixRounds {
                if !warns.isEmpty { job.append("QA still has \(warns.count) warning(s) after \(round) fix rounds.") }
                ReviewState.recordRender(ws, ep, fingerprint: rendered)
                session.reload()
                done()
            } else {
                job.stage = "Claude: fixing QA warnings (round \(round + 1))"
                job.progress = nil
                job.append("QA: \(warns.count) warning(s), asking Claude to fix them (round \(round + 1)).")
                claude(ClaudeRunner.fixQAPrompt(ep, round: round + 1), round: round + 1)
            }
        })
    }

    private func qaWarnings() -> [String] {
        let url = ws.renderDir(ep).appendingPathComponent("qa.txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).map(String.init).filter { $0.hasPrefix("WARN ") }
    }

    /// Appends the instructions to notes.md, newest last.
    private func saveNote(_ text: String) -> Bool {
        let url = ws.notesURL(ep)
        let f = DateFormatter()
        f.dateFormat = ClaudeRunner.noteDate
        var body = (try? String(contentsOf: url, encoding: .utf8)) ?? "# Notes — \(ep)\n"
        if !body.hasSuffix("\n") { body += "\n" }
        body += "\n## \(f.string(from: Date()))\n\(text)\n"
        do { try body.write(to: url, atomically: true, encoding: .utf8) } catch {
            tell("Could not save the instructions: \(error.localizedDescription)")
            return false
        }
        return true
    }

    // MARK: Schedule

    /// Step 1: Claude looks at the posts around it and proposes captions and a time. Nothing is uploaded or posted.
    func planPost() {
        guard let j = app.startJob("Schedule: \(ep)", episode: ep) else { return }
        job = j
        job.stage = "Claude: choosing a caption and time…"
        // An old proposal must not pass for a new one; keep the file if something was already posted from it.
        if PostPlan.load(ws, ep)?.posts.isEmpty != false { try? FileManager.default.removeItem(at: ws.postURL(ep)) }
        ClaudeRunner.run(prompt: ClaudeRunner.planPostPrompt(ep), ws: ws, job: job, tools: ClaudeRunner.planTools,
                         blocked: ClaudeRunner.bufferWrites) { [self] code in
            guard code == 0 else { return fail(code) }
            guard let plan = PostPlan.load(ws, ep) else {
                tell("Claude didn't come back with a caption and time. The log has the details.")
                return fail(1)
            }
            if let e = plan.error { tell(e); return fail(1) }
            done()
            app.postPlan = plan
        }
    }

    /// Step 2: schedules exactly the caption and time the user approved.
    func schedule(_ plan: PostPlan, caption: String, when: Date) {
        session.refreshReviewState()
        guard session.reviewState == .ready else {
            return tell("The cut changed since it was rendered. Polish it again before scheduling.")
        }
        do { try PostPlan.approve(ws, ep, caption: caption, when: when) } catch {
            return tell("Could not save the approved caption: \(error.localizedDescription)")
        }
        guard let j = app.startJob("Schedule: \(ep)", episode: ep) else {
            return tell("Another job is running. Wait for it to finish, then press Schedule again.")
        }
        job = j
        job.stage = "Claude: scheduling in Buffer…"
        ClaudeRunner.run(prompt: ClaudeRunner.schedulePrompt(ep), ws: ws, job: job,
                         tools: ClaudeRunner.allowedTools + ",mcp__buffer") { [self] code in
            session.refreshReviewState()
            app.refreshEpisodes()
            guard code == 0 else { return fail(code) }
            guard PostPlan.load(ws, ep)?.isScheduled == true else {
                tell(PostPlan.load(ws, ep)?.error ?? "Claude didn't confirm both posts. Check Buffer before trying again.")
                return fail(1)
            }
            done()
        }
    }

    // MARK: End states

    private func done() {
        job.stage = "Done"
        job.finish(code: 0)
    }

    private func fail(_ code: Int32) {
        job.append("Step failed (exit \(code)).")
        job.stage = "Failed"
        job.finish(code: code == 0 ? 1 : code)
        app.showLog = true
    }
}
