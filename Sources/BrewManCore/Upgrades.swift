import Foundation

public struct OutdatedPackage: Identifiable, Hashable, Sendable {
    public let kind: BrewfileKind
    public let name: String
    public let installed: String
    public let current: String
    public var id: String { "\(kind.rawValue):\(name)" }

    /// The command that upgrades just this package, or nil for a name that could be read as a flag.
    public var command: [String]? {
        guard !name.isEmpty, !name.hasPrefix("-"), kind == .brew || kind == .cask else { return nil }
        return ["upgrade", kind == .cask ? "--cask" : "--formula", name]
    }
}

extension BrewRunner {
    public static func parseOutdated(_ output: String) -> [OutdatedPackage] {
        struct Root: Decodable {
            struct Item: Decodable {
                let name: String
                let installed_versions: [String]
                let current_version: String
                let pinned: Bool?
            }
            let formulae: [Item]
            let casks: [Item]
        }
        // Warnings can come before the JSON on the merged stream.
        guard let start = output.firstIndex(of: "{"),
              let root = try? JSONDecoder().decode(Root.self, from: Data(output[start...].utf8))
        else { return [] }
        func map(_ items: [Root.Item], _ kind: BrewfileKind) -> [OutdatedPackage] {
            items.filter { $0.pinned != true }.map {
                OutdatedPackage(kind: kind, name: $0.name,
                                installed: $0.installed_versions.last ?? "?", current: $0.current_version)
            }
        }
        return map(root.casks, .cask) + map(root.formulae, .brew)
    }

    /// Lists packages Homebrew's local index says are out of date. Pinned ones are left out.
    public static func outdated() async throws -> [OutdatedPackage] {
        let result = try await run(["outdated", "--json=v2"])
        let parsed = parseOutdated(result.output)
        if parsed.isEmpty, !result.succeeded, !result.output.contains("{") {
            throw BrewRunnerError.commandFailed(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parsed
    }

    /// `brew update`, to refresh Homebrew's index before checking for upgrades.
    public static func update(onOutput: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        try await stream(["update"], onOutput: onOutput)
    }

    /// Upgrades only the chosen packages, one `brew upgrade` each. A failure does not stop the rest.
    public static func upgrade(
        _ packages: [OutdatedPackage],
        useAskpass: Bool = true,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws -> [(package: OutdatedPackage, exitCode: Int32)] {
        var extra: [String: String] = [:]
        if useAskpass { extra["SUDO_ASKPASS"] = try Askpass.install().path }
        var results: [(OutdatedPackage, Int32)] = []
        for package in packages {
            try Task.checkCancellation()
            guard let command = package.command else { continue }
            onOutput("$ brew \(command.joined(separator: " "))\n")
            let code = try await stream(command, extraEnvironment: extra, onOutput: onOutput)
            onOutput(code == 0 ? "\n" : "(exit \(code))\n\n")
            results.append((package, code))
        }
        return results
    }
}

/// Splits brew output into ordinary lines and warning blocks, so logs can hide or dim warnings.
/// A block starts at a line beginning `Warning:` and runs over the indented and
/// `Report this issue` lines after it, up to the next blank line.
public enum LogFormat {
    public struct Line: Equatable, Sendable {
        public let text: String
        public let isWarning: Bool
    }

    public static func classify(_ log: String) -> [Line] {
        var lines: [Line] = []
        var inWarning = false
        for text in log.components(separatedBy: "\n") {
            if text.hasPrefix("Warning:") {
                inWarning = true
                lines.append(Line(text: text, isWarning: true))
            } else if inWarning, text.hasPrefix(" ") || text.hasPrefix("\t") || text.hasPrefix("Report this issue") {
                lines.append(Line(text: text, isWarning: true))
            } else {
                // The blank line closing a warning block belongs to the block.
                let closes = inWarning && text.isEmpty
                inWarning = false
                lines.append(Line(text: text, isWarning: closes))
            }
        }
        return lines
    }

    /// The log without warning blocks, plus how many lines were hidden.
    public static func withoutWarnings(_ log: String) -> (text: String, hidden: Int) {
        let lines = classify(log)
        let kept = lines.filter { !$0.isWarning }
        return (kept.map(\.text).joined(separator: "\n"), lines.count - kept.count)
    }
}
