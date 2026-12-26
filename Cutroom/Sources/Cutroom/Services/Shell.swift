import Foundation
import Observation

/// A long-running background step (import/analyze, first cut, Polish, Schedule) shown with a progress bar and a log drawer.
@Observable
final class Job {
    let title: String
    /// The episode Claude or the renderer is working on; its cut can't be edited meanwhile.
    let episode: String?
    var stage = ""
    /// 0...1, or nil for an indeterminate bar.
    var progress: Double?
    var log: [String] = []
    var running = true
    var failed = false
    var exitCode: Int32?
    @ObservationIgnored var process: Process?

    init(title: String, episode: String? = nil) { self.title = title; self.episode = episode }

    func append(_ line: String) {
        log.append(line)
        if log.count > 5000 { log.removeFirst(log.count - 5000) }
    }

    func cancel() { process?.terminate() }

    func finish(code: Int32) {
        exitCode = code; running = false; failed = code != 0
        if !failed { progress = 1 }
    }
}

enum Shell {
    /// Runs `command` through a login zsh (so the app's own tools or Homebrew's ffmpeg-full, whisper-cli, python3 and `claude` are on PATH
    /// even when the app is launched from Finder). stdout and stderr lines arrive on the main thread.
    @discardableResult
    static func run(_ command: String, cwd: URL, job: Job? = nil,
                    onLine: ((String) -> Void)? = nil,
                    completion: ((Int32) -> Void)? = nil) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // The app's own tools come first; the login shell puts its own PATH in front, so they're added after that.
        let tools = ProjectFolder.tools.map { "export PATH=\(quote($0.path)):\"$PATH\"; " } ?? ""
        p.arguments = ["-lc", tools + command]
        p.currentDirectoryURL = cwd
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        // Claude Code installs here, but only .zshrc adds it to PATH, and a login shell doesn't read that.
        env["PATH"] = NSHomeDirectory() + "/.local/bin:" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
            + ":/opt/homebrew/bin:/usr/local/bin"      // Homebrew, for a Mac whose shell profile doesn't mention it
            + ":" + NSHomeDirectory() + "/Library/Application Support/Cutroom/bin"      // what setup.sh downloads
        if let t = ProjectFolder.tools {
            env["CUTROOM_TOOLS"] = t.path
            env["PYTHONDONTWRITEBYTECODE"] = "1"     // nothing may be written inside the app: it would break its signature
        }
        if command.contains("claude "), let key = APIKey.current { env["ANTHROPIC_API_KEY"] = key }
        p.environment = env
        p.standardInput = FileHandle.nullDevice      // claude waits for input otherwise
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        var buffer = Data()
        let lock = NSLock()
        func emit(_ line: String) {
            DispatchQueue.main.async { job?.append(line); onLine?(line) }
        }
        pipe.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            lock.lock(); defer { lock.unlock() }
            if chunk.isEmpty { return }
            buffer.append(chunk)
            while let nl = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                let lineData = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                let line = String(decoding: lineData, as: UTF8.self)
                if !line.isEmpty { emit(line) }
            }
        }
        p.terminationHandler = { proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rest = pipe.fileHandleForReading.readDataToEndOfFile()
            lock.lock(); buffer.append(rest)
            let tail = String(decoding: buffer, as: UTF8.self); buffer.removeAll(); lock.unlock()
            let code = proc.terminationStatus
            DispatchQueue.main.async {
                for l in tail.split(whereSeparator: \.isNewline) { job?.append(String(l)); onLine?(String(l)) }
                completion?(code)
            }
        }
        job?.process = p
        do { try p.run() } catch {
            DispatchQueue.main.async { job?.append("could not start: \(error.localizedDescription)"); completion?(-1) }
        }
        return p
    }

    /// Single-quotes a string for zsh.
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

/// Machine-readable progress lines printed by `analyze.py --progress` and `render.py --progress`:
/// `PROGRESS <k>/<n> <stage text>`  (k counts from 1; the stage text may contain spaces).
enum ProgressLine {
    static func parse(_ line: String) -> (fraction: Double, stage: String)? {
        guard line.hasPrefix("PROGRESS ") else { return nil }
        let rest = line.dropFirst("PROGRESS ".count)
        let parts = rest.split(separator: " ", maxSplits: 1)
        guard let frac = parts.first else { return nil }
        let kn = frac.split(separator: "/")
        guard kn.count == 2, let k = Double(kn[0]), let n = Double(kn[1]), n > 0 else { return nil }
        return (min(1, max(0, k / n)), parts.count > 1 ? String(parts[1]) : "")
    }
}
