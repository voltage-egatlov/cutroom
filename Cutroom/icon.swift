// Draws AppIcon.icns: three timeline lanes and a playhead. Rebuild: swift icon.swift && iconutil -c icns AppIcon.iconset
import AppKit
let dir = "AppIcon.iconset"
try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
func c(_ h: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
}
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    g.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ col: Int) {
        g.setFillColor(c(col))
        g.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
        g.fillPath()
    }
    // macOS icon shape: 824 pt rounded square on a 1024 canvas
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(px) / 1024), blur: 24 * CGFloat(px) / 1024, color: CGColor(gray: 0, alpha: 0.35))
    g.addPath(body); g.setFillColor(c(0x26211D)); g.fillPath()
    g.restoreGState()
    g.saveGState()
    g.addPath(body); g.clip()
    let grad = CGGradient(colorsSpace: nil, colors: [c(0x3B332C), c(0x1E1A17)] as CFArray, locations: nil)!
    g.drawLinearGradient(grad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    g.restoreGState()
    box(420, 660, 210, 96, 26, 0xE09A4B)                                   // picture
    box(210, 530, 250, 96, 26, 0x5FA39B); box(640, 530, 174, 96, 26, 0x5FA39B)   // b-roll
    box(210, 270, 318, 226, 34, 0xF1E7D6); box(560, 270, 254, 226, 34, 0xF1E7D6) // clips, split at the playhead
    box(533, 214, 22, 600, 11, 0xE5483A)                                   // playhead
    g.setFillColor(c(0xE5483A)); g.fillEllipse(in: CGRect(x: 508, y: 772, width: 72, height: 72))
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! draw(s).write(to: URL(fileURLWithPath: "\(dir)/icon_\(s)x\(s).png"))
    try! draw(s * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(s)x\(s)@2x.png"))
}
