import SwiftUI

/// Left sidebar: every episode folder with its backlog status. Dropping a folder or clips opens Import.
struct EpisodeListView: View {
    @Environment(AppState.self) private var app
    @State private var dropTargeted = false

    var body: some View {
        @Bindable var app = app
        List(selection: $app.selected) {
            ForEach(app.episodes) { ep in
                EpisodeRow(ep: ep).tag(ep.name)
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            ImportModel.shared.add(urls)
            app.showImport = true
            return true
        } isTargeted: { dropTargeted = $0 }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                ConnectionStatus(connections: app.connections) { app.logIn() }
                HStack {
                Button { app.showImport = true } label: { Label("Import", systemImage: "square.and.arrow.down") }
                Spacer()
                if app.connections.loggingIn {
                    Button("Cancel login") { app.connections.cancelLogin() }
                } else if app.connections.needsLogin {
                    Button { app.logIn() } label: { Label("Log in", systemImage: "person.crop.circle") }
                        .foregroundStyle(.orange)
                        .help("Sign in to Claude in your browser")
                }
                Button { app.refreshAll() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh: check the Claude login and Buffer, and mark posts that went out (⌘R)")
                    .accessibilityLabel("Refresh")
                    .disabled(app.connections.checking)
                Button { app.showShortcuts = true } label: { Image(systemName: "questionmark.circle") }
                    .help("Cutroom Help: keyboard shortcuts (⌘/)")
                    .accessibilityLabel("Cutroom Help")
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }
}

/// Two small lines above the sidebar buttons: the Claude sign-in and the last Buffer check.
private struct ConnectionStatus: View {
    let connections: Connections
    let logIn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if connections.loggingIn {
                line("Finish the login in your browser", .orange)
            } else if connections.endsSoon {
                Button(action: logIn) { line(connections.claudeLine, .orange) }
                    .buttonStyle(.plain)
                    .help("Click to sign in again in your browser")
            } else {
                line(connections.claudeLine, connections.claude == .signedOut ? .red
                     : connections.claude == .unknown ? .gray : .green)
            }
            if connections.checking {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Checking Buffer…")
                }
            } else {
                line(connections.buffer ?? "Buffer: not checked yet",
                     connections.buffer == nil ? .gray : connections.bufferFailed ? .orange : .green)
            }
        }
        // Always the same height: a bar that grows pushes the whole sidebar out of the window.
        .lineLimit(1)
        .frame(height: 32)
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func line(_ text: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
        }
        .help(text)
    }
}

private struct EpisodeRow: View {
    let ep: EpisodeInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(ep.title).lineLimit(1)
                Spacer(minLength: 4)
                StatusCapsule(status: ep.status)
            }
            HStack(spacing: 6) {
                if let d = ep.date { Text(d) }
                if let p = ep.postDate { Text(ep.status == "posted" ? "· posted \(p)" : "· goes out \(p)") }
                if let o = ep.outfit { Text("· \(o)").lineLimit(1) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct StatusCapsule: View {
    let status: String

    private var color: Color {
        switch status {
        case "edited": return Color(red: 0.42, green: 0.55, blue: 0.72)     // muted blue
        case "scheduled": return Color(red: 0.76, green: 0.60, blue: 0.36)  // muted amber
        case "posted": return Color(red: 0.42, green: 0.62, blue: 0.47)     // muted green
        default: return Color(white: 0.55)                                   // filmed: grey
        }
    }

    var body: some View {
        Text(status)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(0.18)))
    }
}
