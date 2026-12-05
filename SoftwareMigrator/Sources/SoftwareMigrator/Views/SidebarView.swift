import SwiftUI
import MigratorCore

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        List(selection: $model.sidebarSelection) {
            Label("All items", systemImage: "square.grid.2x2")
                .badge(model.totalToInstall)
                .help("\(model.merged.count) items, \(model.totalToInstall) to install")
                .tag(SidebarSelection.all)
                .contextMenu { tickMenu(.all) }

            Section("Categories") {
                ForEach(Category.allCases) { cat in
                    if let st = model.stats[cat] {
                        Label(cat.rawValue, systemImage: cat.symbol)
                            .badge(cat == .reference ? 0 : cat == .email ? st.total : st.toInstall)
                            .help(cat == .email ? plural(st.total, "email account") : "\(st.total) items, \(st.toInstall) to install")
                            .tag(SidebarSelection.category(cat))
                            .contextMenu { if cat != .email { tickMenu(.category(cat)) } }
                    }
                }
            }

            Section("Inventories") {
                ForEach(model.inventories, id: \.sourceURL) { inv in
                    InventoryRow(inventory: inv)
                        .badge(inv.items.count)
                        .tag(SidebarSelection.machine(inv.machine))
                }
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand { model.removeSelectedInventory() }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { model.openInventoryPanel() } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Add Inventory")
                .help("Add Inventory…")
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.bar)
        }
    }

    @ViewBuilder
    private func tickMenu(_ sel: SidebarSelection) -> some View {
        Button("Tick All Installable") { model.tickAll(in: sel, on: true) }
        Button("Untick All") { model.tickAll(in: sel, on: false) }
    }
}

struct InventoryRow: View {
    @EnvironmentObject var model: AppModel
    let inventory: Inventory
    @State private var hovering = false

    var body: some View {
        HStack {
            Image(systemName: "desktopcomputer")
            VStack(alignment: .leading, spacing: 1) {
                Text(inventory.machine).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if hovering {
                Button { model.removeInventory(inventory) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove Inventory")
                .help("Remove Inventory")
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(plural(inventory.items.count, "item"))
        .contextMenu {
            Button("Show Items") { model.sidebarSelection = .machine(inventory.machine) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([inventory.sourceURL]) }
            Divider()
            Button("Remove Inventory") { model.removeInventory(inventory) }
        }
    }

    private var subtitle: String {
        if let g = inventory.generated, !g.isEmpty { return g.replacingOccurrences(of: "Generated ", with: "") }
        return plural(inventory.items.count, "item")
    }
}
