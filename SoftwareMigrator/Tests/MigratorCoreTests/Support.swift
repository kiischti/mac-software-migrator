import Foundation
import MigratorCore

enum Fixture {
    static func url(_ name: String) -> URL {
        Bundle.module.resourceURL!.appendingPathComponent("Fixtures").appendingPathComponent(name)
    }
    static func inventory(_ name: String) throws -> Inventory { try InventoryParser.parse(url: url(name)) }
}

extension Inventory {
    func item(_ kind: ItemKind, _ identifier: String, host: String? = nil) -> InventoryItem? {
        let key = InventoryItem.makeKey(kind: kind, identifier: identifier, host: host)
        return items.first { $0.key == key }
    }
    func count(_ kind: ItemKind) -> Int { items.filter { $0.kind == kind }.count }
}
