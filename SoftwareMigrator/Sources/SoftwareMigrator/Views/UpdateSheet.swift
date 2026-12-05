import SwiftUI
import AppKit
import MigratorCore

/// The "Software Update" window: checking, result, download progress, install.
struct UpdateSheet: View {
    @ObservedObject var updater: UpdateController

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(width: 500)
    }

    @ViewBuilder private var content: some View {
        switch updater.phase {
        case .idle, .checking:
            Text("Checking for Updates…").font(.headline)
            ProgressView().progressViewStyle(.linear)
            buttons { Button("Cancel") { updater.close() }.keyboardShortcut(.cancelAction) }

        case .upToDate:
            Text("Software Migrator is up to date").font(.headline)
            Text("Version \(updater.currentVersion) is the newest version.").foregroundStyle(.secondary)
            buttons { Button("OK") { updater.close() }.keyboardShortcut(.defaultAction) }

        case .available(let r):
            Text("A new version of Software Migrator is available").font(.headline)
            Text("Version \(versionText(r)) is available. You have version \(updater.currentVersion).")
                .foregroundStyle(.secondary)
            notes(r)
            buttons {
                Button("Skip This Version") { updater.skip(r) }
                Spacer()
                Button("Remind Me Later") { updater.remindLater() }.keyboardShortcut(.cancelAction)
                Button("Download and Install") { updater.download(r) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(r.appAsset == nil)
            }

        case .downloading(let r, let received, let total):
            Text("Downloading version \(versionText(r))…").font(.headline)
            if total > 0 {
                ProgressView(value: Double(received), total: Double(total))
                Text("\(bytes(received)) of \(bytes(total))").font(.caption).foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            buttons {
                Button("Hide") { updater.close() }
                Button("Cancel Download") { updater.cancelDownload() }.keyboardShortcut(.cancelAction)
            }

        case .ready(let r, let app):
            Text("Version \(versionText(r)) is ready to install").font(.headline)
            if updater.replaceableBundle != nil {
                Text("Software Migrator will quit, replace itself and open again. The old version goes to the Trash. Your lists are not affected.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                buttons {
                    Button("Show in Finder") { updater.revealInDownloads(app) }
                    Spacer()
                    Button("Later") { updater.close() }.keyboardShortcut(.cancelAction)
                    Button("Install and Relaunch") { updater.installAndRelaunch(app) }.keyboardShortcut(.defaultAction)
                }
            } else {
                Text("Software Migrator can't replace itself where it is now. The new version will be saved in your Downloads folder: move it to Applications.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                buttons {
                    Button("Later") { updater.close() }.keyboardShortcut(.cancelAction)
                    Button("Show in Finder") { updater.revealInDownloads(app) }.keyboardShortcut(.defaultAction)
                }
            }

        case .installing:
            Text("Installing…").font(.headline)
            ProgressView().progressViewStyle(.linear)

        case .failed(let message):
            Text("Software Update").font(.headline)
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            buttons {
                Button("Open Releases Page") { NSWorkspace.shared.open(UpdateCheck.releasesPage); updater.close() }
                Spacer()
                Button("OK") { updater.close() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder private func notes(_ r: ReleaseInfo) -> some View {
        if let body = r.body, !body.isEmpty {
            ScrollView {
                Text(markdown(body))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .frame(height: 140)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
            .accessibilityLabel("Release notes")
            Link("View on GitHub", destination: r.htmlURL).font(.callout)
        }
    }

    private func buttons<B: View>(@ViewBuilder _ b: () -> B) -> some View {
        HStack { Spacer(); b() }.padding(.top, 4)
    }

    private func versionText(_ r: ReleaseInfo) -> String { r.version?.description ?? r.tagName }

    private func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

/// Banner at the top of the main window when the background check found a newer version.
struct UpdateBanner: View {
    @ObservedObject var updater: UpdateController
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let r = updater.bannerRelease {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.app").foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text("Software Migrator \(r.version?.description ?? r.tagName) is available. You have \(updater.currentVersion).")
                        .font(.callout)
                    Spacer()
                    Group {
                        Button("Later") { updater.remindLater() }
                        Button("Details…") { updater.showAvailable() }
                        Button("Download") { updater.download(r); updater.sheetShown = true }
                            .disabled(r.appAsset == nil)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color.accentColor.opacity(contrast == .increased ? 0.3 : 0.12))
                if contrast == .increased { Divider() }
            }
        }
    }
}
