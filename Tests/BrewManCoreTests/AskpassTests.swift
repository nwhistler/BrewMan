import Foundation
import Testing
@testable import BrewManCore

@Suite("Askpass and streaming")
struct AskpassTests {
    @Test func helperIsOwnerOnlyExecutableAndValidBash() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "brewman-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try Askpass.install(in: dir)
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(perms == 0o700)

        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/bin/bash")
        check.arguments = ["-n", url.path]
        try check.run()
        check.waitUntilExit()
        #expect(check.terminationStatus == 0)
    }

    @Test func streamDeliversOutputAndExitCode() async throws {
        try #require(FileManager.default.isExecutableFile(atPath: BrewRunner.brewPath))
        let box = LockedString()
        let code = try await BrewRunner.stream(["--version"]) { box.append($0) }
        #expect(code == 0)
        #expect(box.value.contains("Homebrew"))
    }
}

private final class LockedString: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func append(_ s: String) { lock.lock(); text += s; lock.unlock() }
    var value: String { lock.lock(); defer { lock.unlock() }; return text }
}

@Suite("Cleanup plan parsing")
struct CleanupPlanTests {
    @Test func parsesRealOutput() {
        let output = """
        Warning: something deprecated
          /opt/homebrew/Library/Taps/f/homebrew-tap/Casks/deeper.rb:14

        Would uninstall casks:
        tunnelblick
        Would `brew cleanup`:
        Would remove: /opt/homebrew/Cellar/cryptography/46.0.3 (311 files, 11.1MB)
        Run `brew bundle cleanup --force` to make these changes.
        """
        let plan = CleanupPlan.parse(output)
        #expect(plan.sections.count == 2)
        #expect(plan.sections[0].kind == .cask)
        #expect(plan.sections[0].items == ["tunnelblick"])
        #expect(plan.sections[1].kind == nil)
        #expect(plan.removals.map(\.name) == ["tunnelblick"])
    }

    @Test func splitsMultipleFormulaeOnOneLine() {
        let plan = CleanupPlan.parse("Would uninstall formulae:\nwget curl\nWould untap:\nfoo/bar\n")
        #expect(plan.sections[0].items == ["wget", "curl"])
        #expect(plan.sections[1].kind == .tap)
    }

    @Test func nothingToCleanIsEmpty() {
        #expect(CleanupPlan.parse("").isEmpty)
    }
}

@Suite("Brew search")
struct BrewSearchTests {
    @Test func parseSearchKeepsNamesOnly() {
        let out = "Warning: deprecated\n  /opt/homebrew/Library/Taps/f/x.rb:14\n\nwget\nwget2\nf/tap/deeper\n"
        let names = BrewRunner.parseSearch(out, kind: .brew).map(\.name)
        #expect(names == ["wget", "wget2", "f/tap/deeper"])
    }

