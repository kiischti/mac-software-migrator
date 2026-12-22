import XCTest
@testable import MigratorCore

final class ResolverTests: XCTestCase {
    static let caskJSON = """
    [
      {"token":"firefox","name":["Mozilla Firefox"],"version":"121.0","url":"https://dl.example/firefox.dmg",
       "sha256":"abc123","homepage":"https://www.mozilla.org/firefox/","desc":"Web browser",
       "artifacts":[{"app":["Firefox.app"]},{"zap":[{"trash":"x"}]}]},
      {"token":"visual-studio-code","name":["Microsoft Visual Studio Code"],"version":"1.85","url":"https://dl.example/vscode.zip",
       "sha256":"no_check","artifacts":[{"app":[{"target":"Visual Studio Code.app"}]}]},
      {"token":"acme-notes","name":["Acme Notes"],"version":"4.0","url":"https://dl.example/acme.pkg",
       "artifacts":[{"app":["Acme Notes.app"]}]},
      {"token":"nourl","name":["No URL"],"version":"1","artifacts":[{"app":["Nourl.app"]}]},
      {"bad":"entry"},
      42
    ]
    """
    static let formulaJSON = """
    [
      {"name":"wget","desc":"Internet file retriever","versions":{"stable":"1.21.4"}},
      {"name":"jq","desc":"JSON processor","versions":{"stable":"1.7"}},
      {"nonsense":true}
    ]
    """
    let catalog = HomebrewCatalog(caskData: Data(caskJSON.utf8), formulaData: Data(formulaJSON.utf8))

    func snap(brew: String? = "/opt/homebrew/bin/brew", port: String? = nil) -> SystemSnapshot {
        var apps: [String: String?] = ["firefox": "120.0"]
        apps["unknown tool"] = .some(nil)
        return SystemSnapshot(installedApps: apps,
                       brewPath: brew, brewFormulae: ["jq"], brewCasks: ["acme-notes"], brewTaps: ["homebrew/cask"],
                       portPath: port, ports: ["nmap"],
                       codeCLIs: ["VS Code": "/usr/local/bin/code"], toolPaths: [:])
    }

    func resolve(_ item: InventoryItem, brew: String? = "/opt/homebrew/bin/brew", port: String? = nil,
                 ids: [String: Int] = [:]) -> ResolvedItem {
        Resolver.resolve([item], catalog: catalog, snapshot: snap(brew: brew, port: port), appStoreIDs: ids)[0]
    }

    func testCatalogIndexing() {
        XCTAssertEqual(catalog.caskCount, 4)
        XCTAssertEqual(catalog.cask(forAppName: "Visual Studio Code")?.token, "visual-studio-code")
        XCTAssertEqual(catalog.cask(forAppName: "FIREFOX.app")?.token, "firefox")
        XCTAssertEqual(catalog.cask(token: "firefox")?.sha256, "abc123")
        XCTAssertEqual(catalog.cask(token: "firefox")?.name, "Mozilla Firefox")
        XCTAssertEqual(catalog.formula(name: "wget")?.version, "1.21.4")
        XCTAssertNil(catalog.cask(forAppName: "Nope"))
    }

    func testAppMatchedByNameWithBrew() {
        let r = resolve(InventoryItem(kind: .app, name: "Visual Studio Code", identifier: "Visual Studio Code"))
        XCTAssertEqual(r.methods.count, 2)
        XCTAssertEqual(r.methods[0], .brewCask(token: "visual-studio-code"))
        if case .directDownload(_, let sha, let tok) = r.methods[1] { XCTAssertEqual(sha, "no_check"); XCTAssertEqual(tok, "visual-studio-code") }
        else { XCTFail() }
        XCTAssertEqual(r.installed, .notInstalled)
        XCTAssertEqual(r.latestVersion, "1.85")
        XCTAssertTrue(Resolver.defaultSelected(r))
    }

    func testAppWithoutBrewPrefersDownload() {
        let r = resolve(InventoryItem(kind: .app, name: "Acme Notes", identifier: "Acme Notes"), brew: nil)
        if case .directDownload = r.methods[0] {} else { XCTFail("download first") }
        XCTAssertEqual(r.methods[1], .brewCask(token: "acme-notes"))
    }

    func testInstalledAppByName() {
        let r = resolve(InventoryItem(kind: .app, name: "Firefox", identifier: "Firefox", hint: "firefox"))
        XCTAssertEqual(r.installed, .installed(version: "120.0"))
        XCTAssertFalse(Resolver.defaultSelected(r))
    }

