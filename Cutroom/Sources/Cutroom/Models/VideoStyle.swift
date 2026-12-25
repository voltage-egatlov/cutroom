import AppKit
import CoreText

/// `style/style.json`: how every video looks (the keys are described in style.py). render.py draws it; the app uses it
/// for the caption preview, the posting time zone and the setup wizard. Missing keys fall back to style.py's defaults.
struct VideoStyle: Codable, Equatable {
    struct Captions: Codable, Equatable {
        var font = "Helvetica-Bold"
        var size = 104.0
        var stretch = [100.0, 100.0]
        var words = 3
        var upper = false
        var color = "#FFFFFF"
        var outline = "#1A1A1A"
        var plate: String?
        var place = "low"
        var light = "#F4F1EE"

        init() {}
        enum CodingKeys: String, CodingKey { case font, size, stretch, words, upper, color, outline, plate, place, light }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self), e = Captions()
            font = try c.decodeIfPresent(String.self, forKey: .font) ?? e.font
            size = try c.decodeIfPresent(Double.self, forKey: .size) ?? e.size
            stretch = try c.decodeIfPresent([Double].self, forKey: .stretch) ?? e.stretch
            words = try c.decodeIfPresent(Int.self, forKey: .words) ?? e.words
            upper = try c.decodeIfPresent(Bool.self, forKey: .upper) ?? e.upper
            color = try c.decodeIfPresent(String.self, forKey: .color) ?? e.color
            outline = try c.decodeIfPresent(String.self, forKey: .outline) ?? e.outline
            plate = try c.decodeIfPresent(String.self, forKey: .plate)
            place = try c.decodeIfPresent(String.self, forKey: .place) ?? e.place
            light = try c.decodeIfPresent(String.self, forKey: .light) ?? e.light
        }
    }

    struct Pictures: Codable, Equatable {
        var frame = "border"
        var border = 4.0

        init() {}
        enum CodingKeys: String, CodingKey { case frame, border }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self), e = Pictures()
            frame = try c.decodeIfPresent(String.self, forKey: .frame) ?? e.frame
            border = try c.decodeIfPresent(Double.self, forKey: .border) ?? e.border
        }
    }

    var name = "Starter"
    var captions = Captions()
    var pictures = Pictures()
    var zoom = VideoStyle.slowZoom
    var music = 0.13
    var whoosh = 0.0
    var cleanOpen = false
    var brollFaces = true
    var timezone: String?

    static let slowZoom = [[1.0, 1.035], [1.09, 1.125]]
    static let noZoom = [[1.0, 1.0], [1.0, 1.0]]
    var still: Bool { zoom.allSatisfy { $0.allSatisfy { $0 == 1 } } }

    init() {}
    enum CodingKeys: String, CodingKey {
        case name, captions, pictures, zoom, music, whoosh, timezone
        case cleanOpen = "clean_open", brollFaces = "broll_faces"
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), e = VideoStyle()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? e.name
        captions = try c.decodeIfPresent(Captions.self, forKey: .captions) ?? e.captions
        pictures = try c.decodeIfPresent(Pictures.self, forKey: .pictures) ?? e.pictures
        zoom = try c.decodeIfPresent([[Double]].self, forKey: .zoom) ?? e.zoom
        music = try c.decodeIfPresent(Double.self, forKey: .music) ?? e.music
        whoosh = try c.decodeIfPresent(Double.self, forKey: .whoosh) ?? e.whoosh
        cleanOpen = try c.decodeIfPresent(Bool.self, forKey: .cleanOpen) ?? e.cleanOpen
        brollFaces = try c.decodeIfPresent(Bool.self, forKey: .brollFaces) ?? e.brollFaces
        timezone = try c.decodeIfPresent(String.self, forKey: .timezone)
    }

    static func load(_ ws: Workspace) -> VideoStyle {
        registerFonts(ws.fonts)
        return read(ws.styleURL) ?? VideoStyle()
    }

    static func read(_ url: URL) -> VideoStyle? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    func write(_ url: URL) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(self).write(to: url, options: .atomic)
    }

    var zone: TimeZone { timezone.flatMap(TimeZone.init(identifier:)) ?? .current }

    /// The caption font at `size` px of the video, as the renderer draws it: there the size counts the whole line
    /// height (ascent + descent), not the em.
    func captionFont(scale k: Double) -> NSFont {
        let probe = NSFont(name: captions.font, size: 100) ?? .boldSystemFont(ofSize: 100)
        let em = captions.size * k * 100 / Double(probe.ascender - probe.descender)
        return NSFont(name: captions.font, size: em) ?? .boldSystemFont(ofSize: em)
    }

    // MARK: Fonts

    private static var registered = Set<String>()

    /// Fonts that come with the project: the renderer finds them by folder, the app has to load them.
    static func registerFonts(_ dir: URL) {
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        where ["ttf", "otf", "ttc"].contains(f.pathExtension.lowercased()) && registered.insert(f.path).inserted {
            CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
        }
    }

    /// PostScript names of the fonts in a file.
    static func fontNames(in file: URL) -> [String] {
        ((CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor]) ?? [])
            .compactMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
    }

    /// Fonts that come with every Mac and that the renderer draws as themselves. It swaps some others for a
    /// look-alike without saying so (Georgia Bold, Menlo Bold, Arial Rounded…), so those aren't offered.
    static let macFonts: [(name: String, label: String)] = [
        ("Helvetica-Bold", "Helvetica"), ("AvenirNext-DemiBold", "Avenir"), ("AvenirNext-Heavy", "Avenir Heavy"),
        ("Futura-Bold", "Futura"), ("GillSans-Bold", "Gill Sans"), ("DINAlternate-Bold", "DIN"),
        ("DINCondensed-Bold", "DIN Condensed"), ("Impact", "Impact"), ("Optima-Bold", "Optima"),
        ("Georgia", "Georgia"), ("Baskerville-SemiBold", "Baskerville"), ("Palatino-Bold", "Palatino"),
        ("Didot-Bold", "Didot"), ("Cochin-Bold", "Cochin"), ("Rockwell-Bold", "Rockwell"),
        ("Copperplate-Bold", "Copperplate"), ("AmericanTypewriter-Bold", "Typewriter"), ("Courier-Bold", "Courier"),
        ("Noteworthy-Bold", "Noteworthy"), ("MarkerFelt-Wide", "Marker"), ("ChalkboardSE-Bold", "Chalkboard"),
        ("SnellRoundhand-Bold", "Script"),
    ].filter { NSFont(name: $0.0, size: 12) != nil }

    static func fontLabel(_ name: String) -> String {
        macFonts.first { $0.name == name }?.label ?? NSFont(name: name, size: 12)?.displayName ?? name
    }
}
