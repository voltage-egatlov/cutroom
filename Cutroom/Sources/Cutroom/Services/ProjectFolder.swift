import CryptoKit
import Foundation

/// A downloaded Cutroom.app carries its video tools (Resources/tools) and the project's scripts, skill and templates
/// (Resources/project). The scripts are copied into the user's project folder, because Claude and the scripts work there,
/// and brought up to date when the app is. A cloned repo has its own scripts: the app never touches those.
enum ProjectFolder {
    /// ffmpeg, ffprobe, whisper-cli and python3, or nil in an app built from the repo.
    static let tools: URL? = inside("tools/bin")
    static let source: URL? = inside("project")
    static var selfContained: Bool { source != nil }

    private static func inside(_ path: String) -> URL? {
        guard let u = Bundle.main.resourceURL?.appendingPathComponent(path), FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }

    static var standard: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Cutroom") }

    /// Remembers what was copied, to tell the app's own files from ones changed since.
    private struct Installed: Codable { var files: [String: String] }
    private static func marker(_ root: URL) -> URL { root.appendingPathComponent(".cutroom.json") }

    static func isClone(_ root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("Cutroom/Package.swift").path)
    }

    /// Where a project goes when the user picks `url`: the folder itself when it's empty or already a project, else "Cutroom" in it.
    static func place(for url: URL) -> URL {
        let fm = FileManager.default
        if Workspace(root: url).isProject || fm.fileExists(atPath: marker(url).path) { return url }
        let items = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).filter { !$0.hasPrefix(".") }
        return items.isEmpty ? url : url.appendingPathComponent("Cutroom")
    }

    /// Copies the app's scripts into `root`, only the ones that differ. A script somebody changed is kept in 07_scripts/changed first.
    static func update(_ root: URL, from source: URL? = source, tools: URL? = tools) throws {
        guard let source, !isClone(root) else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let before = (try? Data(contentsOf: marker(root))).flatMap { try? JSONDecoder().decode(Installed.self, from: $0) }?.files ?? [:]
        var now: [String: String] = [:]
        let base = source.resolvingSymlinksInPath().path + "/"
        for case let f as URL in fm.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey])! {
            guard (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, f.lastPathComponent != ".DS_Store" else { continue }
            let path = String(f.resolvingSymlinksInPath().path.dropFirst(base.count))
            let dest = root.appendingPathComponent(path)
            let new = try hash(f)
            now[path] = new
            if fm.fileExists(atPath: dest.path) {
                let there = try hash(dest)
                if there == new { continue }
                if there != before[path] { try keep(dest, path, root) }
            }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Swapped in whole, so a script never runs half written.
            let tmp = dest.deletingLastPathComponent().appendingPathComponent(".new-" + dest.lastPathComponent)
            try? fm.removeItem(at: tmp)
            try fm.copyItem(at: f, to: tmp)
            if fm.fileExists(atPath: dest.path) { _ = try fm.replaceItemAt(dest, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: dest) }
        }
        // Scripts an older app had and this one doesn't.
        for (path, was) in before where now[path] == nil {
            let old = root.appendingPathComponent(path)
            if (try? hash(old)) == was { try? fm.removeItem(at: old) }
        }
        try JSONEncoder().encode(Installed(files: now)).write(to: marker(root), options: .atomic)
        // For a script run from Terminal: where the app keeps ffmpeg.
        if let tools { try tools.path.write(to: root.appendingPathComponent("07_scripts/.tools"), atomically: true, encoding: .utf8) }
    }

    private static func keep(_ file: URL, _ path: String, _ root: URL) throws {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        let to = root.appendingPathComponent("07_scripts/changed/\(f.string(from: Date()))/\(path)")
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: to)
    }

    private static func hash(_ f: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: f)).map { String(format: "%02x", $0) }.joined()
    }
}
