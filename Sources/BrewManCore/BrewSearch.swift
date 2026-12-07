import Foundation

/// One name from `brew search`, tagged with the Brewfile category it would be added to.
public struct SearchResult: Identifiable, Hashable, Sendable {
    public let kind: BrewfileKind
    public let name: String
    public var id: String { "\(kind.rawValue):\(name)" }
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
