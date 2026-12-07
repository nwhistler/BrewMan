import Foundation
import Observation

/// Loads the four Brewfile component files from a root folder (default `~/brewfile`).
/// Edits re-read the file from disk first, so an outside change is never overwritten.
@MainActor
@Observable
public final class BrewfileStore {
    nonisolated public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "brewfile")
    }

    public var rootURL: URL
    public private(set) var documents: [BrewfileKind: BrewfileDocument] = [:]
    /// Per-file load errors, keyed by kind (for example a missing file).
    public private(set) var loadErrors: [BrewfileKind: String] = [:]

    public init(rootURL: URL = BrewfileStore.defaultRoot) {
        self.rootURL = rootURL
    }

    /// The top-level `Brewfile` that `brew bundle` is pointed at.
    public var mainBrewfileURL: URL { rootURL.appending(path: "Brewfile") }

    public func reload() {
        var newDocuments: [BrewfileKind: BrewfileDocument] = [:]
        var newErrors: [BrewfileKind: String] = [:]
        for kind in BrewfileKind.allCases {
            let url = rootURL.appending(path: kind.fileName)
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                newDocuments[kind] = BrewfileDocument(kind: kind, text: text)
            } catch {
                newErrors[kind] = error.localizedDescription
            }
        }
        documents = newDocuments
        loadErrors = newErrors
    }

    /// Comments out or restores one entry and writes the file.
    public func toggle(_ entry: BrewEntry) throws {
        try edit(entry.kind) { try $0.toggle(lineIndex: entry.lineIndex, expectedRaw: entry.raw) }
    }

    /// Changes or removes an entry's note and writes the file.
    public func setNote(_ entry: BrewEntry, to note: String?) throws {
        try edit(entry.kind) { try $0.setNote(lineIndex: entry.lineIndex, expectedRaw: entry.raw, note: note) }
    }

    /// Adds a new entry in sorted position and writes the file. Returns its line index.
    @discardableResult
    public func add(kind: BrewfileKind, name: String, masID: Int? = nil, note: String? = nil) throws -> Int {
        var index = 0
        try edit(kind) { index = try $0.add(name: name, masID: masID, note: note) }
        return index
    }

    private func edit(_ kind: BrewfileKind, _ change: (inout BrewfileDocument) throws -> Void) throws {
        let url = rootURL.appending(path: kind.fileName)
        let text = try String(contentsOf: url, encoding: .utf8)
        var document = BrewfileDocument(kind: kind, text: text)
        try change(&document)
        try document.render().write(to: url, atomically: true, encoding: .utf8)
        documents[kind] = document
        loadErrors[kind] = nil
    }

    public func entries(of kind: BrewfileKind) -> [BrewEntry] {
        documents[kind]?.entries ?? []
    }

    public var allEntries: [BrewEntry] {
        BrewfileKind.allCases.flatMap { entries(of: $0) }
    }

    public func activeCount(of kind: BrewfileKind) -> Int {
        entries(of: kind).filter(\.isActive).count
    }
}
