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
        .sheet(isPresented: $model.showingAddSheet) { AddEntrySheet() }
        .sheet(isPresented: $model.showingInstallSheet) { InstallSheet() }
        .sheet(isPresented: $model.showingCleanupSheet) { CleanupSheet() }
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
                ContentUnavailableView(
                    "Could not read \(model.selectedKind.fileName)",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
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
            Form {
                LabeledContent("Name", value: entry.name)
                LabeledContent("Type", value: entry.kind.displayName)
                LabeledContent("State", value: entry.isActive ? "Active" : "Commented out")
                if let id = entry.masID {
                    LabeledContent("App Store ID", value: String(id))
                }
                if let note = entry.note {
                    LabeledContent("Note", value: note)
                }
                LabeledContent("File line") {
                    Text(entry.raw).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                LabeledContent("Source", value: "\(entry.kind.fileName), line \(entry.lineIndex + 1)")
            }
            .formStyle(.grouped)
            .navigationTitle(entry.shortName)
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

    private var masID: Int? { Int(masIDText.trimmingCharacters(in: .whitespaces)) }
    private var canAdd: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && (kind != .mas || masID != nil)
    }
    private var canSearch: Bool { kind == .brew || kind == .cask }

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
                    Text(result.kind == .cask ? "Cask" : "Formula").font(.caption).foregroundStyle(.secondary)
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
            results = try await BrewRunner.search(query)
        } catch {
            results = []
            searchError = error.localizedDescription
        }
    }

    private func pick(_ result: SearchResult) {
        picked = result
        kind = result.kind
        name = result.name
        info = nil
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
                    Text(model.installLog.isEmpty ? " " : model.installLog)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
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
                Text(model.removalLog)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 110)
            .padding(6)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}
