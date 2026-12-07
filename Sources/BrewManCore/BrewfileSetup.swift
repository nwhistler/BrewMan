import Foundation

/// An existing Brewfile found on disk.
public struct FoundBrewfile: Identifiable, Sendable, Equatable {
    public let url: URL
    public let parsed: ImportedBrewfile
    public var id: URL { url }
}

public struct SetupResult: Sendable, Equatable {
    public let added: [BrewfileKind: Int]
    public let otherAdded: Int
    public let movedFiles: [URL]
    /// nil when nothing needed backing up.
    public let backupDirectory: URL?
}

/// Creates `~/brewfile` with the four component files and the loader, importing what was
/// found. Nothing is deleted: originals are moved into a dated backup folder, and every
/// step is undone if a later one fails.
public enum BrewfileSetup {
    public static let otherFileName = "Brewfile.Other"

    /// True when the loader and all four component files exist.
    public static func isSetUp(root: URL = BrewfileStore.defaultRoot) -> Bool {
        let names = ["Brewfile"] + BrewfileKind.allCases.map(\.fileName)
        return names.allSatisfy { FileManager.default.fileExists(atPath: root.appending(path: $0).path) }
    }

    /// Looks in the usual places for a Brewfile that is a regular file. Protected folders
    /// (Desktop, Documents, Downloads) are not scanned, to avoid permission prompts.
    public static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [FoundBrewfile] {
        let root = home.appending(path: "brewfile").standardizedFileURL.path
        let candidates = [
            home.appending(path: "Brewfile"),
            home.appending(path: ".Brewfile"),
            home.appending(path: ".config/homebrew/Brewfile"),
            home.appending(path: "dotfiles/Brewfile"),
            home.appending(path: ".dotfiles/Brewfile"),
            home.appending(path: "dotfiles/homebrew/Brewfile"),
        ]
        var seen = Set<String>()
        var found: [FoundBrewfile] = []
        for url in candidates {
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard !seen.contains(path.lowercased()), !path.lowercased().hasPrefix(root.lowercased() + "/"),
                  let item = read(url) else { continue }
            seen.insert(path.lowercased())
            found.append(item)
        }
        return found
    }

