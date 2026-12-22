import SwiftUI

struct HelpView: View {
    private let steps: [String] = [
        "Run mac-inventory.command on each old Mac (or, from the app: File ▸ Save Scanner Script…).",
        "Copy the inventory-… folders to the new Mac and drop them on the app window (or File ▸ Open Inventory…).",
        "Each item appears once. Found on shows which old Macs had it; Status shows if it is already on this Mac.",
        "Tick what you want. Apps, Homebrew and App Store items that are missing are ticked for you. Pick another source in Install via if you like (Homebrew cask, Download installer, App Store, Open web page).",
        "Remove what you no longer need: select it and press Delete (Edit ▸ Undo brings it back). In All items or a category it goes from every Mac; with one Mac selected, only from that one. The inventory files don't change, so export the list (JSON) to keep your changes.",
        "Choose Items ▸ Install Ticked Items… You will see what will happen first, then live progress and a log.",
    ]

    private let methods: [(String, String)] = [
        ("Apps known to Homebrew (~7,900)", "brew install --cask (newest version, fully automatic), or the installer is downloaded to Downloads and opened"),
        ("Homebrew formulae and taps", "brew install / brew tap"),
        ("MacPorts ports", "sudo port install if MacPorts is installed, otherwise the Homebrew formula with the same name"),
        ("App Store apps", "The App Store page opens; click Get"),
        ("iPhone and iPad apps", "The App Store page opens; click Get. They only run on Macs with Apple silicon"),
        ("Python, Node, Rust, Ruby packages; VS Code extensions", "The matching command (pipx, npm -g, cargo, gem, code --install-extension)"),
        ("Browser extensions", "The store page opens"),
        ("Email accounts", "IMAP and POP accounts go into a setup profile (macOS asks for each password when you install it). Google, iCloud and Microsoft accounts: Open Internet Accounts. Passwords are never copied"),
        ("Fonts, plug-ins, drivers, …", "Listed for reference only"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Software Migrator Help").font(.largeTitle.weight(.semibold))
                Text("Reads the inventory folders from your old Macs, merges them without duplicates, and installs current versions on this Mac.")
                    .foregroundStyle(.secondary)

                Text("Use it").font(.title2.weight(.semibold))
                ForEach(Array(steps.enumerated()), id: \.offset) { i, text in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).").font(.body.monospacedDigit()).foregroundStyle(.secondary)
                        Text(text)
                    }
                }

                Text("How things get installed").font(.title2.weight(.semibold)).padding(.top, 8)
                VStack(spacing: 0) {
                    ForEach(Array(methods.enumerated()), id: \.offset) { i, row in
                        if i > 0 { Divider() }
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(row.0).fontWeight(.medium).frame(width: 220, alignment: .leading)
                            Text(row.1).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 8)
                    }
                }

                Text("If Homebrew is not installed, a banner offers Install Homebrew (it opens Terminal with the official installer). When an install needs your administrator password, macOS asks with a normal password dialog. The app never stores it.")
                Text("File ▸ Export Merged List… saves the merged list. Choose Software Migrator list (JSON) to open it again later, or Markdown for reading and printing.")
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .frame(minWidth: 520, minHeight: 400)
    }
}
