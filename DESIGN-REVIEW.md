# Software Migrator — macOS HIG review and change list

Review of the SwiftUI UI in `SoftwareMigrator/Sources/SoftwareMigrator/` against Apple's macOS Human Interface Guidelines.
Deployment target stays **macOS 13**; anything newer goes behind `if #available`.

## What already follows the guidelines

- Sidebar on the leading edge, `.listStyle(.sidebar)` (vibrancy), collapsible via `NavigationSplitView`.
- Search field in the toolbar via `.searchable(placement: .toolbar)`.
- Drag and drop of folders / `.md` files from Finder.
- Multi-row selection in the `Table` (Cmd-click, Shift-click).
- Sheets have Cancel (Esc) and default (Return) buttons on the confirmation step.
- Status is shown with text **and** icon, not colour alone. System colours (`.green`, `.red`) adapt to Dark Mode.
- Window is resizable, size restored by SwiftUI.

## Changes (each numbered item = one change; HIG rule in brackets)

### A. Window and scenes
1. **Single main window** [2.3]: the app is a single-purpose utility with one shared model, so use `Window("Software Migrator", id: "main")` instead of `WindowGroup` (no duplicate windows on Cmd-N; listed in the Window menu). Keep `.defaultSize(width: 1320, height: 820)`.
2. **Lower minimum size** [2.1]: `minWidth: 900, minHeight: 560` so it fits a 13" MacBook Air with the Dock visible. Table columns already have mins; the inspector hides automatically below 1100 pt width is NOT required — just let the user close it.
3. **Unified toolbar** [3.1]: `.windowToolbarStyle(.unified)`.
4. **Settings window** [1.5]: add a `Settings { SettingsView() }` scene (Cmd-, automatic). Contents (`Form`, `.formStyle(.grouped)`, ~460 pt wide), persisted with `@AppStorage`:
   - "Install apps with:" Picker — *Homebrew when available* (default) / *Direct download*. AppModel uses it to choose each item's default method index (first `.directDownload` method when "Direct download" is chosen). Replaces the banner's "Use direct downloads" button behaviour (that button now sets this setting).
   - Toggle "Tick language packages and extensions automatically" (default off).
   - Toggle "Notify me when installs finish in the background" (default on).
   - Section "Homebrew catalog": text "Updated <date> · <n> apps" + button "Update Now" (forces refresh) + button "Clear Cache".
5. **Help window** [1.1]: replace the default Help item with "Software Migrator Help" (Cmd-?) opening a `Window("Software Migrator Help", id: "help")` scene: a scrolling page with the 5 usage steps and the "How things get installed" table from README.md (as SwiftUI text, semantic fonts).
6. **Dock menu** [8.1]: `@NSApplicationDelegateAdaptor` with `applicationDockMenu` → "Open Inventory…", "Scan This Mac".

### B. Menu bar [1.1–1.3, 1.6, 5.1]
Every action gets a stable menu item with a shortcut; items disable when not applicable; toggles show checkmarks (use `Toggle` inside menus).

- **File**: Open Inventory… ⌘O · Scan This Mac ⇧⌘N · Save Scanner Script… ⇧⌘S · — · Export Merged List… ⌘E · — · Remove Inventory ⌘⌫ (enabled when an inventory is selected in the sidebar).
- **Edit**: keep standard items (Undo/Redo must work for item C3 below). Add after "Select All": "Tick Selected Items" ⌘T, "Untick Selected Items" ⇧⌘T, "Tick All Installable in View" ⌥⌘A, "Untick All in View" ⌥⇧⌘A.
- **View**: built-in sidebar toggle via `SidebarCommands()` (⌃⌘S); Toggle "Hide Installed Items" ⇧⌘H; Toggle "Show Reference Items" ⇧⌘R; Toggle "Show Inspector" ⌥⌘I; — ; "Refresh" ⌘R; ToolbarCommands() for Customize Toolbar.
- **Items** (new menu between View and Window): "Install Ticked Items…" ⌘↩ (title shows the count: "Install 12 Ticked Items…"; disabled at 0) · "Install Selected Items…" ⌥⌘↩ (installs just the table selection) · — · "Open Web Page" ⌘L (selected item) · "Copy Install Command" ⇧⌘C.
- Keep all names identical between menus, context menus and toolbar.

### C. Keyboard [5.x]
1. **Space** toggles the tick of all selected rows [5.6 analogue]: on macOS 14+ `.onKeyPress(.space)` on the table; ⌘T/⇧⌘T menu items work everywhere.
2. **Delete** removes the selected inventory in the sidebar [5.5]; confirmation not needed because it is undoable.
3. **Undo** [5.5, anti-pattern 11]: register undo with the window's `UndoManager` (`@Environment(\.undoManager)`, passed into AppModel) for: removing an inventory (undo re-adds it), and bulk tick changes (Tick/Untick in view, Clear all ticks, Space/⌘T on many rows). Action names: "Remove Inventory", "Tick Items", "Untick Items".
4. **Return/Esc in the install sheet** [5.3, 5.4]: while running, "Cancel Install" is `.cancelAction`; after finishing, "Done" is `.defaultAction` and `.cancelAction`.
5. Double-click (`primaryAction` of `.contextMenu(forSelectionType:primaryAction:)`) on a row shows the inspector.

