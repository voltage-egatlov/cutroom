import AppKit

/// Claude's part in the look: three suggestions, then changes in the user's own words.
extension SetupModel {
    /// A look the way Claude gives it. Checked and clamped before use.
    struct Spec: Codable {
        var font: String, size: Double, words: Int, upper: Bool
        var color: String, outline: String, plate: String
        var place: String, frame: String, zoom: String
        var music: Double
        var pace: Int
    }
    private struct Suggestion: Decodable {
        struct Rules: Decodable { var feel, story, cuts, picture, sound: [String] }
        var name: String, why: String, sample: String, look: Spec, rules: Rules
    }
    private struct Suggestions: Decodable { var looks: [Suggestion] }
    private struct Change: Decodable {
        struct Rule: Decodable { var section: String, text: String }
        var reply: String, look: Spec, add: [Rule], remove: [String]
    }

    private var fontNames: [String] {
        var f = VideoStyle.macFonts.map(\.name)
        if !f.contains(style.captions.font) { f.insert(style.captions.font, at: 0) }
        return f
    }

    private var specSchema: String {
        let fonts = fontNames.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"type":"object","properties":{"font":{"enum":["# + fonts + #"]},"size":{"type":"number"},"words":{"type":"integer"},"upper":{"type":"boolean"},"color":{"type":"string"},"outline":{"type":"string"},"plate":{"type":"string"},"place":{"enum":["top","low"]},"frame":{"enum":["border","round","tilt","none"]},"zoom":{"enum":["still","slow"]},"music":{"type":"number"},"pace":{"enum":[0,1,2]}},"required":["font","size","words","upper","color","outline","plate","place","frame","zoom","music","pace"]}"#
    }

    private static let specHelp = """
        What a look is made of:
        - font: one of the given names. words: 1 = one word at a time, up to 5 = a few together. upper: ALL CAPS.
        - size: pixels on a 1080 wide video. One word at a time: 100-200. A few words: 70-125, smaller for wide fonts.
        - color: "#RRGGBB", or "object" = a deep, muted colour picked from the thing in each video. outline: "#RRGGBB", a thin edge that keeps the words readable (dark for light words, light for dark ones). plate: "#RRGGBB" = a box behind the words, "" = none. Dark or muted words without a box only read well on a light background.
        - place: "top" = above the head, "low" = near the bottom.
        - frame, for pictures: "border" (thin white border), "round" (rounded corners), "tilt" (a tilted print), "none".
        - zoom: "slow" = a slow push in on the person, "still" = none. music: 0 = none, 0.08 = barely there, 0.13 = quiet, 0.2 = noticeable.
        - pace: 0 = few, smooth cuts; 1 = long pauses cut out; 2 = quick cuts.
        """

    private var answersText: String {
        var t = "What they make, in their words: \(answers.about.isEmpty ? "(they didn't say)" : answers.about)\n"
        t += "On screen most of the time: \(answers.screen). Length: \(answers.length).\n"
        if !answers.never.isEmpty { t += "Never: \(answers.never.joined(separator: ", ")).\n" }
        if !answers.feel.isEmpty { t += "How the videos should feel: \(answers.feel)\n" }
        return t
    }

    func askForLooks() {
        guard !asking else { return }
        asking = true; askError = nil
        var prompt = "You design the look of someone's short vertical videos: captions, pictures, pace and tone. Suggest three looks.\n\n"
            + answersText + "\n"
        if !likes.isEmpty {
            prompt += "Look at these first, things they like (videos are shown as a sheet of frames): "
                + likes.map { "style/likes/\($0.lastPathComponent)" }.joined(separator: ", ") + ". Take what they have in common, not their subject.\n\n"
        }
        if !looks.isEmpty { prompt += "They already saw \(looks.map(\.name).joined(separator: ", ")) and want something else.\n\n" }
        prompt += Self.specHelp + """


            The first look is the closest to what they asked for, the second takes it further, the third goes another way in case they're wrong about what they want. Make them clearly different from each other. Avoid the default of big white capitals unless it fits.
            name: one or two plain words. why: one short sentence saying what it's like and which of their words it comes from. sample: three or four words they might say in a video.
            rules: short plain sentences Claude will follow when it cuts their videos, one to three per section: feel, story, cuts, picture, sound. Only what follows from what they said; don't repeat the numbers above, the length, or their "never" list.
            Write like a person: no jargon, no slogans.
            """
        let schema = #"{"type":"object","properties":{"looks":{"type":"array","minItems":3,"maxItems":3,"items":{"type":"object","properties":{"name":{"type":"string"},"why":{"type":"string"},"sample":{"type":"string"},"look":"# + specSchema
            + #","rules":{"type":"object","properties":{"feel":{"type":"array","items":{"type":"string"}},"story":{"type":"array","items":{"type":"string"}},"cuts":{"type":"array","items":{"type":"string"}},"picture":{"type":"array","items":{"type":"string"}},"sound":{"type":"array","items":{"type":"string"}}},"required":["feel","story","cuts","picture","sound"]}},"required":["name","why","sample","look","rules"]}}},"required":["looks"]}"#
        askProcess = ClaudeRunner.ask(prompt, schema: schema, ws: ws) { [weak self] (r: Result<Suggestions, ClaudeRunner.AskError>) in
            guard let self else { return }
            self.asking = false
            switch r {
            case .failure(let e): self.askError = e.text
            case .success(let s):
                self.looks = s.looks.map { l in
                    Look(name: l.name, why: l.why, sample: l.sample, style: self.checked(l.look, over: VideoStyle(), name: l.name),
                         pace: min(2, max(0, l.look.pace)), rules: self.rulesFile(l.rules))
                }
                self.save()
            }
        }
    }

    /// The template's own rules for what Claude doesn't choose (footage, posting), with the look's rules in front.
    private func rulesFile(_ r: Suggestion.Rules) -> String {
        let template = (try? String(contentsOf: ws.styleTemplate.appendingPathComponent("rules.md"), encoding: .utf8)) ?? "# My style\n"
        var out = StyleRules(text: template)
        for old in out.rules where ["cuts", "sound", "story"].contains(old.section.lowercased()) && !old.shown.contains("looks away")
            && !old.shown.contains("best take") && !old.shown.contains("Hide cuts") { out.remove(old.line) }
        for (section, rules) in [("Feel", r.feel), ("Story", r.story), ("Cuts", r.cuts), ("Picture", r.picture), ("Sound", r.sound)] {
            for x in rules { out.add(x, to: section) }
        }
        return out.text
    }

    /// Tells Claude what to change. Everything it doesn't mention stays exactly as it is.
    func tell(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !asking else { return }
        asking = true; askError = nil
        chat.append(Message(mine: true, text: t))
        let now = spec(style)
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? e.encode(now)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let earlier = chat.dropLast().suffix(6).map { ($0.mine ? "They: " : "You: ") + $0.text }.joined(separator: "\n")
        let prompt = "You are helping someone tune the look of their short vertical videos.\n\n" + answersText
            + "\nThe look now:\n\(json)\n\nTheir rules now (rules.md):\n\(rules.text)\n\n" + Self.specHelp
            + (earlier.isEmpty ? "" : "\n\nSo far:\n\(earlier)") + "\n\nNow they say: \"\(t)\"\n\n" + """
            Change only what that asks for. Return the whole look, with every other value exactly as it is now. When it's about something the numbers can't say (story, tone, sound, what to avoid), add a rule: section is Feel, Story, Cuts, Picture, Sound, Posting or Never, text is one short plain sentence. Put a rule in "remove", copied word for word, only if it now contradicts them.
            reply: one short sentence saying what you changed, in plain words without numbers or setting names. If it can't be done with these, say so.
            """
        let schema = #"{"type":"object","properties":{"reply":{"type":"string"},"look":"# + specSchema
            + #","add":{"type":"array","items":{"type":"object","properties":{"section":{"enum":["Feel","Story","Cuts","Picture","Sound","Posting","Never"]},"text":{"type":"string"}},"required":["section","text"]}},"remove":{"type":"array","items":{"type":"string"}}},"required":["reply","look","add","remove"]}"#
        askProcess = ClaudeRunner.ask(prompt, schema: schema, ws: ws) { [weak self] (r: Result<Change, ClaudeRunner.AskError>) in
            guard let self else { return }
            self.asking = false
            switch r {
            case .failure(let e):
                self.askError = e.text
                self.chat.removeLast()
            case .success(let c):
                self.apply(c.look, was: now)
                for x in c.remove where self.rules.contains(x) { self.removeRule(x) }
                for a in c.add { self.addRule(a.text, to: a.section) }
                self.chat.append(Message(mine: false, text: c.reply))
                self.save()
            }
        }
    }

    // MARK: Between Claude's words and style.json

    private func spec(_ s: VideoStyle) -> Spec {
        Spec(font: s.captions.font, size: s.captions.size, words: s.captions.words, upper: s.captions.upper,
             color: s.captions.color, outline: s.captions.outline, plate: s.captions.plate ?? "",
             place: s.captions.place, frame: s.pictures.frame, zoom: s.still ? "still" : "slow", music: s.music, pace: pace ?? 1)
    }

    /// Only what Claude changed, so a style with its own fine tuning keeps it.
    private func apply(_ new: Spec, was: Spec) {
        let c = checked(new, over: style, name: style.name)
        var s = style
        if new.font != was.font { s.captions.font = c.captions.font; s.captions.stretch = [100, 100] }
        if new.size != was.size { s.captions.size = c.captions.size }
        if new.words != was.words { s.captions.words = c.captions.words }
        if new.upper != was.upper { s.captions.upper = c.captions.upper }
        if new.color != was.color { s.captions.color = c.captions.color }
        if new.outline != was.outline { s.captions.outline = c.captions.outline }
        if new.plate != was.plate { s.captions.plate = c.captions.plate }
        if new.place != was.place { s.captions.place = c.captions.place }
        if new.frame != was.frame { s.pictures.frame = c.pictures.frame }
        if new.zoom != was.zoom { s.zoom = c.zoom }
        if new.music != was.music { s.music = c.music }
        s.captions.size = min(s.captions.size, max(Self.sizes(s.captions.words).upperBound, style.captions.size))
        style = s
        if new.pace != was.pace { pace = min(2, max(0, new.pace)) }
    }

    private func checked(_ x: Spec, over s: VideoStyle, name: String) -> VideoStyle {
        var s = s
        func hex(_ v: String) -> String? { v.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil ? v.uppercased() : nil }
        s.name = name
        if fontNames.contains(x.font) { s.captions.font = x.font }
        s.captions.words = min(5, max(1, x.words))
        let r = Self.sizes(s.captions.words)
        s.captions.size = min(r.upperBound, max(r.lowerBound, x.size.rounded()))
        s.captions.upper = x.upper
        s.captions.color = x.color == "object" ? "object" : hex(x.color) ?? s.captions.color
        s.captions.outline = hex(x.outline) ?? s.captions.outline
        s.captions.plate = hex(x.plate)
        if ["top", "low"].contains(x.place) { s.captions.place = x.place }
        if ["border", "round", "tilt", "none"].contains(x.frame) { s.pictures.frame = x.frame }
        s.zoom = x.zoom == "still" ? VideoStyle.noZoom : VideoStyle.slowZoom
        s.music = min(0.3, max(0, x.music))
        return s
    }

    /// Sizes that fit across the video.
    static func sizes(_ words: Int) -> ClosedRange<Double> { words == 1 ? 90...210 : 60...130 }

    // MARK: Things they like

    /// Pictures are copied; a video becomes one sheet of six frames, which is what Claude can look at.
    func addLikes(_ urls: [URL]) {
        try? FileManager.default.createDirectory(at: likesDir, withIntermediateDirectories: true)
        for u in urls {
            let name = ImportModel.slugify(u.deletingPathExtension().lastPathComponent)
            let out = likesDir.appendingPathComponent((name.isEmpty ? "picture" : name) + "-\(abs(u.path.hashValue) % 10000).jpg")
            guard !likes.contains(out) else { continue }
            let src = Shell.quote(u.path), dst = Shell.quote(out.path)
            let ff = "FF=/opt/homebrew/opt/ffmpeg-full/bin; [ -x $FF/ffmpeg ] || FF=/usr/local/opt/ffmpeg-full/bin; "
            let cmd = ImportModel.isVideo(u)
                ? ff + "d=$($FF/ffprobe -v error -show_entries format=duration -of csv=p=0 \(src)) && "
                    + "$FF/ffmpeg -v error -y -i \(src) -vf \"fps=6/$d,scale=360:-2,tile=6x1\" -frames:v 1 \(dst)"
                : "sips -s format jpeg -Z 1400 \(src) --out \(dst) >/dev/null"
            Shell.run(cmd, cwd: ws.root, completion: { [weak self] code in
                guard let self else { return }
                if code == 0, FileManager.default.fileExists(atPath: out.path) { self.likes.append(out) }
                else { self.askError = "Couldn't read \(u.lastPathComponent)." }
            })
        }
    }

    func removeLike(_ u: URL) {
        try? FileManager.default.removeItem(at: u)
        likes.removeAll { $0 == u }
    }

    /// A font of their own: copied into the project, where the renderer looks too.
    func addFont(_ file: URL) {
        let dest = ws.fonts.appendingPathComponent(file.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: ws.fonts, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.copyItem(at: file, to: dest) }
        } catch { askError = "Couldn't copy the font: \(error.localizedDescription)"; return }
        VideoStyle.registerFonts(ws.fonts)
        guard let name = VideoStyle.fontNames(in: dest).first else { askError = "That file isn't a font."; return }
        style.captions.font = name
        style.captions.stretch = [100, 100]
    }
}
