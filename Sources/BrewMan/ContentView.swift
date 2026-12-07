import BrewManCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            SidebarView()
        } content: {
            EntryListView()
        } detail: {
            EntryDetailView()
        }
        .searchable(text: $model.searchText,
                    prompt: model.searchScope == .everything
                        ? "Search everything" : "Search \(model.selectedKind.displayName)")
        .toolbar {
            ToolbarItem {
                Picker("Search in", selection: $model.searchScope) {
                    Text("Everything").tag(AppModel.SearchScope.everything)
                    Text(model.selectedKind.displayName).tag(AppModel.SearchScope.section)
                }
                .pickerStyle(.menu)
                .help("Choose whether search covers every category or only the selected one")
            }
            ToolbarItem {
                Button { model.showingAddSheet = true } label: {
                    Label("Add", systemImage: "plus")
                }
                .help("Add an entry (⌘N)")
                .keyboardShortcut("n")
            }
            ToolbarItem {
                Button { model.startInstall() } label: {
                    Label("Install", systemImage: "arrow.down.circle")
                }
                .help("Install everything in the Brewfile that is missing")
                .disabled(model.installState == .running)
            }
            ToolbarItem {
                Button {
                    model.showingUpgradeSheet = true
                    Task { await model.checkUpgrades(refreshIndex: false) }
                } label: {
                    Label("Upgrades", systemImage: "arrow.up.circle")
                }
                .help("See outdated packages and upgrade them")
            }
            ToolbarItem {
                Button { Task { await model.previewCleanup() } } label: {
                    Label("Cleanup Preview", systemImage: "sparkles")
                }
                .help("Show what is installed but not in the Brewfile (nothing is removed)")
            }
            ToolbarItem {
                Toggle(isOn: $model.showCommentedOut) {
                    Label("Show commented out", systemImage: "eye")
                }
                .help("Show entries that are commented out")
            }
            ToolbarItem {
                Button { model.reload() } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .help("Reload the Brewfiles from disk (⌘R)")
            }
        }
        .safeAreaInset(edge: .bottom) { StatusBar() }
        .overlay(alignment: .bottomTrailing) { AppUpdateBanner().padding(.trailing, 16).padding(.bottom, 48) }
        .sheet(isPresented: $model.showingAddSheet) { AddEntrySheet() }
        .sheet(isPresented: $model.showingSetup, onDismiss: { model.reload() }) { SetupWizard() }
        .sheet(isPresented: $model.showingInstallSheet) { InstallSheet() }
        .sheet(isPresented: $model.showingCleanupSheet) { CleanupSheet() }
        .sheet(isPresented: $model.showingUpgradeSheet) { UpgradeSheet() }
        .alert("Could not save", isPresented: Binding(
            get: { model.editError != nil },
            set: { if !$0 { model.editError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.editError ?? "")
        }
    }
}

private struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        List(BrewfileKind.allCases, selection: $model.selectedKind) { kind in
            Label(kind.displayName, systemImage: kind.symbolName)
                .badge(model.store.activeCount(of: kind))
                .tag(kind)
        }
        .navigationSplitViewColumnWidth(min: 160, ideal: 190)
    }
}

private struct EntryListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        Group {
            if let error = model.store.loadErrors[model.selectedKind] {
                ContentUnavailableView {
                    Label("Could not read \(model.selectedKind.fileName)", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Set Up Brewfile…") { model.showingSetup = true }
                }
            } else {
                List(model.visibleEntries, selection: $model.selectedEntryID) { entry in
                    EntryRow(entry: entry, showsKind: model.isSearchingEverything).tag(entry.id)
                        .contextMenu {
                            Button(entry.isActive ? "Comment Out" : "Restore") { model.toggle(entry) }
                        }
                }
                .overlay {
                    if model.visibleEntries.isEmpty {
                        ContentUnavailableView.search(text: model.searchText)
                    }
                }
            }
        }
        .navigationTitle(model.isSearchingEverything ? "Search Results" : model.selectedKind.displayName)
        .navigationSplitViewColumnWidth(min: 280, ideal: 340)
    }
}

private struct EntryRow: View {
    let entry: BrewEntry
    var showsKind = false

