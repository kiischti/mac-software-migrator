import XCTest
@testable import MigratorCore

final class FakeRunner: CommandRunning, @unchecked Sendable {
    struct Call: Equatable { var exe: String; var args: [String] }
    private let lock = NSLock()
    private var _calls: [Call] = []
    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return _calls }
    var responder: (Call) -> (Int32, [String]) = { _ in (0, ["ok"]) }
    var cancelled = false
    var onRun: ((Call) -> Void)?
    func run(_ executable: String, _ args: [String], environment: [String: String]?,
             onOutput: @escaping @Sendable (String) -> Void) async -> Int32 {
        let c = Call(exe: executable, args: args)
        lock.withLock { _calls.append(c) }
        onRun?(c)
        let (code, lines) = responder(c)
        for l in lines { onOutput(l) }
        return code
    }
    func cancel() { cancelled = true }
}

struct FakeDownloader: Downloading {
    var fail = false
    func download(url: URL, sha256: String?, fallbackName: String) async throws -> URL {
        if fail { throw DownloadError.checksumMismatch }
        return URL(fileURLWithPath: "/tmp/\(fallbackName).dmg")
    }
}

@MainActor
final class InstallerTests: XCTestCase {
    final class Opened: @unchecked Sendable { var urls: [URL] = [] }

    func item(_ name: String, _ m: InstallMethod, kind: ItemKind? = nil) -> ResolvedItem {
        var k = kind ?? .app
        if kind == nil, case .brewCask = m { k = .brewCask }
        return ResolvedItem(item: InventoryItem(kind: k, name: name, identifier: name), methods: [m])
    }

    func makeInstaller(_ runner: FakeRunner, opened: Opened, dl: FakeDownloader = FakeDownloader(),
                       brew: String? = "/opt/homebrew/bin/brew", port: String? = "/opt/local/bin/port") -> Installer {
        Installer(runner: runner, brewPath: brew, portPath: port, askpassPath: "/tmp/askpass.sh",
                  opener: { opened.urls.append($0) }, downloader: dl, openPause: 0)
    }

    func testOrderingAndBrewUpdateOnce() async {
        let runner = FakeRunner(); let opened = Opened()
        let inst = makeInstaller(runner, opened: opened)
        let items = [
            item("web", .openURL(URL(string: "https://example.com")!)),
            item("store", .appStore(id: 1, searchTerm: "s")),
            item("dl", .directDownload(url: URL(string: "https://x/y.dmg")!, sha256: nil, token: "dl")),
            item("sh", .shell(command: "npm install -g foo"), kind: .npm),
            item("port", .macPort(name: "nmap"), kind: .macPort),
            item("cask1", .brewCask(token: "c1")),
            item("cask2", .brewCask(token: "c2")),
            item("f", .brewFormula(name: "wget"), kind: .brewFormula),
            item("t", .brewTap(name: "a/b"), kind: .brewTap),
            item("ref", .none(reason: "Reference only"), kind: .reference),
        ]
        await inst.run(items)
        let brew = "/opt/homebrew/bin/brew"
        XCTAssertEqual(runner.calls.map { $0.exe + " " + $0.args.joined(separator: " ") }, [
            "\(brew) update",
            "\(brew) tap a/b",
            "\(brew) install wget",
            "\(brew) install --cask c1",
            "\(brew) install --cask c2",
            "/usr/bin/sudo -A /opt/local/bin/port install nmap",
            "/bin/zsh -lc npm install -g foo",
        ])
        XCTAssertEqual(runner.calls.filter { $0.args.first == "update" }.count, 1)
        XCTAssertEqual(opened.urls.count, 3)  // downloaded file, App Store, web page (in that order)
        XCTAssertEqual(opened.urls.last?.absoluteString, "https://example.com")
        XCTAssertEqual(inst.statuses["app:dl"], .opened)
        XCTAssertEqual(inst.statuses["app:store"], .opened)
        XCTAssertEqual(inst.statuses["reference:ref"], .skipped)
        XCTAssertEqual(inst.statuses["brewCask:cask1"], .succeeded)
        XCTAssertFalse(inst.isRunning)
        XCTAssertTrue(inst.log.contains("ok"))
    }

    func testNoBrewUpdateWithoutBrewMethods() async {
        let runner = FakeRunner()
        let inst = makeInstaller(runner, opened: Opened())
        await inst.run([item("sh", .shell(command: "gem install x"), kind: .gem)])
        XCTAssertEqual(runner.calls.count, 1)
    }

    func testFailureDoesNotStopQueueAndAlreadyInstalledIsSuccess() async {
        let runner = FakeRunner()
        runner.responder = { c in
            if c.args.contains("bad") { return (1, ["Error: boom"]) }
            if c.args.contains("have") { return (1, ["Error: Cask 'have' is already installed."]) }
            return (0, ["fine"])
        }
        let inst = makeInstaller(runner, opened: Opened())
        await inst.run([
            item("bad", .brewCask(token: "bad")),
            item("have", .brewCask(token: "have")),
            item("good", .brewCask(token: "good")),
        ])
        XCTAssertEqual(inst.statuses["brewCask:bad"], .failed("Exit code 1: Error: boom"))
        XCTAssertEqual(inst.statuses["brewCask:have"], .succeeded)
        XCTAssertEqual(inst.statuses["brewCask:good"], .succeeded)
    }

