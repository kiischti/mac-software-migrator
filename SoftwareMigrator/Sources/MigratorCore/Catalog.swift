import Foundation

public struct CaskInfo: Hashable, Sendable {
    public var token: String
    public var name: String
    public var version: String
    public var url: URL?
    public var sha256: String?
    public var homepage: URL?
    public var desc: String?
    public var appNames: [String]

    public init(token: String, name: String, version: String, url: URL? = nil, sha256: String? = nil,
                homepage: URL? = nil, desc: String? = nil, appNames: [String] = []) {
        self.token = token; self.name = name; self.version = version; self.url = url
        self.sha256 = sha256; self.homepage = homepage; self.desc = desc; self.appNames = appNames
    }
}

public struct FormulaInfo: Hashable, Sendable {
    public var name: String
    public var version: String
    public var desc: String?

    public init(name: String, version: String, desc: String? = nil) {
        self.name = name; self.version = version; self.desc = desc
    }
}

public protocol CatalogProviding: Sendable {
    /// `name` may be given with or without ".app"; matching is case-insensitive and exact.
    func cask(forAppName name: String) -> CaskInfo?
    func cask(token: String) -> CaskInfo?
    func formula(name: String) -> FormulaInfo?
}

public final class HomebrewCatalog: CatalogProviding, @unchecked Sendable {
    public static let caskURL = URL(string: "https://formulae.brew.sh/api/cask.json")!
    public static let formulaURL = URL(string: "https://formulae.brew.sh/api/formula.json")!
    public static let cacheTTL: TimeInterval = 24 * 60 * 60

    private var appNameToCask: [String: CaskInfo] = [:]
    private var caskByToken: [String: CaskInfo] = [:]
    private var formulaByName: [String: FormulaInfo] = [:]

    public var caskCount: Int { caskByToken.count }
    public var formulaCount: Int { formulaByName.count }

    /// Build from raw JSON data (the contents of cask.json / formula.json).
    public init(caskData: Data, formulaData: Data) {
        if let arr = (try? JSONSerialization.jsonObject(with: caskData)) as? [Any] {
            for entry in arr {
                guard let d = entry as? [String: Any], let cask = HomebrewCatalog.parseCask(d) else { continue }
                caskByToken[cask.token.lowercased()] = cask
                for app in cask.appNames {
                    let key = app.lowercased()
                    if appNameToCask[key] == nil { appNameToCask[key] = cask }
                }
            }
        }
        if let arr = (try? JSONSerialization.jsonObject(with: formulaData)) as? [Any] {
            for entry in arr {
                guard let d = entry as? [String: Any], let f = HomebrewCatalog.parseFormula(d) else { continue }
                formulaByName[f.name.lowercased()] = f
            }
        }
    }

    public func cask(forAppName name: String) -> CaskInfo? {
        var key = name.lowercased()
        if !key.hasSuffix(".app") { key += ".app" }
        return appNameToCask[key]
    }
    public func cask(token: String) -> CaskInfo? { caskByToken[token.lowercased()] }
    public func formula(name: String) -> FormulaInfo? { formulaByName[name.lowercased()] }

    // MARK: Parsing

    static func parseCask(_ d: [String: Any]) -> CaskInfo? {
        guard let token = d["token"] as? String, !token.isEmpty else { return nil }
        var name = token
        if let names = d["name"] as? [Any], let first = names.first as? String { name = first }
        else if let n = d["name"] as? String { name = n }
        let version = (d["version"] as? String) ?? ""
        let url = (d["url"] as? String).flatMap { URL(string: $0) }
        var sha = d["sha256"] as? String
        if let s = sha, s.isEmpty { sha = nil }
        let homepage = (d["homepage"] as? String).flatMap { URL(string: $0) }
        let desc = d["desc"] as? String
        var apps: [String] = []
        if let artifacts = d["artifacts"] as? [Any] {
            for art in artifacts {
                guard let a = art as? [String: Any], let list = a["app"] as? [Any] else { continue }
                for el in list {
                    if let s = el as? String {
                        apps.append((s as NSString).lastPathComponent)
                    } else if let dict = el as? [String: Any], let t = dict["target"] as? String {
                        apps.append((t as NSString).lastPathComponent)
                    }
                }
            }
        }
        return CaskInfo(token: token, name: name, version: version, url: url, sha256: sha,
                        homepage: homepage, desc: desc, appNames: apps)
    }

    static func parseFormula(_ d: [String: Any]) -> FormulaInfo? {
        guard let name = d["name"] as? String, !name.isEmpty else { return nil }
        var version = ""
        if let v = d["versions"] as? [String: Any], let s = v["stable"] as? String { version = s }
        return FormulaInfo(name: name, version: version, desc: d["desc"] as? String)
    }

    // MARK: Download and cache

    public static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SoftwareMigrator", isDirectory: true)
    }

    public static func load(forceRefresh: Bool = false) async throws -> HomebrewCatalog {
        let dir = cacheDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        async let caskData = fetch(caskURL, cacheFile: dir.appendingPathComponent("cask.json"), force: forceRefresh)
        async let formulaData = fetch(formulaURL, cacheFile: dir.appendingPathComponent("formula.json"), force: forceRefresh)
        let (c, f) = try await (caskData, formulaData)
        return await Task.detached(priority: .userInitiated) {
            HomebrewCatalog(caskData: c, formulaData: f)
        }.value
    }

    private static func fetch(_ url: URL, cacheFile: URL, force: Bool) async throws -> Data {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: cacheFile.path)
        let modified = attrs?[.modificationDate] as? Date
        if !force, let m = modified, Date().timeIntervalSince(m) < cacheTTL,
           let data = try? Data(contentsOf: cacheFile, options: .mappedIfSafe) {
            return data
        }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 120
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            try? data.write(to: cacheFile, options: .atomic)
            return data
        } catch {
            // Offline: fall back to a stale cache if there is one.
            if modified != nil, let data = try? Data(contentsOf: cacheFile, options: .mappedIfSafe) { return data }
            throw error
        }
    }
}
