import Foundation

public struct BrewCommandResult: Sendable, Equatable {
    public let exitCode: Int32
    public let output: String

    public var succeeded: Bool { exitCode == 0 }
}

public struct BundleCheckResult: Sendable, Equatable {
    public let satisfied: Bool
    /// Lines Homebrew prints as `→ Cask foo needs to be installed or updated.`
    public let missing: [String]
    public let output: String
}

public enum BrewRunnerError: Error, LocalizedError, Sendable {
    case brewNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .brewNotFound(let path): "Homebrew was not found at \(path)."
        }
    }
}

/// Runs `/opt/homebrew/bin/brew` directly. This deliberately bypasses the `brew()` shell
/// function in `~/.zshrc`, so the old analyzer hook never runs.
///
/// Note: commands that need `sudo` (some casks, such as Tunnelblick and Logi Options+)
/// cannot prompt for a password from a GUI app. That is handled when install is added.
public enum BrewRunner {
    public static let brewPath = "/opt/homebrew/bin/brew"

    public static func run(_ arguments: [String]) async throws -> BrewCommandResult {
        guard FileManager.default.isExecutableFile(atPath: brewPath) else {
            throw BrewRunnerError.brewNotFound(brewPath)
        }

        // A GUI app does not inherit the shell's PATH, so set one that brew's helpers need.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["HOMEBREW_NO_ENV_HINTS"] = "1"
        let finalEnvironment = environment

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: brewPath)
                process.arguments = arguments
                process.environment = finalEnvironment

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                // Read before waiting so a full pipe buffer cannot block the child.
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: BrewCommandResult(
                    exitCode: process.terminationStatus,
                    output: String(decoding: data, as: UTF8.self)
                ))
            }
        }
    }

    public static func bundleCheck(brewfile: URL) async throws -> BundleCheckResult {
        let result = try await run(["bundle", "check", "--file=\(brewfile.path)", "--verbose"])
        return parseBundleCheck(result.output, exitCode: result.exitCode)
    }

    public static func parseBundleCheck(_ output: String, exitCode: Int32) -> BundleCheckResult {
        let missing = output
            .split(whereSeparator: \.isNewline)
            .compactMap { line -> String? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("→") else { return nil }
                return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
        return BundleCheckResult(
            satisfied: exitCode == 0 && missing.isEmpty,
            missing: missing,
            output: output
        )
    }
}
