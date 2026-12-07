import AppKit
import BrewManCore
import SwiftUI

/// First-run (and "Set Up Brewfile…") wizard: finds existing Brewfiles, imports them into
/// `~/brewfile`, and moves the originals to a backup folder. Nothing is deleted.
struct SetupWizard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Step { case find, review, working, done(SetupResult), failed(String) }

    @State private var step: Step = .find
    @State private var found: [FoundBrewfile] = []
    @State private var scanned = false
    @State private var importing: Set<URL> = []
    @State private var moving: Set<URL> = []
    @State private var includeInstalled = false
    @State private var installed: ImportedBrewfile?
    @State private var installedLoading = false
    @State private var installedError: String?

    private var root: URL { model.store.rootURL }
    private var backupDirectory: URL { BrewfileSetup.defaultBackupDirectory() }

    private var merged: ImportedBrewfile {
        var parts = found.filter { importing.contains($0.url) }.map(\.parsed)
        if includeInstalled, let installed { parts.append(installed) }
        return BrewfileImporter.merge(parts)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch step {
            case .find: findStep
            case .review: reviewStep
            case .working:
                VStack { ProgressView("Setting up…") }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .done(let result): doneStep(result)
            case .failed(let message): failedStep(message)
            }
        }
        .padding(22)
        .frame(width: 580, height: 500)
        .interactiveDismissDisabled()
        .task { await scan() }
    }

    // MARK: Steps

    private var findStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Set up your Brewfile").font(.title2.bold())
            Text("Brew Man keeps your Brewfile in \(root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")): one file each for taps, formulae, casks and App Store apps. Nothing is deleted. Any file you choose to move is saved in a backup folder first.")
                .foregroundStyle(.secondary)

            GroupBox("Brewfiles found on this Mac") {
                if !scanned {
                    HStack { ProgressView().controlSize(.small); Text("Looking…") }.padding(8)
                } else if found.isEmpty {
                    Text("No Brewfile found. You can start from what is installed, or start empty.")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(found) { file in foundRow(file) }
                        }
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 170)
                }
                HStack {
                    Button("Choose File…") { chooseFile() }
                    Spacer()
                }
                .padding([.horizontal, .bottom], 8)
            }

            Toggle(isOn: Binding(get: { includeInstalled }, set: { setIncludeInstalled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also add everything installed with Homebrew on this Mac")
                    if installedLoading {
                        Text("Reading what is installed…").font(.caption).foregroundStyle(.secondary)
                    } else if let installed {
                        Text("\(installed.count(of: .brew)) formulae, \(installed.count(of: .cask)) casks, \(installed.count(of: .tap)) taps, \(installed.count(of: .mas)) App Store apps")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let installedError {
                        Text(installedError).font(.caption).foregroundStyle(.red)
                    }
                }
            }

            Spacer()
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Continue") { step = .review }
                    .keyboardShortcut(.defaultAction)
                    .disabled(installedLoading)
            }
        }
    }

    private func foundRow(_ file: FoundBrewfile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { importing.contains(file.url) },
                set: { on in
                    if on { importing.insert(file.url) } else { importing.remove(file.url); moving.remove(file.url) }
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(.body, design: .monospaced))
                    Text(summary(of: file.parsed)).font(.caption).foregroundStyle(file.parsed.isComplex ? .orange : .secondary)
                }
            }
            .disabled(file.parsed.isComplex)

            Toggle("Move the original to the backup folder afterwards", isOn: Binding(
                get: { moving.contains(file.url) },
                set: { on in if on { moving.insert(file.url) } else { moving.remove(file.url) } }
            ))
            .font(.callout)
            .padding(.leading, 20)
            .disabled(!importing.contains(file.url))
        }
    }

    private var reviewStep: some View {
        let result = merged
        return VStack(alignment: .leading, spacing: 14) {
            Text("Ready to set up").font(.title2.bold())
            GroupBox("Will be written to \(root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(BrewfileKind.allCases) { kind in
                        HStack {
                            Label(kind.displayName, systemImage: kind.symbolName)
                            Spacer()
                            Text("\(result.count(of: kind))").foregroundStyle(.secondary)
                        }
                    }
                    if !result.other.isEmpty {
                        Divider()
                        HStack {
                            Text("Other entries (vscode, go, …), kept as found")
                            Spacer()
                            Text("\(result.other.count)").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(8)
            }

            let toMove = found.filter { moving.contains($0.url) && importing.contains($0.url) }
            if !toMove.isEmpty {
                GroupBox("Moved to \(backupDirectory.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(toMove) { Text($0.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(.callout, design: .monospaced)) }
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if BrewfileSetup.isSetUp(root: root) || FileManager.default.fileExists(atPath: root.path) {
                Text("The folder already exists. Its files are kept, new entries are added to them in alphabetical order, and each changed file is copied to the backup folder first.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if found.contains(where: { importing.contains($0.url) && $0.parsed.droppedComments > 0 }) {
                Text("Plain comment lines are not copied across. They stay in the backup if you move the original.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            HStack {
                Button("Back") { step = .find }
                Spacer()
                Button("Set Up") { Task { await apply(result) } }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func doneStep(_ result: SetupResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Brew Man is set up", systemImage: "checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
            let total = result.added.values.reduce(0, +)
            Text("\(total) entr\(total == 1 ? "y" : "ies") added across \(root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).")
            if let backup = result.backupDirectory {
                Text("Copies of anything that was moved or changed are in \(backup.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")). Delete that folder when you no longer need it.")
                    .foregroundStyle(.secondary)
                Button("Show Backup in Finder") { NSWorkspace.shared.activateFileViewerSelecting([backup]) }
            }
            Spacer()
            HStack {
                Spacer()
                Button("Open Brew Man") { dismiss(); model.reload() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func failedStep(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Setup did not finish", systemImage: "xmark.octagon.fill").font(.title2.bold()).foregroundStyle(.red)
            Text(message).textSelection(.enabled)
            Text("Every change was undone, so your files are as they were.").foregroundStyle(.secondary)
            Spacer()
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Back") { step = .find }.keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Actions

    private func summary(of parsed: ImportedBrewfile) -> String {
        if parsed.isComplex { return "Uses Ruby logic (if/end/do), so it cannot be imported. Copy its entries by hand." }
        var parts = BrewfileKind.allCases.compactMap { kind -> String? in
            let n = parsed.count(of: kind)
            return n == 0 ? nil : "\(n) \(kind.displayName.lowercased())"
        }
        if !parsed.other.isEmpty { parts.append("\(parsed.other.count) other") }
        return parts.joined(separator: ", ")
    }

    private func scan() async {
        guard !scanned else { return }
        let results = BrewfileSetup.scan()
        found = results
        importing = Set(results.filter { !$0.parsed.isComplex }.map(\.url))
        moving = importing
        scanned = true
        if results.isEmpty { setIncludeInstalled(true) }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        panel.message = "Choose a Brewfile to import"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !found.contains(where: { $0.url == url }) {
            if let file = BrewfileSetup.read(url) {
                found.append(file)
                if !file.parsed.isComplex { importing.insert(url) }
            }
        }
    }

    private func setIncludeInstalled(_ on: Bool) {
        includeInstalled = on
        guard on, installed == nil, !installedLoading else { return }
        installedLoading = true
        installedError = nil
        Task {
            do { installed = try await BrewRunner.dumpInstalled() }
            catch {
                installedError = error.localizedDescription
                includeInstalled = false
            }
            installedLoading = false
        }
    }

    private func apply(_ imported: ImportedBrewfile) async {
        step = .working
        let moveList = found.filter { moving.contains($0.url) && importing.contains($0.url) }.map(\.url)
        do {
            let result = try BrewfileSetup.apply(
                imported: imported, root: root, moveToBackup: moveList, backupDirectory: backupDirectory)
            step = .done(result)
        } catch {
            step = .failed(error.localizedDescription)
        }
    }
}
