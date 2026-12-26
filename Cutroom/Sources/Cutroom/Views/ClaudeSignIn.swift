import SwiftUI

/// How Cutroom gets to use Claude: the user signs in to Claude Code itself, or gives an API key.
struct ClaudeSignInSheet: View {
    enum Way: Hashable { case plan, key }

    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var way = APIKey.current == nil ? Way.plan : .key
    @State private var hasKey = APIKey.current != nil
    @State private var key = ""
    @State private var checking = false
    @State private var problem: String?

    private var command: String { app.connections.signInCommand }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Claude account").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Picker("", selection: $way) {
                Text("Claude plan").tag(Way.plan)
                Text("API key").tag(Way.key)
            }
            .pickerStyle(.segmented).labelsHidden()
            if way == .plan { plan } else { keyForm }
            Divider()
            HStack {
                Text(app.connections.claudeLine).foregroundStyle(.secondary)
                Spacer()
                Button("Check again") { app.connections.checkClaude(app.ws) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear { app.connections.findClaude(app.ws); app.connections.checkClaude(app.ws) }
    }

    @ViewBuilder private var plan: some View {
        if hasKey {
            Text("Cutroom is using your API key. Remove it to use your Claude plan instead.")
            Button("Remove the key") { remove() }
        } else {
            Text("Cutroom uses Claude Code on this Mac. Sign in there once:")
            VStack(alignment: .leading, spacing: 10) {
                Text("1. Open Terminal.")
                HStack {
                    Text("2. Paste this and press Return:")
                    Text(command).font(.body.monospaced()).textSelection(.enabled)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                }
                Text("3. Sign in on the page Claude Code opens, then come back here.")
            }
            Button("Open Terminal") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
            }
            Text("Needs a paid Claude plan. Cutroom's work counts towards your plan's limits.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var keyForm: some View {
        if hasKey {
            Text("Using the key that ends in \(String(APIKey.current?.suffix(4) ?? "")).")
            Button("Remove the key") { remove() }
        } else {
            HStack {
                SecureField("sk-ant-…", text: $key).textFieldStyle(.roundedBorder).onSubmit(save)
                if checking { ProgressView().controlSize(.small) }
                Button("Save", action: save).disabled(checking || key.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Link("Get a key from Anthropic", destination: URL(string: "https://platform.claude.com/settings/keys")!)
        }
        if let problem { Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        Text("Anthropic bills you for what you use. The key stays in this Mac's keychain and is only given to Claude Code.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !checking, !k.isEmpty else { return }
        checking = true; problem = nil
        Task { @MainActor in
            problem = await APIKey.problem(k)
            checking = false
            guard problem == nil else { return }
            guard APIKey.save(k) else { problem = "Couldn't save the key in the keychain."; return }
            key = ""; hasKey = true
            changed()
        }
    }

    private func remove() {
        APIKey.save(nil)
        hasKey = false
        changed()
    }

    /// The other way of paying: what was known about the sign-in no longer holds.
    private func changed() {
        app.connections.claude = .unknown
        app.connections.checkedClaude = false
        app.setup?.claudeTested = false
        app.connections.checkClaude(app.ws)
    }
}
