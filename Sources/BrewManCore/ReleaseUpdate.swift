import CryptoKit
import Foundation

/// A published GitHub release of Brew Man.
public struct ReleaseInfo: Sendable, Equatable {
    public let tag: String
    public let version: String
    public let notes: String
    public let zipURL: URL
    public let checksumURL: URL?
    public let pageURL: URL?
}

/// Checks GitHub for a newer release, downloads it, verifies it and swaps it in.
public enum ReleaseUpdate {
    public static let repository = "nwhistler/BrewMan"
    public static let bundleIdentifier = "com.nate.BrewMan"

    /// Compares dotted versions: `0.10.0` is newer than `0.9.2`. A leading `v` and anything
    /// after a `-` are ignored.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ text: String) -> [Int] {
            var t = text.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
            if let dash = t.firstIndex(of: "-") { t = String(t[..<dash]) }
            return t.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Reads GitHub's `releases/latest` JSON. Needs a `BrewMan-*.zip` asset; a `.sha256` asset is used to verify it.
    public static func parseLatest(_ data: Data) -> ReleaseInfo? {
        struct Asset: Decodable { let name: String; let browser_download_url: String }
        struct Release: Decodable {
            let tag_name: String
            let body: String?
            let html_url: String?
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              release.draft != true, release.prerelease != true,
              let zip = release.assets.first(where: { $0.name.hasPrefix("BrewMan-") && $0.name.hasSuffix(".zip") }),
              let zipURL = URL(string: zip.browser_download_url), zipURL.scheme == "https"
        else { return nil }
        let checksum = release.assets.first { $0.name == zip.name + ".sha256" }
            .flatMap { URL(string: $0.browser_download_url) }
        var version = release.tag_name
        if version.hasPrefix("v") { version.removeFirst() }
        return ReleaseInfo(tag: release.tag_name, version: version,
                           notes: release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                           zipURL: zipURL, checksumURL: checksum, pageURL: release.html_url.flatMap(URL.init(string:)))
    }

    /// The latest release, or nil when there is none yet.
    public static func fetchLatest(repository: String = repository) async throws -> ReleaseInfo? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("BrewMan", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200 else { throw BrewRunnerError.commandFailed("GitHub answered \(http.statusCode).") }
        return parseLatest(data)
    }

    /// True when `file`'s SHA-256 matches the first hex word of `checksumText` (`<hash>  <name>`).
    public static func verify(file: URL, checksumText: String) -> Bool {
        guard let expected = checksumText.split(whereSeparator: { $0 == " " || $0 == "\t" || $0.isNewline }).first?.lowercased(),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return actual == expected
    }

    /// Downloads the zip, checks it against the published checksum, unpacks it and checks the
    /// app inside is the right one. Returns the unpacked `BrewMan.app`.
    public static func download(_ release: ReleaseInfo) async throws -> URL {
        guard let checksumURL = release.checksumURL else {
            throw BrewRunnerError.commandFailed("This release has no checksum file, so it cannot be verified.")
        }
        let work = FileManager.default.temporaryDirectory.appending(path: "BrewMan-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let (downloaded, _) = try await URLSession.shared.download(from: release.zipURL)
        let zip = work.appending(path: "BrewMan.zip")
        try FileManager.default.moveItem(at: downloaded, to: zip)

        let (sumData, _) = try await URLSession.shared.data(from: checksumURL)
        guard verify(file: zip, checksumText: String(decoding: sumData, as: UTF8.self)) else {
            throw BrewRunnerError.commandFailed("The download does not match its checksum, so it was discarded.")
        }

        let unpacked = work.appending(path: "unpacked")
        let unzip = try await BrewRunner.run(["-x", "-k", zip.path, unpacked.path], executable: "/usr/bin/ditto")
        guard unzip.succeeded else { throw BrewRunnerError.commandFailed("Could not unpack the download: \(unzip.output)") }
        let app = unpacked.appending(path: "BrewMan.app")

        let sign = try await BrewRunner.run(["--verify", "--deep", "--strict", app.path], executable: "/usr/bin/codesign")
        guard sign.succeeded else { throw BrewRunnerError.commandFailed("The app's signature is not valid: \(sign.output)") }
        let plist = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard plist?["CFBundleIdentifier"] as? String == bundleIdentifier,
              plist?["CFBundleShortVersionString"] as? String == release.version else {
            throw BrewRunnerError.commandFailed("The downloaded app is not Brew Man \(release.version).")
        }
        return app
    }

    static let replaceScript = """
        #!/bin/bash
        # Brew Man update: wait for the app to quit, swap the new copy in, reopen it.
        NEW="$1"; DEST="$2"; PID="$3"
        trap '' HUP PIPE
        LOG="$HOME/Library/Logs/BrewMan-update.log"
        mkdir -p "$(dirname "$LOG")"
        exec >>"$LOG" 2>&1
        echo "--- $(date): replacing $DEST ---"
        for _ in $(seq 1 120); do kill -0 "$PID" 2>/dev/null || break; sleep 0.25; done
        OLD="$DEST.old"
        rm -rf "$OLD"
        if [ -e "$DEST" ]; then mv "$DEST" "$OLD" || { echo "could not move the old app"; exit 1; }; fi
        if mv "$NEW" "$DEST" 2>/dev/null || ditto "$NEW" "$DEST"; then
            echo "installed"
            open "$DEST"
            sleep 3
            rm -rf "$OLD"
        else
            echo "install failed; restoring"
            rm -rf "$DEST"
            [ -e "$OLD" ] && mv "$OLD" "$DEST"
            open "$DEST"
            exit 1
        fi
        """

    /// Starts the helper that replaces `destination` with `newApp` once process `pid` has quit.
    /// The caller should quit right after this returns.
    public static func startReplacement(newApp: URL, destination: URL, waitingFor pid: Int32) throws {
        let script = FileManager.default.temporaryDirectory.appending(path: "brewman-replace-\(UUID().uuidString).sh")
        try replaceScript.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, newApp.path, destination.path, String(pid)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
    }

    /// Whether the app at `destination` can be replaced by this user (its folder is writable).
    public static func canReplace(_ destination: URL) -> Bool {
        FileManager.default.isWritableFile(atPath: destination.deletingLastPathComponent().path)
    }
}
