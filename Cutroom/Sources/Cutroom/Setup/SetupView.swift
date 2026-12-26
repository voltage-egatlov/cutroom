import SwiftUI
import UniformTypeIdentifiers

/// The setup wizard: steps on the left, one at a time on the right, the look's preview beside the steps that change it.
struct SetupView: View {
    @Environment(AppState.self) private var app
    @Bindable var model: SetupModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ScrollView {
                        content
                            .frame(maxWidth: 620, alignment: .leading)
                            .padding(24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if model.step == .tune || model.step == .rules { PreviewColumn(model: model) }
                }
                Divider()
                footer
            }
        }
        .navigationTitle("Set up Cutroom")
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SetupModel.Step.allCases, id: \.self) { s in
                let now = s == model.step, done = s.rawValue < model.seen && !now
                Button { model.step = s } label: {
                    HStack(spacing: 10) {
                        Image(systemName: done ? "checkmark.circle.fill" : "\(s.rawValue + 1).circle\(now ? ".fill" : "")")
                            .foregroundStyle(done ? Color.green : now ? .accentColor : .secondary)
                            .font(.title3)
                        Text(s.name).foregroundStyle(s.rawValue <= model.seen ? .primary : .secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 7).fill(now ? Color.primary.opacity(0.1) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(s.rawValue > model.seen)
                .accessibilityAddTraits(now ? .isSelected : [])
            }
            Spacer()
            Button("Close setup") { app.closeSetup() }
                .buttonStyle(.link)
                .help("Your answers are kept. File › Set Up Cutroom opens this again.")
                .padding(10)
        }
        .padding(10)
        .frame(width: 184)
        .background(.bar)
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .tools: ToolsStep(model: model)
        case .claude: ClaudeStep(model: model)
        case .videos: VideosStep(model: model)
        case .look: LookStep(model: model)
        case .tune: TuneStep(model: model)
        case .sample: SampleStep(model: model)
        case .posting: PostingStep(model: model)
        case .rules: RulesStep(model: model)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if model.step != .tools { Button("Back") { model.back() } }
            Spacer()
            Text(model.blocked ?? hint).font(.callout).foregroundStyle(.secondary)
            if model.step == .rules {
                Button(app.episodes.isEmpty ? "Save and import clips" : "Save my style") { app.finishSetup() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.changed)
            } else {
                Button(skippable ? "Skip" : "Continue") { model.next() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.blocked != nil)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var skippable: Bool {
        switch model.step {
        case .look: return model.picked == nil && !model.hadStyle
        case .sample: return model.sampleVideo == nil
        case .posting: return model.bufferReady != true
        default: return false
        }
    }

    private var hint: String {
        switch model.step {
        case .look: return model.hadStyle && model.picked == nil ? "Continue keeps the look you have." : ""
        case .tune: return "You can change all of this later."
        case .rules: return model.changed ? (model.hadStyle ? "Your old style is kept in style/old." : "") : "Nothing has changed."
        default: return ""
        }
    }
}

// MARK: Shared pieces

struct SetupHeader: View {
    let title: String
    let text: String
    init(_ title: String, _ text: String) { self.title = title; self.text = text }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 6)
    }
}

/// One line with a state dot, and a button while there's something to do.
struct SetupStatusRow<Action: View>: View {
    let name: String
    let text: String
    let ok: Bool?
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: ok == true ? "checkmark.circle.fill" : ok == nil ? "circle.dotted" : "circle")
                .foregroundStyle(ok == true ? Color.green : .secondary)
                .font(.title3)
                .accessibilityLabel(ok == true ? "Ready" : ok == nil ? "Checking" : "Not ready")
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.medium)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            action
        }
        .padding(.vertical, 9)
    }
}

struct SetupRows<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 14).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }
}

