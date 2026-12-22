import XCTest
@testable import MigratorCore

final class ParserTests: XCTestCase {
    var a: Inventory!
    var b: Inventory!

    override func setUpWithError() throws {
        a = try Fixture.inventory("sample-a")
        b = try Fixture.inventory("sample-b")
    }

    func testMachineAndGenerated() {
        XCTAssertEqual(a.machine, "Alpha")
        XCTAssertEqual(b.machine, "Beta")
        XCTAssertEqual(a.generated, "2026-01-15 09:30")
        XCTAssertTrue(a.sourceURL.path.hasSuffix("sample-a/inventory.md"))
    }

    func testParseFileURLDirectly() throws {
        let inv = try InventoryParser.parse(url: Fixture.url("sample-a").appendingPathComponent("inventory.md"))
        XCTAssertEqual(inv.machine, "Alpha")
        XCTAssertNotNil(inv.item(.macPort, "tree-sitter"), "sidecars are read next to a file URL too")
    }

    func testMissingInventoryThrows() {
        XCTAssertThrowsError(try InventoryParser.parse(url: URL(fileURLWithPath: "/nonexistent/folder")))
    }

    func testAppsCountAndKinds() {
        XCTAssertEqual(a.count(.app), 5)
        XCTAssertEqual(a.count(.masApp), 2)
        XCTAssertEqual(a.count(.iosApp), 2)
        XCTAssertEqual(a.item(.app, "Firefox")?.hint, "firefox")
        XCTAssertEqual(a.item(.app, "Xcode Helper")?.hint, "Apple")
        XCTAssertEqual(a.item(.masApp, "Sketchbook")?.hint, "Mac App Store")
        XCTAssertEqual(a.item(.app, "Acme Notes")?.sightings.first?.version, "3.2.1")
        XCTAssertNil(a.item(.app, "Unknown Tool")?.sightings.first?.version, "'?' means no version")
        XCTAssertEqual(a.item(.app, "Acme Notes")?.sightings.first?.machine, "Alpha")
        // MAS list block under "Mac App Store apps" is skipped, no duplicates
        XCTAssertEqual(a.items.filter { $0.name == "Sketchbook" }.count, 1)
    }

    func testIOSAppsHaveTheirOwnCategory() {
        let pad = a.item(.iosApp, "Mirror Pad")
        XCTAssertEqual(pad?.category, .iosApps)
        XCTAssertEqual(pad?.sightings.first?.version, "1.0")
        let mixer = a.item(.iosApp, "Mixer Remote")
        XCTAssertNotNil(mixer)
        XCTAssertNil(mixer?.sightings.first?.version, "older scanners wrote PlistBuddy's error as the version")
    }

    func testTidyIOSAppsRepairsOldListsAndFoldsMasTwin() {
        let old = InventoryItem(kind: .masApp, name: "Mixer", identifier: "Mixer", hint: "Mac App Store", sightings: [
            Sighting(machine: "A", version: "File Doesn't Exist, Will Create: /x", detail: "App Store (iPhone/iPad app) — /Applications")])
        XCTAssertEqual(InventoryParser.tidyIOSApps([old]).map(\.key), ["iosApp:mixer"])
        let ios = InventoryItem(kind: .iosApp, name: "Mixer", identifier: "Mixer", sightings: [Sighting(machine: "A")])
        let mas = InventoryItem(kind: .masApp, name: "Mixer", identifier: "Mixer", hint: "42", sightings: [Sighting(machine: "A", version: "2.0")])
        let folded = InventoryParser.tidyIOSApps([mas, ios])
        XCTAssertEqual(folded.map(\.key), ["iosApp:mixer"])
        XCTAssertEqual(folded.first?.hint, "42")
        XCTAssertEqual(folded.first?.sightings.first?.version, "2.0")
    }

    func testEscapedPipe() {
        XCTAssertNotNil(a.item(.app, "Odd | Name"))
        XCTAssertEqual(a.item(.app, "Odd | Name")?.sightings.first?.version, "2.0")
    }

    func testDetailsWrappedBlock() {
        let fonts = a.items.filter { $0.kind == .reference && $0.host == "Fonts you installed" }
        XCTAssertEqual(fonts.count, 42)
        XCTAssertEqual(fonts.first?.category, .reference)
    }

    func testHomebrewBlocks() {
        XCTAssertNotNil(a.item(.brewFormula, "wget"))
        XCTAssertNotNil(a.item(.brewFormula, "jq"))
        XCTAssertNil(a.item(.brewFormula, "oniguruma"), "dependencies are skipped")
        XCTAssertEqual(a.item(.brewCask, "iterm2")?.sightings.first?.version, "3.5.0")
        XCTAssertNotNil(a.item(.brewTap, "homebrew/cask-fonts"))
    }

