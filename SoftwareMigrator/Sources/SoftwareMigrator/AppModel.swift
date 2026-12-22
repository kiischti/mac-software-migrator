import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers
import UserNotifications
import MigratorCore

typealias Category = MigratorCore.Category

enum SidebarSelection: Hashable {
    case all
    case category(Category)
    case machine(String)
}

enum StatusFilter: String, CaseIterable, Identifiable {
    case all = "All", toInstall = "To Install", installed = "Installed"
    var id: String { rawValue }
}

/// UserDefaults keys shared with SettingsView (@AppStorage).
enum Pref {
    static let installMethod = "installMethod"          // "homebrew" | "direct"
    static let autoTickLanguages = "autoTickLanguages"  // Bool, default false
    static let notifyOnFinish = "notifyOnFinish"        // Bool, default true
    static let checkForUpdates = "checkForUpdates"      // Bool, default true
    static let lastUpdateCheck = "lastUpdateCheck"      // Date
    static let skippedVersion = "skippedVersion"        // String, e.g. "1.2"

    static func register() {
        UserDefaults.standard.register(defaults: [
            installMethod: "homebrew", autoTickLanguages: false, notifyOnFinish: true, checkForUpdates: true,
        ])
    }
    static var preferDirect: Bool { UserDefaults.standard.string(forKey: installMethod) == "direct" }
    static var autoTick: Bool { UserDefaults.standard.bool(forKey: autoTickLanguages) }
    static var notify: Bool { UserDefaults.standard.bool(forKey: notifyOnFinish) }
}

/// Animation that respects Reduce Motion.
func motion(_ reduce: Bool) -> Animation? { reduce ? nil : .default }

struct CategoryStat {
    var total = 0
    var toInstall = 0
}

enum InstallPhase { case idle, confirm, running, finished }

