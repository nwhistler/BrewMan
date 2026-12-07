import Foundation

/// One `brew`/`cask`/`mas`/`tap` line from a Brewfile, either active or commented out
/// (`#cask "x"` and `# cask "x"` both count as commented out).
///
/// The original line is kept in `raw` and is what gets written back, so anything this
/// type does not understand (spacing, options, trailing comments) survives untouched.
public struct BrewEntry: Identifiable, Hashable, Sendable {
    public let kind: BrewfileKind
    public let name: String
    public let isActive: Bool
    /// Everything after the closing quote of the name, e.g. `, trusted: true # note`.
    public let trailer: String
    /// Zero-based line number within its file.
    public let lineIndex: Int
    /// The line exactly as it appears in the file.
    public let raw: String

    public var id: String { "\(kind.rawValue):\(lineIndex)" }

    /// Last path component, so `hashicorp/tap/terraform` sorts and displays as `terraform`.
    public var shortName: String {
        String(name.split(separator: "/").last ?? Substring(name))
    }

    /// App Store id from `mas "Name", id: 123`.
    public var masID: Int? {
        guard kind == .mas, let range = trailer.range(of: "id:") else { return nil }
        let digits = trailer[range.upperBound...]
            .drop(while: { $0 == " " })
            .prefix(while: { $0.isNumber })
        return Int(digits)
    }

    /// Human note from the trailer: the text after `#`, or free text with no `#`
    /// (some old entries have one). Option-only trailers such as `, trusted: true` give nil.
    public var note: String? {
        let text = trailer.trimmingCharacters(in: .whitespaces)
        if let hash = text.firstIndex(of: "#") {
            let note = text[text.index(after: hash)...].trimmingCharacters(in: .whitespaces)
            return note.isEmpty ? nil : note
        }
        if text.isEmpty || text.hasPrefix(",") { return nil }
        return text
    }

    /// Returns nil when the line is not an entry (blank lines, headers, ordinary comments).
    public init?(parsing line: String, lineIndex: Int) {
        var rest = Substring(line)
        rest = rest.drop(while: { $0 == " " || $0 == "\t" })

        var active = true
        if rest.first == "#" {
            active = false
            rest = rest.dropFirst()
            rest = rest.drop(while: { $0 == " " || $0 == "\t" })
        }

        for kind in BrewfileKind.allCases {
            let keyword = kind.keyword
            guard rest.hasPrefix(keyword) else { continue }
            var afterKeyword = rest.dropFirst(keyword.count)
            // `brew` must be followed by whitespace or a quote, so "# brewfile notes" is not an entry.
            guard let next = afterKeyword.first, next == " " || next == "\t" || next == "\"" else { continue }
            afterKeyword = afterKeyword.drop(while: { $0 == " " || $0 == "\t" })
            guard afterKeyword.first == "\"" else { continue }
            let afterQuote = afterKeyword.dropFirst()
            guard let close = afterQuote.firstIndex(of: "\"") else { continue }

            self.kind = kind
            self.name = String(afterQuote[..<close])
            self.isActive = active
            self.trailer = String(afterQuote[afterQuote.index(after: close)...])
            self.lineIndex = lineIndex
            self.raw = line
            return
        }
        return nil
    }
}
