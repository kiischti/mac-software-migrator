import Foundation

public enum Resolver {

    public static func resolve(_ items: [InventoryItem], catalog: CatalogProviding?,
                               snapshot: SystemSnapshot, appStoreIDs: [String: Int],
                               summaries: [String: String] = [:]) -> [ResolvedItem] {
        items.map { resolve($0, catalog: catalog, snapshot: snapshot, appStoreIDs: appStoreIDs, summaries: summaries) }
    }

    public static func resolve(_ item: InventoryItem, catalog: CatalogProviding?,
                               snapshot: SystemSnapshot, appStoreIDs: [String: Int],
                               summaries: [String: String] = [:]) -> ResolvedItem {
        var r = ResolvedItem(item: item)
        let hasBrew = snapshot.brewPath != nil

        switch item.kind {
        case .app, .brewCask:
            var token: String?
            var cask: CaskInfo?
            if item.kind == .brewCask {
                token = item.identifier
            } else if let hint = item.hint, !hint.isEmpty, hint != "Apple", hint != "Mac App Store" {
                token = hint
            }
            if let t = token {
                cask = catalog?.cask(token: t)
            } else if item.kind == .app, item.hint != "Apple" {
                cask = catalog?.cask(forAppName: item.name)
                token = cask?.token
            }

            if item.kind == .brewCask, item.name.lowercased() == item.identifier.lowercased(),
               let display = cask?.name, !display.isEmpty {
                r.item.name = display
            }
            if item.kind == .app, item.hint == "Apple" {
                r.methods = [.appStore(id: appStoreIDs[item.name.lowercased()], searchTerm: item.name)]
            } else if let t = token {
                let brew = InstallMethod.brewCask(token: t)
                var download: InstallMethod?
                if let c = cask, let url = c.url {
                    download = .directDownload(url: url, sha256: c.sha256, token: t)
                }
                if hasBrew {
                    r.methods = [brew] + (download.map { [$0] } ?? [])
                } else {
                    r.methods = (download.map { [$0] } ?? []) + [brew]
                }
                r.latestVersion = cask?.version.nilIfEmpty
            } else {
                r.methods = [.openURL(googleSearchURL("\(item.name) mac download"))]
            }

            // Installed state
            var names = [item.name.lowercased()]
            if let c = cask { names += c.appNames.map { ($0 as NSString).deletingPathExtension.lowercased() } }
            if let v = names.compactMap({ snapshot.installedApps[$0] }).first {
                r.installed = .installed(version: v)
            } else if let t = token, snapshot.brewCasks.contains(t) {
                r.installed = .installed(version: nil)
            } else {
                r.installed = .notInstalled
            }

        case .masApp, .iosApp:
            var id: Int?
            if let h = item.hint, let n = Int(h) { id = n }
            if id == nil { id = appStoreIDs[AppStoreLookup.key(for: item)] }
            r.methods = [.appStore(id: id, searchTerm: item.name)]
            if let v = snapshot.installedApps[item.name.lowercased()] {
                r.installed = .installed(version: v)
            } else {
                r.installed = .notInstalled
            }

        case .brewFormula:
            r.methods = [.brewFormula(name: item.identifier)]
            r.latestVersion = catalog?.formula(name: item.identifier)?.version.nilIfEmpty
            r.installed = snapshot.brewFormulae.contains(item.identifier) ? .installed(version: nil) : .notInstalled

        case .brewTap:
            r.methods = [.brewTap(name: item.identifier)]
            r.installed = snapshot.brewTaps.contains(item.identifier) ? .installed(version: nil) : .notInstalled

        case .macPort:
            let formula = catalog?.formula(name: item.identifier)
            var methods: [InstallMethod] = []
            if snapshot.portPath != nil { methods.append(.macPort(name: item.identifier)) }
            if formula != nil { methods.append(.brewFormula(name: item.identifier)) }
            if methods.isEmpty {
                methods = [.none(reason: "MacPorts is not installed and Homebrew has no formula named \(item.identifier)")]
            }
            r.methods = methods
            r.latestVersion = formula?.version.nilIfEmpty
            if snapshot.ports.contains(item.identifier) || snapshot.brewFormulae.contains(item.identifier) {
                r.installed = .installed(version: nil)
            } else {
                r.installed = .notInstalled
            }

        case .pip:
            let id = shellQuote(item.identifier)
            if snapshot.toolPaths["pipx"] != nil || hasBrew {
                r.methods = [.shell(command: "pipx install \(id)")]
            } else {
                r.methods = [.shell(command: "python3 -m pip install --user \(id)")]
            }
        case .pipx: r.methods = [.shell(command: "pipx install \(shellQuote(item.identifier))")]
        case .npm: r.methods = [.shell(command: "npm install -g \(shellQuote(item.identifier))")]
        case .cargo: r.methods = [.shell(command: "cargo install \(shellQuote(item.identifier))")]
        case .gem: r.methods = [.shell(command: "gem install \(shellQuote(item.identifier))")]

        case .editorExtension:
            if let host = item.host, let cli = snapshot.codeCLIs[host] {
                r.methods = [.shell(command: "\(shellQuote(cli)) --install-extension \(shellQuote(item.identifier))")]
            } else {
                r.methods = [.none(reason: "No command-line tool found for \(item.host ?? "this editor")")]
            }

        case .browserExtension:
            r.methods = [.openURL(browserStoreURL(browser: item.host ?? "", name: item.name))]

        case .reference:
            r.methods = [.none(reason: "Reference only")]

        case .mailAccount:
            // Set up from the Email accounts view (setup profile or Internet Accounts), not by the installer.
            r.methods = [.none(reason: "Email account")]
        }

        r.selectedMethod = 0
        r.summary = Resolver.summary(for: r, catalog: catalog, summaries: summaries)
        return r
    }