    var body: some View {
        HStack {
            Image(systemName: entry.isActive ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(entry.isActive ? Color.green : Color.secondary)
                .accessibilityLabel(entry.isActive ? "Active" : "Commented out")
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.shortName)
                    .foregroundStyle(entry.isActive ? .primary : .secondary)
                if let note = entry.note {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if showsKind {
                Spacer()
                Label(entry.kind.displayName, systemImage: entry.kind.symbolName)
                    .labelStyle(.titleAndIcon).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct EntryDetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let entry = model.selectedEntry {
            let key = model.detailsKey(entry)
            Form {
                if let info = model.details[key] {
                    DetailsSection(info: info, kind: entry.kind)
                } else if model.detailsLoading.contains(key) {
                    HStack { ProgressView().controlSize(.small); Text("Asking Homebrew…").foregroundStyle(.secondary) }
                } else if model.detailsFailed.contains(key) {
                    Text("Could not load details from Homebrew.").foregroundStyle(.secondary)
                }
                LabeledContent("Name", value: entry.name)
                LabeledContent("Type", value: entry.kind.displayName)
                LabeledContent("State", value: entry.isActive ? "Active" : "Commented out")
                if let id = entry.masID {
                    LabeledContent("App Store ID", value: String(id))
                }
                NoteRow(entry: entry).id(entry.id)
                LabeledContent("File line") {
                    Text(entry.raw).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                LabeledContent("Source", value: "\(entry.kind.fileName), line \(entry.lineIndex + 1)")
            }
            .formStyle(.grouped)
            .navigationTitle(entry.shortName)
            .task(id: key) { await model.loadDetails(for: entry) }
            .toolbar {
                ToolbarItem {
                    Button { model.toggle(entry) } label: {
                        Label(entry.isActive ? "Comment Out" : "Restore",
                              systemImage: entry.isActive ? "eye.slash" : "eye")
                    }
                    .help(entry.isActive ? "Comment this entry out of the Brewfile" : "Uncomment this entry")
                }
            }
        } else {
            ContentUnavailableView("No Selection", systemImage: "shippingbox",
                                   description: Text("Choose an entry to see its details."))
        }
    }
}

private struct NoteRow: View {
    @Environment(AppModel.self) private var model
    let entry: BrewEntry
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent("Note") {
            if editing {
                HStack {
                    TextField("Note", text: $draft, prompt: Text("Leave empty to remove"))
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit(save)
                        .onExitCommand { editing = false }
                    Button("Save", action: save).keyboardShortcut(.defaultAction)
                    Button("Cancel") { editing = false }
                }
            } else {
                HStack {
                    if let note = entry.note {
                        Text(note).multilineTextAlignment(.trailing).textSelection(.enabled)
                    } else {
                        Text("None").foregroundStyle(.secondary)
                    }
                    Button(entry.note == nil ? "Add" : "Edit") {
                        draft = entry.note ?? ""
                        editing = true
                        focused = true
                    }
                    .help(entry.note == nil ? "Add a note to this entry" : "Edit this entry's note")
                }
            }
        }
    }

    private func save() {
        editing = false
        if draft.trimmingCharacters(in: .whitespaces) != (entry.note ?? "") {
            model.setNote(entry, to: draft)
        }
    }
}

private struct DetailsSection: View {
    let info: PackageDetails
    let kind: BrewfileKind

    var body: some View {
        if let text = info.description {
            LabeledContent("About") { Text(text).multilineTextAlignment(.trailing) }
        }
        if kind != .tap {
            if let latest = info.latestVersion {
                if info.isInstalled && !info.isOutdated {
                    LabeledContent("Version", value: "\(latest) (up to date)")
                } else {
                    LabeledContent("Latest version", value: latest)
                    LabeledContent("Installed", value: info.installedVersion ?? "Not installed")
                }
            } else if let installed = info.installedVersion {
                LabeledContent("Installed", value: installed)
            }
        }
        if let link = info.releaseLink {
            LabeledContent(link.isReleaseNotes ? "Release notes" : "Link") {
                Link(link.isReleaseNotes ? "View releases" : link.label, destination: link.url)
            }
        }
        if let home = info.homepage, home != info.releaseLink?.url {
            LabeledContent("Homepage") { Link(home.host() ?? home.absoluteString, destination: home) }
        }
    }
}

private struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            switch model.bundleStatus {
            case .unknown:
                Label("Bundle not checked", systemImage: "questionmark.circle")
            case .checking:
                ProgressView().controlSize(.small)
                Text("Checking bundle…")
            case .satisfied:
                Label("Brewfile is satisfied", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            case .missing(let items):
                Label("\(items.count) not installed", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(items.joined(separator: "\n"))
            case .failed(let message):
                Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
            Spacer()
            Button("Check") { Task { await model.checkBundle() } }
                .controlSize(.small)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

private struct AddEntrySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind: BrewfileKind = .cask
    @State private var name = ""
    @State private var masIDText = ""
    @State private var note = ""
    @State private var error: String?

    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var searching = false
    @State private var searchError: String?
    @State private var searched = false
    @State private var picked: SearchResult?
    @State private var info: PackageInfo?
    @State private var tapStatus: String?

    private var masID: Int? { Int(masIDText.trimmingCharacters(in: .whitespaces)) }
    private var canAdd: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && (kind != .mas || masID != nil)
    }
    private var canSearch: Bool { kind == .brew || kind == .cask || kind == .mas }

    var body: some View {
        Form {
            Picker("Type", selection: $kind) {
                ForEach(BrewfileKind.allCases) { Text($0.displayName).tag($0) }
            }
            if canSearch {
                Section("Search Homebrew") {
                    HStack {
                        TextField("Search", text: $query, prompt: Text("Find a formula or cask"))
                            .onSubmit { Task { await runSearch() } }
                        Button("Search") { Task { await runSearch() } }
                            .disabled(searching || query.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    resultsView
                }
            }
            if kind == .tap {
                Section("Check tap") {
                    HStack {
                        Button("Check on GitHub") { Task { await checkTap() } }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        if let tapStatus { Text(tapStatus).font(.callout).foregroundStyle(.secondary) }
                    }
                    Text("Taps are named user/repo and live at github.com/user/homebrew-repo.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Entry") {
                TextField("Name", text: $name, prompt: Text(kind == .mas ? "App name" : "e.g. firefox"))
                if kind == .mas {
                    TextField("App Store ID", text: $masIDText)
                }
                TextField("Note", text: $note, prompt: Text("Optional"))
                if let error {
                    Text(error).foregroundStyle(.red).font(.callout)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onAppear { kind = model.selectedKind }
        .onChange(of: kind) { results = []; searched = false; picked = nil; info = nil; tapStatus = nil }
        .onChange(of: name) { tapStatus = nil }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    error = model.add(kind: kind, name: name, masID: masID, note: note)
                    if error == nil { dismiss() }
                }
                .disabled(!canAdd)
            }
        }
    }

    @ViewBuilder private var resultsView: some View {
        if searching {
            HStack { ProgressView().controlSize(.small); Text("Searching…") }
        } else if let searchError {
            Text(searchError).foregroundStyle(.red).font(.callout)
        } else if searched && results.isEmpty {
            Text("Nothing in Homebrew matches \u{201C}\(query)\u{201D}.").foregroundStyle(.secondary)
        } else if !results.isEmpty {
            List(results.prefix(40), selection: Binding(get: { picked?.id }, set: { id in
                if let result = results.first(where: { $0.id == id }) { pick(result) }
            })) { result in
                HStack {
                    Text(result.name)
                    Spacer()
                    if model.store.entries(of: result.kind).contains(where: { $0.name == result.name }) {
                        Text("In Brewfile").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(result.kind == .cask ? "Cask" : result.kind == .mas ? "App Store" : "Formula")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .tag(result.id)
            }
            .frame(height: 150)
            if let info {
                VStack(alignment: .leading, spacing: 2) {
                    if let text = info.description { Text(text) }
                    if let site = info.homepage { Text(site).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func runSearch() async {
        searching = true
        searchError = nil
        picked = nil
        info = nil
        defer { searching = false; searched = true }
        do {
            results = kind == .mas ? try await BrewRunner.searchMas(query) : try await BrewRunner.search(query)
        } catch {
            results = []
            searchError = error.localizedDescription
        }
    }

    private func checkTap() async {
        let wanted = name.trimmingCharacters(in: .whitespaces)
        switch await BrewRunner.tapExists(wanted) {
        case .some(true): tapStatus = "Found on GitHub."
        case .some(false): tapStatus = "Not found on GitHub."
        case .none: tapStatus = "Use the form user/repo."
        }
    }

    private func pick(_ result: SearchResult) {
        picked = result
        kind = result.kind
        name = result.name
        if let id = result.masID { masIDText = String(id) }
        info = nil
        guard result.kind != .mas else { return }
        Task {
            let found = try? await BrewRunner.info(for: result)
            if picked == result { info = found }
        }
    }
}

private struct InstallSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var running: Bool { model.installState == .running }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                switch model.installState {
                case .idle, .running:
                    ProgressView().controlSize(.small)
                    Text("Installing…")
                case .finished(let code) where code == 0:
                    Label("Install finished", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .finished(let code):
                    Label("brew exited with code \(code)", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                case .failed(let message):
                    Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                }
                Spacer()
            }
            .font(.headline)

            ScrollViewReader { proxy in
                ScrollView {
                    LogText(text: model.installLog)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(8)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                .onChange(of: model.installLog) { proxy.scrollTo("end") }
            }

            HStack {
                Spacer()
                if running {
                    Button("Cancel Install", role: .destructive) { model.cancelInstall() }
                } else {
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding()
        .frame(width: 640, height: 420)
        .interactiveDismissDisabled(running)
    }
}

private struct CleanupSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<RemovalItem> = []
    @State private var confirming = false

    private var removing: Bool { model.removalState == .running }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cleanup").font(.headline)
            Text("Installed, but not in your Brewfile. Tick what to uninstall, or press Keep to add it to the Brewfile instead. Nothing is removed until you confirm.")
                .font(.callout).foregroundStyle(.secondary)

            switch model.cleanupState {
            case .idle, .loading:
                VStack { ProgressView("Asking Homebrew…") }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView("Preview failed", systemImage: "xmark.octagon",
                                       description: Text(message))
            case .ready(let plan) where plan.isEmpty:
                ContentUnavailableView("Nothing to clean up", systemImage: "checkmark.seal",
                                       description: Text("Everything installed is in the Brewfile."))
            case .ready(let plan):
                List {
                    ForEach(plan.sections) { section in
                        Section(section.title.capitalized) {
                            ForEach(section.items, id: \.self) { item in
                                row(item, kind: section.kind)
                            }
                        }
                    }
                }
            }

            if model.removalState != .idle {
                removalLogView
            }

            HStack {
                Button("Refresh") { Task { await model.previewCleanup() } }.disabled(removing)
                Spacer()
                Button("Remove \(chosen.count) Selected…", role: .destructive) { confirming = true }
                    .disabled(chosen.isEmpty || removing)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(removing)
            }
        }
        .padding()
        .frame(width: 600, height: 520)
        .interactiveDismissDisabled(removing)
        .onChange(of: model.cleanupState) { chosen = [] }
        .confirmationDialog(
            "Uninstall \(chosen.count) item\(chosen.count == 1 ? "" : "s")?",
            isPresented: $confirming, titleVisibility: .visible
        ) {
            Button("Uninstall", role: .destructive) {
                let items = Array(chosen)
                Task { await model.remove(items) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(chosen.map(\.name).sorted().joined(separator: ", "))
        }
    }

    @ViewBuilder private func row(_ item: String, kind: BrewfileKind?) -> some View {
        let removal = kind.map { RemovalItem(kind: $0, name: item) }
        HStack {
            if let removal, removal.command != nil {
                Toggle(isOn: Binding(
                    get: { chosen.contains(removal) },
                    set: { on in if on { chosen.insert(removal) } else { chosen.remove(removal) } }
                )) { EmptyView() }
                .toggleStyle(.checkbox)
                .disabled(removing)
                .accessibilityLabel("Uninstall \(item)")
            }
            Text(item).font(.system(.body, design: .monospaced)).lineLimit(2)
            Spacer()
            if let kind {
                Button("Keep") { Task { await model.keep(kind: kind, name: item) } }
                    .disabled(removing)
                    .help("Add \(item) to \(kind.fileName) so it is not removed")
            }
        }
    }

    private var removalLogView: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch model.removalState {
            case .running:
                HStack { ProgressView().controlSize(.small); Text("Removing…") }
            case .finished(let removed, let failed):
                Label(failed == 0 ? "Removed \(removed)" : "Removed \(removed), \(failed) failed",
                      systemImage: failed == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(failed == 0 ? .green : .orange)
            case .failed(let message):
                Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            case .idle:
                EmptyView()
            }
            ScrollView {
                LogText(text: model.removalLog)
            }
            .frame(height: 110)
            .padding(6)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// Brew output with warning blocks hidden by default (a button shows them, dimmed).
private struct LogText: View {
    let text: String
    @AppStorage("hideWarnings") private var hideWarnings = true

    var body: some View {
        let filtered = LogFormat.withoutWarnings(text)
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if hideWarnings {
                    Text(filtered.text.isEmpty ? " " : filtered.text)
                } else {
                    Text(dimmed)
                }
            }
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)

            if filtered.hidden > 0 {
                Button(hideWarnings ? "Show \(filtered.hidden) warning lines" : "Hide warnings") {
                    hideWarnings.toggle()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
    }

    private var dimmed: AttributedString {
        var result = AttributedString()
        let lines = LogFormat.classify(text)
        for (index, line) in lines.enumerated() {
            var piece = AttributedString(line.text + (index < lines.count - 1 ? "\n" : ""))
            if line.isWarning { piece.foregroundColor = .secondary }
            result += piece
        }
        return result
    }
}

private struct UpgradeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []

    private var running: Bool { model.upgradeRun == .running }
    private var checking: Bool { if case .checking = model.upgradeCheck { true } else { false } }

    private var packages: [OutdatedPackage] {
        if case .ready(let list) = model.upgradeCheck { list } else { [] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Upgrades").font(.headline)

            switch model.upgradeCheck {
            case .idle:
                EmptyView()
            case .checking(let message):
                VStack { ProgressView(message) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView("Could not check", systemImage: "xmark.octagon",
                                       description: Text(message))
            case .ready(let list) where list.isEmpty:
                ContentUnavailableView("Everything is up to date", systemImage: "checkmark.seal",
                                       description: Text("Press Refresh Index to ask Homebrew for newer versions."))
            case .ready(let list):
                List(list) { package in
                    HStack {
                        Toggle(isOn: Binding(
                            get: { chosen.contains(package.id) },
                            set: { on in if on { chosen.insert(package.id) } else { chosen.remove(package.id) } }
                        )) { EmptyView() }
                        .toggleStyle(.checkbox)
                        .disabled(running)
                        .accessibilityLabel("Upgrade \(package.name)")
                        Text(package.name).font(.system(.body, design: .monospaced))
                        Spacer()
                        Text("\(package.installed) → \(package.current)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(package.kind == .cask ? "Cask" : "Formula")
                            .font(.caption).foregroundStyle(.secondary)
                        if let link = model.upgradeLinks[package.id] {
                            Link(destination: link.url) { Image(systemName: link.isReleaseNotes ? "doc.text" : "safari") }
                                .help("\(link.label) for \(package.name)")
                        }
                    }
                }
            }

            if model.upgradeRun != .running || !model.upgradeLog.isEmpty, model.upgradeRun != .idle {
                logPane
            }

            HStack {
                Button("Refresh Index") {
                    Task { await model.checkUpgrades(refreshIndex: true) }
                }
                .disabled(running || checking)
                .help("Runs brew update, then checks again")
                Spacer()
                Button("Upgrade \(chosen.count) Selected") {
                    let picked = packages.filter { chosen.contains($0.id) }
                    Task { await model.upgrade(picked) }
                }
                .disabled(chosen.isEmpty || running)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(running)
            }
        }
        .padding()
        .frame(width: 600, height: 520)
        .interactiveDismissDisabled(running)
        .onChange(of: model.upgradeCheck) {
            // Everything starts ticked: the list is a to-do, and the button is the confirmation.
            chosen = Set(packages.map(\.id))
        }
    }

    private var logPane: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch model.upgradeRun {
            case .running:
                HStack { ProgressView().controlSize(.small); Text("Upgrading…") }
            case .finished(let upgraded, let failed):
                Label(failed == 0 ? "Upgraded \(upgraded)" : "Upgraded \(upgraded), \(failed) failed",
                      systemImage: failed == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(failed == 0 ? .green : .orange)
            case .failed(let message):
                Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            case .idle:
                EmptyView()
            }
            ScrollView { LogText(text: model.upgradeLog) }
                .frame(height: 130)
                .padding(6)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// Bottom-right notice that a newer release is on GitHub, with an Update button.
private struct AppUpdateBanner: View {
    @Environment(AppModel.self) private var model
    @State private var lastRelease: ReleaseInfo?

    var body: some View {
        switch model.appUpdate {
        case .none:
            EmptyView()
        case .available(let release):
            card {
                Text("Brew Man \(release.version) is available").font(.headline)
                Text("You have \(AppModel.currentVersion).").font(.callout).foregroundStyle(.secondary)
                if !release.notes.isEmpty {
                    Text(release.notes).font(.callout).lineLimit(6)
                }
                if let page = release.pageURL {
                    Link("Release notes on GitHub", destination: page).font(.callout)
                }
                HStack {
                    Button("Update") { lastRelease = release; model.startAppUpdate(release) }
                        .keyboardShortcut(.defaultAction)
                    Button("Later") { model.dismissAppUpdate() }
                }
                Text("Downloads the update, then closes and reopens Brew Man.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .updating(let line):
            card {
                HStack { ProgressView().controlSize(.small); Text("Updating Brew Man…").font(.headline) }
                Text(line).font(.callout).foregroundStyle(.secondary)
            }
        case .failed(let message):
            card {
                Label("Update failed", systemImage: "xmark.octagon.fill").font(.headline).foregroundStyle(.red)
                Text(message).font(.callout).textSelection(.enabled).lineLimit(6)
                HStack {
                    if let lastRelease { Button("Try Again") { model.startAppUpdate(lastRelease) } }
                    Button("Dismiss") { model.dismissAppUpdate() }
                }
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(14)
            .frame(width: 320, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
            .shadow(radius: 8, y: 2)
    }
}
