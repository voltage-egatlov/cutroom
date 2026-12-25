import SwiftUI

/// First start of a downloaded Cutroom: where should the project folder be?
struct WelcomeView: View {
    @Environment(AppState.self) private var app
    @State private var folder = ProjectFolder.standard

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
            Text("Welcome to Cutroom").font(.largeTitle.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("Your clips, edits and finished videos live in one folder on this Mac. Video is big, so pick a disk with room.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor).font(.title2)
                Text((folder.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button("Change…") {
                    if let u = AppState.pickFolder("Choose where your videos should live") { folder = ProjectFolder.place(for: u) }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            HStack {
                Spacer()
                Button("Continue") { app.open(folder) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Cutroom")
    }
}