    public static func defaultSelected(_ r: ResolvedItem) -> Bool {
        if case .installed = r.installed { return false }
        guard r.methods.indices.contains(r.selectedMethod) else { return false }
        switch r.methods[r.selectedMethod] {
        case .brewCask, .brewFormula, .brewTap, .macPort, .directDownload, .appStore: return true
        case .shell, .openURL, .none: return false
        }
    }

    // MARK: URLs

    public static func googleSearchURL(_ query: String) -> URL {
        var c = URLComponents(string: "https://www.google.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: query)]
        return c.url!
    }

    public static func browserStoreURL(browser: String, name: String) -> URL {
        let b = browser.lowercased()
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }
        if b.contains("firefox") {
            var c = URLComponents(string: "https://addons.mozilla.org/firefox/search/")!
            c.queryItems = [URLQueryItem(name: "q", value: name)]
            return c.url!
        }
        if b.contains("edge") {
            return URL(string: "https://microsoftedge.microsoft.com/addons/search/\(enc(name))")!
        }
        if b.contains("chrome") || b.contains("brave") || b.contains("vivaldi") || b.contains("opera") || b.contains("arc") {
            return URL(string: "https://chromewebstore.google.com/search/\(enc(name))")!
        }
        return googleSearchURL("\(name) \(browser) extension")
    }

    public static func appStoreURL(id: Int?, searchTerm: String) -> URL {
        if let id = id { return URL(string: "macappstores://apps.apple.com/app/id\(id)")! }
        var c = URLComponents(string: "macappstores://search.itunes.apple.com/WebObjects/MZSearch.woa/wa/search")!
        c.queryItems = [URLQueryItem(name: "q", value: searchTerm), URLQueryItem(name: "media", value: "software")]
        return c.url ?? googleSearchURL("\(searchTerm) mac app store")
    }

    static func shellQuote(_ s: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._@/=+-:%")
        if !s.isEmpty, s.unicodeScalars.allSatisfy({ safe.contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension InstallMethod {
    public var label: String {
        switch self {
        case .brewCask: return "Homebrew cask"
        case .brewFormula: return "Homebrew formula"
        case .brewTap: return "Homebrew tap"
        case .macPort: return "MacPorts"
        case .appStore: return "App Store"
        case .directDownload: return "Download installer"
        case .shell: return "Command"
        case .openURL: return "Open web page"
        case .none: return "Not installable"
        }
    }

    public func commandPreview(brewPath: String?) -> String {
        let brew = brewPath ?? "brew"
        switch self {
        case .brewCask(let t): return "\(brew) install --cask \(t)"
        case .brewFormula(let n): return "\(brew) install \(n)"
        case .brewTap(let n): return "\(brew) tap \(n)"
        case .macPort(let n): return "sudo port install \(n)"
        case .appStore(let id, let term):
            if let id = id { return "open macappstores://apps.apple.com/app/id\(id)" }
            return "Search the App Store for \"\(term)\""
        case .directDownload(let url, _, _): return "Download \(url.absoluteString) to ~/Downloads and open it"
        case .shell(let c): return c
        case .openURL(let u): return "Open \(u.absoluteString)"
        case .none(let reason): return reason
        }
    }
}

extension Resolver {
    /// Short description: Homebrew catalog first, then App Store summaries (keyed by lowercased name).
    static func summary(for r: ResolvedItem, catalog: CatalogProviding?, summaries: [String: String]) -> String? {
        let item = r.item
        var desc: String?
        switch item.kind {
        case .app, .brewCask:
            var token: String? = item.kind == .brewCask ? item.identifier : nil
            for m in r.methods where token == nil {
                if case .brewCask(let t) = m { token = t }
                if case .directDownload(_, _, let t) = m { token = t }
            }
            if let t = token { desc = catalog?.cask(token: t)?.desc }
        case .brewFormula, .macPort:
            desc = catalog?.formula(name: item.identifier)?.desc
        default:
            break
        }
        if let d = desc?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty { return d }
        return summaries[AppStoreLookup.key(for: item)]
    }
}
