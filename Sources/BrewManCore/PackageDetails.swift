import Foundation

public struct ReleaseLink: Sendable, Equatable {
    public let url: URL
    /// "Release notes" for a GitHub/GitLab releases page, otherwise "Homepage" or "App Store page".
    public let label: String
    public let isReleaseNotes: Bool
}

/// What Homebrew (or the App Store) says about one package, for the detail pane.
public struct PackageDetails: Sendable, Equatable {
    public var description: String?
    public var homepage: URL?
    public var latestVersion: String?
    /// nil when the package is not installed.
    public var installedVersion: String?
    public var releaseLink: ReleaseLink?

    public var isInstalled: Bool { installedVersion != nil }
    public var isOutdated: Bool {
        guard let installedVersion, let latestVersion else { return false }
        return installedVersion != latestVersion
    }
}

public enum PackageDetailsLoader {
    /// A releases page when the project lives on GitHub or GitLab (found from the source or
    /// download URL, then the homepage); otherwise the homepage.
    public static func releaseLink(candidates: [String?], homepage: String?) -> ReleaseLink? {
        for text in candidates.compactMap({ $0 }) + [homepage].compactMap({ $0 }) {
            if let link = hostedReleases(text) { return link }
        }
        if let homepage, let url = URL(string: homepage), url.scheme?.hasPrefix("http") == true {
            return ReleaseLink(url: url, label: "Homepage", isReleaseNotes: false)
        }
        return nil
    }

