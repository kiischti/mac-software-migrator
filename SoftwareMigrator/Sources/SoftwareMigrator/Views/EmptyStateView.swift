import SwiftUI
import MigratorCore

struct EmptyStateView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack {
            VStack(spacing: 14) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 64, weight: .light))
                    .foregroundStyle(model.dropTargeted ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
                Text("Drop inventory folders here")
                    .font(.title.weight(.semibold))
                Text("Inventory folders are created by mac-inventory.command on your old Macs. Drop one folder per Mac (or its inventory.md), or open them with the button below.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 420)
                HStack {
                    Button("Open Inventory…") { model.openInventoryPanel() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    Button("Scan This Mac") { model.startScan() }
                    Button("Save Scanner Script…") { model.saveScannerScript() }
                }
                .padding(.top, 6)
            }
            .padding(40)
            .frame(maxWidth: 640)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(model.dropTargeted ? Color.accentColor : Color.secondary.opacity(0.4),
                                  style: StrokeStyle(lineWidth: 2, dash: [8]))
                    .background(RoundedRectangle(cornerRadius: 20)
                        .fill(model.dropTargeted ? Color.accentColor.opacity(0.08) : Color.clear))
            )
            .padding(40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
