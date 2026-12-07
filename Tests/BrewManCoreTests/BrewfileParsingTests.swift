import Foundation
import Testing
@testable import BrewManCore

@Suite("BrewEntry parsing")
struct BrewEntryParsingTests {
    @Test func activeEntry() throws {
        let entry = try #require(BrewEntry(parsing: "cask \"firefox\"", lineIndex: 3))
        #expect(entry.kind == .cask)
        #expect(entry.name == "firefox")
        #expect(entry.isActive)
        #expect(entry.lineIndex == 3)
        #expect(entry.note == nil)
    }

    @Test func commentedOutWithAndWithoutSpace() throws {
        let tight = try #require(BrewEntry(parsing: "#cask \"arc\"", lineIndex: 0))
        let spaced = try #require(BrewEntry(parsing: "# cask \"authy\" Removing due to security vulnerabilities", lineIndex: 1))
        #expect(!tight.isActive)
        #expect(!spaced.isActive)
        #expect(spaced.note == "Removing due to security vulnerabilities")
    }

    @Test func trailingHashNote() throws {
        let entry = try #require(BrewEntry(parsing: "cask \"qflipper\" #hooray! Flipper is here!", lineIndex: 0))
        #expect(entry.note == "hooray! Flipper is here!")
    }

    @Test func optionsAreNotANote() throws {
        let entry = try #require(BrewEntry(parsing: "tap \"hashicorp/tap\", trusted: true", lineIndex: 0))
        #expect(entry.kind == .tap)
        #expect(entry.note == nil)
        #expect(entry.trailer == ", trusted: true")
    }

    @Test func optionsPlusHashNote() throws {
        let entry = try #require(BrewEntry(parsing: "brew \"chronograf\", restart_service: true # check logs", lineIndex: 0))
        #expect(entry.note == "check logs")
    }

    @Test func pathNamesUseLastComponentForShortName() throws {
        let entry = try #require(BrewEntry(parsing: "brew \"hashicorp/tap/terraform\" # license change", lineIndex: 0))
        #expect(entry.name == "hashicorp/tap/terraform")
        #expect(entry.shortName == "terraform")
    }

    @Test func masIDIsParsed() throws {
        let entry = try #require(BrewEntry(parsing: "mas \"Pixelmator Pro\", id: 6746662575", lineIndex: 0))
        #expect(entry.kind == .mas)
        #expect(entry.masID == 6746662575)
    }

    @Test func nonEntriesAreRejected() {
        #expect(BrewEntry(parsing: "", lineIndex: 0) == nil)
        #expect(BrewEntry(parsing: "/-- Cask Installs /", lineIndex: 0) == nil)
        #expect(BrewEntry(parsing: "# just a comment about brewfile", lineIndex: 0) == nil)
        #expect(BrewEntry(parsing: "brewfile \"nope\"", lineIndex: 0) == nil)
        #expect(BrewEntry(parsing: "cask without quotes", lineIndex: 0) == nil)
        #expect(BrewEntry(parsing: "cask \"unterminated", lineIndex: 0) == nil)
    }
}

@Suite("BrewfileDocument round trip")
struct BrewfileDocumentTests {
    static let sample = """
    /-- Cask Installs /
    # cask "authy" Removing due to security vulnerabilities
    cask "1password" # back to none beta
    #cask "alfred"
    cask "f/tap/deeper", trusted: true

    cask "zoom"

    """

    @Test func renderIsByteForByte() {
        let document = BrewfileDocument(kind: .cask, text: Self.sample)
        #expect(document.render() == Self.sample)
    }

    @Test func missingTrailingNewlineIsPreserved() {
        let text = "mas \"Xcode\", id: 497799835"
        #expect(BrewfileDocument(kind: .mas, text: text).render() == text)
    }

    @Test func emptyFile() {
        #expect(BrewfileDocument(kind: .tap, text: "").render() == "")
    }

    @Test func entriesAndLineIndexes() {
        let document = BrewfileDocument(kind: .cask, text: Self.sample)
        #expect(document.entries.map(\.name) == ["authy", "1password", "alfred", "f/tap/deeper", "zoom"])
        #expect(document.entries.filter(\.isActive).map(\.name) == ["1password", "f/tap/deeper", "zoom"])
        #expect(document.entries.map(\.lineIndex) == [1, 2, 3, 4, 6])
    }
}

@Suite("BrewRunner output parsing")
struct BrewRunnerParsingTests {
    @Test func satisfied() {
        let result = BrewRunner.parseBundleCheck("The Brewfile's dependencies are satisfied.\n", exitCode: 0)
        #expect(result.satisfied)
        #expect(result.missing.isEmpty)
    }

    @Test func missingItems() {
        let output = """
        brew bundle can't satisfy your Brewfile's dependencies.
        → Cask beeper needs to be installed or updated.
        → Formula jq needs to be installed or updated.
        Satisfy missing dependencies with `brew bundle install`.
        """
        let result = BrewRunner.parseBundleCheck(output, exitCode: 1)
        #expect(!result.satisfied)
        #expect(result.missing == [
            "Cask beeper needs to be installed or updated.",
            "Formula jq needs to be installed or updated.",
        ])
    }
}

/// Reads the real Brewfiles and checks they survive a parse and render unchanged.
/// Skipped when the folder is absent, so it never fails on another machine. Read-only.
@Suite("Real ~/brewfile files")
struct RealBrewfileTests {
    static let root = BrewfileStore.defaultRoot
    static let available = BrewfileKind.allCases.allSatisfy {
        FileManager.default.fileExists(atPath: root.appending(path: $0.fileName).path)
    }

    @Test(.enabled(if: RealBrewfileTests.available), arguments: BrewfileKind.allCases)
    func roundTrips(kind: BrewfileKind) throws {
        let text = try String(contentsOf: Self.root.appending(path: kind.fileName), encoding: .utf8)
        let document = BrewfileDocument(kind: kind, text: text)
        #expect(document.render() == text)
        #expect(!document.entries.isEmpty)
    }
}
