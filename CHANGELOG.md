# Changelog

## 1.4.0 — 2026-12-22

- **iPhone & iPad apps** have their own category, with App Store links and descriptions that match the iOS app.
- Fixed: the scanner wrote "File Doesn't Exist, Will Create: …" as the version of iPhone and iPad apps. It now reads the real version. The app also cleans up reports and lists made earlier, but only a new scan can fill in the missing version.
- Fixed: during and after an install, a long log pushed the title, the item list and the **Done** button out of the window. The log now scrolls in its own area and the button, now called **Close**, always stays visible. New **Copy Log** button.
- **Remove items you don't need**: select them and press Delete, or right-click ▸ **Remove from List**. With a Mac selected in the sidebar, they go from that Mac only. Undo with ⌘Z. The inventory files stay unchanged; export the list as JSON to keep the result.

## 1.3.0 — 2026-12-05

- **Email accounts.** The scanner now lists mail accounts from Apple Mail, Thunderbird, Vivaldi Mail and (best effort) Outlook: account name, address, type and server settings, never passwords. Apple Mail accounts need Full Disk Access for Terminal; without it the report explains how to turn it on.
- New **Email accounts** section in the app. IMAP and POP accounts go into a setup profile (**Create Setup Profile…**); when you install it, macOS asks for each password and the accounts appear in Mail. Google, iCloud, Microsoft and Exchange accounts get a button for Internet Accounts; accounts from other apps can be opened there or have their settings copied.
- Saved lists (JSON) keep the email account settings.

## 1.2.0 — 2026-12-05

- Update checker: Software Migrator checks GitHub once a day for a new version and shows a banner. **Software Migrator ▸ Check for Updates…** checks right away. A new version downloads, is verified, and replaces the app with one click (the old version goes to the Trash). Turn the automatic check off in Settings.
- Export Merged List can save a **Software Migrator list (JSON)** that the app can open again, with every Mac, item and scan date. Markdown is still available for reading and printing.
- Files the app can't read (such as an exported Markdown list) now get a clear message instead of an empty list.
- An empty list now says why (for example "Everything here is already on this Mac") and offers **Show All**.

## 1.1.0 — 2026-12-05

- Hover over an app's name to see a short description of what it does; the description also appears in the inspector. Descriptions come from the Homebrew catalog and the App Store.

## 1.0.0 — 2026-12-05

First release.

- `mac-inventory.command`: scanner for any Mac (apps, Homebrew, MacPorts, Mac App Store, Nix, pip/pipx/uv, npm/pnpm/yarn, gems, cargo, Go, editor and browser extensions, system add-ons, fonts, config files). Writes a Markdown report plus Brewfile and MacPorts restore lists.
- Software Migrator app (macOS 13+, universal Intel + Apple Silicon):
  - reads and merges inventories from several Macs without duplicates
  - matches apps to the Homebrew catalog (~7,900 apps) for current versions
  - installs with Homebrew or direct download, opens the App Store and browser stores, runs package commands
  - live progress and log, Dock badge, notification when finished in the background
  - full menu bar with shortcuts, context menus, undo, Settings and Help windows, Dark Mode, VoiceOver labels
