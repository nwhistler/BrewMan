import AppKit
import BrewManCore
import Foundation
import UserNotifications

/// Posts the "updates available" notification. Needs the real .app bundle: a bare
/// `swift run` binary has no bundle identifier and cannot use notifications.
@MainActor
enum UpdateNotifier {
    static let lastSignatureKey = "updateNotice.signature"
    static let lastDateKey = "updateNotice.date"

    static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    /// Asks the user for permission. Call from the foreground, where the system prompt is visible.
    static func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func isAuthorized() async -> Bool {
        guard isAvailable else { return false }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    /// Checks for outdated packages and notifies if the policy allows (or `force` is set).
    /// With `refreshIndex`, runs `brew update` first, as the daily background job does.
    @discardableResult
    static func checkAndNotify(refreshIndex: Bool, force: Bool = false) async -> [OutdatedPackage] {
        if refreshIndex { _ = try? await BrewRunner.update { _ in } }
        guard let packages = try? await BrewRunner.outdated() else { return [] }
        await notifyIfNeeded(packages, force: force)
        return packages
    }

    static func notifyIfNeeded(_ packages: [OutdatedPackage], force: Bool = false) async {
        guard await isAuthorized() else { return }
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: lastDateKey) as? Date
        let allowed = force
            ? !packages.isEmpty
            : UpdateNotificationPolicy.shouldNotify(
                packages: packages, lastSignature: defaults.string(forKey: lastSignatureKey), lastDate: last)
        guard allowed else { return }

        let message = UpdateNotificationPolicy.message(for: packages)
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.userInfo = ["action": "upgrades"]
        // One identifier, so a newer notice replaces an old one instead of stacking.
        let request = UNNotificationRequest(identifier: "brewman.updates", content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            defaults.set(UpdateNotificationPolicy.signature(packages), forKey: lastSignatureKey)
            defaults.set(Date(), forKey: lastDateKey)
        } catch {
            // No notification, and the time is not recorded, so the next check tries again.
        }
    }
}

/// `BrewMan --check-updates`, run by the daily launchd agent: no window, no Dock icon.
enum HeadlessCheck {
    @MainActor static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await UpdateNotifier.checkAndNotify(refreshIndex: true)
            exit(0)
        }
        app.run()
    }
}