    @Test func parseInfoReadsFormulaAndCask() {
        let formula = Data(#"{"formulae":[{"name":"wget","desc":"Internet file retriever","homepage":"https://x"}],"casks":[]}"#.utf8)
        #expect(BrewRunner.parseInfo(formula)?.description == "Internet file retriever")
        let cask = Data(#"{"formulae":[],"casks":[{"token":"firefox","desc":"Web browser","homepage":null}]}"#.utf8)
        #expect(BrewRunner.parseInfo(cask)?.name == "firefox")
        #expect(BrewRunner.parseInfo(Data("nope".utf8)) == nil)
    }

    @Test func liveSearchFindsExactMatchFirst() async throws {
        try #require(FileManager.default.isExecutableFile(atPath: BrewRunner.brewPath))
        let results = try await BrewRunner.search("wget")
        #expect(results.first?.name == "wget")
        let info = try await BrewRunner.info(for: #require(results.first))
        #expect(info?.description != nil)
    }
}

@Suite("Removal")
struct RemovalTests {
    @Test func commandsTargetOnlyTheNamedItem() {
        #expect(RemovalItem(kind: .cask, name: "tunnelblick").command == ["uninstall", "--cask", "tunnelblick"])
        #expect(RemovalItem(kind: .brew, name: "wget").command == ["uninstall", "--formula", "wget"])
        #expect(RemovalItem(kind: .tap, name: "f/tap").command == ["untap", "f/tap"])
    }

    @Test func refusesFlagLikeNamesAndMas() {
        #expect(RemovalItem(kind: .cask, name: "--force").command == nil)
        #expect(RemovalItem(kind: .mas, name: "Pixelmator").command == nil)
    }

    @Test func ordersCasksThenFormulaeThenTaps() {
        let items = [RemovalItem(kind: .tap, name: "a/b"), RemovalItem(kind: .brew, name: "z"),
                     RemovalItem(kind: .cask, name: "m"), RemovalItem(kind: .mas, name: "x")]
        #expect(BrewRunner.removalOrder(items).map(\.kind) == [.cask, .brew, .tap])
    }
}

@Suite("Upgrades, mas search, log format")
struct MoreCoreTests {
    @Test func parsesOutdatedJSONAndSkipsPinned() {
        let json = #"warn\n{"formulae":[{"name":"z3","installed_versions":["5.4.2"],"current_version":"5.5.0","pinned":false},{"name":"p","installed_versions":["1"],"current_version":"2","pinned":true}],"casks":[{"name":"foo","installed_versions":["1"],"current_version":"2"}]}"#
        let items = BrewRunner.parseOutdated(json.replacingOccurrences(of: "warn\\n", with: "warn\n"))
        #expect(items.map(\.name) == ["foo", "z3"])
        #expect(items.last?.command == ["upgrade", "--formula", "z3"])
        #expect(OutdatedPackage(kind: .brew, name: "-x", installed: "", current: "").command == nil)
    }

    @Test func parsesMasSearch() {
        let out = " 497799835  Xcode                       (26.1)\n1496833156  Swift Playground  (4.7)\n"
        let r = BrewRunner.parseMasSearch(out)
        #expect(r.map(\.name) == ["Xcode", "Swift Playground"])
        #expect(r.map(\.masID) == [497799835, 1496833156])
    }

    @Test func tapNameValidation() async {
        #expect(await BrewRunner.tapExists("nope") == nil)
        #expect(await BrewRunner.tapExists("-x/y") == nil)
    }

    @Test func hidesWarningBlocksOnly() {
        let log = "Warning: Calling x\nReport this issue to the tap:\n  https://x\n  /a/b.rb:1\n\n==> Uninstalling\nError: real problem\n"
        let r = LogFormat.withoutWarnings(log)
        #expect(r.text == "==> Uninstalling\nError: real problem\n")
        #expect(r.hidden == 5)
    }
}

@Suite("Update notification policy and agent")
struct UpdateAgentTests {
    let pkgs = [OutdatedPackage(kind: .brew, name: "z3", installed: "1", current: "2"),
                OutdatedPackage(kind: .cask, name: "foo", installed: "1", current: "2")]
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func policy() {
        let sig = UpdateNotificationPolicy.signature(pkgs)
        #expect(!UpdateNotificationPolicy.shouldNotify(packages: [], lastSignature: nil, lastDate: nil, now: now))
        #expect(UpdateNotificationPolicy.shouldNotify(packages: pkgs, lastSignature: nil, lastDate: nil, now: now))
        // Told 2 hours ago: stay quiet even if the list changed.
        #expect(!UpdateNotificationPolicy.shouldNotify(packages: pkgs, lastSignature: "x", lastDate: now.addingTimeInterval(-7200), now: now))
        // A day later: a changed list notifies, the same list waits.
        let dayAgo = now.addingTimeInterval(-24 * 3600)
        #expect(UpdateNotificationPolicy.shouldNotify(packages: pkgs, lastSignature: "x", lastDate: dayAgo, now: now))
        #expect(!UpdateNotificationPolicy.shouldNotify(packages: pkgs, lastSignature: sig, lastDate: dayAgo, now: now))
        #expect(UpdateNotificationPolicy.shouldNotify(packages: pkgs, lastSignature: sig, lastDate: now.addingTimeInterval(-4 * 24 * 3600), now: now))
    }

    @Test func messageNamesPackages() {
        let m = UpdateNotificationPolicy.message(for: pkgs)
        #expect(m.body == "2 packages can be upgraded: foo, z3.")
    }

    @Test func plistRunsHeadlessCheckDaily() throws {
        let data = try UpdateAgent.plist(executable: "/Apps/BrewMan.app/Contents/MacOS/BrewMan", hour: 9, minute: 30)
        let dict = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(dict["ProgramArguments"] as? [String] == ["/Apps/BrewMan.app/Contents/MacOS/BrewMan", "--check-updates"])
        #expect((dict["StartCalendarInterval"] as? [String: Int]) == ["Hour": 9, "Minute": 30])
        #expect(dict["RunAtLoad"] as? Bool == false)
    }
}

@Suite("Package details")
struct PackageDetailsTests {
    @Test func githubSourceGivesReleasesPage() {
        let link = PackageDetailsLoader.releaseLink(
            candidates: ["https://github.com/Z3Prover/z3/archive/refs/tags/z3-5.5.0.tar.gz"], homepage: "https://x.org")
        #expect(link?.url.absoluteString == "https://github.com/Z3Prover/z3/releases")
        #expect(link?.isReleaseNotes == true)
    }

    @Test func fallsBackToHomepage() {
        let link = PackageDetailsLoader.releaseLink(candidates: ["https://ftpmirror.gnu.org/wget.tar.gz"], homepage: "https://www.gnu.org/software/wget/")
        #expect(link?.label == "Homepage")
        #expect(PackageDetailsLoader.releaseLink(candidates: [nil], homepage: nil) == nil)
    }

    @Test func parsesFormulaAndCask() {
        let json = Data(#"""
        {"formulae":[{"name":"z3","desc":"Prover","homepage":"https://github.com/Z3Prover/z3","versions":{"stable":"5.5.0"},"revision":1,"linked_keg":"5.4.2","installed":[{"version":"5.4.2"}],"urls":{"stable":{"url":"https://github.com/Z3Prover/z3/archive/x.tar.gz"}}}],
         "casks":[{"token":"cyberduck","desc":"Browser","homepage":"https://cyberduck.io/","version":"9.6.0,46406","installed":null,"url":"https://update.cyberduck.io/a.zip"}]}
        """#.utf8)
        let all = PackageDetailsLoader.parseInfo(json)
        let z3 = all["brew:z3"]
        #expect(z3?.latestVersion == "5.5.0_1")
        #expect(z3?.installedVersion == "5.4.2")
        #expect(z3?.isOutdated == true)
        let duck = all["cask:cyberduck"]
        #expect(duck?.latestVersion == "9.6.0 (46406)")
        #expect(duck?.isInstalled == false)
        #expect(duck?.releaseLink?.label == "Homepage")
    }

    @Test func parsesMas() {
        let info = "App ▁▁▁▁▁▁▁▁ Xcode\nVersion ▁▁▁▁ 27.2\nFrom ▁▁▁▁▁▁▁ https://apps.apple.com/us/app/xcode/id497799835?mt=12\n"
        let d = PackageDetailsLoader.parseMasInfo(info)
        #expect(d.latestVersion == "27.2")
        #expect(d.releaseLink?.label == "App Store page")
        #expect(PackageDetailsLoader.parseMasList(" 497799835  Xcode  (27.1)\n")[497799835] == "27.1")
    }
}

@Suite("Release update")
struct ReleaseUpdateTests {
    @Test func versionComparison() {
        #expect(ReleaseUpdate.isNewer("0.10.0", than: "0.9.2"))
        #expect(ReleaseUpdate.isNewer("v1.0", than: "0.9.9"))
        #expect(!ReleaseUpdate.isNewer("0.2.0", than: "0.2.0"))
        #expect(!ReleaseUpdate.isNewer("0.2", than: "0.2.0"))
        #expect(!ReleaseUpdate.isNewer("0.1.9", than: "0.2.0"))
    }

    @Test func parsesLatestRelease() {
        let json = Data(#"""
        {"tag_name":"v0.2.0","body":"- Fixed things\n","html_url":"https://github.com/nwhistler/BrewMan/releases/tag/v0.2.0","draft":false,"prerelease":false,
         "assets":[{"name":"BrewMan-0.2.0.zip","browser_download_url":"https://github.com/nwhistler/BrewMan/releases/download/v0.2.0/BrewMan-0.2.0.zip"},
                   {"name":"BrewMan-0.2.0.zip.sha256","browser_download_url":"https://github.com/nwhistler/BrewMan/releases/download/v0.2.0/BrewMan-0.2.0.zip.sha256"}]}
        """#.utf8)
        let r = ReleaseUpdate.parseLatest(json)
        #expect(r?.version == "0.2.0")
        #expect(r?.notes == "- Fixed things")
        #expect(r?.checksumURL != nil)
        #expect(ReleaseUpdate.parseLatest(Data(#"{"tag_name":"v1","assets":[]}"#.utf8)) == nil)
        #expect(ReleaseUpdate.parseLatest(Data(#"{"tag_name":"v1","prerelease":true,"assets":[{"name":"BrewMan-1.zip","browser_download_url":"https://x/y.zip"}]}"#.utf8)) == nil)
        #expect(ReleaseUpdate.parseLatest(Data(#"{"tag_name":"v1","assets":[{"name":"BrewMan-1.zip","browser_download_url":"http://x/y.zip"}]}"#.utf8)) == nil)
    }

    @Test func checksumVerification() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "sum-\(UUID().uuidString)")
        try Data("hello\n".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let good = "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03  BrewMan.zip\n"
        #expect(ReleaseUpdate.verify(file: file, checksumText: good))
        #expect(ReleaseUpdate.verify(file: file, checksumText: good.uppercased()))
        #expect(!ReleaseUpdate.verify(file: file, checksumText: String(repeating: "0", count: 64)))
        #expect(!ReleaseUpdate.verify(file: file, checksumText: ""))
    }
}
