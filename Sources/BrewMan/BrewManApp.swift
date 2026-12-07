import AppKit
import BrewManCore
import SwiftUI
import UserNotifications

/// `swift run` launches a bare executable that macOS treats as a background process,
/// so ask for a regular app presence (Dock icon, key window). Harmless inside the .app bundle.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        if UpdateNotifier.isAvailable { UNUserNotificationCenter.current().delegate = self }
    }

    /// Show the banner even when the app is in front.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner] }

    /// Clicking the notification opens the Upgrades sheet.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { AppModel.shared.openUpgrades() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
}

/// Entry point: `--check-updates` is the daily background run (no window); anything else is the app.
@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--check-updates") {
            MainActor.assumeIsolated { HeadlessCheck.run() }
        } else {
            BrewManApp.main()
        }
    }
}

struct BrewManApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup("Brew Man") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 480)
                .task {
                    model.offerSetupIfNeeded()
                    model.reload()
                    await model.watchForUpdates()
                }
                .task { await model.watchForAppUpdates() }
        }
        Settings { SettingsView() }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Reload Brewfiles") { model.reload() }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Set Up Brewfile…") { model.showingSetup = true }
                Button("Check Bundle") { Task { await model.checkBundle() } }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }
    }
}
