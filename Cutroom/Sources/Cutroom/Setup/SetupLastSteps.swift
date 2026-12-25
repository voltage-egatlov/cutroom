import AVKit
import SwiftUI

// MARK: 6. Try it

struct SampleStep: View {
    let model: SetupModel
    @State private var targeted = false
    @State private var player = AVPlayer()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SetupHeader("Try it on a real clip", "Give Cutroom one clip of you talking; a minute is plenty. Claude cuts about ten seconds of it in your look, so you judge the real thing and not a drawing. The clip itself isn't touched.")
            HStack(spacing: 12) {
                Button(model.sampleVideo == nil && !model.sampleCut ? "Choose a clip…" : "Choose another clip…") { choose() }
                Text(model.clipName ?? "or drop one here").foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            .disabled(model.working != nil || !model.toolsReady || !model.claudeTested)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(targeted ? Color.accentColor : Color.primary.opacity(0.2), style: StrokeStyle(dash: [5])))
            .dropDestination(for: URL.self) { urls, _ in
                guard model.working == nil, model.toolsReady, model.claudeTested, let u = urls.first(where: ImportModel.isVideo) else { return false }
                model.makeSample(u)
                return true
            } isTargeted: { targeted = $0 }
            SetupWorkLine(model: model, names: ["sample"])
            if model.sampleVideo != nil {
                HStack(alignment: .top, spacing: 18) {
                    VideoPlayer(player: player)
                        .frame(width: 236, height: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 12) {
                        Text("How does it feel?").fontWeight(.medium)
                        ForEach(["Too fast", "Too slow", "Words too big", "Hard to read", "Too much going on"], id: \.self) { t in
                            Button(t) { model.tell(t) }.disabled(model.asking || model.working != nil)
                        }
                        if model.asking { ProgressView().controlSize(.small) }
                        else if let m = model.chat.last, !m.mine { Text(m.text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        if let e = model.askError { Text(e).foregroundStyle(.orange) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if model.sampleCut {
                HStack {
                    let show = Button("Show it in the new look") { model.renderSample() }.disabled(model.working != nil || model.asking)
                    if model.sampleOld || model.sampleVideo == nil { show.buttonStyle(.borderedProminent) } else { show }
                    Button("Cut it again") { model.cutSample() }.disabled(model.working != nil || model.asking)
                        .help("Claude cuts the clip again, for when the story or the pace should change")
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: model.sampleRound) { load(); player.play() }
        .onDisappear { player.pause() }
    }

    private func load() { player.replaceCurrentItem(with: model.sampleVideo.map { AVPlayerItem(url: $0) }) }

    private func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie]
        p.message = "Choose a clip of you talking"
        if p.runModal() == .OK, let u = p.url { model.makeSample(u) }
    }
}

// MARK: 7. Posting

struct PostingStep: View {
    @Bindable var model: SetupModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SetupHeader("Posting, if you want it", "Skip this and your finished videos simply wait in the 04_review folder. You can come back to it any time.")
            SetupRows {
                SetupStatusRow(name: "Buffer", text: model.bufferReady == true ? "Connected" : "Schedules to TikTok and Instagram. A free account works.", ok: model.bufferReady) {
                    if model.bufferReady == false { Button("Connect") { model.connectBuffer() }.disabled(model.working != nil || model.claudeInstalled != true) }
                }
                SetupStatusRow(name: "Upload space", text: model.storageReady == true ? "Ready"
                               : "Buffer needs a public link to each video. This makes one in your own free Vercel account.", ok: model.storageReady) {
                    if model.storageReady == false { Button("Set up") { model.setUpStorage() }.disabled(model.working != nil) }
                }
                SetupStatusRow(name: "Home time zone", text: model.style.timezone.map { "Always post by \($0.replacingOccurrences(of: "_", with: " ")) time, even when you travel" }
                               ?? "Times follow wherever your Mac is", ok: model.style.timezone != nil) {
                    Button(model.style.timezone == nil ? "Keep \(TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "this") time" : "Turn off") {
                        model.style.timezone = model.style.timezone == nil ? TimeZone.current.identifier : nil
                    }
                }
            }
            SetupWorkLine(model: model, names: ["buffer", "storage"])
            Text("**You always approve.** Claude suggests a caption and a time. Nothing goes out until you say yes to both. While a post waits, its video is at a public link that's hard to guess.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: 8. Your style

struct RulesStep: View {
    let model: SetupModel
    @State private var draft = ""

    private var sections: [(name: String, rules: [StyleRules.Rule])] {
        var out: [(name: String, rules: [StyleRules.Rule])] = []
        for r in model.rules.rules {
            if out.last?.name == r.section { out[out.count - 1].rules.append(r) } else { out.append((r.section, [r])) }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SetupHeader("Your style", "Claude reads these rules before every cut. Remove what's wrong and add your own. When you correct a video later, Claude offers to add it here.")
            HStack {
                TextField("Add a rule, e.g. always end on the object", text: $draft).textFieldStyle(.roundedBorder).onSubmit(add)
                Button("Add", action: add).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ForEach(sections, id: \.name) { s in
                Text(s.name).fontWeight(.semibold).padding(.top, 4).accessibilityAddTraits(.isHeader)
                SetupRows {
                    ForEach(s.rules) { r in
                        HStack(alignment: .firstTextBaseline) {
                            Text(r.shown).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Button { model.removeRule(r.line) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.borderless).help("Remove this rule").accessibilityLabel("Remove rule: \(r.shown)")
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
        }
    }

    private func add() { model.addRule(draft); draft = "" }
}