    func testUnknownAppGoesToWebSearch() {
        let r = resolve(InventoryItem(kind: .app, name: "Mystery App", identifier: "Mystery App"))
        guard case .openURL(let u) = r.methods[0] else { return XCTFail() }
        XCTAssertTrue(u.absoluteString.contains("Mystery"))
        XCTAssertFalse(Resolver.defaultSelected(r))
    }

    func testAppleHintAndMas() {
        let a = resolve(InventoryItem(kind: .app, name: "Xcode Helper", identifier: "Xcode Helper", hint: "Apple"))
        XCTAssertEqual(a.methods, [.appStore(id: nil, searchTerm: "Xcode Helper")])
        let m = resolve(InventoryItem(kind: .masApp, name: "Sketchbook", identifier: "Sketchbook"), ids: ["sketchbook": 42])
        XCTAssertEqual(m.methods, [.appStore(id: 42, searchTerm: "Sketchbook")])
        let m2 = resolve(InventoryItem(kind: .masApp, name: "Tick", identifier: "Tick", hint: "777"))
        XCTAssertEqual(m2.methods, [.appStore(id: 777, searchTerm: "Tick")])
        let pad = resolve(InventoryItem(kind: .iosApp, name: "Tick", identifier: "Tick"), ids: ["tick": 1, "ios:tick": 2])
        XCTAssertEqual(pad.methods, [.appStore(id: 2, searchTerm: "Tick")], "not the Mac app of the same name")
    }

    func testCaskWithoutURLAndInstalledByToken() {
        let r = resolve(InventoryItem(kind: .brewCask, name: "No URL", identifier: "nourl"))
        XCTAssertEqual(r.methods, [.brewCask(token: "nourl")])
        let c = resolve(InventoryItem(kind: .brewCask, name: "Other", identifier: "acme-notes"))
        XCTAssertEqual(c.installed, .installed(version: nil))
    }

    func testFormulaTapPort() {
        XCTAssertEqual(resolve(InventoryItem(kind: .brewFormula, name: "jq", identifier: "jq")).installed, .installed(version: nil))
        let w = resolve(InventoryItem(kind: .brewFormula, name: "wget", identifier: "wget"))
        XCTAssertEqual(w.latestVersion, "1.21.4"); XCTAssertEqual(w.installed, .notInstalled)
        XCTAssertEqual(resolve(InventoryItem(kind: .brewTap, name: "homebrew/cask", identifier: "homebrew/cask")).installed, .installed(version: nil))

        let withPort = resolve(InventoryItem(kind: .macPort, name: "wget", identifier: "wget"), port: "/opt/local/bin/port")
        XCTAssertEqual(withPort.methods, [.macPort(name: "wget"), .brewFormula(name: "wget")])
        let noPort = resolve(InventoryItem(kind: .macPort, name: "wget", identifier: "wget"))
        XCTAssertEqual(noPort.methods, [.brewFormula(name: "wget")])
        let neither = resolve(InventoryItem(kind: .macPort, name: "zzz", identifier: "zzz"))
        if case .none = neither.methods[0] {} else { XCTFail() }
        XCTAssertEqual(resolve(InventoryItem(kind: .macPort, name: "nmap", identifier: "nmap"), port: "/opt/local/bin/port").installed, .installed(version: nil))
    }

    func testLanguagePackagesAndExtensions() {
        XCTAssertEqual(resolve(InventoryItem(kind: .pip, name: "httpie", identifier: "httpie")).methods, [.shell(command: "pipx install httpie")])
        XCTAssertEqual(resolve(InventoryItem(kind: .pip, name: "httpie", identifier: "httpie"), brew: nil).methods,
                       [.shell(command: "python3 -m pip install --user httpie")])
        XCTAssertEqual(resolve(InventoryItem(kind: .npm, name: "@scope/pkg", identifier: "@scope/pkg")).methods, [.shell(command: "npm install -g @scope/pkg")])
        XCTAssertEqual(resolve(InventoryItem(kind: .cargo, name: "ripgrep", identifier: "ripgrep")).methods, [.shell(command: "cargo install ripgrep")])
        XCTAssertEqual(resolve(InventoryItem(kind: .gem, name: "rake", identifier: "rake")).methods, [.shell(command: "gem install rake")])
        let pipx = resolve(InventoryItem(kind: .pipx, name: "x", identifier: "x"))
        XCTAssertEqual(pipx.installed, .unknown)
        XCTAssertFalse(Resolver.defaultSelected(pipx))

        let ext = resolve(InventoryItem(kind: .editorExtension, name: "a.b", identifier: "a.b", host: "VS Code"))
        XCTAssertEqual(ext.methods, [.shell(command: "/usr/local/bin/code --install-extension a.b")])
        let ext2 = resolve(InventoryItem(kind: .editorExtension, name: "a.b", identifier: "a.b", host: "Cursor"))
        if case .none = ext2.methods[0] {} else { XCTFail() }

        let br = resolve(InventoryItem(kind: .browserExtension, name: "uBlock Origin", identifier: "uBlock Origin", host: "Firefox"))
        guard case .openURL(let u) = br.methods[0] else { return XCTFail() }
        XCTAssertTrue(u.host == "addons.mozilla.org")
        let ref = resolve(InventoryItem(kind: .reference, name: "Font", identifier: "Font", host: "Fonts"))
        XCTAssertEqual(ref.methods, [.none(reason: "Reference only")])
    }

