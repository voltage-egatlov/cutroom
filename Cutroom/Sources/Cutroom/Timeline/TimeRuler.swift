import SwiftUI

/// The measuring tape above the lanes. Click or drag to move the playhead.
struct TimeRuler: View {
    let zoom: Double                 // points per second
    let width: CGFloat
    let seek: (Double) -> Void

    static let height: CGFloat = 20

    /// Seconds between labels: the smallest step that leaves room for the text.
    static func step(zoom: Double) -> Double {
        [0.5, 1, 2, 5, 10, 15, 30, 60].first { $0 * zoom >= 56 } ?? 60
    }

    static func label(_ t: Double, step: Double) -> String {
        let m = Int(t) / 60, s = t - Double(m * 60)
        return step < 1 ? String(format: "%d:%04.1f", m, s) : String(format: "%d:%02d", m, Int(s))
    }

    var body: some View {
        let step = Self.step(zoom: zoom)
        let cell = CGFloat(step * zoom)
        HStack(spacing: 0) {
            ForEach(0..<max(1, Int((width / cell).rounded(.up))), id: \.self) { i in
                ZStack(alignment: .topLeading) {
                    Path { p in
                        for k in 0..<5 {
                            let x = cell * CGFloat(k) / 5 + 0.5
                            p.move(to: CGPoint(x: x, y: Self.height))
                            p.addLine(to: CGPoint(x: x, y: k == 0 ? 4 : Self.height - 5))
                        }
                    }
                    .stroke(Color.secondary.opacity(0.6), lineWidth: 1)
                    Text(Self.label(Double(i) * step, step: step))
                        .font(.system(size: 9)).monospacedDigit().foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: 4, y: 1)
                }
                .frame(width: cell, height: Self.height, alignment: .topLeading)
            }
        }
        .frame(width: width, height: Self.height, alignment: .leading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { seek(Double($0.location.x) / zoom) })
        .help("Click or drag to move the playhead")
        .accessibilityLabel("Time ruler")
    }
}