/// What's running (with Cancel), or what went wrong.
struct SetupWorkLine: View {
    let model: SetupModel
    let names: [String]
    var body: some View {
        if let w = model.working, names.contains(w) {
            HStack(spacing: 10) {
                if let p = model.workProgress { ProgressView(value: p).frame(width: 160) } else { ProgressView().controlSize(.small) }
                Text(model.workStage).foregroundStyle(.secondary)
                Button("Cancel") { model.cancelWork() }.buttonStyle(.link)
            }
        } else if let e = model.workError {
            Text(e).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Small buttons in a row that wraps, one or several on.
struct Chips: View {
    let options: [String]
    let isOn: (String) -> Bool
    let pick: (String) -> Void
    var body: some View {
        Flow(spacing: 8) {
            ForEach(options, id: \.self) { o in
                Button { pick(o) } label: {
                    Text(o).padding(.horizontal, 11).padding(.vertical, 5)
                        .background(Capsule().fill(isOn(o) ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07)))
                        .overlay(Capsule().strokeBorder(isOn(o) ? Color.accentColor : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn(o) ? .isSelected : [])
            }
        }
    }
}

struct Flow: Layout {
    var spacing: CGFloat
    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(Int, CGSize)]] {
        var out: [[(Int, CGSize)]] = [[]], x: CGFloat = 0
        for i in subviews.indices {
            let s = subviews[i].sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { out.append([]); x = 0 }
            out[out.count - 1].append((i, s)); x += s.width + spacing
        }
        return out
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: r.map { $0.reduce(0) { $0 + $1.1.width + spacing } - spacing }.max() ?? 0,
                      height: r.map { $0.map(\.1.height).max() ?? 0 }.reduce(0) { $0 + $1 + spacing } - spacing)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = b.minY
        for r in rows(b.width, subviews) {
            var x = b.minX
            for (i, s) in r { subviews[i].place(at: CGPoint(x: x, y: y), proposal: .unspecified); x += s.width + spacing }
            y += (r.map(\.1.height).max() ?? 0) + spacing
        }
    }
}

// MARK: 1. Tools

struct ToolsStep: View {
    let model: SetupModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SetupHeader("Get your Mac ready", "Everything runs on this Mac. These tools are free and only need installing once.")
            SetupRows {
                ForEach(SetupModel.toolRows, id: \.id) { t in
                    SetupStatusRow(name: t.name, text: t.why, ok: model.tools[t.id]) { EmptyView() }
                }
                SetupStatusRow(name: "Music (optional)", text: model.hasMusic ? "Tracks are in 06_assets/music" : "A few calm tracks, free to use anywhere. 81 MB", ok: model.hasMusic) {
                    if !model.hasMusic { Button("Get music") { model.getMusic() }.disabled(model.working != nil) }
                }
            }
            if !model.toolsReady, !model.tools.isEmpty {
                if model.tools["brew"] == false {
                    Text("Homebrew asks for your Mac password, so it installs from Terminal: run ./install.sh in the project folder, then come back.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Check again") { model.checkTools() }
                } else {
                    Button("Install what's missing") { model.installTools() }
                        .buttonStyle(.borderedProminent).disabled(model.working != nil)
                }
            }
            SetupWorkLine(model: model, names: ["tools", "music"])
        }
    }
}

// MARK: 2. Claude

struct ClaudeStep: View {
    @Environment(AppState.self) private var app
    let model: SetupModel

