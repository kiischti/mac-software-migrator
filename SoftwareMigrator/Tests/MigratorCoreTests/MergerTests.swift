import XCTest
@testable import MigratorCore

final class MergerTests: XCTestCase {
    var merged: [InventoryItem]!

    override func setUpWithError() throws {
        merged = Merger.merge([try Fixture.inventory("sample-a"), try Fixture.inventory("sample-b")])
    }

    func find(_ kind: ItemKind, _ id: String, host: String? = nil) -> InventoryItem? {
        let key = InventoryItem.makeKey(kind: kind, identifier: id, host: host)
        return merged.first { $0.key == key }
    }

    func testDedupeSightingsBothMachines() {
        let notes = find(.app, "Acme Notes")
        XCTAssertEqual(Set(notes?.sightings.map(\.machine) ?? []), ["Alpha", "Beta"])
        XCTAssertEqual(notes?.sightings.count, 2)
        XCTAssertEqual(merged.filter { $0.key == notes?.key }.count, 1)
        let wget = find(.brewFormula, "wget")
        XCTAssertEqual(wget?.sightings.count, 2)
        let py = find(.editorExtension, "ms-python.python", host: "VS Code")
        XCTAssertEqual(py?.sightings.count, 2)
        XCTAssertEqual(Set(py?.sightings.compactMap(\.version) ?? []), ["2024.2.1", "2024.4.0"])
        let bw = find(.browserExtension, "Bitwarden Password Manager", host: "Google Chrome")
        XCTAssertEqual(bw?.sightings.count, 2)
    }

    func testCaskAndAppMerge() {
        XCTAssertNil(find(.app, "Firefox"), "app folded into cask")
        let ff = find(.brewCask, "firefox")
        XCTAssertNotNil(ff)
        XCTAssertEqual(ff?.name, "Firefox", "name comes from the app")
        XCTAssertEqual(ff?.sightings.count, 2)
        XCTAssertEqual(ff?.category, .apps)
        XCTAssertEqual(ff?.sightings.first { $0.machine == "Alpha" }?.version, "120.0")
        // Cask present on both machines only, no app: stays a cask
        XCTAssertEqual(find(.brewCask, "iterm2")?.sightings.count, 2)
    }

    func testMasNameMergeKeepsId() {
        let s = find(.masApp, "Sketchbook")
        XCTAssertEqual(s?.hint, "1234567890")
        XCTAssertEqual(s?.sightings.count, 2)
        XCTAssertEqual(merged.filter { $0.name == "Sketchbook" }.count, 1)
        XCTAssertEqual(find(.masApp, "Tick Timer")?.hint, "2222222222")
        XCTAssertEqual(s?.category, .appStore)
    }

    func testSortedByCategoryThenName() {
        let order = Category.allCases
        var last = (0, "")
        for i in merged {
            let c = order.firstIndex(of: i.category)!
            let n = i.name.lowercased()
            if c == last.0 { XCTAssertLessThanOrEqual(last.1, n) } else { XCTAssertGreaterThan(c, last.0) }
            last = (c, n)
        }
    }

    func testSingleInventoryAndEmpty() throws {
        XCTAssertTrue(Merger.merge([]).isEmpty)
        let a = try Fixture.inventory("sample-a")
        XCTAssertEqual(Merger.merge([a]).count, a.items.count - 1, "only the Firefox app folds into its cask")
    }

    func testRemoveItems() throws {
        let invs = [try Fixture.inventory("sample-a"), try Fixture.inventory("sample-b")]
        let keys: Set = ["app:acme notes", "brewCask:firefox"]
        let all = Merger.merge(Merger.remove(keys, from: invs))
        XCTAssertEqual(all.count, merged.count - 2, "the Firefox app must not come back when its cask is removed")
        XCTAssertFalse(all.contains { $0.name == "Firefox" || $0.name == "Acme Notes" })

        let one = Merger.merge(Merger.remove(["app:acme notes"], from: invs, machine: "Alpha"))
        XCTAssertEqual(one.first { $0.key == "app:acme notes" }?.sightings.map(\.machine), ["Beta"])
    }

    func testMakeKey() {
        XCTAssertEqual(InventoryItem.makeKey(kind: .brewCask, identifier: "FireFox", host: nil), "brewCask:firefox")
        XCTAssertEqual(InventoryItem.makeKey(kind: .editorExtension, identifier: "A.B", host: "VS Code"), "editorExtension:a.b:VS Code")
    }
}
