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
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .brewNotFound(let path): "\(path) was not found."
        case .commandFailed(let output): output.isEmpty ? "The command failed." : output
        }
    }
}

/// Runs `/opt/homebrew/bin/brew` directly. This deliberately bypasses the `brew()` shell
/// function in `~/.zshrc`, so the old analyzer hook never runs.
///
/// Commands that need `sudo` (some casks, such as Tunnelblick and Logi Options+) get a
/// password dialog through `Askpass` when `useAskpass` is set on `install`.
public enum BrewRunner {
    public static let brewPath = "/opt/homebrew/bin/brew"

    public static let masPath = "/opt/homebrew/bin/mas"

    public static func run(_ arguments: [String], executable: String = brewPath,
                           extraEnvironment: [String: String] = [:]) async throws -> BrewCommandResult {
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw BrewRunnerError.brewNotFound(executable)
        }

        // A GUI app does not inherit the shell's PATH, so set one that brew's helpers need.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["HOMEBREW_NO_ENV_HINTS"] = "1"
        for (key, value) in extraEnvironment { environment[key] = value }
        let finalEnvironment = environment

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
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

    /// Runs brew and reports output as it arrives. Cancelling the task terminates brew.
    /// `onOutput` is called from a background queue with each chunk of text.
    public static func stream(
        _ arguments: [String],
        executable: String = brewPath,
        extraEnvironment: [String: String] = [:],
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws -> Int32 {
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw BrewRunnerError.brewNotFound(executable)
        }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["HOMEBREW_NO_ENV_HINTS"] = "1"
        environment["NONINTERACTIVE"] = "1"
        for (key, value) in extraEnvironment { environment[key] = value }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { onOutput(String(decoding: data, as: UTF8.self)) }
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { finished in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    // Flush anything the handler had not read yet.
                    let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                    if !rest.isEmpty { onOutput(String(decoding: rest, as: UTF8.self)) }
                    continuation.resume(returning: finished.terminationStatus)
                }
                do {
                    try process.run()
                } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// `brew bundle install --no-upgrade`, with live output. With `useAskpass`, casks that
    /// need `sudo` show a password dialog instead of failing.
    public static func install(
        brewfile: URL,
        useAskpass: Bool = true,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws -> Int32 {
        var extra: [String: String] = [:]
        if useAskpass { extra["SUDO_ASKPASS"] = try Askpass.install().path }
        return try await stream(
            ["bundle", "install", "--no-upgrade", "--file=\(brewfile.path)"],
            extraEnvironment: extra, onOutput: onOutput)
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
