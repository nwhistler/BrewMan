import Foundation

/// What `brew bundle cleanup` (a dry run unless `--force` is given) says it would remove.
public struct CleanupPlan: Sendable, Equatable {
    public struct Section: Sendable, Equatable, Identifiable {
        public let title: String
        /// The Brewfile category an item belongs to, when it is one the Brewfiles can hold.
        public let kind: BrewfileKind?
        public let items: [String]
        public var id: String { title }
    }

    public let sections: [Section]

    /// Items that are installed but not in the Brewfiles, which "Keep" can add.
    public var removals: [(kind: BrewfileKind, name: String)] {
        sections.flatMap { section in
            section.kind.map { kind in section.items.map { (kind: kind, name: $0) } } ?? []
        }
    }

    public var isEmpty: Bool { sections.allSatisfy { $0.items.isEmpty } }

    public static func parse(_ output: String) -> CleanupPlan {
        var sections: [Section] = []
        var title: String?
        var items: [String] = []

        func flush() {
            if let title, !items.isEmpty {
                sections.append(Section(title: title, kind: kind(forTitle: title), items: items))
            }
            title = nil
            items = []
        }

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Would "), line.hasSuffix(":") {
                flush()
                title = String(line.dropFirst("Would ".count).dropLast())
            } else if line.hasPrefix("Run `brew bundle cleanup") {
                flush()
            } else if let current = title, !line.isEmpty {
                if kind(forTitle: current) != nil {
                    items.append(contentsOf: line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init))
                } else if line.hasPrefix("Would remove:") {
                    items.append(String(line.dropFirst("Would remove:".count)).trimmingCharacters(in: .whitespaces))
                } else {
                    items.append(line)
                }
            }
        }
        flush()
        return CleanupPlan(sections: sections)
    }

    private static func kind(forTitle title: String) -> BrewfileKind? {
        let lower = title.lowercased()
        if lower.contains("formula") { return .brew }
        if lower.contains("cask") { return .cask }
        if lower.contains("untap") || lower.contains("tap") && !lower.contains("brew cleanup") { return .tap }
        if lower.contains("mac app store") || lower.contains("mas") { return .mas }
        return nil
    }
}

extension BrewRunner {
    /// Dry run only: never passes `--force`, so nothing is removed.
    public static func cleanupPreview(brewfile: URL) async throws -> CleanupPlan {
        let result = try await run(["bundle", "cleanup", "--file=\(brewfile.path)"])
        return CleanupPlan.parse(result.output)
    }
}

/// One item the user has chosen to remove.
public struct RemovalItem: Hashable, Sendable {
    public let kind: BrewfileKind
    public let name: String

    public init(kind: BrewfileKind, name: String) {
        self.kind = kind
        self.name = name
    }

    /// The brew command that removes exactly this item, or nil for kinds brew cannot remove
    /// (App Store apps) and for names that could be read as a flag.
    public var command: [String]? {
        guard !name.isEmpty, !name.hasPrefix("-") else { return nil }
        switch kind {
        case .brew: return ["uninstall", "--formula", name]
        case .cask: return ["uninstall", "--cask", name]
        case .tap: return ["untap", name]
        case .mas: return nil
        }
    }
}

extension BrewRunner {
    /// Casks first, then formulae, then taps (a tap cannot go while something from it remains).
    public static func removalOrder(_ items: [RemovalItem]) -> [RemovalItem] {
        let rank: [BrewfileKind: Int] = [.cask: 0, .brew: 1, .tap: 2, .mas: 3]
        return items.filter { $0.command != nil }
            .sorted { (rank[$0.kind] ?? 9, $0.name) < (rank[$1.kind] ?? 9, $1.name) }
    }

    /// Removes only the chosen items, one `brew` call each, so nothing outside the list is
    /// touched (unlike `brew bundle cleanup --force`, which also runs `brew cleanup`).
    /// Returns each item with its exit code. A failure does not stop the rest.
    public static func remove(
        _ items: [RemovalItem],
        useAskpass: Bool = true,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws -> [(item: RemovalItem, exitCode: Int32)] {
        var extra: [String: String] = [:]
        if useAskpass { extra["SUDO_ASKPASS"] = try Askpass.install().path }
        var results: [(RemovalItem, Int32)] = []
        for item in removalOrder(items) {
            try Task.checkCancellation()
            guard let command = item.command else { continue }
            onOutput("$ brew \(command.joined(separator: " "))\n")
            let code = try await stream(command, extraEnvironment: extra, onOutput: onOutput)
            onOutput(code == 0 ? "\n" : "(exit \(code))\n\n")
            results.append((item, code))
        }
        return results
    }
}
