import Foundation

/// Polls a file's modification date and size (robust to atomic replaces by Claude's Write tool and in-place
/// writes by Python) and calls `onChange` on the main thread when either changes.
final class FileWatcher {
    private var timer: Timer?
    private var last: (Date?, Int?)

    init(url: URL, interval: TimeInterval = 0.75, onChange: @escaping () -> Void) {
        last = FileWatcher.stamp(url)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = FileWatcher.stamp(url)
            if now.0 != self.last.0 || now.1 != self.last.1 { self.last = now; onChange() }
        }
    }

    /// Call after writing the file ourselves so our own write doesn't count as a change.
    func resync(_ url: URL) { last = FileWatcher.stamp(url) }

    deinit { timer?.invalidate() }

    private static func stamp(_ url: URL) -> (Date?, Int?) {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (a?[.modificationDate] as? Date, (a?[.size] as? NSNumber)?.intValue)
    }
}
