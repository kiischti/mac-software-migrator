import Foundation

public enum MarkdownExporter {
    public static func export(_ items: [ResolvedItem], machines: [String]) -> String {
        var out = "# Merged software list\n\n"
        if !machines.isEmpty { out += "Machines: \(machines.joined(separator: ", "))\n\n" }
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withFullDate]
        out += "Generated \(fmt.string(from: Date())) by Software Migrator. \(items.count) items.\n"

        for cat in Category.allCases {
            let group = items.filter { $0.item.category == cat }
            guard !group.isEmpty else { continue }
            out += "\n## \(cat.rawValue) (\(group.count))\n\n"
            out += "| Name | Found on | Versions | Status | Install via |\n"
            out += "|---|---|---|---|---|\n"
            for r in group {
                let cells = [name(r), foundOn(r), versions(r), status(r), installVia(r)]
                out += "| " + cells.map(escape).joined(separator: " | ") + " |\n"
            }
        }
        return out
    }

    private static func name(_ r: ResolvedItem) -> String {
        if let h = r.item.host, !h.isEmpty,
           r.item.kind == .editorExtension || r.item.kind == .browserExtension || r.item.kind == .reference
            || r.item.kind == .mailAccount {
            return "\(r.item.name) (\(h))"
        }
        return r.item.name
    }

    private static func foundOn(_ r: ResolvedItem) -> String {
        r.item.sightings.map { $0.machine }.joined(separator: ", ")
    }

    private static func versions(_ r: ResolvedItem) -> String {
        let s = r.item.sightings
        let vs = s.compactMap { $0.version }.filter { !$0.isEmpty && $0 != "?" }
        guard !vs.isEmpty else { return "" }
        if Set(vs).count == 1 && vs.count == s.count { return vs[0] }
        return s.compactMap { x -> String? in
            guard let v = x.version, !v.isEmpty, v != "?" else { return nil }
            return "\(x.machine): \(v)"
        }.joined(separator: ", ")
    }

    private static func status(_ r: ResolvedItem) -> String {
        switch r.installed {
        case .installed: return "Installed"
        case .notInstalled: return "Not installed"
        case .unknown: return "Unknown"
        }
    }

    private static func installVia(_ r: ResolvedItem) -> String {
        if let m = r.item.mail {
            return m.fitsInProfile ? "Setup profile" : m.type == .imap || m.type == .pop || m.type == .other
                ? "Set up by hand" : "Internet Accounts"
        }
        guard r.methods.indices.contains(r.selectedMethod) else { return "Not installable" }
        let m = r.methods[r.selectedMethod]
        switch m {
        case .brewCask(let t): return "\(m.label) `\(t)`"
        case .brewFormula(let n), .brewTap(let n), .macPort(let n): return "\(m.label) `\(n)`"
        case .none(let reason): return reason == "Reference only" ? "Reference only" : m.label
        default: return m.label
        }
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }
}
