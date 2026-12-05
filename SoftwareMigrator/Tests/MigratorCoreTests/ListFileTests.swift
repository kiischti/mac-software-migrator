import XCTest
@testable import MigratorCore

final class ListFileTests: XCTestCase {
    private func tmp(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ListFileTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    private var items: [InventoryItem] {
        [InventoryItem(kind: .app, name: "Example", identifier: "com.example", hint: "example",
                       sightings: [Sighting(machine: "Mercury", version: "1.2"), Sighting(machine: "Venus", version: "1.3")]),
         InventoryItem(kind: .brewFormula, name: "wget", identifier: "wget",
                       sightings: [Sighting(machine: "Venus", version: "1.24")]),
         InventoryItem(kind: .masApp, name: "Keynote", identifier: "409183694",
                       sightings: [Sighting(machine: "Mercury")])]
    }

    func testRoundTripSplitsPerMachineAndMergesBack() throws {
        let url = tmp("list.json")
        try ListFile(generator: "test", machines: ["Mercury", "Venus"], items: items).encoded().write(to: url)
        let invs = try InventoryParser.parseAll(url: url)
        XCTAssertEqual(invs.map(\.machine), ["Mercury", "Venus"])
        XCTAssertEqual(invs[0].items.count, 2)
        XCTAssertEqual(invs[1].items.count, 2)
        XCTAssertNotEqual(invs[0].sourceURL, invs[1].sourceURL)

        let merged = Merger.merge(invs)
        XCTAssertEqual(Set(merged.map(\.key)), Set(items.map(\.key)))
        let example = merged.first { $0.identifier == "com.example" }!
        XCTAssertEqual(Set(example.sightings.map(\.machine)), ["Mercury", "Venus"])
        XCTAssertEqual(example.sightings.first { $0.machine == "Venus" }?.version, "1.3")
    }

    func testRejectsOtherJSONAndNewerFormat() throws {
        let other = tmp("other.json")
        try Data(#"{"hello": 1}"#.utf8).write(to: other)
        XCTAssertThrowsError(try InventoryParser.parseAll(url: other)) {
            guard case InventoryParseError.notAList = $0 else { return XCTFail("\($0)") }
        }
        var list = ListFile(generator: "test", machines: ["A"], items: items)
        list.formatVersion = 99
        let newer = tmp("newer.json")
        try list.encoded().write(to: newer)
        XCTAssertThrowsError(try InventoryParser.parseAll(url: newer)) {
            guard case InventoryParseError.newerFormat = $0 else { return XCTFail("\($0)") }
        }
    }

    func testExportedMarkdownGetsClearError() throws {
        let url = tmp("merged-inventory.md")
        try "# Merged software list\n\nMachines: Mercury\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try InventoryParser.parseAll(url: url)) {
            guard case InventoryParseError.exportedMarkdown = $0 else { return XCTFail("\($0)") }
            XCTAssertTrue("\($0)".contains("JSON"))
        }
    }

    func testMarkdownWithoutSoftwareIsAnError() throws {
        let url = tmp("notes.md")
        try "# Shopping\n\n- milk\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try InventoryParser.parseAll(url: url)) {
            guard case InventoryParseError.noItems = $0 else { return XCTFail("\($0)") }
        }
    }
}
