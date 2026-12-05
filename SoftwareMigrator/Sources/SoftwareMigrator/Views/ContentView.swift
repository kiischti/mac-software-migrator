import SwiftUI
import MigratorCore

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var updater = UpdateController.shared
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 250, max: 320)
        } detail: {
            VStack(spacing: 0) {
                UpdateBanner(updater: updater)
                HomebrewBanner()
                if model.inventories.isEmpty {
                    EmptyStateView()
                } else if model.sidebarSelection == .category(.email) {
                    MailAccountsView()
                } else {
                    ItemsWithInspector()
                    Divider()
                    FooterView()
                }
            }
        }
        .navigationTitle("Software Migrator")
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search name or identifier")
        .toolbar(id: "main") { toolbarContent }
        .onAppear {
            model.undoManager = undoManager
            UpdateController.shared.checkInBackgroundIfDue()
        }
        .onDrop(of: [.fileURL], isTargeted: $model.dropTargeted) { providers in
            model.handleDrop(providers)
        }
        .sheet(isPresented: Binding(get: { model.installPhase != .idle },
                                    set: { if !$0 { model.finishInstallSheet() } })) {
            InstallSheet()
                .environmentObject(model)
        }
        .sheet(isPresented: Binding(get: { updater.sheetShown && model.installPhase == .idle && !model.scanSheetShown },
                                    set: { if !$0 { updater.close() } })) {
            UpdateSheet(updater: updater)
        }
        .sheet(isPresented: $model.scanSheetShown) {
            ScanSheet()
                .environmentObject(model)
        }
        .alert("Software Migrator", isPresented: Binding(get: { model.errorMessage != nil },
                                                         set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some CustomizableToolbarContent {
        ToolbarItem(id: "filter", placement: .principal) {
            Picker("Show", selection: $model.statusFilter) {
                ForEach(StatusFilter.allCases) { f in Text(f.rawValue).tag(f) }
            }
            .pickerStyle(.segmented)
            .help("Show all items, only items still to install, or only installed items")
        }
        ToolbarItem(id: "select", placement: .automatic) {
            Menu {
                Button("Tick All Installable in View") { model.selectAllInstallableInView() }
                Button("Untick All in View") { model.selectNoneInView() }
                Divider()
                Button("Tick Selected Items") { model.tickSelected() }
                    .disabled(model.selection.isEmpty)
                Button("Untick Selected Items") { model.untickSelected() }
                    .disabled(model.selection.isEmpty)
            } label: {
                Label("Select", systemImage: "checklist")
            }
            .help("Tick or untick items")
        }
        ToolbarItem(id: "install", placement: .primaryAction) {
            let n = model.tickedTargets.count
            Button {
                model.beginInstall()
            } label: {
                Label("Install \(n)", systemImage: "arrow.down.circle.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .tint(.accentColor)
            .disabled(n == 0 || model.isBusy || model.snapshot == nil)
            .help("Install the ticked items (⌘↩)")
        }
        ToolbarItem(id: "inspector", placement: .primaryAction) {
            Button {
                withAnimation(motion(reduceMotion)) { model.showInspector.toggle() }
            } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .help("Show or hide the inspector (⌥⌘I)")
        }
    }
}

/// Table with the inspector: native `.inspector` on macOS 14+, HSplitView on macOS 13.
struct ItemsWithInspector: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if #available(macOS 14, *) {
            ItemTableView()
                .inspector(isPresented: $model.showInspector) {
                    InspectorView()
                        .inspectorColumnWidth(min: 240, ideal: 280, max: 380)
                }
        } else {
            HSplitView {
                ItemTableView()
                    .frame(minWidth: 520, idealWidth: 800)
                if model.showInspector {
                    InspectorView()
                        .frame(minWidth: 240, idealWidth: 280, maxWidth: 380)
                }
            }
        }
    }
}

struct FooterView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Text(summary)
            Spacer()
            Label("Paid apps need their licences re-entered.", systemImage: "info.circle")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var summary: String {
        var s = "\(plural(model.merged.count, "item")) from \(model.inventories.count) \(model.inventories.count == 1 ? "Mac" : "Macs")"
        s += " · \(model.ticked.count) selected"
        if let c = model.catalog {
            s += " · Catalog: \(c.caskCount) casks"
            if let d = model.catalogDate { s += " (updated \(d.formatted(date: .abbreviated, time: .shortened)))" }
        } else if model.catalogOffline {
            s += " · Catalog: offline"
        }
        return s
    }
}