    func testLabelsAndPreview() {
        XCTAssertEqual(InstallMethod.brewCask(token: "x").label, "Homebrew cask")
        XCTAssertEqual(InstallMethod.none(reason: "r").label, "Not installable")
        XCTAssertEqual(InstallMethod.brewCask(token: "x").commandPreview(brewPath: "/opt/homebrew/bin/brew"), "/opt/homebrew/bin/brew install --cask x")
        XCTAssertEqual(InstallMethod.brewFormula(name: "y").commandPreview(brewPath: nil), "brew install y")
        XCTAssertEqual(InstallMethod.macPort(name: "z").commandPreview(brewPath: nil), "sudo port install z")
        XCTAssertEqual(Resolver.appStoreURL(id: 5, searchTerm: "a").absoluteString, "macappstores://apps.apple.com/app/id5")
    }

    func testAppStorePick() {
        let json = #"{"results":[{"trackId":1,"trackName":"Tick Timer Pro"},{"trackId":2,"trackName":"Tick Timer"}]}"#
        XCTAssertEqual(AppStoreLookup.pick(from: Data(json.utf8), term: "tick timer")?.id, 2)
        XCTAssertEqual(AppStoreLookup.pick(from: Data(json.utf8), term: "Tick")?.id, 1)
        XCTAssertNil(AppStoreLookup.pick(from: Data(json.utf8), term: "zzz"))
    }

    func testResolveFixtureMerged() throws {
        let merged = Merger.merge([try Fixture.inventory("sample-a"), try Fixture.inventory("sample-b")])
        let resolved = Resolver.resolve(merged, catalog: catalog, snapshot: snap(), appStoreIDs: [:])
        XCTAssertEqual(resolved.count, merged.count)
        XCTAssertTrue(resolved.allSatisfy { !$0.methods.isEmpty })
    }
}

final class SummaryTests: XCTestCase {
    func testFirstSentence() {
        XCTAssertEqual(AppStoreLookup.firstSentence("Fast notes. Sync everywhere."), "Fast notes.")
        XCTAssertEqual(AppStoreLookup.firstSentence("Line one\nLine two"), "Line one")
        XCTAssertNil(AppStoreLookup.firstSentence("   "))
        let long = String(repeating: "a", count: 300)
        XCTAssertEqual(AppStoreLookup.firstSentence(long)?.count, 200)
    }

    func testAppStoreSummaryPicked() {
        let json = #"{"results":[{"trackId":7,"trackName":"Tick Timer","description":"A tiny timer. More text."}]}"#
        let hit = AppStoreLookup.pickHit(from: Data(json.utf8), term: "Tick Timer")
        XCTAssertEqual(hit?.id, 7)
        XCTAssertEqual(hit?.summary, "A tiny timer.")
    }

    func testSummaryFallsBackToAppStoreMap() {
        let item = InventoryItem(key: InventoryItem.makeKey(kind: .masApp, identifier: "Tick Timer", host: nil),
                                 kind: .masApp, name: "Tick Timer", identifier: "Tick Timer", host: nil,
                                 hint: "Mac App Store", sightings: [Sighting(machine: "A", version: "1", detail: nil)])
        let r = Resolver.resolve(item, catalog: nil, snapshot: SystemSnapshot(), appStoreIDs: [:],
                                 summaries: ["tick timer": "A tiny timer."])
        XCTAssertEqual(r.summary, "A tiny timer.")
    }
}
