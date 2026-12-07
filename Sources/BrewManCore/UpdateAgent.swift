import Foundation

/// When to tell the user about outdated packages. A daily check should not nag:
/// at most one notification per 20 hours, and the same list is repeated only after 3 days.
public enum UpdateNotificationPolicy {
    public static let minimumInterval: TimeInterval = 20 * 3600
    public static let repeatInterval: TimeInterval = 3 * 24 * 3600

    public static func signature(_ packages: [OutdatedPackage]) -> String {
        packages.map { "\($0.id)@\($0.current)" }.sorted().joined(separator: ",")
    }

    public static func shouldNotify(
        packages: [OutdatedPackage], lastSignature: String?, lastDate: Date?, now: Date = Date()
    ) -> Bool {
        guard !packages.isEmpty else { return false }
        guard let lastDate else { return true }
        let elapsed = now.timeIntervalSince(lastDate)
        if elapsed < minimumInterval { return false }
        return signature(packages) != lastSignature || elapsed >= repeatInterval
    }

    public static func message(for packages: [OutdatedPackage]) -> (title: String, body: String) {
        let names = packages.map(\.name).sorted()
        let shown = names.prefix(4).joined(separator: ", ")
        let more = names.count > 4 ? " and \(names.count - 4) more" : ""
        let count = packages.count
        return ("Homebrew updates available",
                "\(count) package\(count == 1 ? "" : "s") can be upgraded: \(shown)\(more).")
    }
}

/// A launchd agent that runs `BrewMan --check-updates` once a day, so the notification
/// arrives even when the app is closed. launchd runs a missed job when the Mac wakes.
public enum UpdateAgent {
    public static let label = "com.nate.BrewMan.updatecheck"

    public static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/LaunchAgents/\(label).plist")
    }

    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    public static func plist(executable: String, hour: Int = 10, minute: Int = 0) throws -> Data {
        let logs = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/BrewMan-updatecheck.log").path
        let dictionary: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable, "--check-updates"],
            "StartCalendarInterval": ["Hour": hour, "Minute": minute],
            "RunAtLoad": false,
            "ProcessType": "Background",
            "StandardOutPath": logs,
            "StandardErrorPath": logs,
        ]
        return try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
    }

    public static func install(executable: String, hour: Int = 10, minute: Int = 0) throws {
        let url = plistURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try plist(executable: executable, hour: hour, minute: minute).write(to: url, options: .atomic)
        _ = launchctl(["bootout", "gui/\(getuid())/\(label)"])  // ok if it was not loaded
        let result = launchctl(["bootstrap", "gui/\(getuid())", url.path])
        if result.status != 0 { throw BrewRunnerError.commandFailed("launchctl: \(result.output)") }
    }

    public static func uninstall() throws {
        _ = launchctl(["bootout", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(at: plistURL)
    }

    @discardableResult
    private static func launchctl(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
