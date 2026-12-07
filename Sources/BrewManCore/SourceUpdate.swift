import Foundation

/// Newer commits in the source checkout than the ones the running app was built from.
public struct SourceUpdateInfo: Sendable, Equatable {
    public let builtCommit: String
    public let headCommit: String
    /// Commit subjects since the build, newest first. Empty when git cannot relate the two.
    public let changes: [String]
}

public enum SourceUpdate {
    /// Returns nil when the source is at (or git cannot read) the commit the app was built from.
    public static func check(sourcePath: String, builtCommit: String) async -> SourceUpdateInfo? {
        guard !builtCommit.isEmpty else { return nil }
        func git(_ args: [String]) async -> BrewCommandResult? {
            try? await BrewRunner.run(["-C", sourcePath] + args, executable: "/usr/bin/git",
                                      extraEnvironment: ["GIT_TERMINAL_PROMPT": "0"])
        }
        guard let head = await git(["rev-parse", "HEAD"]), head.succeeded else { return nil }
        let headCommit = head.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !headCommit.isEmpty, headCommit != builtCommit else { return nil }

        var changes: [String] = []
        if let log = await git(["log", "--format=%s", "\(builtCommit)..HEAD"]), log.succeeded {
            changes = log.output.split(whereSeparator: \.isNewline).map(String.init)
            // HEAD is an ancestor of the build (for example after a checkout back): nothing newer.
            if changes.isEmpty { return nil }
        }
        return SourceUpdateInfo(builtCommit: builtCommit, headCommit: headCommit, changes: changes)
    }
}
