import SwiftUI
import AppKit
import MigratorCore

struct HomebrewBanner: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            if let text = model.loadingText, !model.inventories.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(text).font(.callout)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color.accentColor.opacity(0.10))
            }
            if model.catalogOffline && !model.inventories.isEmpty {
                banner(icon: "wifi.slash", tint: Color(nsColor: .systemOrange),
                       text: "Offline mode: the Homebrew catalog could not be fetched, so apps are not matched to casks and latest versions are unknown.") {
                    Button("Retry") { model.refresh() }
                }
            }
            if model.catalog != nil, let snap = model.snapshot, snap.brewPath == nil,
               !model.brewBannerDismissed, !model.inventories.isEmpty {
                banner(icon: "mug", tint: Color(nsColor: .systemYellow),
                       text: "Homebrew is not installed. Most apps install automatically with it.") {
                    Button("Install Homebrew") { model.installHomebrewInTerminal() }
                    Button("Refresh") { model.recheckSystem() }
                    Button("Use direct downloads") {
                        UserDefaults.standard.set("direct", forKey: Pref.installMethod)
                        model.brewBannerDismissed = true
                    }
                }
            }
        }
    }

    private func banner<Buttons: View>(icon: String, tint: Color, text: String,
                                       @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(text).font(.callout)
                Spacer()
                buttons().controlSize(.small)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(tint.opacity(contrast == .increased ? 0.3 : 0.15))
            if contrast == .increased { Divider() }
        }
    }
}
