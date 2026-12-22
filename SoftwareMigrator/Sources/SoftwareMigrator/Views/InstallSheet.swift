import SwiftUI
import MigratorCore

struct InstallSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var showLog = true

    var body: some View {
        Group {
            if model.installPhase == .confirm {
                confirmView
            } else if let inst = model.activeInstaller {
                InstallProgressView(installer: inst, showLog: $showLog)
            }
        }
        .frame(width: 720, height: 540)
        .interactiveDismissDisabled(model.installPhase == .running)
    }

    private var groups: [(String, [ResolvedItem])] {
        var order: [String] = []
        var map: [String: [ResolvedItem]] = [:]
        for r in model.installTargets {
            let l = r.methodLabel
            if map[l] == nil { order.append(l) }
            map[l, default: []].append(r)
        }
        return order.map { ($0, map[$0]!) }
    }

    private var confirmView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Install \(plural(model.installTargets.count, "item"))?").font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 4) {
                Label("macOS may ask for your administrator password (a system dialog; the app never stores it).",
                      systemImage: "lock.shield")
                Label("App Store pages and web pages will open in their apps; you finish those installs yourself.",
                      systemImage: "arrow.up.forward.app")
            }
            .font(.callout)
            List {
                ForEach(groups, id: \.0) { label, items in
                    Section("\(label) (\(items.count))") {
                        ForEach(items) { r in
                            HStack {
                                Text(r.item.name)
                                Spacer()
                                if let l = r.latestVersion {
                                    Text(l).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { model.finishInstallSheet() }
                    .keyboardShortcut(.cancelAction)
                Button("Install") { Task { await model.runInstall() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
    }
}

private struct InstallProgressView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var installer: Installer
    @Binding var showLog: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.title2.weight(.semibold))
                if installer.isRunning || model.postInstallRefreshing { ProgressView().controlSize(.small) }
            }
            List(model.installTargets.isEmpty ? targetsFromStatuses : model.installTargets) { r in
                HStack {
                    statusIcon(installer.statuses[r.id])
                    Text(r.item.name)
                    Spacer()
                    Text(statusText(installer.statuses[r.id])).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(statusText(installer.statuses[r.id]))
                }
            }
            .frame(minHeight: 120)
            // Not a DisclosureGroup: it gives the log its full height, which pushes the button out of the sheet.
            HStack {
                Button { showLog.toggle() } label: {
                    Label(showLog ? "Hide Log" : "Show Log", systemImage: showLog ? "chevron.down" : "chevron.right")
                }
                .buttonStyle(.borderless)
                Spacer()
                Button("Copy Log") { model.copyToPasteboard(installer.log) }
                    .controlSize(.small)
                    .disabled(installer.log.isEmpty)
            }
            if showLog {
                LogView(text: installer.log)
                    .frame(minHeight: 140, maxHeight: .infinity)
            }
            HStack {
                if model.postInstallRefreshing { Text("Re-checking this Mac…").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if installer.isRunning {
                    Button("Cancel Install") { model.cancelInstall() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Close") { model.finishInstallSheet() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.postInstallRefreshing)
                        .background {
                            // Esc also dismisses once the run has finished.
                            Button("") { if !model.postInstallRefreshing { model.finishInstallSheet() } }
                                .keyboardShortcut(.cancelAction)
                                .opacity(0)
                                .accessibilityHidden(true)
                        }
                }
            }
        }
        .padding(20)
    }

    private var targetsFromStatuses: [ResolvedItem] {
        model.resolved.filter { installer.statuses[$0.id] != nil }
    }

    private var title: String {
        if installer.isRunning { return "Installing…" }
        if model.postInstallRefreshing { return "Finishing…" }
        let failed = installer.statuses.values.filter { if case .failed = $0 { return true } else { return false } }.count
        let done = installer.statuses.values.filter { $0 == .succeeded }.count
        let opened = installer.statuses.values.filter { $0 == .opened }.count
        var parts = ["\(done) installed"]
        if opened > 0 { parts.append("\(opened) opened") }
        if failed > 0 { parts.append("\(failed) failed") }
        return "Finished: " + parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func statusIcon(_ s: InstallStatus?) -> some View {
        switch s {
        case .some(.running): ProgressView().controlSize(.small)
        case .some(.succeeded): Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .some(.opened): Image(systemName: "arrow.up.forward.app").foregroundStyle(.blue)
        case .some(.failed(let m)): Image(systemName: "xmark.circle.fill").foregroundStyle(.red).help(m)
        case .some(.skipped): Image(systemName: "minus.circle").foregroundStyle(.secondary)
        default: Image(systemName: "clock").foregroundStyle(.secondary)
        }
    }

    private func statusText(_ s: InstallStatus?) -> String {
        switch s {
        case .some(.running): return "Installing"
        case .some(.succeeded): return "Done"
        case .some(.opened): return "Opened"
        case .some(.failed(let m)): return m
        case .some(.skipped): return "Skipped"
        default: return "Queued"
        }
    }
}

struct LogView: View {
    let text: String
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(text.isEmpty ? " " : text)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(8)
            }
            .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: text) { _ in proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }
}
