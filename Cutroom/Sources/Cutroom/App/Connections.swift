import Foundation
import Observation

/// The Claude sign-in and the Buffer connection that Polish and Schedule depend on, for the sidebar and setup.
@Observable
final class Connections {
    enum Claude: Equatable { case unknown, signedOut, signedIn(until: Date?) }

    // Saved, so they show as soon as the app opens; the sign-in is then checked again.
    var claude = Claude.unknown { didSet { save() } }
    /// One line about the last Buffer check.
    var buffer: String? { didSet { save() } }
    var bufferFailed = false { didSet { save() } }
    /// The first check since launch is done.
    var checkedClaude = false
    var checking = false
    /// Claude is paid for with an API key, not a plan.
    var usesKey = false
    /// What to type in Terminal to sign in to Claude Code.
    var signInCommand = "claude auth login"

    private struct Saved: Codable {
        var signedIn: Bool?
        var until: Date?
        var buffer: String?
        var bufferFailed: Bool
    }
    private static let key = "connections"

    init() {
        guard let d = UserDefaults.standard.data(forKey: Self.key), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        claude = s.signedIn.map { $0 ? .signedIn(until: s.until) : .signedOut } ?? .unknown
        if case .signedIn(let end?) = claude, end.addingTimeInterval(3 * 86400) < Date() { claude = .signedOut }
        buffer = s.buffer
        bufferFailed = s.bufferFailed
    }

    private func save() {
        var s = Saved(buffer: buffer, bufferFailed: bufferFailed)
        switch claude {
        case .unknown: break
        case .signedOut: s.signedIn = false
        case .signedIn(let d): s.signedIn = true; s.until = d
        }
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    /// Sign-in help is only offered when it's needed.
    var needsLogin: Bool { claude == .signedOut || (claude == .unknown && checkedClaude) }

    /// The sign-in ends within a week.
    var endsSoon: Bool {
        if case .signedIn(let d?) = claude { return d.timeIntervalSinceNow < 7 * 86400 }
        return false
    }

    var claudeLine: String {
        switch claude {
        case .unknown: return checkedClaude ? "Claude: couldn't check the sign-in" : "Claude: not checked yet"
        case .signedOut: return "Claude: signed out"
        case .signedIn(let d):
            if usesKey { return "Claude: using your API key" }
            guard let d else { return "Claude: signed in" }
            if endsSoon { return "Claude: sign in again by \(d.formatted(.dateTime.month().day()))" }
            return "Claude: signed in until \(d.formatted(.dateTime.month().day()))"
        }
    }

    // MARK: Claude

    /// Asks Claude Code whether it's signed in. Local and free.
    func checkClaude(_ ws: Workspace, then: ((Bool) -> Void)? = nil) {
        var out = ""
        Shell.run("claude auth status --json", cwd: ws.root, onLine: { out += $0 + "\n" }, completion: { [self] _ in
            let now = Self.parseStatus(out)
            usesKey = out.contains(#""authMethod": "api_key""#)
            if now != .unknown { claude = now }          // no answer: keep what was known
            checkedClaude = true
            if case .signedIn = now { then?(true) } else { then?(false) }
        })
    }

    static func parseStatus(_ out: String) -> Claude {
        // A profile script may print something first.
        guard let i = out.firstIndex(of: "{"),
              let o = try? JSONSerialization.jsonObject(with: Data(out[i...].utf8)) as? [String: Any],
              let on = o["loggedIn"] as? Bool else { return .unknown }
        // Claude Code says the sign-in ends somewhere in the three days before this date: go by the earliest.
        return on ? .signedIn(until: PostPlan.date(o["loginExpiresAt"])?.addingTimeInterval(-3 * 86400)) : .signedOut
    }

    /// Its own installer puts Claude Code where Terminal may not find it by name.
    func findClaude(_ ws: Workspace) {
        var path = ""
        Shell.run("command -v claude", cwd: ws.root, onLine: { path = $0 }, completion: { [self] _ in
            let own = path == NSHomeDirectory() + "/.local/bin/claude"
            signInCommand = (own ? "~/.local/bin/claude" : "claude") + " auth login"
        })
    }

    // MARK: Buffer

    /// What Buffer says about one post.
    struct Post: Decodable {
        let id: String
        let status: String
        var time: String?
        var link: String?
        var error: String?
    }

    private static let schema = #"{"type":"object","properties":{"posts":{"type":"array","items":{"type":"object","properties":{"id":{"type":"string"},"status":{"type":"string"},"time":{"type":"string","description":"sent time, else due time, ISO 8601"},"link":{"type":"string"},"error":{"type":"string"}},"required":["id","status"]}}},"required":["posts"]}"#

    /// Checks that Buffer is connected, then looks up `ids` through Claude (read only).
    func checkBuffer(_ ws: Workspace, ids: [String], done: @escaping (Result<[Post], BufferError>) -> Void) {
        var out = ""
        Shell.run("claude mcp get buffer", cwd: ws.root, onLine: { out += $0 + "\n" }, completion: { _ in
            guard out.contains("Connected") else {
                let missing = out.contains("No MCP server")
                return done(.failure(.init(text: missing ? "Buffer: not set up in Claude Code"
                                                        : "Buffer: sign in with /mcp in Claude Code")))
            }
            guard !ids.isEmpty else { return done(.success([])) }
            let prompt = "Use mcp__buffer__get_post on each of these Buffer post ids: \(ids.joined(separator: ", "))."
                + " Report each one's status, sent or due time, link and error exactly as Buffer gives them. Do nothing else."
            let cmd = "claude -p \(Shell.quote(prompt)) --model haiku --output-format json --json-schema \(Shell.quote(Self.schema))"
                + " --allowedTools mcp__buffer__get_account,mcp__buffer__get_post"
                + " --disallowedTools \(Shell.quote("Bash,Write,Edit," + ClaudeRunner.bufferWrites))"
                + " --settings \(Shell.quote(ClaudeRunner.settings))"
            var reply: [Post]?
            Shell.run(cmd, cwd: ws.root, onLine: { if let p = Self.parseReply($0) { reply = p } }, completion: { code in
                guard code == 0, let reply else { return done(.failure(.init(text: "Buffer: couldn't check, try again"))) }
                done(.success(reply.filter { ids.contains($0.id) }))
            })
        })
    }

    struct BufferError: Error { let text: String }

    static func parseReply(_ line: String) -> [Post]? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], o["is_error"] as? Bool != true,
              let s = o["structured_output"] as? [String: Any], let posts = s["posts"],
              let d = try? JSONSerialization.data(withJSONObject: posts) else { return nil }
        return try? JSONDecoder().decode([Post].self, from: d)
    }
}

