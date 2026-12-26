import Foundation

/// Runs headless Claude Code (`claude -p … --output-format stream-json`) in the project folder and
/// writes its text and tool calls into the job log.
enum ClaudeRunner {
    static let allowedTools = "Bash,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch,Skill"
    /// The user's own hooks ask before edits on main and for logbook check-ins; nobody can answer in a background run,
    /// so they refused every write. Off for Cutroom's runs only (agreed 2026-12-25).
    static let settings = #"{"disableAllHooks":true}"#
    /// Proposing a post only reads and writes post.json: no shell, so nothing can be uploaded.
    static let planTools = "Read,Write,Glob,Grep,Skill,"
        + ["get_account", "list_channels", "get_channel", "list_posts", "get_post"].map { "mcp__buffer__" + $0 }.joined(separator: ",")
    static let bufferWrites = ["create_post", "update_post", "edit_post", "delete_post", "create_idea", "execute_mutation"]
        .map { "mcp__buffer__" + $0 }.joined(separator: ",")

    /// Calls `completion` on the main thread with the exit code (non-zero if Claude reported an error).
    static func run(prompt: String, ws: Workspace, job: Job, tools: String = allowedTools, blocked: String = "",
                    completion: @escaping (Int32) -> Void) {
        var cmd = "claude -p \(Shell.quote(prompt)) --output-format stream-json --verbose --allowedTools \(Shell.quote(tools)) --settings \(Shell.quote(settings))"
        if !blocked.isEmpty { cmd += " --disallowedTools \(Shell.quote(blocked))" }
        job.append("$ claude -p \"\(prompt.prefix(80))…\"")
        var reportedError = false
        // job: nil so the raw JSON stays out of the log; the parsed lines go in instead.
        let p = Shell.run(cmd, cwd: ws.root, onLine: { line in
            let parsed = StreamJSON.parse(line)
            for l in parsed.lines { job.append(l) }
            if parsed.isResult && parsed.isError { reportedError = true }
        }, completion: { code in
            completion(code == 0 && reportedError ? 1 : code)
        })
        job.process = p
    }

    struct AskError: Error { let text: String }

    /// One question with an answer in a fixed shape. Claude can look at files but not change anything.
    /// Returns the process so it can be cancelled; `done` is always called, on the main thread.
    @discardableResult
    static func ask<T: Decodable>(_ prompt: String, schema: String, ws: Workspace, model: String = "sonnet",
                                  done: @escaping (Result<T, AskError>) -> Void) -> Process {
        let cmd = "claude -p \(Shell.quote(prompt)) --model \(model) --output-format json --json-schema \(Shell.quote(schema))"
            + " --allowedTools Read --disallowedTools Bash,Write,Edit,WebFetch,WebSearch --strict-mcp-config"
            + " --settings \(Shell.quote(settings))"
        var answer: T?
        var problem: String?
        return Shell.run(cmd, cwd: ws.root, onLine: { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                if !line.hasPrefix("{") { problem = line }
                return
            }
            if o["is_error"] as? Bool == true { problem = o["result"] as? String ?? problem; return }
            guard let s = o["structured_output"], let d = try? JSONSerialization.data(withJSONObject: s) else { return }
            answer = try? JSONDecoder().decode(T.self, from: d)
        }, completion: { code in
            if code == 0, let answer { return done(.success(answer)) }
            done(.failure(.init(text: code == 127 ? "Claude Code isn't installed." : problem ?? "Claude didn't answer. Try again.")))
        })
    }

    private static func skillRef(_ ep: String) -> String {
        "Use the make-video skill (.claude/skills/make-video/SKILL.md, section 'Cutroom app modes'). "
        + "Work in the project folder you are in. Episode: \(ep) (raw clips in 01_raw/\(ep), "
        + "analysis in 02_work/\(ep)/analysis.json)."
        + " This is an automated run from the Cutroom app, not a coding session: skip the agent logbook,"
        + " .claude/session-state.md, the punchlist and git, and don't ask questions."
    }

    static func draftPrompt(_ ep: String) -> String {
        "draft speech only: \(ep). " + skillRef(ep)
        + " Write only 02_work/\(ep)/edit.json (replace it if it exists): the speech pieces in story order, no overlays, pictures, captions or music yet."
        + " Do not touch any other file. Do not render. Do not post."
    }

    /// How the sections of notes.md are dated.
    static let noteDate = "yyyy-MM-dd HH:mm"

    /// `since` = the last finished render; notes from then on are new.
    static func polishPrompt(_ ep: String, hasNewNotes: Bool, since: Date?) -> String {
        let f = DateFormatter()
        f.dateFormat = noteDate
        let which = since.map { "the ## sections of 02_work/\(ep)/notes.md dated \(f.string(from: $0)) or later" }
            ?? "all the ## sections of 02_work/\(ep)/notes.md"
        return "polish: \(ep). " + skillRef(ep)
        + " The speech cut in 02_work/\(ep)/edit.json was made by hand: keep its speech pieces and their order"
        + " unless the new instructions ask otherwise. Fill in every overlay that has \"want\" but no broll or image, following"
        + " its note. Overlays marked \"mine\": true were placed by hand: keep their time, clip and picture. Then add what's still"
        + " missing: b-roll cutaways, internet pictures (save them in 02_work/\(ep)/img/ with SOURCES.md),"
        + " the object's sound, captions, caption accent colour, cover and music, all written into 02_work/\(ep)/edit.json."
        + " Never change \"captions\" in edit.json: those are the user's own caption changes. Proofread the other captions as the skill describes and correct misheard words with \"fix\"."
        + (hasNewNotes
           ? " The user's new instructions are \(which): apply them. Any earlier sections were handled before; don't undo them."
           : " There are no new instructions. If 02_work/\(ep)/notes.md exists, its sections were handled before; don't undo them.")
        + " Last, write 02_work/\(ep)/polish.json, the checklist the user sees (see the skill)."
        + " Do not render: the app renders and checks QA afterwards. Do not post."
    }

    static func planPostPrompt(_ ep: String) -> String {
        "plan post: \(ep). " + skillRef(ep)
        + " The finished video is 04_review/\(ep)_edit.mp4. Propose a caption and a time by writing 02_work/\(ep)/post.json"
        + " as the skill describes. Do not upload, post, schedule or change anything else: the user approves first."
    }

    static func schedulePrompt(_ ep: String) -> String {
        "schedule post: \(ep). " + skillRef(ep)
        + " The user approved the video 04_review/\(ep)_edit.mp4 and, in the app, the exact caption and time under \"approved\" in"
        + " 02_work/\(ep)/post.json. Schedule it in Buffer with that caption word for word at that time,"
        + " as the skill describes. Do not re-render or change the edit."
    }

    static func fixQAPrompt(_ ep: String, round: Int) -> String {
        "fix qa: \(ep). " + skillRef(ep)
        + " The last render's QA report is 02_work/\(ep)/render_edit/qa.txt (fix round \(round))."
        + " Fix every WARN line by editing 02_work/\(ep)/edit.json (and pictures in 02_work/\(ep)/img/ if needed)."
        + " Keep the speech cut as it is unless a warning is about it, and the same for overlays marked \"mine\": true. Never change \"captions\" in edit.json. Do not render: the app renders again afterwards. Do not post."
    }
}
