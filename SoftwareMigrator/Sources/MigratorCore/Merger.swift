import Foundation

public enum Merger {
    public static func merge(_ inventories: [Inventory]) -> [InventoryItem] {
        var order: [String] = []
        var byKey: [String: InventoryItem] = [:]

        for inv in inventories {
            for item in inv.items {
                if var existing = byKey[item.key] {
                    absorb(item, into: &existing)
                    byKey[item.key] = existing
                } else {
                    byKey[item.key] = item
                    order.append(item.key)
                }
            }
        }

        // An .app with a cask hint folds into the .brewCask of the same token.
        for key in order {
            guard let app = byKey[key], app.kind == .app, let tok = app.hint, !tok.isEmpty else { continue }
            let caskKey = InventoryItem.makeKey(kind: .brewCask, identifier: tok, host: nil)
            guard var cask = byKey[caskKey] else { continue }
            absorb(app, into: &cask)
            cask.name = app.name
            byKey[caskKey] = cask
            byKey[key] = nil
        }

        let catOrder = Dictionary(uniqueKeysWithValues: Category.allCases.enumerated().map { ($1, $0) })
        return byKey.values.sorted { a, b in
            let ca = catOrder[a.category] ?? 0, cb = catOrder[b.category] ?? 0
            if ca != cb { return ca < cb }
            let na = a.name.lowercased(), nb = b.name.lowercased()
            if na != nb { return na < nb }
            return a.key < b.key
        }
    }

    /// Takes the merged items `keys` out of the inventories; with `machine`, only out of that Mac's.
    public static func remove(_ keys: Set<String>, from inventories: [Inventory], machine: String? = nil) -> [Inventory] {
        inventories.map { inv in
            guard machine == nil || inv.machine == machine else { return inv }
            var inv = inv
            inv.items.removeAll { item in
                if keys.contains(item.key) { return true }
                // An app that `merge` folded into its cask goes with the cask.
                guard item.kind == .app, let tok = item.hint, !tok.isEmpty else { return false }
                return keys.contains(InventoryItem.makeKey(kind: .brewCask, identifier: tok, host: nil))
            }
            return inv
        }
    }

    private static func absorb(_ other: InventoryItem, into item: inout InventoryItem) {
        if item.mail == nil { item.mail = other.mail }
        if item.hint == nil {
            item.hint = other.hint
        } else if item.kind == .masApp || other.kind == .masApp,
                  !isNumeric(item.hint), isNumeric(other.hint) {
            item.hint = other.hint
        }
        for s in other.sightings {
            if let i = item.sightings.firstIndex(where: { $0.machine == s.machine }) {
                if item.sightings[i].version == nil { item.sightings[i].version = s.version }
                if item.sightings[i].detail == nil { item.sightings[i].detail = s.detail }
            } else {
                item.sightings.append(s)
            }
        }
    }

    private static func isNumeric(_ s: String?) -> Bool {
        guard let s = s, !s.isEmpty else { return false }
        return s.allSatisfy { $0.isNumber }
    }
}
