# Mac Software Migrator

Moving to a new Mac from one or more old ones? **Mac Software Migrator** makes a list of every app and tool on each old Mac, merges the lists without duplicates, and installs current versions on the new Mac.

![Software Migrator](screenshot.png)

- **Scanner** (`mac-inventory.command`): runs on any old Mac, no install needed. It lists apps, Homebrew, MacPorts, Mac App Store apps, Python/Node/Rust/Ruby packages, editor and browser extensions, plug-ins, fonts and more, in a readable Markdown report.
- **App** (Software Migrator): a native Mac app for Intel and Apple Silicon (macOS 13 or later). Drop the reports from your old Macs on it, tick what you want, click **Install**. It uses Homebrew (or direct downloads) for apps, opens the App Store for App Store apps, and shows live progress.

**[Download version 1.4](https://github.com/kiischti/mac-software-migrator/releases/latest)**

<details><summary>Dark Mode</summary>

![Software Migrator in Dark Mode](screenshot-dark.png)

</details>

## Part 1: the scanner (`mac-inventory.command`)

Lists all software installed on a Mac and writes it to a readable Markdown report.
It is read-only: it installs nothing, changes nothing and needs no admin password.

### Run it

Copy `mac-inventory.command` to the old Mac (USB stick, AirDrop, cloud folder), then either

- **double-click it** in Finder. If macOS blocks it, right-click → Open → Open, or
- in Terminal: `bash mac-inventory.command` (works even if the file lost its "executable" flag)

The report lands on the Desktop in `inventory-<ComputerName>-<date>/`. To write it elsewhere:
`bash mac-inventory.command /Volumes/MyUSB`. A scan takes 1–3 minutes, mostly measuring the home-folder size.

### What it covers

| Area | Details |
|---|---|
| System | macOS, model, chip, memory, disk and home-folder size |
| Applications | Every app in `/Applications` and `~/Applications`, with version and source (App Store, Homebrew cask, Setapp, manual) |
| Homebrew | Formulae you installed, all formulae, casks, taps, services, for both `/opt/homebrew` and `/usr/local`. Also saves a **Brewfile** |
| MacPorts | Requested ports and all ports. Also saves **restore lists** |
| Other package managers | Nix, pkgsrc, Conda, pip, pipx, uv, pyenv, npm, pnpm, yarn, bun, nvm, fnm, Volta, gems, rbenv, rvm, cargo, rustup, Go, Composer, .NET, asdf, mise, SDKMAN, ghcup, opam, juliaup, TeX Live, Docker images |
| Hand-installed tools | Non-Homebrew files in `/usr/local/bin`, `~/bin`, `~/.local/bin` |
| Extensions | VS Code, Cursor, VSCodium, Windsurf, JetBrains, Sublime, Vim; Chrome, Brave, Edge, Arc, Vivaldi, Opera, Firefox |
| System add-ons | Installer packages, system and kernel extensions, launch agents/daemons, helpers, preference panes, audio plug-ins, Quick Look, screen savers, input methods, services, colour profiles, fonts, printers and drivers, VMs |
| Email accounts | Apple Mail, Thunderbird, Vivaldi Mail and (best effort) Outlook: account name, address, type and server settings. **Never passwords.** Apple Mail accounts need Full Disk Access for Terminal (System Settings → Privacy & Security → Full Disk Access); without it the report says so |
| Config | Names of dotfiles in your home folder (never their contents) |

Not covered: login items (they need extra permissions; check System Settings → General → Login Items) and apps outside the two Applications folders.

### Restoring on the new Mac

```bash
brew bundle --file=Brewfile-opt-homebrew          # Homebrew: formulae, casks, App Store apps (via mas)
sudo port install $(cat macports-requested.txt)   # MacPorts, after installing MacPorts itself
```

Apps marked "Manual / other" have to be downloaded again from each vendor. Remember to deactivate licences on the old Mac first.


## Part 2: the app (Software Migrator)

A native app for the **new** Mac (macOS 13 or later, Intel and Apple Silicon). It reads the inventory folders from your old Macs, merges them without duplicates, and installs current versions.


### Get the app

Download `Software-Migrator.zip` from the [latest release](https://github.com/kiischti/mac-software-migrator/releases/latest), unzip it and move **Software Migrator** to Applications.
To build it yourself: `cd SoftwareMigrator && ./build.sh` (needs Xcode 15 or later). The app ends up in `SoftwareMigrator/dist/`.

It is signed for local use only, not notarized by Apple, so the first time on the new Mac:
right-click the app → **Open** → **Open**. If macOS still refuses, run
`xattr -dr com.apple.quarantine "/Applications/Software Migrator.app"`.

The app checks GitHub for new versions once a day and offers to download and install them (**Software Migrator ▸ Check for Updates…** checks right away; turn it off in Settings).

### Use it

1. Run `mac-inventory.command` on each old Mac (or, from the app: **File ▸ Save Scanner Script…**).
2. Copy the `inventory-…` folders to the new Mac and drop them on the app window (or **File ▸ Open Inventory…**).
3. Each item appears once. **Found on** shows which old Macs had it; **Status** shows if it's already on this Mac.
4. Remove what you no longer need: select it and press Delete. The inventory files stay unchanged; export the list as JSON to keep the result.
5. Tick what you want. Apps, Homebrew and App Store items that are missing are ticked for you.
   Pick another source in **Install via** if you like (Homebrew cask, Download installer, App Store, Open web page).
6. Click **Install**. You'll see what will happen first, then live progress and a log.

How things get installed:

| Item | How |
|---|---|
| Apps known to Homebrew (~7,900) | `brew install --cask` (newest version, fully automatic), or the installer is downloaded to Downloads and opened |
| Homebrew formulae and taps | `brew install` / `brew tap` |
| MacPorts ports | `sudo port install` if MacPorts is installed, otherwise the Homebrew formula with the same name |
| App Store apps | The App Store page opens; click **Get** |
| iPhone and iPad apps | The App Store page opens; click **Get** (Apple silicon Macs only) |
| Python, Node, Rust, Ruby packages; VS Code extensions | The matching command (`pipx`, `npm -g`, `cargo`, `gem`, `code --install-extension`) |
| Browser extensions | The store page opens |
| Fonts, plug-ins, drivers, … | Listed for reference only |

If Homebrew isn't installed, a banner offers **Install Homebrew** (it opens Terminal with the official installer).
When an install needs your administrator password, macOS asks with a normal password dialog. The app never stores it.

### Email accounts

The **Email accounts** section lists the mail accounts found on the old Macs. Passwords are never copied.

- **IMAP and POP accounts** go into a setup profile: tick them and click **Create Setup Profile…**. Install the profile (System Settings → General → Device Management) and macOS asks for each account's password; the accounts then appear in Mail. Apple Mail accounts are ticked for you; accounts from Thunderbird or Vivaldi can be added too.
- **Google, iCloud, Microsoft, Yahoo, AOL and Exchange accounts** sign in through the provider's page: **Open Internet Accounts** and add them there.
- Accounts from **Thunderbird, Vivaldi or Outlook** can also be set up again in that app; **Copy Settings** copies the server settings.

**File ▸ Export Merged List…** saves the merged list. Choose **Software Migrator list (JSON)** to open it again later in the app (it keeps every Mac and item), or **Markdown** for reading and printing.

### Keyboard shortcuts

| Action | Keys |
|---|---|
| Open inventory | ⌘O |
| Install ticked items / only the selected rows | ⌘↩ / ⌥⌘↩ |
| Tick / untick selected rows | Space (macOS 14+) or ⌘T / ⇧⌘T |
| Tick all installable in view / untick all | ⌥⌘A / ⌥⇧⌘A |
| Hide installed items | ⇧⌘H |
| Show inspector | ⌥⌘I |
| Show sidebar | ⌃⌘S |
| Open web page / copy install command | ⌘L / ⇧⌘C |
| Remove selected items (undo with ⌘Z) | Delete or ⌥⌘⌫ |
| Remove selected inventory (undo with ⌘Z) | Delete or ⌘⌫ |
| Export merged list | ⌘E |
| Refresh | ⌘R |
| Settings / Help | ⌘, / ⌘? |

Right-click any row, category or Mac in the sidebar for the same actions.

## Building and testing

```bash
cd SoftwareMigrator
swift test        # 65 unit tests for parsing, merging, resolving, installing and email accounts
./build.sh        # universal (Intel + Apple Silicon) app and zip in dist/
```

The design is described in [PLAN.md](PLAN.md); the macOS design review in [DESIGN-REVIEW.md](DESIGN-REVIEW.md).

## Licence

Copyright © 2026 Philippe Kirsch. GNU General Public License v3.0, see [LICENSE](LICENSE). No warranty: check what you tick before you install it.
