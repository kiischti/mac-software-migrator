import Foundation

public enum ItemKind: String, Codable, CaseIterable, Hashable {
    case app, brewFormula, brewCask, brewTap, macPort, masApp, iosApp,
         pip, pipx, npm, cargo, gem, editorExtension, browserExtension, reference, mailAccount
}

public enum Category: String, CaseIterable, Identifiable {   // sidebar groups
    case apps = "Applications", homebrew = "Homebrew", macports = "MacPorts",
         appStore = "App Store", iosApps = "iPhone & iPad apps", languages = "Language packages",
         editors = "Editor extensions", browsers = "Browser extensions", email = "Email accounts",
         reference = "Reference only"
    public var id: String { rawValue }
}

public struct Sighting: Codable, Hashable {        // one item as seen on one machine
    public var machine: String
    public var version: String?
    public var detail: String?

    public init(machine: String, version: String? = nil, detail: String? = nil) {
        self.machine = machine
        self.version = version
        self.detail = detail
    }
}

public struct InventoryItem: Identifiable, Codable, Hashable {
    public var id: String { key }
    public var key: String
    public var kind: ItemKind
    public var name: String
    public var identifier: String
    public var host: String?
    public var hint: String?
    public var sightings: [Sighting]
    /// Server settings, for email accounts only.
    public var mail: MailAccount?

    public init(key: String? = nil, kind: ItemKind, name: String, identifier: String,
                host: String? = nil, hint: String? = nil, sightings: [Sighting] = [], mail: MailAccount? = nil) {
        self.key = key ?? InventoryItem.makeKey(kind: kind, identifier: identifier, host: host)
        self.kind = kind
        self.name = name
        self.identifier = identifier
        self.host = host
        self.hint = hint
        self.sightings = sightings
        self.mail = mail
    }

    public var category: Category {
        switch kind {
        case .app, .brewCask: return .apps
        case .masApp: return .appStore
        case .iosApp: return .iosApps
        case .brewFormula, .brewTap: return .homebrew
        case .macPort: return .macports
        case .pip, .pipx, .npm, .cargo, .gem: return .languages
        case .editorExtension: return .editors
        case .browserExtension: return .browsers
        case .reference: return .reference
        case .mailAccount: return .email
        }
    }

    /// "<kind>:<identifier lowercased>", plus ":<host>" for extensions, reference items and mail accounts (host = mail app).
    public static func makeKey(kind: ItemKind, identifier: String, host: String?) -> String {
        var key = "\(kind.rawValue):\(identifier.lowercased())"
        switch kind {
        case .editorExtension, .browserExtension, .reference, .mailAccount:
            if let host = host, !host.isEmpty { key += ":\(host)" }
        default: break
        }
        return key
    }
}

public struct Inventory {                         // one parsed report
    public var machine: String
    public var generated: String?
    public var sourceURL: URL
    public var items: [InventoryItem]

    public init(machine: String, generated: String? = nil, sourceURL: URL, items: [InventoryItem] = []) {
        self.machine = machine
        self.generated = generated
        self.sourceURL = sourceURL
        self.items = items
    }
}

public enum InstallMethod: Hashable {
    case brewCask(token: String)
    case brewFormula(name: String)
    case brewTap(name: String)
    case macPort(name: String)
    case appStore(id: Int?, searchTerm: String)
    case directDownload(url: URL, sha256: String?, token: String)
    case shell(command: String)
    case openURL(URL)
    case none(reason: String)
}

public enum InstalledState: Hashable { case unknown, installed(version: String?), notInstalled }

public struct ResolvedItem: Identifiable, Hashable {
    public var id: String { item.key }
    public var item: InventoryItem
    public var methods: [InstallMethod]
    public var selectedMethod: Int
    public var installed: InstalledState
    public var latestVersion: String?
    /// One-line description of what the software does (Homebrew catalog or App Store), if known.
    public var summary: String?

    public init(item: InventoryItem, methods: [InstallMethod] = [], selectedMethod: Int = 0,
                installed: InstalledState = .unknown, latestVersion: String? = nil, summary: String? = nil) {
        self.item = item
        self.methods = methods
        self.selectedMethod = selectedMethod
        self.installed = installed
        self.latestVersion = latestVersion
        self.summary = summary
    }
}

public enum InstallStatus: Equatable { case queued, running, succeeded, failed(String), opened, skipped }
