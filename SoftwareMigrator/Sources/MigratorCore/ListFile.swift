import Foundation

/// A software list saved by Software Migrator ("File ▸ Export Merged List…" as JSON).
/// Unlike the Markdown export, it keeps every field, so the app can open it again.
///
/// ```json
/// { "format": "software-migrator-list", "formatVersion": 1,
///   "generator": "Software Migrator 1.2", "generated": "2026-12-05T14:00:00Z",
///   "machines": ["Mercury", "Venus"],
///   "items": [ { "key": "app:com.example", "kind": "app", "name": "Example",
///                "identifier": "com.example", "hint": "example",
///                "sightings": [ { "machine": "Mercury", "version": "1.2" } ] } ] }
/// ```
public struct ListFile: Codable, Equatable {
    public static let formatName = "software-migrator-list"
    public static let currentVersion = 1

    public var format: String
    public var formatVersion: Int
    public var generator: String?
    public var generated: String?
    public var machines: [String]
    /// When each Mac was scanned, as the inventory reports said ("2026-12-05 13:58").
    public var scanDates: [String: String]?
    public var items: [InventoryItem]

    public init(generator: String?, generated: Date = Date(), machines: [String],
                scanDates: [String: String] = [:], items: [InventoryItem]) {
        format = Self.formatName
        formatVersion = Self.currentVersion
        self.generator = generator
        self.generated = ISO8601DateFormatter().string(from: generated)
        self.machines = machines
        self.scanDates = scanDates.isEmpty ? nil : scanDates
        self.items = items
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(self)
    }

    public static func decode(_ data: Data, source: URL) throws -> ListFile {
        let list: ListFile
        do { list = try JSONDecoder().decode(ListFile.self, from: data) }
        catch { throw InventoryParseError.notAList(source) }
        guard list.format == formatName else { throw InventoryParseError.notAList(source) }
        guard list.formatVersion <= currentVersion else { throw InventoryParseError.newerFormat(source) }
        return list
    }

    /// One inventory per machine, so the sidebar shows each Mac and "found on" filtering works as usual.
    /// Each sighting stays with its own machine; items seen on no listed machine are kept under the first.
    public func inventories(source: URL) -> [Inventory] {
        var names = machines
        for i in items { for s in i.sightings where !names.contains(s.machine) { names.append(s.machine) } }
        if names.isEmpty { names = [source.deletingPathExtension().lastPathComponent] }
        let date = generated.flatMap { ISO8601DateFormatter().date(from: $0) }
            .map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) } ?? generated

        return names.enumerated().compactMap { idx, machine in
            let mine: [InventoryItem] = items.compactMap { item in
                var copy = item
                let seen = item.sightings.filter { $0.machine == machine }
                if !seen.isEmpty { copy.sightings = seen; return copy }
                if idx == 0, item.sightings.isEmpty { copy.sightings = [Sighting(machine: machine)]; return copy }
                return nil
            }
            guard !mine.isEmpty else { return nil }
            var comps = URLComponents(url: source, resolvingAgainstBaseURL: false)
            comps?.fragment = machine
            return Inventory(machine: machine, generated: scanDates?[machine] ?? date.map { "\($0) · saved list" },
                             sourceURL: comps?.url ?? source, items: mine)
        }
    }
}
