import Foundation

/// One App Store search result.
public struct AppStoreHit: Hashable, Sendable {
    public var id: Int
    public var name: String
    /// First sentence of the App Store description (max ~200 characters).
    public var summary: String?
}

public actor AppStoreLookup {
    private var cache: [String: AppStoreHit?] = [:]
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let maxConcurrent = 4
    private let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    /// Key for the ID and description of an item. An iPhone/iPad app may share its name with a different Mac app.
    public static func key(for item: InventoryItem) -> String {
        (item.kind == .iosApp ? "ios:" : "") + item.name.lowercased()
    }

    public func lookup(name: String) async -> (id: Int, name: String)? {
        guard let h = await details(name: name) else { return nil }
        return (h.id, h.name)
    }

    /// Like `lookup`, but also returns a short description.
    public func details(name: String, iOS: Bool = false) async -> AppStoreHit? {
        let key = (iOS ? "ios:" : "") + name.lowercased()
        if let cached = cache[key] { return cached }
        await acquire()
        defer { release() }
        if let cached = cache[key] { return cached }   // filled while waiting
        var result = await fetch(name, entity: iOS ? "software" : "macSoftware")
        if iOS, result == nil { result = await fetch(name, entity: "iPadSoftware") }   // iPad-only apps
        cache[key] = .some(result)
        return result
    }

    private func acquire() async {
        if running < maxConcurrent { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
    }

    private func fetch(_ name: String, entity: String) async -> AppStoreHit? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [URLQueryItem(name: "term", value: name),
                            URLQueryItem(name: "entity", value: entity),
                            URLQueryItem(name: "limit", value: "5")]
        guard let url = comps.url else { return nil }
        guard let (data, _) = try? await session.data(from: url) else { return nil }
        return AppStoreLookup.pickHit(from: data, term: name)
    }

    static func pick(from data: Data, term: String) -> (id: Int, name: String)? {
        pickHit(from: data, term: term).map { ($0.id, $0.name) }
    }

    static func pickHit(from data: Data, term: String) -> AppStoreHit? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else { return nil }
        let entries: [AppStoreHit] = results.compactMap {
            guard let id = $0["trackId"] as? Int, let n = $0["trackName"] as? String else { return nil }
            return AppStoreHit(id: id, name: n, summary: firstSentence($0["description"] as? String))
        }
        let t = term.lowercased()
        if let m = entries.first(where: { $0.name.lowercased() == t }) { return m }
        if let m = entries.first(where: { $0.name.lowercased().hasPrefix(t) }) { return m }
        return nil
    }

    /// First sentence (or first line) of a longer text, at most `limit` characters.
    static func firstSentence(_ text: String?, limit: Int = 200) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        var s = text.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? text
        s = s.trimmingCharacters(in: .whitespaces)
        if let r = s.range(of: #"[.!?](\s|$)"#, options: .regularExpression) {
            s = String(s[..<r.upperBound]).trimmingCharacters(in: .whitespaces)
        }
        if s.count > limit { s = String(s.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…" }
        return s
    }
}
