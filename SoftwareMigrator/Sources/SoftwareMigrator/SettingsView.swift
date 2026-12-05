import SwiftUI
import MigratorCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(Pref.installMethod) private var installMethod = "homebrew"
    @AppStorage(Pref.autoTickLanguages) private var autoTick = false
    @AppStorage(Pref.notifyOnFinish) private var notify = true
    @AppStorage(Pref.checkForUpdates) private var checkUpdates = true

    var body: some View {
        Form {
            Section {
                Picker("Install apps with:", selection: $installMethod) {
                    Text("Homebrew when available").tag("homebrew")
                    Text("Direct download").tag("direct")
                }
                Toggle("Tick language packages and extensions automatically", isOn: $autoTick)
                Toggle("Notify me when installs finish in the background", isOn: $notify)
            }
            Section("Software updates") {
                Toggle("Check for new versions of Software Migrator automatically", isOn: $checkUpdates)
                HStack {
                    Text("You have version \(UpdateController.shared.currentVersion).").foregroundStyle(.secondary)
                    Spacer()
                    Button("Check Now") { UpdateController.shared.checkNow() }
                }
            }
            Section("Homebrew catalog") {
                Text(catalogText).foregroundStyle(.secondary)
                HStack {
                    Button("Update Now") { model.updateCatalogNow() }
                    Button("Clear Cache") { model.clearCatalogCache() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var catalogText: String {
        guard let c = model.catalog else { return model.catalogOffline ? "Not available (offline)" : "Not loaded yet" }
        let date = model.catalogDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "unknown"
        return "Updated \(date) · \(c.caskCount) apps"
    }
}