/// Thread-safe line buffer used to forward process output to the main actor in order.
final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String] = []
    func append(_ s: String) { lock.lock(); pending.append(s); lock.unlock() }
    func drain() -> [String] { lock.lock(); defer { lock.unlock() }; let l = pending; pending = []; return l }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // Data
    @Published private(set) var inventories: [Inventory] = []
    @Published private(set) var merged: [InventoryItem] = []
    @Published private(set) var resolved: [ResolvedItem] = []
    @Published private(set) var stats: [Category: CategoryStat] = [:]
    @Published private(set) var catalog: HomebrewCatalog?
    @Published private(set) var catalogDate: Date?
    @Published private(set) var snapshot: SystemSnapshot?
    @Published private(set) var catalogOffline = false

    // User state
    @Published var selection = Set<String>()
    @Published var ticked = Set<String>()
    @Published var sidebarSelection: SidebarSelection = .all
    @Published var statusFilter: StatusFilter = .toInstall
    @Published var showReference = false
    @Published var searchText = ""
    @Published var sortOrder = [KeyPathComparator(\ResolvedItem.item.name)]
    @Published var showInspector = false
    /// Email accounts (item keys) that go into the setup profile.
    @Published var mailInProfile = Set<String>()

    // Transient UI state
    @Published var loadingText: String?
    @Published var errorMessage: String?
    @Published var dropTargeted = false
    @Published var brewBannerDismissed = false
    @Published var installPhase: InstallPhase = .idle
    @Published private(set) var activeInstaller: Installer?
    @Published private(set) var postInstallRefreshing = false
    @Published var scanSheetShown = false
    @Published private(set) var scanLog = ""
    @Published private(set) var scanRunning = false

    // Internals
    private var methodChoice: [String: Int] = [:]
    private var appStoreIDs: [String: Int] = [:]
    private var appStoreSummaries: [String: String] = [:]
    private var attemptedLookups = Set<String>()
    private var seenKeys = Set<String>()
    private var indexByKey: [String: Int] = [:]
    private let appStoreLookup = AppStoreLookup()
    private var envTask: Task<Void, Never>?
    private var catalogTried = false
    private var generation = 0
    private var statusSub: AnyCancellable?
    private var scanRunner: ProcessRunner?
    private var defaultsSub: AnyCancellable?
    private var lastPreferDirect = false
    private var lastAutoTick = false
    private var installScope: Set<String>?
    private var notificationsRequested = false
    weak var undoManager: UndoManager?
    private var activeUndoManager: UndoManager? { undoManager ?? NSApp?.keyWindow?.undoManager }

    init() {
        Pref.register()
        lastPreferDirect = Pref.preferDirect
        lastAutoTick = Pref.autoTick
        defaultsSub = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.preferencesChanged() }
        let args = CommandLine.arguments
        var urls: [URL] = []
        var i = 1
        while i < args.count {
            if args[i] == "--open", i + 1 < args.count {
                urls.append(URL(fileURLWithPath: args[i + 1]))
                i += 2
            } else { i += 1 }
        }
        if !urls.isEmpty { addInventories(urls) }
        // Testing aid: `--show email` opens on one category (matched by name, e.g. "email", "apps").
        if let i = args.firstIndex(of: "--show"), i + 1 < args.count {
            let want = args[i + 1].lowercased()
            if let c = Category.allCases.first(where: { $0.rawValue.lowercased().contains(want) }) { sidebarSelection = .category(c) }
        }
    }

    private func preferencesChanged() {
        let direct = Pref.preferDirect, auto = Pref.autoTick
        if direct != lastPreferDirect {
            lastPreferDirect = direct
            reresolve()
            ticked = ticked.filter { k in resolvedItem(k).map(isInstallable) ?? false }
            recomputeStats()
        }
        if auto != lastAutoTick {
            lastAutoTick = auto
            if auto {
                for r in resolved where (r.item.category == .languages || r.item.category == .editors) && isInstallable(r) {
                    ticked.insert(r.id)
                }
            }
        }
    }

    // MARK: Derived data

    var machineNames: [String] { inventories.map(\.machine) }

    func resolvedItem(_ key: String) -> ResolvedItem? {
        guard let i = indexByKey[key], resolved.indices.contains(i) else { return nil }
        return resolved[i]
    }

    var hideInstalledBinding: Binding<Bool> {
        Binding(get: { self.statusFilter == .toInstall },
                set: { self.statusFilter = $0 ? .toInstall : .all })
    }

    func isInstalled(_ r: ResolvedItem) -> Bool {
        if case .installed = r.installed { return true } else { return false }
    }

    func items(in selection: SidebarSelection) -> [ResolvedItem] {
        switch selection {
        case .all:
            return resolved.filter { $0.item.category != .email && (showReference || $0.item.category != .reference) }
        case .category(let c):
            return resolved.filter { $0.item.category == c }
        case .machine(let m):
            return resolved.filter { $0.item.category != .email && $0.item.sightings.contains { $0.machine == m } }
        }
    }

    var visibleItems: [ResolvedItem] {
        var list = items(in: sidebarSelection)
        switch statusFilter {
        case .all: break
        case .toInstall: list = list.filter { !isInstalled($0) }
        case .installed: list = list.filter { isInstalled($0) }
        }
        let q = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.item.name.lowercased().contains(q) || $0.item.identifier.lowercased().contains(q)
                    || ($0.item.host?.lowercased().contains(q) ?? false)
            }
        }
        return list.sorted(using: sortOrder)
    }

    func isInstallable(_ r: ResolvedItem) -> Bool {
        if case .installed = r.installed { return false }
        guard r.methods.indices.contains(r.selectedMethod) else { return false }
        if case .none = r.methods[r.selectedMethod] { return false }
        return true
    }

    /// Items that are ticked and installable (toolbar count, Items > Install Ticked Items).
    var tickedTargets: [ResolvedItem] {
        resolved.filter { ticked.contains($0.id) && isInstallable($0) }
    }

    /// What the install sheet works on: a one-off scope, or the ticked items.
    var installTargets: [ResolvedItem] {
        if let scope = installScope { return resolved.filter { scope.contains($0.id) && isInstallable($0) } }
        return tickedTargets
    }

    var selectedInstallable: [ResolvedItem] {
        resolved.filter { selection.contains($0.id) && isInstallable($0) }
    }

    var selectedItem: ResolvedItem? {
        selection.count == 1 ? selection.first.flatMap { resolvedItem($0) } : nil
    }

    var isBusy: Bool { activeInstaller?.isRunning == true || postInstallRefreshing || installPhase == .running }

    // MARK: Ticks and methods

    func tickBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { self.ticked.contains(key) },
                set: { if $0 { self.ticked.insert(key) } else { self.ticked.remove(key) } })
    }

    func methodBinding(_ key: String) -> Binding<Int> {
        Binding(get: { self.resolvedItem(key)?.selectedMethod ?? 0 },
                set: { self.setMethod(key, $0) })
    }

    func setMethod(_ key: String, _ index: Int) {
        guard let i = indexByKey[key], resolved[i].methods.indices.contains(index) else { return }
        methodChoice[key] = index
        resolved[i].selectedMethod = index
        if !isInstallable(resolved[i]) { ticked.remove(key) }
        recomputeStats()
    }

    /// Replace the tick set, registering undo.
    func applyTicked(_ new: Set<String>, action: String) {
        let old = ticked
        guard new != old else { return }
        ticked = new
        if let um = activeUndoManager {
            um.registerUndo(withTarget: self) { m in m.applyTicked(old, action: action) }
            if !um.isUndoing && !um.isRedoing { um.setActionName(action) }
        }
    }

    func tick(_ keys: Set<String>, on: Bool) {
        var new = ticked
        if on { for r in resolved where keys.contains(r.id) && isInstallable(r) { new.insert(r.id) } }
        else { new.subtract(keys) }
        applyTicked(new, action: on ? "Tick Items" : "Untick Items")
    }

    func tickSelected() { tick(selection, on: true) }
    func untickSelected() { tick(selection, on: false) }

    /// Space bar: if every installable selected row is ticked, untick; else tick.
    func toggleTickSelected() { toggleTick(selection) }
    func toggleTick(_ keys: Set<String>) {
        let rows = resolved.filter { keys.contains($0.id) && isInstallable($0) }
        guard !rows.isEmpty else { return }
        tick(Set(rows.map(\.id)), on: !rows.allSatisfy { ticked.contains($0.id) })
    }

    func selectAllInstallableInView() { tick(Set(visibleItems.filter(isInstallable).map(\.id)), on: true) }
    func selectNoneInView() { tick(Set(visibleItems.map(\.id)), on: false) }
    func clearAllTicks() { applyTicked([], action: "Untick Items") }
    func tickAll(in sel: SidebarSelection, on: Bool) { tick(Set(items(in: sel).map(\.id)), on: on) }

    // MARK: Inventories

    @discardableResult
    func addInventories(_ urls: [URL]) -> [String] {
        var failures: [String] = []
        var added: [String] = []
        for url in urls {
            do {
                for inv in try InventoryParser.parseAll(url: url) {
                    if inventories.contains(where: { $0.sourceURL == inv.sourceURL }) { continue }
                    inventories.append(inv)
                    added.append(inv.machine)
                }
            } catch let e as InventoryParseError {
                failures.append(e.description)
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n\n") }
        rebuild()
        return added
    }

    func inventory(named name: String) -> Inventory? { inventories.first { $0.machine == name } }

    func removeInventory(_ inv: Inventory) {
        guard let idx = inventories.firstIndex(where: { $0.sourceURL == inv.sourceURL }) else { return }
        inventories.remove(at: idx)
        if sidebarSelection == .machine(inv.machine) { sidebarSelection = .all }
        rebuild()
        if let um = activeUndoManager {
            um.registerUndo(withTarget: self) { m in m.restoreInventory(inv, at: idx) }
            if !um.isUndoing && !um.isRedoing { um.setActionName("Remove Inventory") }
        }
    }

    private func restoreInventory(_ inv: Inventory, at idx: Int) {
        guard !inventories.contains(where: { $0.sourceURL == inv.sourceURL }) else { return }
        inventories.insert(inv, at: min(idx, inventories.count))
        rebuild()
        if let um = activeUndoManager {
            um.registerUndo(withTarget: self) { m in m.removeInventory(inv) }
            if !um.isUndoing && !um.isRedoing { um.setActionName("Remove Inventory") }
        }
    }

    func removeSelectedInventory() {
        if case .machine(let m) = sidebarSelection, let inv = inventory(named: m) { removeInventory(inv) }
    }

    var selectedMachineInventory: Inventory? {
        if case .machine(let m) = sidebarSelection { return inventory(named: m) }
        return nil
    }

    /// The Mac whose items are shown; removing items there leaves the other Macs' inventories alone.
    var removalMachine: String? {
        if case .machine(let m) = sidebarSelection { return m }
        return nil
    }

    var removeItemsTitle: String { removalMachine.map { "Remove from \u{201C}\($0)\u{201D}" } ?? "Remove from List" }

    /// Selected rows that are on screen, so a hidden selection is never removed.
    var removableSelection: Set<String> {
        selection.isEmpty || isBusy ? [] : selection.intersection(visibleItems.map(\.id))
    }

    func removeSelectedItems() { removeItems(removableSelection, machine: removalMachine) }

    /// Takes items out of the loaded inventories (with undo). The files on disk stay as they are.
    func removeItems(_ keys: Set<String>, machine: String?) {
        guard !keys.isEmpty, !isBusy else { return }
        let before = Dictionary(inventories.map { ($0.sourceURL, $0.items) }, uniquingKeysWith: { a, _ in a })
        let oldTicked = ticked.intersection(keys), oldMail = mailInProfile.intersection(keys)
        inventories = Merger.remove(keys, from: inventories, machine: machine)
        rebuild()
        if let um = activeUndoManager {
            um.registerUndo(withTarget: self) { m in
                for i in m.inventories.indices {
                    if let items = before[m.inventories[i].sourceURL] { m.inventories[i].items = items }
                }
                m.rebuild()
                m.ticked = m.ticked.subtracting(keys).union(oldTicked)
                m.mailInProfile = m.mailInProfile.subtracting(keys).union(oldMail)
                m.activeUndoManager?.registerUndo(withTarget: m) { $0.removeItems(keys, machine: machine) }
            }
            if !um.isUndoing && !um.isRedoing { um.setActionName(keys.count == 1 ? "Remove Item" : "Remove Items") }
        }
    }

    private func rebuild() {
        merged = Merger.merge(inventories)
        reresolve()
        generation += 1
        let gen = generation
        if inventories.isEmpty { loadingText = nil; return }
        Task { await self.loadEnvironment(generation: gen) }
    }

    private func ensureEnvironment() async {
        if catalog != nil || catalogTried, snapshot != nil { return }
        if envTask == nil {
            envTask = Task { @MainActor in
                if self.catalog == nil && !self.catalogTried {
                    self.loadingText = "Fetching Homebrew catalog…"
                    await self.loadCatalog(force: false)
                }
                if self.snapshot == nil {
                    self.loadingText = "Checking this Mac…"
                    self.snapshot = await LiveSystemProbe().snapshot()
                }
                self.envTask = nil
            }
        }
        await envTask?.value
    }

    func updateCatalogNow() {
        Task {
            loadingText = "Fetching Homebrew catalog…"
            await loadCatalog(force: true)
            loadingText = nil
            reresolve()
        }
    }

    func clearCatalogCache() {
        try? FileManager.default.removeItem(at: HomebrewCatalog.cacheDirectory)
        catalog = nil
        catalogDate = nil
        catalogTried = false
        reresolve()
    }

    private func loadCatalog(force: Bool) async {
        catalogTried = true
        do {
            catalog = try await HomebrewCatalog.load(forceRefresh: force)
            catalogOffline = false
            let f = HomebrewCatalog.cacheDirectory.appendingPathComponent("cask.json")
            catalogDate = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date ?? Date()
        } catch {
            catalogOffline = true
        }
    }

    private func loadEnvironment(generation gen: Int) async {
        await ensureEnvironment()
        reresolve()
        loadingText = "Looking up App Store apps…"
        await lookupAppStoreIDs()
        if gen == generation { loadingText = nil }
        reresolve()
    }

    private func lookupAppStoreIDs() async {
        var wanted: [InventoryItem] = []
        for item in merged {
            // App Store apps are looked up even when their ID is known, to get a description.
            let needs = item.kind == .masApp || item.kind == .iosApp || (item.kind == .app && item.hint == "Apple")
            let key = AppStoreLookup.key(for: item)
            if needs, !attemptedLookups.contains(key) {
                attemptedLookups.insert(key)
                wanted.append(item)
            }
        }
        guard !wanted.isEmpty else { return }
        let lookup = appStoreLookup
        let found: [(String, AppStoreHit)] = await withTaskGroup(of: (String, AppStoreHit)?.self) { group in
            for item in wanted {
                group.addTask {
                    guard let r = await lookup.details(name: item.name, iOS: item.kind == .iosApp) else { return nil }
                    return (AppStoreLookup.key(for: item), r)
                }
            }
            var out: [(String, AppStoreHit)] = []
            for await r in group { if let r = r { out.append(r) } }
            return out
        }
        for (k, hit) in found {
            appStoreIDs[k] = hit.id
            if let s = hit.summary { appStoreSummaries[k] = s }
        }
    }

    /// Re-run the resolver with what is currently known, keeping ticks and chosen methods.
    private func reresolve() {
        guard let snap = snapshot else {
            resolved = []; indexByKey = [:]; stats = [:]
            return
        }
        var res = Resolver.resolve(merged, catalog: catalog, snapshot: snap,
                                   appStoreIDs: appStoreIDs, summaries: appStoreSummaries)
        let direct = Pref.preferDirect
        for i in res.indices {
            if let c = methodChoice[res[i].id], res[i].methods.indices.contains(c) { res[i].selectedMethod = c }
            else if direct, let d = res[i].methods.firstIndex(where: { if case .directDownload = $0 { return true } else { return false } }) {
                res[i].selectedMethod = d
            }
        }
        let autoTick = Pref.autoTick
        let keys = Set(res.map(\.id))
        ticked.formIntersection(keys)
        mailInProfile.formIntersection(keys)
        seenKeys.formIntersection(keys)
        selection.formIntersection(keys)
        for r in res where !seenKeys.contains(r.id) {
            seenKeys.insert(r.id)
            // Apple Mail accounts go into the setup profile by default; accounts from other apps are opt-in.
            if let m = r.item.mail, m.fitsInProfile, m.app == "Apple Mail" { mailInProfile.insert(r.id) }
            if Resolver.defaultSelected(r) { ticked.insert(r.id) }
            else if autoTick, r.item.category == .languages || r.item.category == .editors, isInstallable(r) {
                ticked.insert(r.id)
            }
        }
        resolved = res
        indexByKey = Dictionary(uniqueKeysWithValues: res.enumerated().map { ($1.id, $0) })
        recomputeStats()
    }

    private func recomputeStats() {
        var s: [Category: CategoryStat] = [:]
        for r in resolved {
            var st = s[r.item.category] ?? CategoryStat()
            st.total += 1
            if isInstallable(r) { st.toInstall += 1 }
            s[r.item.category] = st
        }
        stats = s
    }

    var totalToInstall: Int { stats.reduce(0) { $0 + $1.value.toInstall } }

    // MARK: Refresh

    /// View > Refresh: re-download the catalog and re-probe this Mac.
    func refresh() {
        guard !inventories.isEmpty else {
            Task { await refreshSystem(); }
            return
        }
        Task {
            loadingText = "Fetching Homebrew catalog…"
            await loadCatalog(force: true)
            await refreshSystem()
        }
    }

    func refreshSystem() async {
        loadingText = "Checking this Mac…"
        snapshot = await LiveSystemProbe().snapshot()
        reresolve()
        loadingText = nil
    }

    func recheckSystem() { Task { await refreshSystem() } }

    // MARK: Install

    /// Install the ticked items, or just `keys` when given.
    func beginInstall(only keys: Set<String>? = nil) {
        installScope = keys
        guard !installTargets.isEmpty else { installScope = nil; return }
        installPhase = .confirm
    }

    func installSelected(_ keys: Set<String>? = nil) { beginInstall(only: keys ?? selection) }

    func finishInstallSheet() {
        installPhase = .idle
        installScope = nil
    }

    private func requestNotificationAuthorization() {
        guard !notificationsRequested, Self.canUseNotifications else { return }
        notificationsRequested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private static var canUseNotifications: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    private func updateDockBadge() {
        guard let inst = activeInstaller, inst.isRunning else { NSApp.dockTile.badgeLabel = nil; return }
        let remaining = inst.statuses.values.filter { $0 == .queued || $0 == .running }.count
        NSApp.dockTile.badgeLabel = remaining > 0 ? String(remaining) : nil
    }

    private func postFinishedNotification(installed: Int, failed: Int) {
        guard Self.canUseNotifications, Pref.notify, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = "Installs finished"
        content.body = failed > 0 ? "\(installed) installed, \(failed) failed" : "\(installed) installed"
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func runInstall() async {
        guard let snap = snapshot else { return }
        installPhase = .running
        requestNotificationAuthorization()
        let askpass = Bundle.main.url(forResource: "askpass", withExtension: "sh")?.path
        let inst = Installer(runner: ProcessRunner(), brewPath: snap.brewPath, portPath: snap.portPath,
                             askpassPath: askpass, opener: { _ = NSWorkspace.shared.open($0) },
                             downloader: URLSessionDownloader())
        activeInstaller = inst
        statusSub = inst.$statuses.sink { [weak self] _ in
            self?.objectWillChange.send()
            DispatchQueue.main.async { self?.updateDockBadge() }
        }
        await inst.run(installTargets)
        NSApp.dockTile.badgeLabel = nil
        postInstallRefreshing = true
        snapshot = await LiveSystemProbe().snapshot()
        reresolve()
        for r in resolved { if case .installed = r.installed { ticked.remove(r.id) } }
        postInstallRefreshing = false
        installPhase = .finished
        let counts = inst.statuses.values
        postFinishedNotification(installed: counts.filter { $0 == .succeeded }.count,
                                 failed: counts.filter { if case .failed = $0 { return true } else { return false } }.count)
    }

    func cancelInstall() {
        activeInstaller?.cancel()
        NSApp.dockTile.badgeLabel = nil
    }

    // MARK: Panels and files

    func openInventoryPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.folder, UTType(filenameExtension: "md") ?? .plainText, .json]
        panel.message = "Choose inventory folders, inventory.md files or saved lists (.json)"
        if panel.runModal() == .OK { addInventories(panel.urls) }
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        var any = false
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            any = true
            group.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let d = item as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
                else if let u = item as? URL { url = u }
                if let u = url { lock.lock(); urls.append(u); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let found = urls
            Task { @MainActor in
                let ok = found.filter { u in
                    var isDir: ObjCBool = false
                    FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
                    return isDir.boolValue || ["md", "json"].contains(u.pathExtension.lowercased())
                }
                if !ok.isEmpty { self.addInventories(ok) }
                else if !found.isEmpty { self.errorMessage = "Drop inventory folders, inventory.md files or saved lists (.json)." }
            }
        }
        return any
    }

    func scannerScriptURL() -> URL? {
        if let u = Bundle.main.url(forResource: "mac-inventory", withExtension: "command") { return u }
        // Fallback for `swift run`: look for ../mac-inventory.command near the working dir or the executable.
        let fm = FileManager.default
        var bases: [URL] = [URL(fileURLWithPath: fm.currentDirectoryPath)]
        var dir = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
        for _ in 0..<6 { bases.append(dir); dir = dir.deletingLastPathComponent() }
        for b in bases {
            for rel in ["../mac-inventory.command", "mac-inventory.command"] {
                let c = b.appendingPathComponent(rel).standardizedFileURL
                if fm.fileExists(atPath: c.path) { return c }
            }
        }
        return nil
    }

    func saveScannerScript() {
        guard let src = scannerScriptURL() else {
            errorMessage = "The scanner script is not bundled with this build."
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "mac-inventory.command"
        panel.message = "Copy this script to an old Mac and double-click it."
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: src, to: dest)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
        } catch {
            errorMessage = "Could not save the script: \(error.localizedDescription)"
        }
    }

    func exportMerged() {
        guard !resolved.isEmpty else { return }
        let panel = NSSavePanel()
        let md = UTType(filenameExtension: "md") ?? .plainText
        let format = ExportFormatChooser(panel: panel, markdown: md)
        panel.nameFieldStringValue = "Software list.json"
        panel.allowedContentTypes = [.json]
        panel.accessoryView = format.view
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if format.isJSON {
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                var dates: [String: String] = [:]
                for inv in inventories { if let g = inv.generated, dates[inv.machine] == nil { dates[inv.machine] = g } }
                let list = ListFile(generator: "Software Migrator \(version)", machines: machineNames,
                                    scanDates: dates, items: resolved.map(\.item))
                try list.encoded().write(to: dest, options: .atomic)
            } else {
                try MarkdownExporter.export(resolved, machines: machineNames)
                    .write(to: dest, atomically: true, encoding: .utf8)
            }
        } catch { errorMessage = "Could not write the file: \(error.localizedDescription)" }
    }

    // MARK: Item actions

    func caskInfo(for r: ResolvedItem) -> CaskInfo? {
        guard let c = catalog else { return nil }
        if r.item.kind == .brewCask { return c.cask(token: r.item.identifier) }
        for m in r.methods { if case .brewCask(let t) = m { return c.cask(token: t) } }
        return nil
    }

    func webURL(for r: ResolvedItem) -> URL {
        if let hp = caskInfo(for: r)?.homepage { return hp }
        return Resolver.googleSearchURL("\(r.item.name) mac download")
    }

    func openWebPage(_ r: ResolvedItem) { NSWorkspace.shared.open(webURL(for: r)) }

    func installCommand(for r: ResolvedItem) -> String? {
        guard r.methods.indices.contains(r.selectedMethod) else { return nil }
        return r.methods[r.selectedMethod].commandPreview(brewPath: snapshot?.brewPath)
    }

    func copyToPasteboard(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    func copyInstallCommand(_ r: ResolvedItem) {
        if let c = installCommand(for: r) { copyToPasteboard(c) }
    }

    func installedAppURL(for r: ResolvedItem) -> URL? {
        guard isInstalled(r) else { return nil }
        let u = URL(fileURLWithPath: "/Applications/\(r.item.name).app")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func showInspectorFor(_ keys: Set<String>) {
        if !keys.isEmpty { selection = keys }
        showInspector = true
    }

    // MARK: Email accounts

    enum MailSetupWay: Equatable {
        case profile, notIncluded, internetAccounts, app(String), byHand(String)
    }

    var mailAccounts: [ResolvedItem] { resolved.filter { $0.item.kind == .mailAccount && $0.item.mail != nil } }

    var mailProfileAccounts: [MailAccount] {
        mailAccounts.filter { mailInProfile.contains($0.id) }.compactMap(\.item.mail).filter(\.fitsInProfile)
    }

    func mailProfileBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { self.mailInProfile.contains(key) },
                set: { self.setMailInProfile([key], $0) })
    }

    func setMailInProfile(_ keys: Set<String>, _ on: Bool) {
        if on { mailInProfile.formUnion(keys) } else { mailInProfile.subtract(keys) }
    }

    func setupWay(for r: ResolvedItem) -> MailSetupWay {
        guard let m = r.item.mail else { return .byHand("no settings") }
        if m.fitsInProfile {
            if mailInProfile.contains(r.id) { return .profile }
            return m.app == "Apple Mail" ? .notIncluded : .app(m.app)
        }
        switch m.type {
        case .google, .icloud, .microsoft, .yahoo, .aol, .exchange:
            return m.app == "Apple Mail" ? .internetAccounts : .app(m.app)
        default:
            return .byHand(m.profileProblem ?? "settings incomplete")
        }
    }

    func openInternetAccounts() {
        let urls = ["x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension",
                    "x-apple.systempreferences:com.apple.preferences.internetaccounts"]
        for s in urls { if let u = URL(string: s), NSWorkspace.shared.open(u) { return } }
    }

    static let mailAppBundleIDs = ["Apple Mail": "com.apple.mail", "Thunderbird": "org.mozilla.thunderbird",
                                   "Vivaldi": "com.vivaldi.Vivaldi", "Outlook": "com.microsoft.Outlook"]

    func openMailApp(_ name: String) {
        guard let id = Self.mailAppBundleIDs[name],
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            errorMessage = "\(name) isn't installed on this Mac yet. Install it first (it is in the list of apps), then add the account there."
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Saves a .mobileconfig with the ticked IMAP/POP accounts, then offers to install it.
    func createMailProfile() {
        let accounts = mailProfileAccounts
        guard !accounts.isEmpty else { return }
        let machines = Set(mailAccounts.filter { mailInProfile.contains($0.id) }.flatMap { $0.item.sightings.map(\.machine) })
        let title = machines.isEmpty ? "Email accounts" : "Email accounts from \(machines.sorted().joined(separator: ", "))"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Email accounts.mobileconfig"
        panel.allowedContentTypes = [UTType(filenameExtension: "mobileconfig") ?? .xml]
        panel.message = "The profile holds server settings only, no passwords."
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try MailProfile.make(accounts, title: title).write(to: dest, options: .atomic)
        } catch {
            errorMessage = "Could not save the setup profile: \(error.localizedDescription)"
            return
        }
        let alert = NSAlert()
        alert.messageText = "Install the setup profile now?"
        alert.informativeText = "System Settings opens the profile under Device Management (or Profiles). Double-click it, click Install, and enter each account's password when asked. The accounts then appear in Mail."
        alert.addButton(withTitle: "Install Now")
        alert.addButton(withTitle: "Later")
        guard alert.runModal() == .alertFirstButtonReturn else {
            NSWorkspace.shared.activateFileViewerSelecting([dest])
            return
        }
        NSWorkspace.shared.open(dest)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            for s in ["x-apple.systempreferences:com.apple.Profiles-Settings.extension",
                      "x-apple.systempreferences:com.apple.preferences.configurationprofiles"] {
                if let u = URL(string: s), NSWorkspace.shared.open(u) { return }
            }
        }
    }

    // MARK: Homebrew

    func installHomebrewInTerminal() {
        do {
            let url = try Installer.writeInstallHomebrewScript()
            if let term = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                NSWorkspace.shared.open([url], withApplicationAt: term, configuration: NSWorkspace.OpenConfiguration())
            } else {
                NSWorkspace.shared.open(url)
            }
        } catch {
            errorMessage = "Could not prepare the Homebrew installer: \(error.localizedDescription)"
        }
    }

    // MARK: Scan this Mac

    func startScan() {
        scanSheetShown = true
        guard !scanRunning else { return }
        guard let script = scannerScriptURL() else {
            scanLog = "The scanner script (mac-inventory.command) was not found."
            return
        }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("SoftwareMigrator-scan-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        scanLog = "Scanning this Mac… this can take a few minutes.\n"
        scanRunning = true
        let runner = ProcessRunner()
        scanRunner = runner
        let buffer = LineBuffer()
        Task { @MainActor in
            let status = await runner.run("/bin/bash", [script.path, tmp.path], environment: nil) { line in
                buffer.append(line)
                Task { @MainActor in
                    let lines = buffer.drain()
                    if !lines.isEmpty { self.scanLog += lines.joined(separator: "\n") + "\n" }
                }
            }
            let rest = buffer.drain()
            if !rest.isEmpty { scanLog += rest.joined(separator: "\n") + "\n" }
            scanRunning = false
            scanRunner = nil
            let contents = (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
            let folders = contents.filter { $0.lastPathComponent.hasPrefix("inventory-") }
            if status == 0, !folders.isEmpty {
                scanLog += "\nDone. Loading \(folders.count) inventory.\n"
                let added = addInventories(folders)
                scanSheetShown = false
                if let first = added.first { sidebarSelection = .machine(first) }
            } else {
                scanLog += "\nScan finished with exit code \(status); no inventory was produced.\n"
            }
        }
    }

    func cancelScan() { scanRunner?.cancel() }
}

// MARK: - Display helpers

extension ResolvedItem {
    var foundOnText: String { item.sightings.map(\.machine).joined(separator: ", ") }
    var typeSort: String { item.category.rawValue }
    var methodLabel: String { methods.indices.contains(selectedMethod) ? methods[selectedMethod].label : "—" }

    var oldVersionsText: String {
        let versions = item.sightings.compactMap { s in s.version.map { (s.machine, $0) } }.filter { !$0.1.isEmpty }
        guard !versions.isEmpty else { return "—" }
        if Set(versions.map { $0.1 }).count == 1 { return versions[0].1 }
        return versions.map { "\($0.0) \($0.1)" }.joined(separator: " · ")
    }

    var secondaryText: String? {
        if let h = item.host, !h.isEmpty { return h }
        if item.identifier.caseInsensitiveCompare(item.name) != .orderedSame { return item.identifier }
        return nil
    }
}

extension Category {
    var symbol: String {
        switch self {
        case .apps: return "app.badge"
        case .homebrew: return "mug"
        case .macports: return "shippingbox"
        case .appStore: return "bag"
        case .iosApps: return "ipad"
        case .languages: return "chevron.left.forwardslash.chevron.right"
        case .editors: return "curlybraces"
        case .browsers: return "globe"
        case .email: return "envelope"
        case .reference: return "list.bullet.rectangle"
        }
    }
}


/// "1 item", "2 items".
func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }


/// Format pop-up under the Export save panel: a JSON list (can be opened again) or Markdown (for reading).
@MainActor
final class ExportFormatChooser: NSObject {
    let view: NSView
    private let popup: NSPopUpButton
    private weak var panel: NSSavePanel?
    private let markdown: UTType
    var isJSON: Bool { popup.indexOfSelectedItem == 0 }

    init(panel: NSSavePanel, markdown: UTType) {
        self.panel = panel
        self.markdown = markdown
        popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["Software Migrator list (JSON) – can be opened again",
                                    "Markdown – for reading and printing"])
        let label = NSTextField(labelWithString: "Format:")
        let stack = NSStackView(views: [label, popup])
        stack.orientation = .horizontal
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 20, bottom: 8, right: 20)
        view = stack
        super.init()
        popup.target = self
        popup.action = #selector(changed)
    }

    @objc private func changed() {
        guard let panel else { return }
        let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
        if isJSON {
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = base + ".json"
        } else {
            panel.allowedContentTypes = [markdown]
            panel.nameFieldStringValue = base + ".md"
        }
    }
}
