import BrewManCore
import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    enum BundleStatus: Equatable {
        case unknown
        case checking
        case satisfied
        case missing([String])
        case failed(String)
    }

    let store = BrewfileStore()

    var selectedKind: BrewfileKind = .cask
    var selectedEntryID: BrewEntry.ID?
    var searchText = ""
    var showCommentedOut = true
    private(set) var bundleStatus: BundleStatus = .unknown

    func reload() {
        store.reload()
        Task { await checkBundle() }
    }

    func checkBundle() async {
        bundleStatus = .checking
        do {
            let result = try await BrewRunner.bundleCheck(brewfile: store.mainBrewfileURL)
            bundleStatus = result.satisfied ? .satisfied : .missing(result.missing)
        } catch {
            bundleStatus = .failed(error.localizedDescription)
        }
    }

    /// Entries for the selected category after search and the commented-out filter.
    var visibleEntries: [BrewEntry] {
        store.entries(of: selectedKind).filter { entry in
            (showCommentedOut || entry.isActive)
                && (searchText.isEmpty
                    || entry.name.localizedCaseInsensitiveContains(searchText)
                    || (entry.note?.localizedCaseInsensitiveContains(searchText) ?? false))
        }
    }

    var selectedEntry: BrewEntry? {
        guard let id = selectedEntryID else { return nil }
        return store.allEntries.first { $0.id == id }
    }
}
