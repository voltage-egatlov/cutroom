import AVFoundation
import CoreGraphics

/// Builds a playable 9:16 cut straight from the source clips: no render, just an AVComposition
/// of each piece's in..out plus a video composition that aspect-fills every clip into 1080x1920.
enum CompositionBuilder {
    static let renderSize = CGSize(width: 1080, height: 1920)

    struct Segment {
        let url: URL
        let inT: Double
        let outT: Double
    }

    @MainActor
    static func build(_ segments: [Segment]) async throws -> AVPlayerItem? {
        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let aTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }

        var assets: [URL: AVURLAsset] = [:]
        var cursor = CMTime.zero
        var transforms: [(CMTime, CGAffineTransform)] = []
        var anyHDR = false

        for seg in segments {
            try Task.checkCancellation()
            let asset = assets[seg.url] ?? AVURLAsset(url: seg.url)
            assets[seg.url] = asset
            guard let src = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let assetDur = try await asset.load(.duration).seconds
            let a = max(0, seg.inT)
            let b = min(seg.outT, assetDur.isFinite ? assetDur : seg.outT)
            guard b > a else { continue }
            let range = CMTimeRange(start: CMTime(seconds: a, preferredTimescale: 600),
                                    end: CMTime(seconds: b, preferredTimescale: 600))
            try vTrack.insertTimeRange(range, of: src, at: cursor)
            if let audio = try await asset.loadTracks(withMediaType: .audio).first {
                try aTrack.insertTimeRange(range, of: audio, at: cursor)
            } else {
                aTrack.insertEmptyTimeRange(CMTimeRange(start: cursor, duration: range.duration))
            }
            let (size, pref) = try await src.load(.naturalSize, .preferredTransform)
            if try await src.load(.mediaCharacteristics).contains(.containsHDRVideo) { anyHDR = true }
            transforms.append((cursor, fillTransform(natural: size, preferred: pref)))
            cursor = cursor + range.duration
        }
        guard cursor > .zero else { return nil }

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
        for (t, tf) in transforms { layer.setTransform(tf, at: t) }
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: cursor)
        instruction.layerInstructions = [layer]

        let video = AVMutableVideoComposition()
        video.renderSize = renderSize
        video.frameDuration = CMTime(value: 1, timescale: 30)
        video.instructions = [instruction]
        if anyHDR {
            // Keep HLG footage HDR in the preview (no tone mapping).
            video.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
            video.colorTransferFunction = AVVideoTransferFunction_ITU_R_2100_HLG
            video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
        }

        let item = AVPlayerItem(asset: comp)
        item.videoComposition = video
        return item
    }

    /// Orients the clip by its preferredTransform, then scales it to cover 1080x1920 and centres it.
    static func fillTransform(natural: CGSize, preferred: CGAffineTransform) -> CGAffineTransform {
        let rect = CGRect(origin: .zero, size: natural).applying(preferred)
        let w = abs(rect.width), h = abs(rect.height)
        guard w > 0, h > 0 else { return preferred }
        let s = max(renderSize.width / w, renderSize.height / h)
        return preferred
            .concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: (renderSize.width - w * s) / 2,
                                             y: (renderSize.height - h * s) / 2))
    }
}
