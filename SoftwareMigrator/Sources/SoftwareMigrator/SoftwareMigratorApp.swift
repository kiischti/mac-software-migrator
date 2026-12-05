import SwiftUI
import MigratorCore

@main
enum AppMain {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--selftest") {
            let paths = Array(args[(i + 1)...].prefix { !$0.hasPrefix("--") })
            Task {
                await SelfTest.run(paths: paths)
                exit(0)
            }
            dispatchMain()
        }
        SoftwareMigratorApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Testing aid: `--appearance dark|light` forces an appearance (screenshots in both modes).
    func applicationWillFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--appearance"), i + 1 < args.count {
            NSApp.appearance = NSAppearance(named: args[i + 1] == "dark" ? .darkAqua : .aqua)
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Inventory…", action: #selector(openInventory), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Scan This Mac", action: #selector(scanThisMac), keyEquivalent: "").target = self
        return menu
    }

    @MainActor @objc private func openInventory() {
        NSApp.activate(ignoringOtherApps: true)
        AppModel.shared.openInventoryPanel()
    }

    @MainActor @objc private func scanThisMac() {
        NSApp.activate(ignoringOtherApps: true)
        AppModel.shared.startScan()
    }
}

struct SoftwareMigratorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("Software Migrator", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1320, height: 820)
        .windowToolbarStyle(.unified)
        .commands { AppCommands(model: model) }

        Window("Software Migrator Help", id: "help") {
            HelpView()
        }
        .defaultSize(width: 640, height: 720)

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}