    private var signedIn: Bool? {
        switch app.connections.claude {
        case .signedIn: return true
        case .signedOut: return false
        case .unknown: return app.connections.checkedClaude ? false : nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SetupHeader("Connect Claude", "Claude makes the first cut, finds pictures, learns your style and polishes. It runs in the background through Claude Code, with your own Claude account.")
            SetupRows {
                SetupStatusRow(name: "Claude Code", text: model.claudeInstalled == true ? "Installed" : "The program Cutroom runs", ok: model.claudeInstalled) {
                    if model.claudeInstalled == false { Button("Install") { model.installClaude() }.disabled(model.working != nil) }
                }
                SetupStatusRow(name: "Your Claude account", text: signedIn != true ? "Sign in to Claude Code with a paid Claude plan, or use an API key"
                               : app.connections.usesKey ? "Using your API key" : "Signed in to Claude Code", ok: signedIn) {
                    Button(signedIn == true ? "Change…" : "Set up…") { app.showSignIn = true }.disabled(model.claudeInstalled != true)
                }
                SetupStatusRow(name: "Test", text: model.claudeTested ? "Works. Claude can read your project." : "Claude reads one small file in your folder", ok: model.claudeTested) {
                    if !model.claudeTested { Button("Run test") { model.testClaude() }.disabled(signedIn != true || model.working != nil) }
                }
            }
            SetupWorkLine(model: model, names: ["claude", "test"])
            Text("**What Claude can do.** Work in your project folder and search the web for pictures. It's told to leave your original clips alone, and it only posts with a caption and time you've approved.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("**Your part.** You need to be 18 or older to use Claude. Pictures it finds online can belong to someone: you're responsible for having the right to use them. Each video's img/SOURCES.md says where they came from.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: model.claudeInstalled) { if model.claudeInstalled == true { app.connections.checkClaude(model.ws) } }
    }
}

// MARK: 3. Your videos

struct VideosStep: View {
    @Bindable var model: SetupModel
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SetupHeader("What do you make?", model.hadStyle
                   ? "You already have a style, and it stays as it is unless you pick a new look. These answers help Claude suggest one."
                   : "Claude uses this to suggest looks and to cut your videos.")
            VStack(alignment: .leading, spacing: 6) {
                Text("In your own words").fontWeight(.medium)
                TextField("Short videos about things I own and the story behind each one", text: $model.answers.about, axis: .vertical)
                    .lineLimit(3...6).textFieldStyle(.roundedBorder)
            }
            question("What's on screen most of the time?", ["Me, talking", "Just my hands", "Voice over footage"], \.screen)
            question("How long?", ["15 seconds", "30 seconds", "60 seconds", "Depends"], \.length)
            VStack(alignment: .leading, spacing: 8) {
                Text("What should never be in your videos?").fontWeight(.medium)
                Chips(options: ["Emoji", "Sound effects", "Jump cuts", "“Follow for more”", "Hashtag lists"]) { model.answers.never.contains($0) } pick: { o in
                    if let i = model.answers.never.firstIndex(of: o) { model.answers.never.remove(at: i) } else { model.answers.never.append(o) }
                }
            }
        }
    }

    private func question(_ ask: String, _ options: [String], _ key: WritableKeyPath<SetupModel.Answers, String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ask).fontWeight(.medium)
            Chips(options: options) { model.answers[keyPath: key] == $0 } pick: { model.answers[keyPath: key] = $0 }
        }
    }
}

// MARK: 4. Your look

struct LookStep: View {
    @Bindable var model: SetupModel
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SetupHeader("Find your look", "Say how your videos should feel. Claude suggests three looks, and you change the closest one next.")
            VStack(alignment: .leading, spacing: 6) {
                Text("How should your videos feel?").fontWeight(.medium)
                TextField("Calm and a bit nostalgic, like a friend telling a story", text: $model.answers.feel, axis: .vertical)
                    .lineLimit(2...4).textFieldStyle(.roundedBorder)
            }
            likes
            HStack(spacing: 12) {
                Button(model.looks.isEmpty ? "Ask Claude for three looks" : "Ask for three more") { model.askForLooks() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.asking || !model.claudeTested)
                if model.asking {
                    ProgressView().controlSize(.small)
                    Text("Claude is thinking. About half a minute.").foregroundStyle(.secondary)
                } else if !model.claudeTested {
                    Text("Finish the Claude step first.").foregroundStyle(.secondary)
                }
            }
            if let e = model.askError { Text(e).foregroundStyle(.orange).textSelection(.enabled) }
            if !model.looks.isEmpty {
                HStack(alignment: .top, spacing: 14) { ForEach(model.looks) { card($0) } }
            }
        }
    }

    private func card(_ l: SetupModel.Look) -> some View {
        let on = model.picked == l.name
        return Button { model.pick(l) } label: {
            VStack(alignment: .leading, spacing: 6) {
                StylePreview(style: l.style, words: l.sample.split(separator: " ").map(String.init))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Text(l.name).fontWeight(.semibold)
                Text(l.why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: 172, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var likes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Anything you like the look of (optional)").fontWeight(.medium)
            HStack(spacing: 8) {
                ForEach(model.likes, id: \.self) { u in
                    if let img = NSImage(contentsOf: u) {
                        Image(nsImage: img).resizable().scaledToFill().frame(width: 74, height: 52).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(alignment: .topTrailing) {
                                Button { model.removeLike(u) } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).padding(2).accessibilityLabel("Remove this")
                            }
                    }
                }
                Button("Add screenshots or clips…") { choose() }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(targeted ? Color.accentColor : Color.primary.opacity(0.2), style: StrokeStyle(dash: [5])))
            .dropDestination(for: URL.self) { urls, _ in model.addLikes(urls); return true } isTargeted: { targeted = $0 }
        }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.image, .movie]
        if p.runModal() == .OK { model.addLikes(p.urls) }
    }
}

