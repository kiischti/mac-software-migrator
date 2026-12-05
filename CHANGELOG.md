# Changelog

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
