import Foundation

/// A release as returned by the GitHub API (`/repos/<owner>/<repo>/releases/latest`).
public struct ReleaseInfo: Decodable, Equatable, Sendable {
    public struct Asset: Decodable, Equatable, Sendable {
        public let name: String
        public let browserDownloadURL: URL
        public let size: Int

        enum CodingKeys: String, CodingKey {
            case name, size
            case browserDownloadURL = "browser_download_url"
        }
    }

    public let tagName: String
    public let name: String?
    public let body: String?
    public let htmlURL: URL
    public let draft: Bool
    public let prerelease: Bool
    public let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case name, body, draft, prerelease, assets
        case tagName = "tag_name"
        case htmlURL = "html_url"
    }

    public init(tagName: String, name: String? = nil, body: String? = nil, htmlURL: URL,
                draft: Bool = false, prerelease: Bool = false, assets: [Asset] = []) {
        self.tagName = tagName; self.name = name; self.body = body; self.htmlURL = htmlURL
        self.draft = draft; self.prerelease = prerelease; self.assets = assets
    }

    /// Version from the tag, e.g. "v1.2.0" → 1.2.0.
    public var version: AppVersion? { AppVersion(tagName) }

    /// The app download: the asset named `Software-Migrator.zip`, else the first `.zip`.
    public var appAsset: Asset? {
        assets.first { $0.name == UpdateCheck.assetName }
            ?? assets.first { $0.name.lowercased().hasSuffix(".zip") }
    }
}

/// A dotted numeric version ("1.1", "v1.2.0"). Missing parts count as 0, so 1.1 == 1.1.0.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    public let parts: [Int]

    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespaces)
        if s.first == "v" || s.first == "V" { s.removeFirst() }
        // Ignore a pre-release or build suffix: "1.2.0-beta1" → 1.2.0
        if let cut = s.firstIndex(where: { $0 == "-" || $0 == "+" || $0 == " " }) { s = String(s[..<cut]) }
        let nums = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !nums.isEmpty, nums.allSatisfy({ $0 != nil }) else { return nil }
        parts = nums.map { $0! }
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.parts.count, b.parts.count)
        for i in 0..<n {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }

    public var description: String {
        var p = parts
        while p.count > 2, p.last == 0 { p.removeLast() }   // 1.2.0 → "1.2"
        return p.map(String.init).joined(separator: ".")
    }
}

public enum UpdateCheck {
    public static let owner = "kiischti"
    public static let repo = "mac-software-migrator"
    public static let assetName = "Software-Migrator.zip"
    public static var latestURL: URL { URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")! }
    public static var releasesPage: URL { URL(string: "https://github.com/\(owner)/\(repo)/releases")! }

    public enum Failure: LocalizedError {
        case http(Int), noRelease, noDownload, badDownload(String)
        public var errorDescription: String? {
            switch self {
            case .http(let code): return "GitHub answered with error \(code)."
            case .noRelease: return "No release was found on GitHub."
            case .noDownload: return "The release has no app download."
            case .badDownload(let why): return "The download is not usable: \(why)"
            }
        }
    }

    /// Fetches the latest published release. Drafts and pre-releases are never returned by this endpoint.
    public static func fetchLatest(session: URLSession = .shared) async throws -> ReleaseInfo {
        var req = URLRequest(url: latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("SoftwareMigrator-UpdateCheck", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw http.statusCode == 404 ? Failure.noRelease : Failure.http(http.statusCode)
        }
        return try JSONDecoder().decode(ReleaseInfo.self, from: data)
    }

    /// The release, if it is newer than `current` and not the version the user chose to skip.
    public static func newer(_ release: ReleaseInfo, than current: String, skipping skipped: String? = nil) -> Bool {
        guard !release.draft, !release.prerelease,
              let latest = release.version, let mine = AppVersion(current), latest > mine else { return false }
        if let s = skipped, let sv = AppVersion(s), sv == latest { return false }
        return true
    }
}
