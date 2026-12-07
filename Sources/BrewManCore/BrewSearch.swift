import Foundation

/// One name from `brew search`, tagged with the Brewfile category it would be added to.
public struct SearchResult: Identifiable, Hashable, Sendable {
    public let kind: BrewfileKind
    public let name: String
    /// App Store id, for `mas` results.
    public var masID: Int? = nil
    public var id: String { "\(kind.rawValue):\(name):\(masID.map(String.init) ?? "")" }
}

public struct PackageInfo: Sendable, Equatable {
    public let name: String
    public let description: String?
    public let homepage: String?
}

extension BrewRunner {
    /// Pulls package names out of `brew search` output, ignoring warnings and paths.
    public static func parseSearch(_ output: String, kind: BrewfileKind) -> [SearchResult] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let name = line.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.hasPrefix("/"),
                  name.allSatisfy({ $0.isLetter || $0.isNumber || "@._+-/".contains($0) })
            else { return nil }
            return SearchResult(kind: kind, name: name)
        }
    }

    /// Searches Homebrew formulae and casks (taps already added are included).
    /// Exact matches come first, then shorter names.
    public static func search(_ term: String) async throws -> [SearchResult] {
        let term = term.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return [] }
        async let formulae = run(["search", "--formulae", term])
        async let casks = run(["search", "--casks", term])
        let found = try await parseSearch(formulae.output, kind: .brew)
            + parseSearch(casks.output, kind: .cask)
        let lowered = term.lowercased()
        return found.sorted { a, b in
            let aExact = a.name.lowercased() == lowered, bExact = b.name.lowercased() == lowered
            if aExact != bExact { return aExact }
            return a.name.count < b.name.count
        }
    }

    public static func parseInfo(_ json: Data) -> PackageInfo? {
        struct Root: Decodable {
            struct Item: Decodable {
                let name: String?
                let token: String?
                let desc: String?
                let homepage: String?
            }
            let formulae: [Item]
            let casks: [Item]
        }
        guard let root = try? JSONDecoder().decode(Root.self, from: json),
              let item = root.formulae.first ?? root.casks.first else { return nil }
        return PackageInfo(name: item.name ?? item.token ?? "", description: item.desc, homepage: item.homepage)
    }

    public static func info(for result: SearchResult) async throws -> PackageInfo? {
        let flag = result.kind == .cask ? "--cask" : "--formula"
        let output = try await run(["info", "--json=v2", flag, result.name]).output
        // Warnings can precede the JSON on the merged stream, so start at the first brace.
        guard let start = output.firstIndex(of: "{") else { return nil }
        return parseInfo(Data(output[start...].utf8))
    }
}

extension BrewRunner {
    /// `mas search` lines look like ` 497799835  Xcode  (26.1)`.
    public static func parseMasSearch(_ output: String) -> [SearchResult] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " "), let id = Int(trimmed[..<space]) else { return nil }
            var name = trimmed[space...].trimmingCharacters(in: .whitespaces)
            // Drop the trailing "(version)" column.
            if let paren = name.range(of: "  (", options: .backwards) { name = String(name[..<paren.lowerBound]) }
            name = name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : SearchResult(kind: .mas, name: name, masID: id)
        }
    }

    public static func searchMas(_ term: String) async throws -> [SearchResult] {
        let term = term.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return [] }
        return parseMasSearch(try await run(["search", term], executable: masPath).output)
    }

    /// Whether `user/repo` exists as `github.com/user/homebrew-repo`, which is where `brew tap` looks.
    /// Returns nil when the name is not in that form or git could not be run.
    public static func tapExists(_ name: String) async -> Bool? {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-")
            && $0.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) } }) else { return nil }
        let repo = parts[1].hasPrefix("homebrew-") ? parts[1] : "homebrew-" + parts[1]
        guard let result = try? await run(
            ["ls-remote", "--exit-code", "https://github.com/\(parts[0])/\(repo)", "HEAD"],
            executable: "/usr/bin/git", extraEnvironment: ["GIT_TERMINAL_PROMPT": "0"]
        ) else { return nil }
        return result.succeeded
    }
}
