import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when run as a bare SwiftPM executable (swift run) so the window comes to the front.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct CutroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var app = AppState()

    var body: some Scene {
        Window("Cutroom", id: "main") {
            ContentView()
                .environment(app)
                .frame(minWidth: 930, minHeight: 672)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Import Clips…") { app.showImport = true }.keyboardShortcut("i").disabled(app.needsFolder || app.setup != nil)
                Button("Choose Project Folder…") { app.chooseRoot() }.disabled(app.job?.running == true)
                Button("Set Up Cutroom…") { app.startSetup() }.disabled(app.needsFolder || app.setup != nil || app.job?.running == true)
                Button("Refresh") { app.refreshAll() }.keyboardShortcut("r").disabled(app.needsFolder)
                Button("Log In to Claude…") { app.logIn() }.disabled(app.needsFolder || app.connections.loggingIn)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { app.session?.undo() }
                    .keyboardShortcut("z")
                    .disabled(!(app.session?.canUndo ?? false))
                Button("Redo") { app.session?.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!(app.session?.canRedo ?? false))
            }
            CommandGroup(replacing: .help) {
                Button("Cutroom Help") { app.showShortcuts = true }.keyboardShortcut("/")
            }
            CommandGroup(after: .toolbar) {
                Button("Cut") { app.session?.mode = .cut }
                    .keyboardShortcut("1")
                    .disabled(app.session == nil)
                Button("Review") { app.session?.mode = .review }
                    .keyboardShortcut("2")
                    .disabled(app.session == nil)
                Button(app.showLog ? "Hide Log" : "Show Log") { app.showLog.toggle() }.keyboardShortcut("l")
            }
        }
    }
}
