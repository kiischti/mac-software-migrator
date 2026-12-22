import SwiftUI
import AppKit
import MigratorCore

/// "Email accounts": what was found on the old Macs, and how each account gets onto this Mac.
struct MailAccountsView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection = Set<String>()

    private var accounts: [ResolvedItem] {
        let q = model.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        return model.mailAccounts.filter { r in
            q.isEmpty || r.item.name.lowercased().contains(q) || r.item.identifier.lowercased().contains(q)
                || (r.item.host?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            explanation
            Divider()
            if accounts.isEmpty {
                EmptyMailMessage(searching: !model.searchText.isEmpty)
            } else {
                table
            }
            Divider()
            bottomBar
        }
    }

    private var explanation: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "key.slash").foregroundStyle(.secondary).font(.title3)
                .accessibilityHidden(true)
            Text("Passwords are never copied. IMAP and POP accounts go into a setup profile: when you install it, macOS asks for each password. Accounts that sign in with Google, iCloud or Microsoft are added in Internet Accounts, or in the app they came from.")
                .font(.callout).foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var table: some View {
        Table(accounts, selection: $selection) {
            TableColumn("") { r in
                if let m = r.item.mail, m.fitsInProfile {
                    Toggle("", isOn: model.mailProfileBinding(r.id))
                        .labelsHidden()
                        .help("Include in the setup profile")
                        .accessibilityLabel("Include \(m.displayName) in the setup profile")
                }
            }
            .width(24)
            TableColumn("Account") { r in
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.item.name).lineLimit(1)
                    if let e = r.item.mail?.email, e != r.item.name {
                        Text(e).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .help(r.item.mail?.settingsText ?? r.item.name)
            }
            .width(min: 160, ideal: 220)
            TableColumn("App") { r in Text(r.item.host ?? "—") }
                .width(min: 70, ideal: 90)
            TableColumn("Type") { r in Text(r.item.mail?.type.label ?? "—") }
                .width(min: 60, ideal: 80)
            TableColumn("Servers") { r in
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.item.mail?.incoming?.host ?? "—").lineLimit(1)
                    if let o = r.item.mail?.outgoing?.host {
                        Text(o).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .width(min: 120, ideal: 180)
            TableColumn("Found on") { r in Text(r.foundOnText).lineLimit(1) }
                .width(min: 70, ideal: 100)
            TableColumn("Set up with") { r in SetupCell(item: r) }
                .width(min: 150, ideal: 190)
        }
        .contextMenu(forSelectionType: String.self) { keys in
            let items = model.mailAccounts.filter { keys.contains($0.id) }
            Button("Copy Settings") {
                model.copyToPasteboard(items.compactMap { $0.item.mail?.settingsText }.joined(separator: "\n\n"))
            }
            .disabled(items.isEmpty)
            let fitting = items.filter { $0.item.mail?.fitsInProfile == true }
            if !fitting.isEmpty {
                Divider()
                Button("Include in Setup Profile") { model.setMailInProfile(Set(fitting.map(\.id)), true) }
                Button("Leave Out of Setup Profile") { model.setMailInProfile(Set(fitting.map(\.id)), false) }
            }
            Divider()
            Button("Open Internet Accounts") { model.openInternetAccounts() }
            Divider()
            Button("Remove from List") { model.removeItems(keys, machine: nil) }
                .disabled(items.isEmpty || model.isBusy)
        }
        .onDeleteCommand { model.removeItems(selection.intersection(accounts.map(\.id)), machine: nil) }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Text(summary).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Open Internet Accounts") { model.openInternetAccounts() }
                .help("Add Google, iCloud, Microsoft and Exchange accounts in System Settings")
            Button {
                model.createMailProfile()
            } label: {
                Text("Create Setup Profile…")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.mailProfileAccounts.isEmpty)
            .help("Save a setup profile with the ticked IMAP and POP accounts")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.bar)
    }

    private var summary: String {
        let all = model.mailAccounts.count, inProfile = model.mailProfileAccounts.count
        return "\(plural(all, "account")) · \(inProfile) in the setup profile"
    }
}

/// How one account gets onto this Mac, with a button when that needs another app.
private struct SetupCell: View {
    @EnvironmentObject var model: AppModel
    let item: ResolvedItem

    var body: some View {
        if let m = item.item.mail {
            HStack(spacing: 6) {
                switch model.setupWay(for: item) {
                case .profile:
                    Label("Setup profile", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                case .notIncluded:
                    Text("Not included").foregroundStyle(.secondary)
                case .internetAccounts:
                    Button("Internet Accounts") { model.openInternetAccounts() }.controlSize(.small)
                case .app(let name):
                    Button("Open \(name)") { model.openMailApp(name) }.controlSize(.small)
                case .byHand(let why):
                    Button("Copy Settings") { model.copyToPasteboard(m.settingsText) }.controlSize(.small)
                        .help("Set this account up by hand: \(why)")
                }
            }
            .lineLimit(1)
        }
    }
}

private struct EmptyMailMessage: View {
    let searching: Bool

    var body: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "envelope").font(.system(size: 32)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(searching ? "No accounts match the search" : "No email accounts in these inventories")
                .font(.headline)
            if !searching {
                Text("Scan the old Mac again with the current mac-inventory.command. For Apple Mail accounts, Terminal needs Full Disk Access.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
