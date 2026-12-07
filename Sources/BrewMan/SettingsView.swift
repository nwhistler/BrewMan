import BrewManCore
import SwiftUI

struct SettingsView: View {
    @State private var dailyCheck = UpdateAgent.isInstalled
    @State private var message: String?
    @State private var working = false

    private var executable: String? {
        UpdateNotifier.isAvailable ? Bundle.main.executablePath : nil
    }

    var body: some View {
        Form {
            Section("Updates") {
                Toggle("Notify me once a day when updates are available", isOn: Binding(
                    get: { dailyCheck },
                    set: { on in Task { await setDailyCheck(on) } }
                ))
                .disabled(working || executable == nil)

                Text("A background job runs each day at 10:00, even when Brew Man is closed. If the Mac is asleep then, it runs when it wakes. You are told at most once a day, and the same list is repeated only after three days.")
                    .font(.caption).foregroundStyle(.secondary)

                HStack {
                    Button("Check Now") { Task { await checkNow() } }
                        .disabled(working || executable == nil)
                    if working { ProgressView().controlSize(.small) }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
                if executable == nil {
                    Text("Notifications need the built app. Run scripts/bundle.sh and open build/BrewMan.app.")
                        .font(.callout).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .padding(.bottom, 8)
    }

    private func setDailyCheck(_ on: Bool) async {
        guard let executable else { return }
        working = true
        defer { working = false }
        message = nil
        do {
            if on {
                guard await UpdateNotifier.requestAuthorization() else {
                    message = "Notifications are off for Brew Man. Allow them in System Settings → Notifications."
                    dailyCheck = false
                    return
                }
                try UpdateAgent.install(executable: executable)
                message = "Daily check set up. It points at \(executable); if you move the app, switch this off and on again."
            } else {
                try UpdateAgent.uninstall()
                message = "Daily check turned off."
            }
            dailyCheck = UpdateAgent.isInstalled
        } catch {
            message = error.localizedDescription
            dailyCheck = UpdateAgent.isInstalled
        }
    }

    private func checkNow() async {
        working = true
        defer { working = false }
        guard await UpdateNotifier.requestAuthorization() else {
            message = "Notifications are off for Brew Man. Allow them in System Settings → Notifications."
            return
        }
        let packages = await UpdateNotifier.checkAndNotify(refreshIndex: false, force: true)
        message = packages.isEmpty ? "Everything is up to date, so there is nothing to notify." : "Notification sent for \(packages.count) package\(packages.count == 1 ? "" : "s")."
    }
}
