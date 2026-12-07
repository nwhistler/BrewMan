import AppKit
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

    static let shared = AppModel()

    let store = BrewfileStore()

    var selectedKind: BrewfileKind = .cask
    var selectedEntryID: BrewEntry.ID?
    var searchText = ""
    enum SearchScope: Hashable { case everything, section }
    var searchScope: SearchScope = .everything
    var showCommentedOut = true
    private(set) var bundleStatus: BundleStatus = .unknown
    var showingAddSheet = false
    var showingSetup = false
    var editError: String?

    enum InstallState: Equatable {
        case idle
        case running
        case finished(exitCode: Int32)
        case failed(String)
    }
    private(set) var installState: InstallState = .idle
    private(set) var installLog = ""
    var showingInstallSheet = false
    enum CleanupState: Equatable {
        case idle
        case loading
        case ready(CleanupPlan)
        case failed(String)
    }
    private(set) var cleanupState: CleanupState = .idle
    var showingCleanupSheet = false
    enum RemovalState: Equatable {
        case idle
        case running
        case finished(removed: Int, failed: Int)
        case failed(String)
    }
    private(set) var removalState: RemovalState = .idle
    private(set) var removalLog = ""
    enum UpgradeCheck: Equatable {
        case idle
        case checking(String)
        case ready([OutdatedPackage])
        case failed(String)
    }
    private(set) var upgradeCheck: UpgradeCheck = .idle
    enum UpgradeRun: Equatable {
        case idle
        case running
        case finished(upgraded: Int, failed: Int)
        case failed(String)
    }
    private(set) var upgradeRun: UpgradeRun = .idle
    private(set) var upgradeLog = ""
    var showingUpgradeSheet = false
    private(set) var details: [String: PackageDetails] = [:]
    private(set) var detailsLoading: Set<String> = []
    private(set) var detailsFailed: Set<String> = []
    private(set) var upgradeLinks: [String: ReleaseLink] = [:]
    enum AppUpdateState: Equatable {
        case none
        case available(ReleaseInfo)
        case updating(String)
        case failed(String)
    }
    private(set) var appUpdate: AppUpdateState = .none
    private var dismissedVersion: String?
    private var installTask: Task<Void, Never>?

    func detailsKey(_ entry: BrewEntry) -> String { "\(entry.kind.rawValue):\(entry.name)" }

    /// Loads description, versions and release link for the selected entry (cached until a reload).
    func loadDetails(for entry: BrewEntry) async {
        let key = detailsKey(entry)
        guard details[key] == nil, !detailsLoading.contains(key) else { return }
        detailsLoading.insert(key)
        detailsFailed.remove(key)
        defer { detailsLoading.remove(key) }
        if let loaded = try? await PackageDetailsLoader.details(for: entry) {
            details[key] = loaded
        } else {
            detailsFailed.insert(key)
        }
    }

    /// Offers the setup wizard when the Brewfile folder is not set up yet.
    func offerSetupIfNeeded() {
        if !BrewfileSetup.isSetUp(root: store.rootURL) { showingSetup = true }
    }

    func reload() {
        details = [:]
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
        updateDockBadge()
    }

    func startInstall() {
        guard installState != .running else { return }
        installLog = ""
        installState = .running
        showingInstallSheet = true
        let brewfile = store.mainBrewfileURL
        installTask = Task { [weak self] in
            guard let self else { return }
            do {
                let code = try await BrewRunner.install(brewfile: brewfile) { text in
                    Task { @MainActor in self.installLog += text }
                }
                installState = Task.isCancelled ? .failed("Cancelled") : .finished(exitCode: code)
            } catch {
                installState = .failed(error.localizedDescription)
            }
            await checkBundle()
        }
    }

    /// Dry run only. Nothing is removed from this screen.
    func previewCleanup() async {
        showingCleanupSheet = true
        cleanupState = .loading
        do {
            cleanupState = .ready(try await BrewRunner.cleanupPreview(brewfile: store.mainBrewfileURL))
        } catch {
            cleanupState = .failed(error.localizedDescription)
        }
    }

    /// Keeps an installed item by uncommenting its Brewfile entry, or adding one, then refreshes.
    func keep(kind: BrewfileKind, name: String) async {
        do {
            if let existing = store.entries(of: kind).first(where: { $0.name == name }) {
                if !existing.isActive { try store.toggle(existing) }
            } else {
                try store.add(kind: kind, name: name)
            }
        } catch {
            editError = error.localizedDescription
            return
        }
        await previewCleanup()
        await checkBundle()
    }

    /// Removes exactly the items the user ticked and confirmed, then refreshes the preview.
    func remove(_ items: [RemovalItem]) async {
        guard removalState != .running, !items.isEmpty else { return }
        removalLog = ""
        removalState = .running
        do {
            let results = try await BrewRunner.remove(items) { text in
                Task { @MainActor in self.removalLog += text }
            }
            let failed = results.filter { $0.exitCode != 0 }.count
            removalState = .finished(removed: results.count - failed, failed: failed)
        } catch {
            removalState = .failed(error.localizedDescription)
        }
        await previewCleanup()
        await checkBundle()
    }

    /// The Dock icon shows how many Brewfile items are not installed.
    private func updateDockBadge() {
        if case .missing(let items) = bundleStatus, !items.isEmpty {
            NSApp?.dockTile.badgeLabel = String(items.count)
        } else {
            NSApp?.dockTile.badgeLabel = nil
        }
    }

    /// Lists outdated packages. With `refreshIndex`, runs `brew update` first.
    func checkUpgrades(refreshIndex: Bool) async {
        guard upgradeRun != .running else { return }
        do {
            if refreshIndex {
                upgradeCheck = .checking("Updating Homebrew…")
                let code = try await BrewRunner.update { _ in }
                if code != 0 {
                    upgradeCheck = .failed("brew update exited with code \(code).")
                    return
                }
            }
            upgradeCheck = .checking("Checking for outdated packages…")
            let list = try await BrewRunner.outdated()
            upgradeCheck = .ready(list)
            upgradeLinks = await PackageDetailsLoader.releaseLinks(for: list)
        } catch {
            upgradeCheck = .failed(error.localizedDescription)
        }
    }

    func upgrade(_ packages: [OutdatedPackage]) async {
        guard upgradeRun != .running, !packages.isEmpty else { return }
        upgradeLog = ""
        upgradeRun = .running
        do {
            let results = try await BrewRunner.upgrade(packages) { text in
                Task { @MainActor in self.upgradeLog += text }
            }
            let failed = results.filter { $0.exitCode != 0 }.count
            upgradeRun = .finished(upgraded: results.count - failed, failed: failed)
        } catch {
            upgradeRun = .failed(error.localizedDescription)
        }
        details = [:]
        await checkUpgrades(refreshIndex: false)
        await checkBundle()
    }

    func openUpgrades() {
        showingUpgradeSheet = true
        Task { await checkUpgrades(refreshIndex: false) }
    }

    /// While the app is open: check for updates now and every few hours, and notify
    /// within the same once-a-day limit as the background job.
    func watchForUpdates() async {
        while !Task.isCancelled {
            await UpdateNotifier.checkAndNotify(refreshIndex: false)
            try? await Task.sleep(for: .seconds(6 * 3600))
        }
    }

    // MARK: Updating Brew Man itself

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private var tasksRunning: Bool {
        installState == .running || upgradeRun == .running || removalState == .running
    }

    /// Asks GitHub for the latest release. Skipped for a `swift run` binary, which is not an app bundle.
    func checkAppUpdate() async {
        switch appUpdate {
        case .updating, .failed: return
        default: break
        }
        guard Bundle.main.bundleURL.pathExtension == "app",
              let release = try? await ReleaseUpdate.fetchLatest(),
              ReleaseUpdate.isNewer(release.version, than: Self.currentVersion),
              release.version != dismissedVersion else {
            appUpdate = .none
            return
        }
        appUpdate = .available(release)
    }

    /// At launch and every 3 hours (GitHub allows 60 anonymous requests an hour).
    func watchForAppUpdates() async {
        while !Task.isCancelled {
            await checkAppUpdate()
            try? await Task.sleep(for: .seconds(3 * 3600))
        }
    }

    func dismissAppUpdate() {
        if case .available(let release) = appUpdate { dismissedVersion = release.version }
        appUpdate = .none
    }

    /// Downloads and verifies the release, then quits so a helper can swap the new app in and reopen it.
    func startAppUpdate(_ release: ReleaseInfo) {
        let destination = Bundle.main.bundleURL
        guard destination.pathExtension == "app" else { return }
        guard !tasksRunning else {
            appUpdate = .failed("Wait for the running install, upgrade or removal to finish, then try again.")
            return
        }
        guard ReleaseUpdate.canReplace(destination) else {
            appUpdate = .failed("Brew Man cannot replace itself in \(destination.deletingLastPathComponent().path). Check that folder's permissions.")
            return
        }
        appUpdate = .updating("Downloading Brew Man \(release.version)…")
        Task {
            do {
                let newApp = try await ReleaseUpdate.download(release)
                appUpdate = .updating("Restarting…")
                try ReleaseUpdate.startReplacement(
                    newApp: newApp, destination: destination, waitingFor: ProcessInfo.processInfo.processIdentifier)
                NSApp.terminate(nil)
            } catch {
                appUpdate = .failed(error.localizedDescription)
            }
        }
    }

    func cancelInstall() { installTask?.cancel() }

    func toggle(_ entry: BrewEntry) {
        do {
            try store.toggle(entry)
            reselect(kind: entry.kind, name: entry.name)
            Task { await checkBundle() }
        } catch {
            editError = error.localizedDescription
        }
    }

    func setNote(_ entry: BrewEntry, to note: String) {
        do {
            try store.setNote(entry, to: note)
            reselect(kind: entry.kind, name: entry.name)
        } catch {
            editError = error.localizedDescription
        }
    }

    /// Returns an error message, or nil on success.
    func add(kind: BrewfileKind, name: String, masID: Int?, note: String) -> String? {
        do {
            try store.add(kind: kind, name: name, masID: masID, note: note)
            selectedKind = kind
            searchText = ""
            reselect(kind: kind, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
            Task { await checkBundle() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Line numbers shift after an edit, so find the entry again by name.
    private func reselect(kind: BrewfileKind, name: String) {
        selectedEntryID = store.entries(of: kind).first { $0.name == name }?.id
    }

    /// True when results come from every category rather than just the selected one.
    var isSearchingEverything: Bool { !searchText.isEmpty && searchScope == .everything }

    /// With no search text this is the selected category. Searching defaults to every
    /// category; the scope picker narrows it to the selected one.
    var visibleEntries: [BrewEntry] {
        let pool = isSearchingEverything ? store.allEntries : store.entries(of: selectedKind)
        return pool.filter { entry in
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
