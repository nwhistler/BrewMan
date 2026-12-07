import Foundation
import Testing
@testable import BrewManCore

private func tempHome() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "bm-home-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Brewfile import")
struct ImportParsingTests {
    @Test func splitsManagedFromOther() {
        let text = """
        # my tools
        tap 'homebrew/cask-fonts'
        brew "wget"
        brew "jq", args: ["HEAD"]   # json
        cask "firefox"
        #cask "old" retired
        mas "Xcode", id: 497799835
        vscode "ms-python.python"
        cask_args appdir: "/Applications"
        brew "multi",
             args: ["a"]
        brew "mac-only" if OS.mac?

        """
        let r = BrewfileImporter.parse(text)
        #expect(r.isComplex == false)
        #expect(r.items.map(\.name) == ["homebrew/cask-fonts", "wget", "jq", "firefox", "old", "Xcode"])
        #expect(r.items[0].line == "tap \"homebrew/cask-fonts\"")
        #expect(r.items.first { $0.name == "old" }?.isActive == false)
        #expect(r.droppedComments == 1)
        #expect(r.other == ["vscode \"ms-python.python\"", "cask_args appdir: \"/Applications\"", "brew \"multi\",\n     args: [\"a\"]", "brew \"mac-only\" if OS.mac?"])
    }

    @Test func rubyLogicIsNotImported() {
        let r = BrewfileImporter.parse("brew \"a\"\nif OS.mac?\n  cask \"b\"\nend\n")
        #expect(r.isComplex)
        #expect(r.items.isEmpty)
        #expect(BrewfileImporter.parse("cask \"x\" do\nend\n").isComplex)
    }

    @Test func mergeDedupesPreferringActive() {
        let a = BrewfileImporter.parse("#cask \"Foo\"\nbrew \"x\"\n")
        let b = BrewfileImporter.parse("cask \"foo\"\nbrew \"x\" # dup\nvscode \"v\"\n")
        let m = BrewfileImporter.merge([a, b, BrewfileImporter.parse("vscode \"v\"\n")])
        #expect(m.items.count == 2)
        #expect(m.items.first { $0.kind == .cask }?.isActive == true)
        #expect(m.other == ["vscode \"v\""])
    }
}

@Suite("Brewfile setup")
struct SetupApplyTests {
    @Test func freshSetupMovesHomeBrewfileAndCreatesFolder() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let original = "tap \"b/tap\"\nbrew \"zsh\"\nbrew \"ack\"\ncask \"firefox\"\nvscode \"x\"\n"
        let file = home.appending(path: "Brewfile")
        try original.write(to: file, atomically: true, encoding: .utf8)

        let found = BrewfileSetup.scan(home: home)
        #expect(found.map(\.url.lastPathComponent) == ["Brewfile"])
        let merged = BrewfileImporter.merge(found.map(\.parsed))
        let root = home.appending(path: "brewfile")
        let backup = home.appending(path: "backup")

        // ~/Brewfile (a file) and ~/brewfile (the folder) are the same path on a case-insensitive
        // volume, so the move has to come first.
        let result = try BrewfileSetup.apply(imported: merged, root: root, moveToBackup: [file], backupDirectory: backup)

        #expect(BrewfileSetup.isSetUp(root: root))
        #expect(try String(contentsOf: root.appending(path: "Brewfile.Brew"), encoding: .utf8) == "# Formulae (managed by Brew Man)\nbrew \"ack\"\nbrew \"zsh\"\n")
        #expect(try String(contentsOf: root.appending(path: "Brewfile.Mas"), encoding: .utf8) == "# App Store (managed by Brew Man)\n")
        #expect(try String(contentsOf: root.appending(path: "Brewfile.Other"), encoding: .utf8).contains("vscode \"x\""))
        #expect(try String(contentsOf: root.appending(path: "Brewfile"), encoding: .utf8).contains("Brewfile.Other"))
        #expect(try String(contentsOf: backup.appending(path: "Brewfile"), encoding: .utf8) == original)
        #expect(result.added[.brew] == 2 && result.otherAdded == 1)
        // The loader parses back as no entries (it is not imported again).
        #expect(BrewfileImporter.parse(try String(contentsOf: root.appending(path: "Brewfile"), encoding: .utf8)).items.isEmpty)
    }

    @Test func existingFolderKeepsItsFilesAndMergesNewEntries() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let root = home.appending(path: "brewfile")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cask = "/-- My casks /\ncask \"arc\"\ncask \"zoom\"\n"
        try cask.write(to: root.appending(path: "Brewfile.Cask"), atomically: true, encoding: .utf8)
        try "README".write(to: root.appending(path: "notes.txt"), atomically: true, encoding: .utf8)

        let merged = BrewfileImporter.merge([BrewfileImporter.parse("cask \"firefox\"\ncask \"arc\"\nbrew \"jq\"\n")])
        let result = try BrewfileSetup.apply(imported: merged, root: root, backupDirectory: home.appending(path: "bk"))

        #expect(try String(contentsOf: root.appending(path: "Brewfile.Cask"), encoding: .utf8) == "/-- My casks /\ncask \"arc\"\ncask \"firefox\"\ncask \"zoom\"\n")
        #expect(result.added[.cask] == 1)  // arc was already there
        #expect(try String(contentsOf: root.appending(path: "notes.txt"), encoding: .utf8) == "README")
        #expect(try String(contentsOf: home.appending(path: "bk/Brewfile.Cask"), encoding: .utf8) == cask)
        #expect(BrewfileSetup.isSetUp(root: root))
    }

    @Test func failureRestoresEverything() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let original = "brew \"a\"\n"
        let file = home.appending(path: "Brewfile")
        try original.write(to: file, atomically: true, encoding: .utf8)
        let root = home.appending(path: "brewfile")
        // Not possible to create the folder if a file sits where a component file must go,
        // so make the failure happen after the move: a directory named Brewfile.Brew inside root.
        // (root cannot exist yet while ~/Brewfile does, so create it via a different-case path.)
        let merged = BrewfileImporter.merge([BrewfileImporter.parse(original)])
        let blocker = home.appending(path: "blocked")
        try "x".write(to: blocker, atomically: true, encoding: .utf8)
        // A root that is a file's child cannot be created.
        let badRoot = blocker.appending(path: "brewfile")

        #expect(throws: (any Error).self) {
            try BrewfileSetup.apply(imported: merged, root: badRoot, moveToBackup: [file], backupDirectory: home.appending(path: "bk"))
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == original)
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: "bk").path))
    }

    @Test func scanSkipsTheManagedFolderAndUnreadableThings() throws {
        let home = try tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let root = home.appending(path: "brewfile")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "cask \"x\"\n".write(to: root.appending(path: "Brewfile.Cask"), atomically: true, encoding: .utf8)
        #expect(BrewfileSetup.scan(home: home).isEmpty)
        #expect(!BrewfileSetup.isSetUp(root: root))
    }
}
