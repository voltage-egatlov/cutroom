import SwiftUI

/// A drawn video in a style: someone holding up a mug, captions running, a picture when asked for.
/// Sizes and places are the renderer's own, so what fits here fits in the video.
struct StylePreview: View {
    let style: VideoStyle
    var words = "This is my favourite mug. It was fifty cents at a yard sale".split(separator: " ").map(String.init)
    var picture = false
    /// Seconds between captions; nil shows the first one, still.
    var beat: Double?

    /// What "object" means here: the mug's red, muted.
    static let mug = "#7A2A2A"

    var body: some View {
        GeometryReader { g in
            let k = g.size.height / 1920
            ZStack {
                Scene().blur(radius: picture ? 28 * k : 0).brightness(picture ? -0.1 : 0)
                if picture { card(k).position(x: g.size.width / 2, y: 0.42 * (1920 - 645) * k + 322 * k) }
                if let beat {
                    SwiftUI.TimelineView(.periodic(from: .now, by: beat * (style.captions.words == 1 ? 1 : 2))) { t in
                        caption(Int(t.date.timeIntervalSinceReferenceDate / (beat * (style.captions.words == 1 ? 1 : 2))), k, g.size)
                    }
                } else { caption(0, k, g.size) }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .aspectRatio(9 / 16, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of a video in this look")
    }

    private func caption(_ i: Int, _ k: Double, _ size: CGSize) -> some View {
        let n = max(1, style.captions.words), blocks = stride(from: 0, to: words.count, by: n).map {
            words[$0..<min($0 + n, words.count)].joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        return CaptionText(style: style, text: blocks[i % blocks.count],
                           accent: style.captions.color == "object" ? Self.mug : nil, scale: k)
            .position(x: size.width / 2, y: (style.captions.place == "low" ? 1400 : picture ? 430 : 260) * k)
    }

    /// Framed like render.py's finish(): 860 px wide, border in px, three times as wide on a tilted print.
    private func card(_ k: Double) -> some View {
        let f = style.pictures.frame, tilt = f == "tilt"
        let b = (f == "border" ? style.pictures.border : tilt ? style.pictures.border * 3 : 0) * k
        return House()
            .frame(width: 860 * k * (tilt ? 0.92 : 1), height: 645 * k * (tilt ? 0.92 : 1))
            .padding(b).background(.white)
            .clipShape(RoundedRectangle(cornerRadius: f == "round" ? 48 * k : 0))
            .rotationEffect(.degrees(tilt ? -3 : 0))
    }

    private struct House: View {
        var body: some View {
            Canvas { c, s in
                let k = s.width / 208
                func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ hex: String) {
                    c.fill(Path(CGRect(x: x * k, y: y * k, width: w * k, height: h * k)), with: .color(Color(hex: hex)!))
                }
                rect(0, 0, 208, 156, "#A9C6D8"); rect(0, 96, 208, 60, "#5B7A52"); rect(58, 50, 92, 66, "#EFE3CD")
                var roof = Path()
                roof.addLines([CGPoint(x: 48 * k, y: 54 * k), CGPoint(x: 104 * k, y: 20 * k), CGPoint(x: 160 * k, y: 54 * k)])
                c.fill(roof, with: .color(Color(hex: "#A4482F")!))
                rect(94, 82, 20, 34, "#5A3B28")
            }
        }
    }

    /// Drawn on a 288 x 512 grid.
    private struct Scene: View {
        var body: some View {
            Canvas { c, size in
                c.scaleBy(x: size.width / 288, y: size.height / 512)
                func fill(_ hex: String, _ p: Path) { c.fill(p, with: .color(Color(hex: hex)!)) }
                func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ hex: String, r: Double = 0) {
                    fill(hex, Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r))
                }
                func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ hex: String) {
                    fill(hex, Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)))
                }
                func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
                // wall, shelf, picture
                rect(0, 0, 288, 512, "#DCB891"); rect(0, 0, 70, 300, "#B98A62"); rect(0, 92, 70, 7, "#855B3C"); rect(0, 196, 70, 7, "#855B3C")
                rect(8, 42, 11, 50, "#355C66"); rect(21, 34, 14, 58, "#ECE0CB"); rect(37, 48, 10, 44, "#A63D2F"); rect(12, 150, 34, 46, "#5F7A4D", r: 4)
                rect(196, 40, 68, 84, "#F4EAD8")
                fill("#6F8F8A", Path { p in p.addLines([pt(204, 116), pt(224, 78), pt(238, 98), pt(246, 86), pt(258, 116)]) })
                oval(246, 62, 8, 8, "#D98B3A")
                // body, neck, head, hair
                fill("#3D5247", Path { p in
                    p.move(to: pt(20, 512)); p.addCurve(to: pt(142, 362), control1: pt(22, 392), control2: pt(72, 362))
                    p.addCurve(to: pt(268, 512), control1: pt(214, 362), control2: pt(262, 394))
                })
                fill("#A86E4C", Path { p in
                    p.move(to: pt(116, 322)); p.addLine(to: pt(116, 372)); p.addCurve(to: pt(170, 372), control1: pt(126, 392), control2: pt(160, 392))
                    p.addLine(to: pt(170, 322))
                })
                oval(143, 270, 50, 64, "#C98F69")
                fill("#33231C", Path { p in
                    p.move(to: pt(90, 262)); p.addCurve(to: pt(148, 180), control1: pt(82, 196), control2: pt(116, 178))
                    p.addCurve(to: pt(195, 266), control1: pt(186, 182), control2: pt(206, 210))
                    p.addCurve(to: pt(150, 226), control1: pt(188, 240), control2: pt(176, 226))
                    p.addCurve(to: pt(90, 262), control1: pt(120, 226), control2: pt(100, 236))
                })
                oval(125, 272, 4, 4, "#2B1D17"); oval(162, 272, 4, 4, "#2B1D17")
                c.stroke(Path { p in p.move(to: pt(128, 306)); p.addQuadCurve(to: pt(160, 306), control: pt(144, 316)) },
                         with: .color(Color(hex: "#6F3F2C")!), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                // mug and hand
                c.stroke(Path { p in p.move(to: pt(252, 368)); p.addCurve(to: pt(252, 406), control1: pt(276, 368), control2: pt(276, 406)) },
                         with: .color(Color(hex: "#B8392B")!), lineWidth: 9)
                rect(190, 352, 62, 70, "#B8392B", r: 8); rect(190, 352, 62, 8, "#E06A55", r: 4)
                fill("#C98F69", Path { p in
                    p.move(to: pt(176, 512)); p.addCurve(to: pt(200, 402), control1: pt(176, 452), control2: pt(184, 420))
                    p.addLine(to: pt(226, 404)); p.addCurve(to: pt(226, 436), control1: pt(240, 412), control2: pt(240, 430))
                    p.addLine(to: pt(222, 512))
                })
            }
        }
    }
}