    /// Reads a user-chosen file. Nil if it is a folder or not text.
    public static func read(_ url: URL) -> FoundBrewfile? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let parsed = BrewfileImporter.parse(text)
        guard !parsed.isEmpty || parsed.isComplex else { return nil }
        return FoundBrewfile(url: url, parsed: parsed)
    }

    /// Writes the new structure. `moveToBackup` files are moved (not deleted) into `backupDirectory`
    /// after their contents are part of `imported`. Existing component files under `root` are kept:
    /// new entries are inserted into them in sorted position.
    @discardableResult
    public static func apply(
        imported: ImportedBrewfile,
        root: URL,
        moveToBackup: [URL] = [],
        backupDirectory: URL
    ) throws -> SetupResult {
        let fm = FileManager.default
        var undo: [() -> Void] = []
        var backupCreated = false
        var movedFiles: [URL] = []
        var added: [BrewfileKind: Int] = [:]
        var otherAdded = 0

        func ensureBackupDirectory() throws {
            guard !backupCreated else { return }
            try fm.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
            backupCreated = true
            undo.append { try? fm.removeItem(at: backupDirectory) }
        }
        func backupCopy(of url: URL, as name: String) throws {
            try ensureBackupDirectory()
            let target = uniqueURL(in: backupDirectory, name: name)
            try fm.copyItem(at: url, to: target)
        }

        do {
            // 1. Move the originals out of the way first: a ~/Brewfile file and the ~/brewfile
            //    folder are the same path on a case-insensitive disk.
            for url in moveToBackup {
                try ensureBackupDirectory()
                let target = uniqueURL(in: backupDirectory, name: url.lastPathComponent)
                try fm.moveItem(at: url, to: target)
                undo.append { try? fm.moveItem(at: target, to: url) }
                movedFiles.append(url)
            }

            // 2. The folder.
            if !fm.fileExists(atPath: root.path) {
                try fm.createDirectory(at: root, withIntermediateDirectories: true)
                undo.append { try? fm.removeItem(at: root) }
            }

            // 3. One file per kind: create it, or merge into the existing one.
            for kind in BrewfileKind.allCases {
                let url = root.appending(path: kind.fileName)
                let items = imported.items.filter { $0.kind == kind }
                if fm.fileExists(atPath: url.path) {
                    let original = try String(contentsOf: url, encoding: .utf8)
                    var document = BrewfileDocument(kind: kind, text: original)
                    var count = 0
                    for item in items {
                        if (try? document.addRaw(item.line)) != nil { count += 1 }
                    }
                    if count > 0 {
                        try backupCopy(of: url, as: kind.fileName)
                        try document.render().write(to: url, atomically: true, encoding: .utf8)
                        undo.append { try? original.write(to: url, atomically: true, encoding: .utf8) }
                    }
                    added[kind] = count
                } else {
                    try BrewfileImporter.render(kind: kind, items: items).write(to: url, atomically: true, encoding: .utf8)
                    undo.append { try? fm.removeItem(at: url) }
                    added[kind] = items.count
                }
            }

            // 4. Statements Brew Man does not manage.
            let otherURL = root.appending(path: otherFileName)
            if !imported.other.isEmpty {
                if fm.fileExists(atPath: otherURL.path) {
                    let original = try String(contentsOf: otherURL, encoding: .utf8)
                    let fresh = imported.other.filter { !original.contains($0) }
                    if !fresh.isEmpty {
                        try backupCopy(of: otherURL, as: otherFileName)
                        let separator = original.hasSuffix("\n") || original.isEmpty ? "" : "\n"
                        try (original + separator + fresh.joined(separator: "\n") + "\n").write(to: otherURL, atomically: true, encoding: .utf8)
                        undo.append { try? original.write(to: otherURL, atomically: true, encoding: .utf8) }
                    }
                    otherAdded = fresh.count
                } else {
                    let text = "# Entries Brew Man does not manage (kept as found)\n" + imported.other.joined(separator: "\n") + "\n"
                    try text.write(to: otherURL, atomically: true, encoding: .utf8)
                    undo.append { try? fm.removeItem(at: otherURL) }
                    otherAdded = imported.other.count
                }
            }

            // 5. The loader.
            let loaderURL = root.appending(path: "Brewfile")
            let loader = BrewfileImporter.loader(includeOther: fm.fileExists(atPath: otherURL.path))
            if fm.fileExists(atPath: loaderURL.path) {
                let original = try String(contentsOf: loaderURL, encoding: .utf8)
                if original != loader {
                    try backupCopy(of: loaderURL, as: "Brewfile.loader")
                    try loader.write(to: loaderURL, atomically: true, encoding: .utf8)
                    undo.append { try? original.write(to: loaderURL, atomically: true, encoding: .utf8) }
                }
            } else {
                try loader.write(to: loaderURL, atomically: true, encoding: .utf8)
                undo.append { try? fm.removeItem(at: loaderURL) }
            }
        } catch {
            for step in undo.reversed() { step() }
            throw error
        }
        return SetupResult(added: added, otherAdded: otherAdded, movedFiles: movedFiles,
                           backupDirectory: backupCreated ? backupDirectory : nil)
    }

    public static func defaultBackupDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return home.appending(path: "brewfile-backup-\(formatter.string(from: now))")
    }

    private static func uniqueURL(in directory: URL, name: String) -> URL {
        var url = directory.appending(path: name)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appending(path: "\(n)-\(name)")
            n += 1
        }
        return url
    }
}

extension BrewRunner {
    /// Everything installed on this Mac, as Brewfile text via `brew bundle dump`. Read-only
    /// apart from a temporary file.
    public static func dumpInstalled() async throws -> ImportedBrewfile {
        let file = FileManager.default.temporaryDirectory.appending(path: "brewman-dump-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let result = try await run(["bundle", "dump", "--file=\(file.path)", "--force"])
        guard result.succeeded, let text = try? String(contentsOf: file, encoding: .utf8) else {
            throw BrewRunnerError.commandFailed(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return BrewfileImporter.parse(text)
    }
}
