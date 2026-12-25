import SwiftUI

/// New episode from a folder or clip files: name it, copy the clips into 01_raw/<episode>/, run analyze.py.
struct ImportSheet: View {
    @Environment(AppState.self) private var app
    @Bindable private var model = ImportModel.shared
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import clips").font(.title2)

            sourceBox

            Form {
                DatePicker("Date", selection: $model.date, displayedComponents: .date)
                TextField("Item", text: $model.slug, prompt: Text("green-carabiner"))
                LabeledContent("Episode") {
                    Text(model.episode).font(.body.monospaced()).textSelection(.enabled)
                }
            }
            .disabled(model.busy || model.copiedEpisode != nil)

            status

            HStack {
                if let p = model.problem(app.ws), !model.busy {
                    Text(p).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.phase == .analyzing ? "Hide" : "Cancel") {
                    if !model.busy { model.reset() }
                    app.showImport = false
                }
                .keyboardShortcut(.cancelAction)
                .disabled(model.phase == .copying)
                Button(model.copiedEpisode != nil ? "Retry analysis" : "Import") { model.start(app) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.busy || model.problem(app.ws) != nil)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private var sourceBox: some View {
        VStack(spacing: 8) {
            if model.clips.isEmpty {
                Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.secondary)
                Text("Drop a folder or clip files here").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.clips, id: \.self) { c in
                            Text(c.lastPathComponent).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 110)
                Text("\(model.clips.count) clip\(model.clips.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Choose…") { model.choose() }
                if !model.clips.isEmpty {
                    Button("Clear") { model.sources = []; model.clips = [] }
                }
            }
            .disabled(model.busy || model.copiedEpisode != nil)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 130)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(dropTargeted ? 1 : 0.4)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(dropTargeted ? Color.accentColor : .secondary.opacity(0.3),
                                                               style: StrokeStyle(lineWidth: 1, dash: [5])))
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return !urls.isEmpty
        } isTargeted: { dropTargeted = $0 }
    }

    @ViewBuilder private var status: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .copying:
            ProgressView(value: model.copyProgress) { Text(model.copyStage).font(.callout) }
        case .analyzing:
            if let job = app.job {
                ProgressView(value: job.progress) {
                    Text(job.stage.isEmpty ? "Analysing clips" : job.stage).font(.callout)
                }
            } else {
                ProgressView { Text("Analysing clips").font(.callout) }
            }
        case .failed:
            VStack(alignment: .leading, spacing: 6) {
                if let e = model.error { Text(e).foregroundStyle(.red) }
                if !model.failLog.isEmpty {
                    ScrollView {
                        Text(model.failLog.joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
                }
            }
        }
    }
}