// MARK: 5. Make it yours

struct TuneStep: View {
    @Bindable var model: SetupModel
    @State private var draft = ""

    private static let colors: [(name: String, hex: String, outline: String)] = [
        ("White", "#FFFFFF", "#1A1A1A"), ("Yellow", "#FFD93B", "#1A1A1A"), ("Black", "#1A1A1A", "#F4F1EE"),
        ("Slate", "#2F4254", "#EEF1F4"), ("Maroon", "#7A2A2A", "#F4F1EE"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SetupHeader("Make it yours", "Change anything here, or tell Claude in your own words.")
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 11) {
                row("Font") { fontMenu }
                row("Words at once") {
                    seg($model.style.captions.words, [(1, "1"), (2, "2"), (3, "3"), (4, "4"), (5, "5")])
                }
                row("Size") { Slider(value: $model.style.captions.size, in: sizeRange).frame(width: 200).accessibilityLabel("Size") }
                row("Capitals") { Toggle("", isOn: $model.style.captions.upper).labelsHidden().accessibilityLabel("All capitals") }
                row("Colour") { colors }
                row("Box behind") { plate }
                row("Place") { seg($model.style.captions.place, [("top", "Above the head"), ("low", "Low")]) }
                row("Pictures") { seg($model.style.pictures.frame, [("border", "Border"), ("round", "Rounded"), ("tilt", "Tilted"), ("none", "Plain")]) }
                row("Cuts") {
                    seg(Binding(get: { model.pace ?? -1 }, set: { model.pace = $0 < 0 ? nil : $0 }),
                        (model.pace == nil ? [(-1, "As in your rules")] : []) + [(0, "Few"), (1, "Some"), (2, "Quick")])
                }
                row("Slow zoom") {
                    Toggle("", isOn: Binding(get: { !model.style.still }, set: { model.style.zoom = $0 ? VideoStyle.slowZoom : VideoStyle.noZoom }))
                        .labelsHidden().accessibilityLabel("Slow zoom")
                }
                row("Music") {
                    Slider(value: $model.style.music, in: 0...0.3).frame(width: 200).accessibilityLabel("Music volume")
                    Text(model.style.music < 0.01 ? "Off" : "\(Int(model.style.music * 100))%").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            chat
        }
        .onChange(of: model.style.captions.words) {
            let r = sizeRange
            model.style.captions.size = min(r.upperBound, max(r.lowerBound, model.style.captions.size))
        }
    }

    private var sizeRange: ClosedRange<Double> { SetupModel.sizes(model.style.captions.words) }

    private func row<C: View>(_ name: String, @ViewBuilder _ content: () -> C) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary)
            HStack(spacing: 8) { content() }
        }
    }

    private func seg<T: Hashable>(_ value: Binding<T>, _ options: [(T, String)]) -> some View {
        Picker("", selection: value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    private var fontMenu: some View {
        let now = model.style.captions.font
        return Menu {
            if !VideoStyle.macFonts.contains(where: { $0.name == now }) { Button(VideoStyle.fontLabel(now)) {}; Divider() }
            ForEach(VideoStyle.macFonts, id: \.name) { f in
                Button { set(f.name) } label: { Text(f.label).font(.custom(f.name, size: 14)) }
            }
            Divider()
            Button("Use a font file…") {
                let p = NSOpenPanel()
                p.allowedContentTypes = [.font]
                if p.runModal() == .OK, let u = p.url { model.addFont(u) }
            }
        } label: { Text(VideoStyle.fontLabel(now)) }
        .frame(width: 200)
    }

    private func set(_ font: String) {
        guard font != model.style.captions.font else { return }
        model.style.captions.font = font
        model.style.captions.stretch = [100, 100]
    }

    private var colors: some View {
        Flow(spacing: 8) {
            ForEach(Self.colors, id: \.name) { c in
                swatch(c.hex, c.name, on: model.style.captions.color == c.hex) {
                    model.style.captions.color = c.hex; model.style.captions.outline = c.outline
                }
            }
            ColorPicker("", selection: Binding(get: { Color(hex: model.style.captions.color) ?? .white },
                                               set: { model.style.captions.color = $0.hex }), supportsOpacity: false)
                .labelsHidden().help("Any colour").accessibilityLabel("Any colour")
            Button("Object's own") {
                model.style.captions.color = "object"; model.style.captions.outline = "#EEF1F4"
            }
            .tint(model.style.captions.color == "object" ? .accentColor : nil)
            .buttonStyle(.bordered)
            .help("A deep, muted colour picked from the thing in each video")
        }
    }

    private var plate: some View {
        HStack(spacing: 8) {
            Button("None") { model.style.captions.plate = nil }
                .buttonStyle(.bordered).tint(model.style.captions.plate == nil ? .accentColor : nil)
            ForEach([("Black", "#111111"), ("White", "#FFFFFF"), ("Yellow", "#FFD93B")], id: \.0) { n, hex in
                swatch(hex, "\(n) box", on: model.style.captions.plate == hex) { model.style.captions.plate = hex }
            }
        }
    }

    private func swatch(_ hex: String, _ name: String, on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            Circle().fill(Color(hex: hex) ?? .gray).frame(width: 22, height: 22)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.3)))
                .padding(3).overlay(Circle().strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var chat: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(model.chat.suffix(4).enumerated()), id: \.offset) { _, m in
                Text(m.text)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 10).fill(m.mine ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08)))
                    .frame(maxWidth: .infinity, alignment: m.mine ? .trailing : .leading)
            }
            TellClaude(model: model, draft: $draft, prompt: "Calmer, warmer, bigger words, never cover my hands…")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }
}

struct TellClaude: View {
    let model: SetupModel
    @Binding var draft: String
    let prompt: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(prompt, text: $draft).textFieldStyle(.roundedBorder).onSubmit(send)
                if model.asking { ProgressView().controlSize(.small) }
                Button("Tell Claude", action: send)
                    .disabled(model.asking || !model.claudeTested || draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let e = model.askError { Text(e).foregroundStyle(.orange).textSelection(.enabled) }
        }
    }
    private func send() {
        guard !model.asking, model.claudeTested else { return }
        model.tell(draft)
        draft = ""
    }
}

struct PreviewColumn: View {
    let model: SetupModel
    @State private var picture = false
    var body: some View {
        VStack(spacing: 10) {
            StylePreview(style: model.style, picture: picture, beat: 0.45)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: 212)
            Toggle("Show a picture", isOn: $picture).toggleStyle(.checkbox)
        }
        .padding(14)
        .frame(width: 240)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.03))
    }
}

extension Color {
    /// "#RRGGBB" in sRGB.
    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        func v(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", v(c.redComponent), v(c.greenComponent), v(c.blueComponent))
    }
}
