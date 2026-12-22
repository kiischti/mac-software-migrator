import SwiftUI
import MigratorCore

struct ScanSheet: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.scanRunning ? "Scanning this Mac…" : "Scan finished").font(.title2.weight(.semibold))
                if model.scanRunning { ProgressView().controlSize(.small) }
            }
            LogView(text: model.scanLog)
            HStack {
                Spacer()
                if model.scanRunning {
                    Button("Cancel") { model.cancelScan() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Close") { model.scanSheetShown = false }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 640, height: 440)
        .interactiveDismissDisabled(model.scanRunning)
    }
}
