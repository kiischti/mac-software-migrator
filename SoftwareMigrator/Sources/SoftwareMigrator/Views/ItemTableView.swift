import SwiftUI
import AppKit
import MigratorCore

struct ItemTableView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let items = model.visibleItems
        Table(items, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("") { r in TickCell(model: model, r: r) }
                .width(28)
            TableColumn("Name", value: \.item.name) { r in NameCell(r: r) }
                .width(min: 150, ideal: 190)
            TableColumn("Type", value: \.typeSort) { r in
                Text(r.item.category.rawValue).foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 100)
            TableColumn("Found on", value: \.foundOnText) { r in
                Text(r.foundOnText).lineLimit(1)
            }
            .width(min: 70, ideal: 100)
            TableColumn("Old version") { r in
                Text(r.oldVersionsText).lineLimit(1).help(r.oldVersionsText)
            }
            .width(min: 60, ideal: 100)
            TableColumn("Latest") { r in
                Text(r.latestVersion ?? "—").lineLimit(1).foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 70)
            TableColumn("Status") { r in StatusCell(model: model, r: r) }
                .width(min: 90, ideal: 105)
            TableColumn("Install via") { r in MethodCell(model: model, r: r) }
                .width(min: 130, ideal: 150)
        }
        .contextMenu(forSelectionType: String.self) { keys in
            rowMenu(keys)
        } primaryAction: { keys in
            model.showInspectorFor(keys)
        }
        .spaceTogglesTick(model)
        .onDeleteCommand { model.removeSelectedItems() }
        .overlay {
            if items.isEmpty {
                if let t = model.loadingText {
                    VStack(spacing: 8) { ProgressView(); Text(t).foregroundStyle(.secondary) }
                } else if model.snapshot != nil {
                    EmptyTableMessage(model: model)
                }
            }
        }
    }
}

extension ItemTableView {
    @ViewBuilder
    func rowMenu(_ keys: Set<String>) -> some View {
        let rows = keys.compactMap { model.resolvedItem($0) }
        if !rows.isEmpty {
            Button("Tick Selected Items") { model.tick(keys, on: true) }
            Button("Untick Selected Items") { model.tick(keys, on: false) }
            Button("Install Selected Items…") { model.installSelected(keys) }
                .disabled(!rows.contains(where: model.isInstallable) || model.isBusy || model.snapshot == nil)
            Divider()
            if rows.count == 1, let r = rows.first {
                Button("Open Web Page") { model.openWebPage(r) }
                Button("Copy Name") { model.copyToPasteboard(r.item.name) }
                Button("Copy Install Command") { model.copyInstallCommand(r) }
                if let url = model.installedAppURL(for: r) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            } else {
                Button("Copy Name") { model.copyToPasteboard(rows.map(\.item.name).joined(separator: "\n")) }
            }
            Divider()
            Button("Show Inspector") { model.showInspectorFor(keys) }
            Divider()
            Button(model.removeItemsTitle) { model.removeItems(keys, machine: model.removalMachine) }
                .disabled(model.isBusy)
        }
    }
}

extension View {
    /// Space toggles the tick of the selected rows (macOS 14+; Edit > Tick Selected Items works everywhere).
    @ViewBuilder
    func spaceTogglesTick(_ model: AppModel) -> some View {
        if #available(macOS 14, *) {
            self.onKeyPress(.space) {
                guard !model.selection.isEmpty else { return .ignored }
                model.toggleTickSelected()
                return .handled
            }
        } else {
            self
        }
    }
}

private struct TickCell: View {
    @ObservedObject var model: AppModel
    let r: ResolvedItem
    var body: some View {
        Toggle("Install \(r.item.name)", isOn: model.tickBinding(r.id))
            .labelsHidden()
            .disabled(!model.isInstallable(r))
    }
}

private struct NameCell: View {
    let r: ResolvedItem
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(r.item.name).lineLimit(1)
            if let s = r.secondaryText {
                Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(r.summary ?? "")                       // hover tooltip: what the software does
        .accessibilityHint(r.summary ?? "")
    }
}

private struct StatusCell: View {
    @ObservedObject var model: AppModel
    let r: ResolvedItem

    var body: some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if let s = model.activeInstaller?.statuses[r.id], s != .skipped {
            switch s {
            case .queued: return "Queued"
            case .running: return "Installing"
            case .succeeded: return "Installed"
            case .opened: return "Opened"
            case .failed(let msg): return "Failed: \(msg)"
            case .skipped: return "Skipped"
            }
        }
        switch r.installed {
        case .installed: return "Installed"
        case .notInstalled: return "Not installed"
        case .unknown: return "Unknown"
        }
    }

    @ViewBuilder
    private var content: some View {
        if let s = model.activeInstaller?.statuses[r.id], s != .skipped {
            switch s {
            case .queued:
                Label("Queued", systemImage: "clock").foregroundStyle(.secondary)
            case .running:
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Installing…") }
            case .succeeded:
                Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .opened:
                Label("Opened", systemImage: "arrow.up.forward.app").foregroundStyle(.blue)
            case .failed(let msg):
                Label("Failed", systemImage: "xmark.circle.fill").foregroundStyle(.red).help(msg)
            case .skipped:
                Text("—")
            }
        } else {
            switch r.installed {
            case .installed:
                Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .notInstalled:
                Text("Not installed").foregroundStyle(.secondary)
            case .unknown:
                Text("—").foregroundStyle(.secondary)
            }
        }
    }
}

private struct MethodCell: View {
    @ObservedObject var model: AppModel
    let r: ResolvedItem
    var body: some View {
        Picker("Install via", selection: model.methodBinding(r.id)) {
            ForEach(Array(r.methods.enumerated()), id: \.offset) { i, m in
                Text(m.label).tag(i)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .disabled(r.methods.count < 2)
    }
}


/// Says why the table is empty and offers the one action that shows something.
struct EmptyTableMessage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let inView = model.items(in: model.sidebarSelection)
        let installed = inView.filter { model.isInstalled($0) }.count
        let searching = !model.searchText.trimmingCharacters(in: .whitespaces).isEmpty

        VStack(spacing: 10) {
            if model.resolved.isEmpty {
                Text("No items").foregroundStyle(.secondary)
            } else if inView.isEmpty {
                Text("Nothing in this category.").foregroundStyle(.secondary)
            } else if model.statusFilter == .toInstall && installed == inView.count {
                Text("Everything here is already on this Mac")
                    .font(.headline)
                Text("All \(plural(inView.count, "item")) are installed, so \"To Install\" shows nothing.")
                    .foregroundStyle(.secondary)
                Button("Show All") { model.statusFilter = .all }
            } else if model.statusFilter == .installed && installed == 0 {
                Text("None of these items are on this Mac yet").font(.headline)
                Button("Show All") { model.statusFilter = .all }
            } else if searching {
                Text("Nothing matches \u{201C}\(model.searchText)\u{201D}").foregroundStyle(.secondary)
                Button("Clear Search") { model.searchText = "" }
            } else {
                Text("No items match the current filters").foregroundStyle(.secondary)
                Button("Show All") { model.statusFilter = .all; model.searchText = "" }
            }
        }
        .multilineTextAlignment(.center)
        .padding()
    }
}
