import SwiftUI
import MigratorCore

struct AppCommands: Commands {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // App menu
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { UpdateController.shared.checkNow() }
        }

        // File
        CommandGroup(replacing: .newItem) {
            Button("Open Inventory…") { model.openInventoryPanel() }
                .keyboardShortcut("o")
            Button("Scan This Mac") { model.startScan() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.scanRunning)
            Button("Save Scanner Script…") { model.saveScannerScript() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Divider()
            Button("Export Merged List…") { model.exportMerged() }
                .keyboardShortcut("e")
                .disabled(model.resolved.isEmpty)
            Divider()
            Button("Remove Inventory") { model.removeSelectedInventory() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.selectedMachineInventory == nil)
        }

        // Edit
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Tick Selected Items") { model.tickSelected() }
                .keyboardShortcut("t")
                .disabled(model.selection.isEmpty)
            Button("Untick Selected Items") { model.untickSelected() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(model.selection.isEmpty)
            Button("Tick All Installable in View") { model.selectAllInstallableInView() }
                .keyboardShortcut("a", modifiers: [.command, .option])
            Button("Untick All in View") { model.selectNoneInView() }
                .keyboardShortcut("a", modifiers: [.command, .option, .shift])
            Divider()
            Button("Remove Selected Items") { model.removeSelectedItems() }
                .keyboardShortcut(.delete, modifiers: [.command, .option])
                .disabled(model.removableSelection.isEmpty)
        }

        // View
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Toggle("Hide Installed Items", isOn: model.hideInstalledBinding)
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Toggle("Show Reference Items", isOn: $model.showReference)
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Toggle("Show Inspector", isOn: $model.showInspector)
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
            Button("Refresh") { model.refresh() }
                .keyboardShortcut("r")
                .disabled(model.isBusy)
            Divider()
        }
        ToolbarCommands()

        // Items
        CommandMenu("Items") {
            let n = model.tickedTargets.count
            Button(n == 0 ? "Install Ticked Items…" : "Install \(n) Ticked \(n == 1 ? "Item" : "Items")…") {
                model.beginInstall()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(n == 0 || model.isBusy || model.snapshot == nil)
            Button("Install Selected Items…") { model.installSelected() }
                .keyboardShortcut(.return, modifiers: [.command, .option])
                .disabled(model.selectedInstallable.isEmpty || model.isBusy || model.snapshot == nil)
            Divider()
            Button("Open Web Page") {
                if let r = model.selectedItem { model.openWebPage(r) }
            }
            .keyboardShortcut("l")
            .disabled(model.selectedItem == nil)
            Button("Copy Install Command") {
                if let r = model.selectedItem { model.copyInstallCommand(r) }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(model.selectedItem == nil)
        }

        // Help
        CommandGroup(replacing: .help) {
            Button("Software Migrator Help") { openWindow(id: "help") }
                .keyboardShortcut("?", modifiers: .command)
        }
    }
}
