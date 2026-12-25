import Foundation

/// Paths inside the socialContent project folder. The episode folder is the document: no database.
struct Workspace: Equatable {
    let root: URL

    static let rootKey = "rootPath"
    static var saved: Workspace {
        if let p = UserDefaults.standard.string(forKey: rootKey) {
            return Workspace(root: URL(fileURLWithPath: p))
        }
        // The project folder the app was built in (bundle.sh writes it down), else wherever it was started.
        if let p = Bundle.main.object(forInfoDictionaryKey: "CutroomRoot") as? String, FileManager.default.fileExists(atPath: p) {
            return Workspace(root: URL(fileURLWithPath: p))
        }
        if ProjectFolder.selfContained { return Workspace(root: ProjectFolder.standard) }
        return Workspace(root: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    }

    /// The folder holds the pipeline Cutroom runs.
    var isProject: Bool { FileManager.default.fileExists(atPath: pipeline.appendingPathComponent("render.py").path) }

    var workRoot: URL { root.appendingPathComponent("02_work") }
    var rawRoot: URL { root.appendingPathComponent("01_raw") }
    var reviewRoot: URL { root.appendingPathComponent("04_review") }
    var pipeline: URL { root.appendingPathComponent("07_scripts/pipeline") }
    var backlog: URL { root.appendingPathComponent("00_ideas/item-backlog.md") }

    /// How every video looks (see VideoStyle).
    var styleDir: URL { root.appendingPathComponent("style") }
    var styleURL: URL { styleDir.appendingPathComponent("style.json") }
    /// What a video should be, in the user's words. Claude reads it before every cut.
    var rulesURL: URL { styleDir.appendingPathComponent("rules.md") }
    /// The setup wizard's unfinished work: its answers, and the look being tried.
    var setupURL: URL { styleDir.appendingPathComponent("setup.json") }
    var draftDir: URL { styleDir.appendingPathComponent("draft") }
    var styleTemplate: URL { root.appendingPathComponent("templates/style") }
    var fonts: URL { root.appendingPathComponent("06_assets/fonts") }
    var postLog: URL { root.appendingPathComponent("08_published/log.csv") }

    func workDir(_ ep: String) -> URL { workRoot.appendingPathComponent(ep) }
    func rawDir(_ ep: String) -> URL { rawRoot.appendingPathComponent(ep) }
    /// The app always edits `edit.json` (one shoot = one video).
    func editURL(_ ep: String) -> URL { workDir(ep).appendingPathComponent("edit.json") }
    func analysisURL(_ ep: String) -> URL { workDir(ep).appendingPathComponent("analysis.json") }
    func notesURL(_ ep: String) -> URL { workDir(ep).appendingPathComponent("notes.md") }
    /// Pieces taken out of the cut.
    func shelfURL(_ ep: String) -> URL { workDir(ep).appendingPathComponent("shelf.json") }
    /// Caption words as heard (written by captions.py).
    func captionsURL(_ ep: String) -> URL { workDir(ep).appendingPathComponent("captions.json") }
    /// What Claude did in the last Polish, as a checklist.
    func polishURL(_ ep: String) -> URL { workDir(ep).appendingPathComponent("polish.json") }
    /// The proposed, approved and scheduled post.
    func postURL(_ ep: String) -> URL { workDir(ep).appendingPathComponent("post.json") }
    /// render.py's temp folder for an edit list: holds qa.txt, qa_broll.jpg, timeline.json, `.busy` lock.
    func renderDir(_ ep: String, name: String = "edit") -> URL { workDir(ep).appendingPathComponent("render_\(name)") }
    func reviewMP4(_ ep: String, name: String = "edit") -> URL { reviewRoot.appendingPathComponent("\(ep)_\(name).mp4") }
    /// Lock file render.py holds while rendering (see PRD "Pipeline changes" 4).
    func busyURL(_ ep: String, name: String = "edit") -> URL { renderDir(ep, name: name).appendingPathComponent(".busy") }
}
