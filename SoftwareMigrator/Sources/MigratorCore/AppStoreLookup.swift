import Foundation

public actor AppStoreLookup {
    private var cache: [String: (id: Int, name: String)?] = [:]
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let maxConcurrent = 4
    private let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public func lookup(name: String) async -> (id: Int, name: String)? {
        let key = name.lowercased()
        if let cached = cache[key] { return cached }
        await acquire()
        defer { release() }
        if let cached = cache[key] { return cached }   // filled while waiting
        let result = await fetch(name)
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

    private func fetch(_ name: String) async -> (id: Int, name: String)? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [URLQueryItem(name: "term", value: name),
                            URLQueryItem(name: "entity", value: "macSoftware"),
                            URLQueryItem(name: "limit", value: "5")]
        guard let url = comps.url else { return nil }
        guard let (data, _) = try? await session.data(from: url) else { return nil }
        return AppStoreLookup.pick(from: data, term: name)
    }

    static func pick(from data: Data, term: String) -> (id: Int, name: String)? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else { return nil }
        let entries: [(Int, String)] = results.compactMap {
            guard let id = $0["trackId"] as? Int, let n = $0["trackName"] as? String else { return nil }
            return (id, n)
        }
        let t = term.lowercased()
        if let m = entries.first(where: { $0.1.lowercased() == t }) { return (m.0, m.1) }
        if let m = entries.first(where: { $0.1.lowercased().hasPrefix(t) }) { return (m.0, m.1) }
        return nil
    }
}
