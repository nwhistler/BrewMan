import Foundation
import Observation

/// Loads the four Brewfile component files from a root folder (default `~/brewfile`).
/// Read-only for now; writing comes with toggle/add.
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
