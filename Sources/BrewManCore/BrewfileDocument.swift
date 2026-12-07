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

    public func render() -> String {
        lines.map(\.raw).joined(separator: "\n")
    }
}
