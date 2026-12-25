import AVFoundation
import CoreGraphics
import Foundation

/// In-memory cache of timeline thumbnails and audio peaks. Footage is only read, never written.
/// Work runs off the main thread; each key is decoded once (the finished task is the cache entry).
@MainActor
final class MediaCache {
    static let shared = MediaCache()
    /// Waveform resolution: peaks per second of audio (mono).
    nonisolated static let peaksPerSecond = 100

    private var thumbs: [String: Task<CGImage?, Never>] = [:]
    private var waves: [URL: Task<[Float], Never>] = [:]

    /// Frame of `url` at `t` seconds (rounded to 0.1 s for caching).
    func thumbnail(url: URL, at t: Double) async -> CGImage? {
        let tenth = (t * 10).rounded() / 10
        let key = "\(url.path)@\(tenth)"
        if let task = thumbs[key] { return await task.value }
        let task = Task.detached(priority: .utility) { () -> CGImage? in
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 200, height: 200)
            let tol = CMTime(seconds: 0.1, preferredTimescale: 600)
            gen.requestedTimeToleranceBefore = tol
            gen.requestedTimeToleranceAfter = tol
            return try? await gen.image(at: CMTime(seconds: tenth, preferredTimescale: 600)).image
        }
        thumbs[key] = task
        return await task.value
    }

    /// Normalised (0…1) mono peaks for the clip's audio, `peaksPerSecond` per second. Empty if no audio.
    func peaks(for url: URL) async -> [Float] {
        if let task = waves[url] { return await task.value }
        let task = Task.detached(priority: .utility) { await MediaCache.decodePeaks(url: url) }
        waves[url] = task
        return await task.value
    }

    nonisolated private static func decodePeaks(url: URL) async -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let rate = 8000
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: rate,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        let per = rate / peaksPerSecond
        var peaks: [Float] = []
        var cur: Float = 0
        var n = 0
        var buf: [Float] = []
        while let sb = output.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            let len = CMBlockBufferGetDataLength(bb)
            let count = len / MemoryLayout<Float>.size
            if buf.count < count { buf = [Float](repeating: 0, count: count) }
            buf.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: count * 4, destination: raw.baseAddress!)
            }
            for i in 0..<count {
                cur = max(cur, abs(buf[i]))
                n += 1
                if n == per { peaks.append(cur); cur = 0; n = 0 }
            }
        }
        if n > 0 { peaks.append(cur) }
        let top = peaks.max() ?? 0
        guard top > 0 else { return peaks }
        // sqrt lifts quiet speech so it stays visible next to loud peaks.
        return peaks.map { ($0 / top).squareRoot() }
    }
}
