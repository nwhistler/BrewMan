import Foundation

/// What was found in someone's existing Brewfile, split into what Brew Man manages
/// (tap, brew, cask, mas) and everything else, which is carried over untouched.
public struct ImportedBrewfile: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        public let kind: BrewfileKind
        public let name: String
        public let isActive: Bool
        /// The entry line, ready to insert (quotes normalised, indent removed).
        public let line: String
    }

    public var items: [Item] = []
    /// Statements Brew Man does not manage (`vscode`, `cargo`, `cask_args`, multi-line or
    /// conditional entries), kept verbatim for `Brewfile.Other`.
    public var other: [String] = []
    /// Plain comment lines. They are not carried over (the backup keeps them).
    public var droppedComments = 0
    /// The file uses Ruby control flow (`if`, `end`, `do`…), so nothing is imported from it.
    public var isComplex = false

    public var isEmpty: Bool { items.isEmpty && other.isEmpty }
    public func count(of kind: BrewfileKind) -> Int { items.filter { $0.kind == kind }.count }
}

public enum BrewfileImporter {
    public static func parse(_ text: String) -> ImportedBrewfile {
        var result = ImportedBrewfile()
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        // Entries inside Ruby blocks would lose their conditions if flattened, so refuse them.
        let control = try! NSRegularExpression(pattern: #"^\s*(if|unless|else|elsif|end|case|when|begin|while|for|def)\b|\bdo(\s*\|[^|]*\|)?\s*$"#)
        for line in lines where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            if control.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                result.isComplex = true
                return result
            }
        }

        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("#") {
                if let item = item(from: trimmed) { result.items.append(item) } else { result.droppedComments += 1 }
                continue
            }

            // A statement can continue onto the next lines (trailing comma, open bracket).
            var statement = [line]
            while needsContinuation(statement.joined(separator: "\n")), index < lines.count {
                statement.append(lines[index])
                index += 1
            }
            if statement.count == 1, let item = item(from: trimmed) {
                result.items.append(item)
            } else {
                result.other.append(statement.map { $0 }.joined(separator: "\n"))
            }
        }
        return result
    }

    /// An entry Brew Man can manage: one line, `kind "name"` or `kind 'name'`, no inline `if`/`unless`.
    private static func item(from trimmed: String) -> ImportedBrewfile.Item? {
        let line = normalizeQuotes(trimmed)
        guard let entry = BrewEntry(parsing: line, lineIndex: 0) else { return nil }
        let beforeComment = entry.trailer.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        if beforeComment.range(of: #"\b(if|unless)\b"#, options: .regularExpression) != nil { return nil }
        return .init(kind: entry.kind, name: entry.name, isActive: entry.isActive, line: line)
    }

    /// `cask 'name'` → `cask "name"`, only for the first quoted token and only when safe.
    static func normalizeQuotes(_ line: String) -> String {
        let pattern = #"^(\s*#?\s*(?:tap|brew|cask|mas))(\s+)'([^'"]+)'"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let whole = Range(match.range, in: line),
              let head = Range(match.range(at: 1), in: line),
              let space = Range(match.range(at: 2), in: line),
              let name = Range(match.range(at: 3), in: line) else { return line }
        return line.replacingCharacters(in: whole, with: "\(line[head])\(line[space])\"\(line[name])\"")
    }

    private static func needsContinuation(_ text: String) -> Bool {
        let code = text.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? text
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix(",") || trimmed.hasSuffix("\\") { return true }
        let opens = trimmed.filter { "[{(".contains($0) }.count
        let closes = trimmed.filter { "]})".contains($0) }.count
        return opens > closes
    }

    /// Combines several imports. The first copy of a name wins, except that an active entry
    /// beats a commented-out one. Names are compared case-insensitively.
    public static func merge(_ parts: [ImportedBrewfile]) -> ImportedBrewfile {
        var merged = ImportedBrewfile()
        var seen: [String: Int] = [:]
        for part in parts where !part.isComplex {
            merged.droppedComments += part.droppedComments
            for item in part.items {
                let key = "\(item.kind.rawValue):\(item.name.lowercased())"
                if let existing = seen[key] {
                    if !merged.items[existing].isActive && item.isActive { merged.items[existing] = item }
                } else {
                    seen[key] = merged.items.count
                    merged.items.append(item)
                }
            }
            for statement in part.other where !merged.other.contains(statement) { merged.other.append(statement) }
        }
        return merged
    }

    /// Text for a new component file: a header, then entries sorted by short name.
    public static func render(kind: BrewfileKind, items: [ImportedBrewfile.Item]) -> String {
        func short(_ item: ImportedBrewfile.Item) -> String { String(item.name.split(separator: "/").last ?? Substring(item.name)) }
        let sorted = items.filter { $0.kind == kind }.sorted {
            short($0).localizedCaseInsensitiveCompare(short($1)) == .orderedAscending
        }
        return "# \(kind.displayName) (managed by Brew Man)\n" + sorted.map(\.line).joined(separator: "\n") + (sorted.isEmpty ? "" : "\n")
    }

    /// The top-level Brewfile `brew bundle` is pointed at: it loads each component file.
    public static func loader(includeOther: Bool) -> String {
        var names = BrewfileKind.allCases.map(\.fileName)
        if includeOther { names.append("Brewfile.Other") }
        return names.map { "instance_eval File.read(File.expand_path(\"~/brewfile/\($0)\"))" }.joined(separator: "\n") + "\n"
    }
}
