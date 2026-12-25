import SwiftUI

/// Draws the `from…to` seconds slice of a clip's peak array as centred bars.
struct WaveformView: View {
    let peaks: [Float]
    let from: Double
    let to: Double

    var body: some View {
        Canvas { ctx, size in
            guard to > from, !peaks.isEmpty, size.width > 0 else { return }
            let rate = Double(MediaCache.peaksPerSecond)
            let step: CGFloat = 2
            let mid = size.height / 2
            var path = Path()
            var x: CGFloat = 0
            while x < size.width {
                let t0 = from + Double(x / size.width) * (to - from)
                let t1 = from + Double((x + step) / size.width) * (to - from)
                let i0 = min(peaks.count - 1, max(0, Int(t0 * rate)))
                let i1 = min(peaks.count, max(i0 + 1, Int(t1 * rate)))
                var m: Float = 0
                for i in i0..<i1 { m = max(m, peaks[i]) }
                let h = max(1, CGFloat(m) * size.height)
                path.addRect(CGRect(x: x, y: mid - h / 2, width: step - 0.5, height: h))
                x += step
            }
            ctx.fill(path, with: .color(.secondary.opacity(0.8)))
        }
    }
}
