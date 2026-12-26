import SwiftUI

/// Takes the timeline header's place while a section is marked: what it says, names to listen for, and the readings.
struct SectionBar: View {
    @Bindable var session: EpisodeSession
    @State private var names = ""

    var body: some View {
        HStack(spacing: 8) {
            Label("Section", systemImage: "ear").font(.caption.bold()).foregroundStyle(.orange)
            Text(session.sectionText.isEmpty ? "No captions here" : "“\(session.sectionText)”")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .help(session.sectionText)
            Spacer(minLength: 8)
            if session.hearingAgain {
                ProgressView().controlSize(.mini)
                Text("Listening again…").font(.caption).foregroundStyle(.secondary)
                Button("Stop") { session.stopHearing(); session.section = nil }.buttonStyle(.bordered)
            } else {
                if let e = session.sectionError {
                    Label("Couldn't listen", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).help(e)
                }
                TextField("Names in it, if any", text: $names)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .frame(width: 150)
                    .onSubmit { listen() }
                    .help("Names or rare words said here, spelled right. It helps a lot when a name came out wrong.")
                Button("Listen again", action: listen)
                    .buttonStyle(.bordered)
                    .disabled(session.isLocked())
                    .popover(isPresented: Binding(get: { session.readings != nil }, set: { if !$0 { session.readings = nil } }), arrowEdge: .top) {
                        if let r = session.readings { ReadingList(session: session, readings: r.readings) }
                    }
                Button { session.section = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help("Let the section go (Esc)")
                    .accessibilityLabel("Let the section go")
            }
        }
        .controlSize(.small)
    }

    private func listen() { session.hearSectionAgain(names: names) }
}

private struct ReadingList: View {
    let session: EpisodeSession
    let readings: [SectionReadings.Reading]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if readings.isEmpty {
                Text("It heard the same words again").font(.headline)
                Text("If a name is wrong, type it in “Names in it” and listen once more, or click the word to change it yourself.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Pick what was said").font(.headline)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Now").font(.caption).foregroundStyle(.secondary)
                    Text(session.sectionText).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                ForEach(readings.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline) {
                        Text(readings[i].text).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Use") { session.useReading(readings[i]) }
                    }
                }
                let n = session.sectionChanges
                if n > 0 {
                    Text("Also replaces \(n) caption\(n == 1 ? "" : "s") you changed here.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(width: 340, alignment: .leading)
    }
}