    func testMissingBrewAndPortFail() async {
        let runner = FakeRunner()
        let inst = makeInstaller(runner, opened: Opened(), brew: nil, port: nil)
        await inst.run([item("c", .brewCask(token: "c")), item("p", .macPort(name: "p"), kind: .macPort)])
        XCTAssertEqual(inst.statuses["brewCask:c"], .failed("Homebrew is not installed"))
        XCTAssertEqual(inst.statuses["macPort:p"], .failed("MacPorts is not installed"))
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testDownloadFailure() async {
        let runner = FakeRunner(); let opened = Opened()
        let inst = makeInstaller(runner, opened: opened, dl: FakeDownloader(fail: true))
        await inst.run([item("dl", .directDownload(url: URL(string: "https://x/y.dmg")!, sha256: "abc", token: "dl"))])
        if case .failed = inst.statuses["app:dl"] {} else { XCTFail() }
        XCTAssertTrue(opened.urls.isEmpty)
    }

    func testCancelSkipsRemaining() async {
        let runner = FakeRunner()
        var inst: Installer!
        inst = makeInstaller(runner, opened: Opened())
        runner.onRun = { c in
            if c.args == ["install", "--cask", "c1"] { Task { @MainActor in inst.cancel() } }
        }
        runner.responder = { c in
            if c.args == ["install", "--cask", "c1"] { Thread.sleep(forTimeInterval: 0.2) }
            return (0, [])
        }
        await inst.run([item("c1", .brewCask(token: "c1")), item("c2", .brewCask(token: "c2"))])
        XCTAssertTrue(runner.cancelled)
        XCTAssertEqual(inst.statuses["brewCask:c2"], .skipped)
    }

    func testInstallHomebrewScript() {
        let s = Installer.installHomebrewScript()
        XCTAssertTrue(s.hasPrefix("#!/bin/bash"))
        XCTAssertTrue(s.contains("Homebrew/install/HEAD/install.sh"))
    }

    func testEnvironment() {
        let env = ProcessRunner.installEnvironment(askpassPath: "/x/askpass.sh")
        XCTAssertEqual(env["SUDO_ASKPASS"], "/x/askpass.sh")
        XCTAssertEqual(env["NONINTERACTIVE"], "1")
        XCTAssertEqual(env["HOMEBREW_NO_INSTALL_CLEANUP"], "1")
        XCTAssertTrue(env["PATH"]!.contains("/opt/homebrew/bin"))
        XCTAssertNil(ProcessRunner.installEnvironment(askpassPath: nil)["SUDO_ASKPASS"])
    }

    func testRealProcessRunnerEcho() async {
        final class Lines: @unchecked Sendable { let l = NSLock(); var v: [String] = [] }
        let lines = Lines()
        let code = await ProcessRunner().run("/bin/echo", ["hello"], environment: nil) { s in
            lines.l.lock(); lines.v.append(s); lines.l.unlock()
        }
        XCTAssertEqual(code, 0)
        XCTAssertEqual(lines.v, ["hello"])
    }

    func testRealProcessRunnerCancelAndMissing() async {
        let runner = ProcessRunner()
        Task { try? await Task.sleep(nanoseconds: 300_000_000); runner.cancel() }
        let start = Date()
        let code = await runner.run("/bin/sleep", ["10"], environment: nil) { _ in }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertNotEqual(code, 0)
        let missing = await ProcessRunner().run("/nonexistent/tool", [], environment: nil) { _ in }
        XCTAssertEqual(missing, 127)
    }

    func testSha256() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("sha-\(UUID().uuidString)")
        try Data("abc".utf8).write(to: f)
        XCTAssertEqual(try URLSessionDownloader.sha256Hex(of: f),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        try? FileManager.default.removeItem(at: f)
    }
}

final class ExporterTests: XCTestCase {
    func testExportSmoke() throws {
        let merged = Merger.merge([try Fixture.inventory("sample-a"), try Fixture.inventory("sample-b")])
        let resolved = merged.map { ResolvedItem(item: $0, methods: [.brewCask(token: "x")], installed: .notInstalled) }
        let md = MarkdownExporter.export(resolved, machines: ["Alpha", "Beta"])
        XCTAssertTrue(md.contains("| Name | Found on | Versions | Status | Install via |"))
        XCTAssertTrue(md.contains("## Applications"))
        XCTAssertTrue(md.contains("Alpha, Beta"))
        XCTAssertTrue(md.contains("Odd \\| Name"))
        XCTAssertTrue(md.contains("Homebrew cask `x`"))
    }
}