### D. Toolbar [3.x]
Make it a customizable toolbar `.toolbar(id: "main")` with every item having a `Label` (icon + text) [3.2, 3.5]:
- `.navigation`/leading: nothing extra (sidebar toggle is automatic).
- **Filter** (principal or automatic): segmented `Picker` "Show" with three segments **All · To Install · Installed** [3.3] — replaces the "Hide installed" toggle (`AppModel.statusFilter` enum; "Hide Installed Items" menu toggle maps to To Install ↔ All).
- **Select** menu (Label "Select", `checklist`) — same commands as Edit menu.
- **Inspector** toggle (Label "Inspector", `sidebar.trailing`) placed last, trailing.
- **Install** primary action: `Label("Install \(n)", systemImage: "arrow.down.circle")`, `.borderedProminent`, help text "Install the ticked items (⌘↩)".
- Search stays (system places it trailing).
- "Show reference items" leaves the toolbar (View menu only; the sidebar's Reference category always shows them).

### E. Sidebar [4.x]
1. Category rows use `.badge(toInstall)` (number of items still to install; no badge when 0) instead of the custom "n · m to install" text [4.5]. Total count goes into `.help("\(total) items, \(toInstall) to install")`.
2. Inventories become **selectable** (tag `SidebarSelection.machine(String)`): selecting one shows only items found on that Mac. Badge = item count.
3. Context menus [1.4, 6.2]: on categories — "Tick All Installable", "Untick All"; on inventories — "Show Items", "Show in Finder", "Remove Inventory" (undoable).
4. Bottom bar "+" button gets `.accessibilityLabel("Add Inventory")` and `.help("Add Inventory…")`; hover × button gets `.accessibilityLabel("Remove Inventory")`.

### F. Table and inspector
1. **Context menu on rows** [1.4, 6.2] via `.contextMenu(forSelectionType: String.self)`: Tick / Untick (acts on the clicked/selected rows), "Install…" (just these), — , "Open Web Page", "Copy Name", "Copy Install Command", "Show in Finder" (only for installed apps: reveal `/Applications/<name>.app`), — , "Show Inspector".
2. **Accessibility labels** [11.1]: tick toggle `Toggle("Install \(name)", …).labelsHidden()`; method picker `Picker("Install via", …).labelsHidden()`; status cell `.accessibilityLabel` with full text (e.g. "Failed: <message>").
3. **Inspector** [9.6, 2.x]: on macOS 14+ use `.inspector(isPresented:)` with `.inspectorColumnWidth(min: 240, ideal: 280, max: 380)`; macOS 13 keeps the `HSplitView` fallback. Padding 20 pt, section spacing 16 pt, section headers `.headline`, field labels `.secondary`. Add buttons at the bottom: "Open Web Page", "Copy Install Command".
4. Tooltips (`.help`) on Latest ("Newest version in the Homebrew catalog") and Found on headers is not possible in Table headers; skip.

### G. Feedback and notifications [7.x]
1. **Dock badge** [7.4] during installs: remaining item count (`NSApp.dockTile.badgeLabel`), cleared when done or cancelled.
2. **Notification** [7.1]: when an install run finishes and the app is not active (`NSApp.isActive == false`) and the setting is on, post a `UNUserNotification` "Installs finished — 11 installed, 1 failed". Request authorization the first time an install starts (not at launch).
3. No success alerts [7.3]: the install sheet's title line ("Finished: 11 installed, 1 failed") is the only success feedback. Errors keep using the alert.
4. When the scan finishes, the scan sheet closes itself and the new inventory is selected in the sidebar (no alert).

### H. Visual design and accessibility [9.x, 11.x]
1. Banners: use `Color(nsColor: .systemYellow/.systemOrange).opacity(…)`; with `@Environment(\.colorSchemeContrast) == .increased` raise opacity to 0.3 and add a 1 pt separator line below. Padding 16 × 10 pt. Banner buttons `.controlSize(.small)`.
2. Empty state: keep the dashed drop zone; with Reduce Transparency/Contrast nothing special needed. The icon may keep its fixed symbol size (decorative); add `.accessibilityHidden(true)` to it. Buttons: `Open Inventory…` `.keyboardShortcut(.defaultAction)`.
3. Respect Reduce Motion [11.3]: any `withAnimation` (e.g. inspector show/hide, row status changes) uses `nil` animation when `accessibilityReduceMotion` is on.
4. Footer: keep `.bar` material; text `.caption`; move "Paid apps need their licences re-entered." into a `Label` with `info.circle`.
5. Verify both **Light and Dark** appearance (launch with `-AppleInterfaceStyle Dark` for a screenshot).

## Not applicable (deliberately skipped)

Document model / title-bar proxy icon, multiple windows, Quick Look, Spotlight indexing, Share extension, Services menu,
App Intents / AppleScript, drag-to-reorder (no user-ordered lists) and popovers (no transient options panels needed).