    func testPortsAndSidecar() {
        XCTAssertEqual(a.item(.macPort, "nmap")?.sightings.first?.version, "7.95_0", "active version wins")
        XCTAssertEqual(a.item(.macPort, "cmake")?.sightings.first?.version, "3.28.1_0")
        XCTAssertEqual(a.count(.macPort), 4)   // cmake, nmap, sshpass + tree-sitter from sidecar
        XCTAssertNotNil(a.item(.macPort, "tree-sitter"))
        XCTAssertNil(a.item(.macPort, "tree-sitter")?.sightings.first?.version)
    }

    func testBrewfileSidecar() {
        XCTAssertNotNil(a.item(.brewFormula, "tree"), "Brewfile adds missing formula")
        XCTAssertEqual(a.item(.masApp, "Tick Timer")?.hint, "2222222222", "Brewfile mas id replaces 'Mac App Store' hint")
        XCTAssertEqual(a.item(.masApp, "Tick Timer")?.sightings.first?.version, "2.1")
        XCTAssertEqual(a.count(.brewCask), 2)
    }

    func testMasIdFromMasList() {
        let s = b.item(.masApp, "Sketchbook")
        XCTAssertEqual(s?.hint, "1234567890")
        XCTAssertEqual(s?.sightings.first?.version, "5.3")
        XCTAssertEqual(b.item(.masApp, "Beta Memo")?.hint, "3333333333")
    }

    func testEditorExtensions() {
        let py = a.item(.editorExtension, "ms-python.python", host: "VS Code")
        XCTAssertNotNil(py)
        XCTAssertEqual(py?.sightings.first?.version, "2024.2.1")
        let cpp = a.item(.editorExtension, "ms-vscode.cpptools", host: "VS Code")
        XCTAssertEqual(cpp?.sightings.first?.version, "1.20.5-darwin-arm64")
        XCTAssertEqual(a.count(.editorExtension), 3, "folder without a dot is skipped")
        XCTAssertEqual(py?.category, .editors)
    }

    func testLanguagePackages() {
        XCTAssertEqual(a.item(.pip, "requests")?.sightings.first?.version, "2.31.0")
        XCTAssertEqual(a.item(.pipx, "black")?.sightings.first?.version, "24.1.0")
        XCTAssertEqual(a.item(.npm, "typescript")?.sightings.first?.version, "5.3.3")
        XCTAssertEqual(a.item(.npm, "@acme/cli")?.sightings.first?.version, "1.0.0")
        XCTAssertNil(a.item(.npm, "npm"), "npm itself is skipped")
        XCTAssertEqual(a.item(.cargo, "ripgrep")?.sightings.first?.version, "14.0.0")
    }

    func testBrowserExtensions() {
        let bw = a.item(.browserExtension, "Bitwarden Password Manager", host: "Google Chrome")
        XCTAssertNotNil(bw)
        XCTAssertEqual(bw?.sightings.first?.detail, "Default")
        XCTAssertEqual(a.count(.browserExtension), 2, "same extension in two profiles counts once")
        XCTAssertEqual(bw?.category, .browsers)
    }

    func testReferenceItems() {
        let agents = a.items.filter { $0.kind == .reference && $0.host == "Launch agents & daemons (non-Apple background services)" }
        XCTAssertEqual(agents.count, 2)
        XCTAssertNil(a.items.first { $0.host == "Printers" }, "_None found._ yields nothing")
    }

    func testNeverCrashesOnOddInput() {
        let md = "# Software inventory\n| App | Version | Source | Folder |\n|---|\n| only |\n| a | b |\n```text\nno heading\n```\n### X extensions\n```text\n.\n-1\n"
        let inv = InventoryParser.parse(markdown: md, machineFallback: "Fallback", sourceURL: URL(fileURLWithPath: "/x"), sidecarDirectory: nil)
        XCTAssertEqual(inv.machine, "Fallback")
    }

    func testEveryItemHasOneSighting() {
        for inv in [a!, b!] {
            for i in inv.items { XCTAssertEqual(i.sightings.count, 1); XCTAssertEqual(i.sightings[0].machine, inv.machine) }
        }
    }

    func testRealReportCounts() throws {
        // Optional: point MIGRATOR_REAL_REPORT at a real inventory folder to parse it in the tests.
        guard let path = ProcessInfo.processInfo.environment["MIGRATOR_REAL_REPORT"],
              FileManager.default.fileExists(atPath: path) else { throw XCTSkip("MIGRATOR_REAL_REPORT not set") }
        let inv = try InventoryParser.parse(url: URL(fileURLWithPath: path))
        var out = "REAL REPORT machine=\(inv.machine) total=\(inv.items.count)\n"
        for k in ItemKind.allCases { out += "  \(k.rawValue): \(inv.count(k))\n" }
        print(out)
        XCTAssertGreaterThan(inv.items.count, 100)
    }
}
