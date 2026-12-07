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
        .searchable(text: $model.searchText, prompt: "Search \(model.selectedKind.displayName)")
        .toolbar {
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
                    EntryRow(entry: entry).tag(entry.id)
                }
                .overlay {
                    if model.visibleEntries.isEmpty {
                        ContentUnavailableView.search(text: model.searchText)
                    }
                }
            }
        }
        .navigationTitle(model.selectedKind.displayName)
        .navigationSplitViewColumnWidth(min: 280, ideal: 340)
    }
}

private struct EntryRow: View {
    let entry: BrewEntry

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