extension AppState {
    /// Sidebar Refresh (⌘R): episodes, Claude sign-in, then Buffer. Posts that have gone out are marked posted.
    func refreshAll() {
        refreshEpisodes()
        guard !connections.checking else { return }
        connections.checking = true
        connections.checkClaude(ws) { [self] ok in
            guard ok else {
                connections.checking = false
                connections.buffer = "Buffer: needs the Claude sign-in"
                connections.bufferFailed = true
                return
            }
            let ws = ws
            let pending = PostLog.pending((try? String(contentsOf: ws.postLog, encoding: .utf8)) ?? "")
            connections.checkBuffer(ws, ids: pending) { [self] result in
                connections.checking = false
                switch result {
                case .failure(let e):
                    connections.buffer = e.text
                    connections.bufferFailed = true
                case .success(let posts):
                    connections.bufferFailed = false
                    let missing = pending.count - posts.count
                    // Claude writes these files too while it schedules.
                    if let j = job, j.running {
                        connections.buffer = "Buffer: refresh after this job ends"
                        return
                    }
                    do {
                        let marked = try PostLog.update(ws, posts)
                        let time = Date().formatted(.dateTime.month().day().hour().minute())
                        connections.buffer = marked.isEmpty ? "Buffer: checked \(time)" : "Buffer: \(marked.count) marked posted, \(time)"
                        if missing > 0 {
                            connections.buffer = "Buffer: \(missing) post\(missing == 1 ? "" : "s") not found"
                            connections.bufferFailed = true
                        }
                    } catch {
                        connections.buffer = "Buffer: couldn't save the changes"
                        connections.bufferFailed = true
                    }
                    let failed = posts.filter { ["error", "failed"].contains($0.status.lowercased()) }
                    if !failed.isEmpty {
                        connections.bufferFailed = true
                        message = "\(failed.count) scheduled post\(failed.count == 1 ? "" : "s") failed in Buffer. "
                            + (failed.compactMap(\.error).first ?? "Open Buffer to see why.")
                    }
                    refreshEpisodes()
                }
            }
        }
    }
}
