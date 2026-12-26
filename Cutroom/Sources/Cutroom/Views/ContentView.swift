import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            if app.needsFolder {
                WelcomeView()
            } else if let setup = app.setup {
                SetupView(model: setup)
            } else {
                NavigationSplitView {
                    EpisodeListView()
                        .navigationSplitViewColumnWidth(min: 200, ideal: 240)
                } detail: {
                    if let s = app.session {
                        EpisodeView(session: s).id(s.name)
                    } else {
                        ContentUnavailableView("Pick an episode", systemImage: "film.stack",
                                               description: Text("Or drop a folder of clips here to import a new one."))
                    }
                }
            }
        }
        .sheet(isPresented: $app.showImport) { ImportSheet() }
        .sheet(isPresented: $app.showShortcuts) { ShortcutsSheet() }
        .sheet(isPresented: $app.showSignIn) { ClaudeSignInSheet() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Back from signing in in Terminal.
            if !app.needsFolder, app.connections.needsLogin || app.showSignIn { app.connections.checkClaude(app.ws) }
        }
        .sheet(item: $app.postPlan) { plan in
            ScheduleSheet(plan: plan) { caption, when in
                let s = app.session?.name == plan.episode ? app.session! : EpisodeSession(name: plan.episode, ws: app.ws)
                EpisodePipeline(app: app, session: s).schedule(plan, caption: caption, when: when)
            }
        }
        .alert("Cutroom", isPresented: Binding(get: { app.message != nil }, set: { if !$0 { app.message = nil } })) {
            Button("OK") { app.message = nil }
        } message: {
            Text(app.message ?? "")
        }
    }
}

/// One episode: action bar on top, player + transcript in the middle, timeline at the bottom (Cut),
/// or the finished draft with its QA report (Review). The log drawer slides up from the bottom.
struct EpisodeView: View {
    @Environment(AppState.self) private var app
    @Bindable var session: EpisodeSession

    var body: some View {
        VStack(spacing: 0) {
            ActionBar(session: session)
            Divider()
            if let err = session.loadError {
                Text(err).font(.caption).foregroundStyle(.red).padding(4)
            }
            switch session.mode {
            case .cut:
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        PlayerView(session: session).frame(minWidth: 300, maxWidth: .infinity)
                        Divider()
                        SidePane(session: session).frame(width: 380)
                    }
                    .frame(minHeight: 300, maxHeight: .infinity)
                    Divider()
                    TimelineView(session: session).frame(height: 266)
                }
            case .review:
                ReviewView(session: session)
            }
            if app.showLog, let job = app.job {
                Divider()
                LogDrawer(job: job).frame(height: 200)
            }
        }
        .task {
            // The render, or a change from the terminal, can turn Review green or yellow at any time.
            while !Task.isCancelled {
                session.refreshReviewState()
                session.listenIfNeeded()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
