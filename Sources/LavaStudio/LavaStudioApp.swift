import SwiftUI
import AppKit

@main
struct LavaStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("LAVA Studio") {
            RootView()
                .environment(model)
                .environment(model.library)
                .environment(model.artists)
                .frame(minWidth: 1100, minHeight: 720)
                .tint(Theme.accent)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add References…") { model.library.addWithPanel() }.keyboardShortcut("o")
                Button("Link Folder…") { model.library.linkFolderWithPanel() }.keyboardShortcut("l", modifiers: [.command, .shift])
            }
            CommandMenu("Study") {
                Button("Start Session") { model.startSession() }.keyboardShortcut(.return, modifiers: [.command])
                    .disabled(model.session != nil)
                Button("Analyze an Image…") { model.analyzeWithPanel() }.keyboardShortcut("a", modifiers: [.command, .shift])
                Button("Rescan Folders") { model.library.rescan() }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum Theme {
    static let accent = Color(red: 0.86, green: 0.36, blue: 0.13)
    static let hudAccent = Color(red: 1.0, green: 0.62, blue: 0.35)
    static let studyBackground = Color(red: 0.07, green: 0.07, blue: 0.075)
    static let panel = Color(red: 0.11, green: 0.11, blue: 0.12)
}
