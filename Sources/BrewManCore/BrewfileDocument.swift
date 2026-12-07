import Foundation

/// One component file (`Brewfile.Cask`, ...) as a list of lines.
///
/// Every line is kept verbatim, so `render()` returns exactly the text that was parsed:
/// headers, the notes block, blank lines and a missing trailing newline all round-trip.
/// Editing (toggle, add, sort) will be added on top of this; it must never reformat lines
/// it was not asked to change.
public struct BrewfileDocument: Sendable {
    public enum Line: Sendable, Hashable {
        case entry(BrewEntry)
        case other(String)

        public var raw: String {
            switch self {
            case .entry(let entry): entry.raw
            case .other(let text): text
            }
        }
    }

    public let kind: BrewfileKind
    public private(set) var lines: [Line]

    public init(kind: BrewfileKind, text: String) {
        self.kind = kind
        // Splitting on "\n" keeps a final empty element when the text ends with a newline,
        // so joining with "\n" restores the file byte for byte.
        let rawLines = text.components(separatedBy: "\n")
        var parsed: [Line] = []
        parsed.reserveCapacity(rawLines.count)
        for (index, raw) in rawLines.enumerated() {
            if let entry = BrewEntry(parsing: raw, lineIndex: index) {
                parsed.append(.entry(entry))
            } else {
                parsed.append(.other(raw))
            }
        }
        self.lines = parsed
    }

    public var entries: [BrewEntry] {
        lines.compactMap { line in
            if case .entry(let entry) = line { return entry }
            return nil
        }
    }

    public enum EditError: Error, LocalizedError, Equatable {
        case staleLine(Int)
        case duplicate(String)
        case invalidName

        public var errorDescription: String? {
            switch self {
            case .staleLine: "The file changed on disk. Reload and try again."
            case .duplicate(let name): "\(name) is already in this file."
            case .invalidName: "Enter a name without quotes."
            }
        }
    }

    /// Comments an active entry out, or uncomments a commented one. Only that line changes.
    /// `expectedRaw` guards against editing a line that moved or changed since it was shown.
    public mutating func toggle(lineIndex: Int, expectedRaw: String) throws {
        guard lines.indices.contains(lineIndex),
              case .entry(let entry) = lines[lineIndex],
              entry.raw == expectedRaw else { throw EditError.staleLine(lineIndex) }
        let indent = entry.raw.prefix(while: { $0 == " " || $0 == "\t" })
        var rest = entry.raw.dropFirst(indent.count)
        if entry.isActive {
            rest = "#" + rest
        } else {
            rest = rest.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
        }
        var raws = lines.map(\.raw)
        raws[lineIndex] = String(indent) + rest
        reparse(raws)
    }

    /// Adds `kind "name"` (plus `, id:` for mas and an optional `# note`) before the first
    /// active entry that sorts after it, or after the last active entry when none does. Returns its line index.
    @discardableResult
    public mutating func add(name: String, masID: Int? = nil, note: String? = nil) throws -> Int {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("\""), !name.contains("\n") else { throw EditError.invalidName }
        if entries.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            throw EditError.duplicate(name)
        }
        var line = "\(kind.keyword) \"\(name)\""
        if kind == .mas, let masID { line += ", id: \(masID)" }
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            line += " # " + note.replacingOccurrences(of: "\n", with: " ")
        }
        return try insert(line: line, name: name, active: true)
    }

    /// Inserts a prepared entry line (options and a commented-out state kept) in sorted position.
    /// Throws `duplicate` when the name is already in the file, active or not.
    @discardableResult
    public mutating func addRaw(_ line: String) throws -> Int {
        guard let parsed = BrewEntry(parsing: line, lineIndex: 0), parsed.kind == kind else {
            throw EditError.invalidName
        }
        if entries.contains(where: { $0.name.caseInsensitiveCompare(parsed.name) == .orderedSame }) {
            throw EditError.duplicate(parsed.name)
        }
        return try insert(line: line, name: parsed.name, active: parsed.isActive)
    }

    private mutating func insert(line: String, name: String, active: Bool) throws -> Int {
        let short = String(name.split(separator: "/").last ?? Substring(name))
        // Sort among entries in the same state: a file often has a commented-out block and an
        // active list, and a new entry belongs with its own kind.
        let sameState = entries.filter { $0.isActive == active }
        let all = sameState.isEmpty ? entries : sameState
        let insertAt: Int
        if let next = all.first(where: {
            $0.shortName.localizedCaseInsensitiveCompare(short) == .orderedDescending
        }) {
            insertAt = next.lineIndex
        } else if let last = all.last {
            insertAt = last.lineIndex + 1
        } else {
            // No entries yet: before the trailing empty element if the file ends in a newline.
            insertAt = lines.last?.raw.isEmpty == true ? lines.count - 1 : lines.count
        }
        var raws = lines.map(\.raw)
        raws.insert(line, at: insertAt)
        reparse(raws)
        return insertAt
    }

    /// Sets, changes or removes (nil or empty) the `# note` on one entry. Options such as
    /// `, trusted: true` and the commented-out state are kept; only the note text changes.
    public mutating func setNote(lineIndex: Int, expectedRaw: String, note: String?) throws {
        guard lines.indices.contains(lineIndex),
              case .entry(let entry) = lines[lineIndex],
              entry.raw == expectedRaw else { throw EditError.staleLine(lineIndex) }
        let cleaned = note?
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces) ?? ""
        let head = String(entry.raw.dropLast(entry.trailer.count))
        // Everything in the trailer before the note: options, or nothing for a free-text note.
        var options = ""
        if let hash = entry.trailer.firstIndex(of: "#") {
            options = String(entry.trailer[..<hash])
        } else if entry.trailer.trimmingCharacters(in: .whitespaces).hasPrefix(",") {
            options = entry.trailer
        }
        options = options.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        var raws = lines.map(\.raw)
        raws[lineIndex] = head + options + (cleaned.isEmpty ? "" : " # " + cleaned)
        reparse(raws)
    }

    private mutating func reparse(_ raws: [String]) {
        self = BrewfileDocument(kind: kind, text: raws.joined(separator: "\n"))
    }

    public func render() -> String {
        lines.map(\.raw).joined(separator: "\n")
    }
}