    private static func hostedReleases(_ text: String) -> ReleaseLink? {
        guard let url = URL(string: text), let host = url.host?.lowercased(),
              host == "github.com" || host == "www.github.com" || host == "gitlab.com" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return nil }
        let repo = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        let reserved: Set<String> = ["sponsors", "orgs", "login", "settings", "apps", "marketplace"]
        guard !reserved.contains(parts[0].lowercased()) else { return nil }
        let isGitLab = host == "gitlab.com"
        let path = "https://\(isGitLab ? "gitlab.com" : "github.com")/\(parts[0])/\(repo)" + (isGitLab ? "/-/releases" : "/releases")
        return URL(string: path).map { ReleaseLink(url: $0, label: "Release notes", isReleaseNotes: true) }
    }

    /// Cask versions look like `9.6.0,46406`; show them as `9.6.0 (46406)`.
    public static func display(version: String) -> String {
        guard let comma = version.firstIndex(of: ",") else { return version }
        return "\(version[..<comma]) (\(version[version.index(after: comma)...]))"
    }

    /// Parses `brew info --json=v2` for any mix of formulae and casks, keyed by `kind:name`.
    public static func parseInfo(_ json: Data) -> [String: PackageDetails] {
        struct Url: Decodable { let url: String? }
        struct Urls: Decodable { let stable: Url?; let head: Url? }
        struct Versions: Decodable { let stable: String? }
        struct Installed: Decodable { let version: String? }
        struct Formula: Decodable {
            let name: String
            let desc: String?
            let homepage: String?
            let versions: Versions?
            let revision: Int?
            let linked_keg: String?
            let installed: [Installed]?
            let urls: Urls?
        }
        struct Cask: Decodable {
            let token: String
            let desc: String?
            let homepage: String?
            let version: String?
            let installed: String?
            let url: String?
        }
        struct Root: Decodable { let formulae: [Formula]; let casks: [Cask] }
        guard let root = try? JSONDecoder().decode(Root.self, from: json) else { return [:] }

        var result: [String: PackageDetails] = [:]
        for f in root.formulae {
            var latest = f.versions?.stable
            if let current = latest, let revision = f.revision, revision > 0 { latest = "\(current)_\(revision)" }
            let installed = f.linked_keg ?? f.installed?.last?.version
            result["brew:\(f.name)"] = PackageDetails(
                description: f.desc, homepage: f.homepage.flatMap(URL.init(string:)),
                latestVersion: latest, installedVersion: installed,
                releaseLink: releaseLink(candidates: [f.urls?.stable?.url, f.urls?.head?.url], homepage: f.homepage))
        }
        for c in root.casks {
            result["cask:\(c.token)"] = PackageDetails(
                description: c.desc, homepage: c.homepage.flatMap(URL.init(string:)),
                latestVersion: c.version.map(display), installedVersion: c.installed.map(display),
                releaseLink: releaseLink(candidates: [c.url], homepage: c.homepage))
        }
        return result
    }

    /// `mas info <id>`: lines like `Version ▁▁▁▁ 27.2` and `From ▁▁▁ https://apps.apple.com/...`.
    public static func parseMasInfo(_ output: String) -> PackageDetails {
        func value(_ key: String) -> String? {
            for line in output.split(whereSeparator: \.isNewline) where line.hasPrefix(key + " ") {
                let rest = line.dropFirst(key.count).drop(while: { $0 == " " || $0 == "\u{2581}" })
                return rest.trimmingCharacters(in: .whitespaces)
            }
            return nil
        }
        let page = value("From").flatMap(URL.init(string:))
        return PackageDetails(
            description: nil, homepage: page, latestVersion: value("Version"), installedVersion: nil,
            releaseLink: page.map { ReleaseLink(url: $0, label: "App Store page", isReleaseNotes: false) })
    }

    /// Installed App Store versions from `mas list` (` 497799835  Xcode  (27.2)`), keyed by id.
    public static func parseMasList(_ output: String) -> [Int: String] {
        var result: [Int: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " "), let id = Int(trimmed[..<space]),
                  let open = trimmed.lastIndex(of: "("), let close = trimmed.lastIndex(of: ")"), open < close
            else { continue }
            result[id] = String(trimmed[trimmed.index(after: open)..<close])
        }
        return result
    }

    public static func details(for entry: BrewEntry) async throws -> PackageDetails? {
        switch entry.kind {
        case .brew, .cask:
            let flag = entry.kind == .cask ? "--cask" : "--formula"
            let output = try await BrewRunner.run(["info", "--json=v2", flag, entry.name]).output
            guard let start = output.firstIndex(of: "{") else { return nil }
            return parseInfo(Data(output[start...].utf8))["\(entry.kind.rawValue):\(entry.shortName)"]
                ?? parseInfo(Data(output[start...].utf8)).values.first
        case .mas:
            guard let id = entry.masID else { return nil }
            var details = parseMasInfo(try await BrewRunner.run(["info", String(id)], executable: BrewRunner.masPath).output)
            let list = try await BrewRunner.run(["list"], executable: BrewRunner.masPath).output
            details.installedVersion = parseMasList(list)[id]
            return details
        case .tap:
            let parts = entry.name.split(separator: "/")
            guard parts.count == 2, let url = URL(string: "https://github.com/\(parts[0])/homebrew-\(parts[1].replacingOccurrences(of: "homebrew-", with: ""))")
            else { return nil }
            return PackageDetails(homepage: url, releaseLink: ReleaseLink(url: url, label: "GitHub", isReleaseNotes: false))
        }
    }

    /// Release links for a list of packages in two brew calls (formulae, casks), for the upgrade list.
    public static func releaseLinks(for packages: [OutdatedPackage]) async -> [String: ReleaseLink] {
        var links: [String: ReleaseLink] = [:]
        for (kind, flag) in [(BrewfileKind.brew, "--formula"), (.cask, "--cask")] {
            let names = packages.filter { $0.kind == kind && !$0.name.hasPrefix("-") }.map(\.name)
            guard !names.isEmpty,
                  let output = try? await BrewRunner.run(["info", "--json=v2", flag] + names).output,
                  let start = output.firstIndex(of: "{") else { continue }
            for (key, details) in parseInfo(Data(output[start...].utf8)) {
                if let link = details.releaseLink { links[key] = link }
            }
        }
        return links
    }
}
