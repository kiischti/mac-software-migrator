import Foundation
import MigratorCore

/// Headless pipeline check: `--selftest <path>...`
enum SelfTest {
    static func installedText(_ s: InstalledState) -> String {
        switch s {
        case .installed: return "installed"
        case .notInstalled: return "notInstalled"
        case .unknown: return "unknown"
        }
    }

    static func run(paths: [String]) async {
        var inventories: [Inventory] = []
        for p in paths {
            do {
                for inv in try InventoryParser.parseAll(url: URL(fileURLWithPath: p)) {
                    inventories.append(inv)
                    print("Parsed \(inv.machine) (\(inv.generated ?? "no date")): \(inv.items.count) items  [\(p)]")
                }
            } catch {
                print("PARSE ERROR \(p): \(error)")
            }
        }
        let merged = Merger.merge(inventories)
        // Testing aid: MIGRATOR_SAVE_LIST=<path> saves the merged items as a JSON list, like Export does.
        if let out = ProcessInfo.processInfo.environment["MIGRATOR_SAVE_LIST"] {
            let names = inventories.map(\.machine).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            var dates: [String: String] = [:]
            for inv in inventories { if let g = inv.generated, dates[inv.machine] == nil { dates[inv.machine] = g } }
            try? ListFile(generator: "selftest", machines: names, scanDates: dates, items: merged).encoded()
                .write(to: URL(fileURLWithPath: out))
            print("Saved list: \(out)")
        }
        print("Merged: \(merged.count) items from \(inventories.count) machines")

        var catalog: HomebrewCatalog?
        do {
            catalog = try await HomebrewCatalog.load()
            print("Catalog: \(catalog!.caskCount) casks, \(catalog!.formulaCount) formulae")
        } catch {
            print("Catalog unavailable (offline mode): \(error)")
        }
        let snap = await LiveSystemProbe().snapshot()
        print("Probe: \(snap.installedApps.count) apps, brew=\(snap.brewPath ?? "none"), port=\(snap.portPath ?? "none"), "
              + "\(snap.brewFormulae.count) formulae, \(snap.brewCasks.count) casks, \(snap.ports.count) ports")

        let resolved = Resolver.resolve(merged, catalog: catalog, snapshot: snap, appStoreIDs: [:])

        print("\nPer category (total / not installed):")
        for c in Category.allCases {
            let g = resolved.filter { $0.item.category == c }
            guard !g.isEmpty else { continue }
            let notInst = g.filter { if case .installed = $0.installed { return false } else { return true } }.count
            print("  \(c.rawValue): \(g.count) / \(notInst)")
        }

        print("\nPer installed state:")
        var states: [String: Int] = [:]
        for r in resolved { states[installedText(r.installed), default: 0] += 1 }
        for (k, v) in states.sorted(by: { $0.key < $1.key }) { print("  \(k): \(v)") }

        print("\nPer top method:")
        var methods: [String: Int] = [:]
        for r in resolved { methods[r.methodLabel, default: 0] += 1 }
        for (k, v) in methods.sorted(by: { $0.value > $1.value }) { print("  \(k): \(v)") }
        print("Default ticked: \(resolved.filter(Resolver.defaultSelected).count)")
        let apps = resolved.filter { $0.item.kind == .app || $0.item.kind == .brewCask }
        print("Descriptions: \(resolved.filter { $0.summary != nil }.count) items; apps \(apps.filter { $0.summary != nil }.count)/\(apps.count) (App Store descriptions are fetched in the app only)")
        for r in apps.filter({ $0.summary != nil }).prefix(6) { print("  \(r.item.name): \(r.summary!)") }

        // Sample rows: well-known apps first, then an even spread.
        let wanted = ["firefox", "visual studio code", "google chrome", "slack", "vlc", "safari", "pages"]
        var picks: [ResolvedItem] = []
        for w in wanted {
            if let r = resolved.first(where: { $0.item.name.lowercased() == w || $0.item.identifier.lowercased() == w }),
               !picks.contains(where: { $0.id == r.id }) { picks.append(r) }
        }
        let step = max(1, resolved.count / 15)
        for r in resolved.enumerated().filter({ $0.offset % step == 0 }).map({ $0.element }) where picks.count < 15 {
            if !picks.contains(where: { $0.id == r.id }) { picks.append(r) }
        }
        print("\nSample resolved rows (\(picks.count)):")
        for r in picks {
            let m = r.methods.indices.contains(r.selectedMethod) ? r.methods[r.selectedMethod].commandPreview(brewPath: snap.brewPath) : "-"
            print("  [\(r.item.kind.rawValue)] \(r.item.name) | found on: \(r.foundOnText) | old: \(r.oldVersionsText) | latest: \(r.latestVersion ?? "-") | \(installedText(r.installed)) | \(r.methodLabel) | \(m)")
        }
    }
}
