# Mac Software Migrator

Helps people move to a new Mac: lists the software on each old Mac, merges the lists without duplicates, and installs current versions on the new Mac.

GitHub: `kiischti/mac-software-migrator` (branch `main`). Licence: GPL-3.0.

## Parts
- `mac-inventory.command`: the scanner, a bash script that runs on any old Mac. Writes `inventory-<Computer>-<date>/` with a Markdown report, Brewfiles and MacPorts lists.
- `SoftwareMigrator/`: the native SwiftUI app (macOS 13+, universal Intel + Apple Silicon, Swift Package Manager, no Xcode project).
  - `Sources/MigratorCore/`: parsing, merging, resolving, installing, email accounts. No SwiftUI here; this is the unit-tested part.
  - `Sources/SoftwareMigrator/`: the user interface. `AppModel.swift` connects it to the core.
  - `Tests/MigratorCoreTests/`: unit tests, with sample inventories in `Fixtures/`.
  - `Resources/`: Info.plist (app version), icon, `askpass.sh`.

## Commands
```bash
cd SoftwareMigrator
swift test      # unit tests
./build.sh      # universal app and zip in dist/ (needs Xcode 15 or later)
```

## Rules
- The scanner is read-only: it installs nothing, changes nothing and needs no admin password.
- Never read, store or export passwords. The scanner lists the names of dotfiles, never their contents.
- The app reads the scanner's Markdown report. When the report format changes, update `InventoryParser.swift`, the fixtures and the tests too.
- `build.sh` copies `../mac-inventory.command` into the app, so keep the script in the project's top folder.
- The app is signed ad hoc, not notarized by Apple.
- For a release, update the version in `Resources/Info.plist` and add an entry to `CHANGELOG.md`.
- `.build*/` and `dist/` are generated and not in Git.

## More detail
`README.md` (use), `PLAN.md` (design and architecture), `DESIGN-REVIEW.md` (macOS design review), `CHANGELOG.md` (versions).
