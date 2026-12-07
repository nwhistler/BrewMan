import AppKit
import BrewManCore
import SwiftUI

/// `swift run` launches a bare executable that macOS treats as a background process,
/// so ask for a regular app presence (Dock icon, key window). Harmless inside the .app bundle.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
}

@main
struct BrewManApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Brew Man") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 480)
                .task { model.reload() }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Reload Brewfiles") { model.reload() }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Check Bundle") { Task { await model.checkBundle() } }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }
    }
}
