import Foundation

public enum InventoryParseError: Error, CustomStringConvertible {
    case noInventoryFound(URL)
    case unreadable(URL)
    case noItems(URL)
    case exportedMarkdown(URL)
    case notAList(URL)
    case newerFormat(URL)

    public var description: String {
        switch self {
        case .noInventoryFound(let u): return "No inventory.md found in \(u.path)"
        case .unreadable(let u): return "Could not read \(u.path)"
        case .noItems(let u):
            return "\(u.lastPathComponent) contains no software. Open an inventory folder made by mac-inventory.command, or a list saved by Software Migrator (.json)."
        case .exportedMarkdown(let u):
            return "\(u.lastPathComponent) is a list exported for reading, so it can't be opened again. Open the inventory folders from your old Macs instead, or export the list again as \"Software Migrator list (JSON)\"."
        case .notAList(let u):
            return "\(u.lastPathComponent) is not a Software Migrator list."
        case .newerFormat(let u):
            return "\(u.lastPathComponent) was saved by a newer version of Software Migrator. Update the app to open it."
        }
    }
}

public enum InventoryParser {

    // MARK: Entry points

    /// Opens an inventory folder, an inventory.md, or a saved list (.json, which may hold several Macs).
    public static func parseAll(url: URL) throws -> [Inventory] {
        if url.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: url) else { throw InventoryParseError.unreadable(url) }
            let invs = try ListFile.decode(data, source: url).inventories(source: url).map { inv in
                var inv = inv
                inv.items = tidyIOSApps(inv.items)   // lists saved before 1.4
                return inv
            }
            guard !invs.isEmpty else { throw InventoryParseError.noItems(url) }
            return invs
        }
        return [try parse(url: url)]
    }

    public static func parse(url: URL) throws -> Inventory {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw InventoryParseError.noInventoryFound(url)
        }
        var file = url
        if isDir.boolValue {
            let direct = url.appendingPathComponent("inventory.md")
            if fm.fileExists(atPath: direct.path) {
                file = direct
            } else {
                let subs = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
                var found: URL?
                for s in subs {
                    let cand = url.appendingPathComponent(s).appendingPathComponent("inventory.md")
                    if fm.fileExists(atPath: cand.path) { found = cand; break }
                }
                guard let f = found else { throw InventoryParseError.noInventoryFound(url) }
                file = f
            }
        }
        guard let data = try? Data(contentsOf: file) else { throw InventoryParseError.unreadable(file) }
        let text = String(decoding: data, as: UTF8.self)
        if text.hasPrefix("# Merged software list") { throw InventoryParseError.exportedMarkdown(file) }
        let dir = file.deletingLastPathComponent()
        let inv = parse(markdown: text, machineFallback: dir.lastPathComponent, sourceURL: file, sidecarDirectory: dir)
        guard !inv.items.isEmpty else { throw InventoryParseError.noItems(file) }
        return inv
    }

    public static func parse(markdown: String, machineFallback: String, sourceURL: URL, sidecarDirectory: URL?) -> Inventory {
        var machine = machineFallback
        var generated: String?
        var col = Collector()

        let lines = markdown.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }

        // Machine name first, so every sighting uses it.
        for line in lines where line.hasPrefix("# ") {
            let rest = String(line.dropFirst(2))
            if let r = rest.range(of: "Software inventory") {
                var m = String(rest[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                for dash in ["—", "–", "-", ":"] where m.hasPrefix(dash) {
                    m = String(m.dropFirst(dash.count)).trimmingCharacters(in: .whitespaces)
                    break
                }
                if !m.isEmpty { machine = m }
            }
            break
        }
        col.machine = machine

        enum TableKind { case none, apps, browser, mail }
        var h2 = "", h3: String?
        var inFence = false, fenceLang = ""
        var inTable = false, tableKind = TableKind.none

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if inFence {
                if trimmed.hasPrefix("```") { inFence = false; continue }
                if fenceLang == "text", let title = h3 {
                    handleBlockLine(line: trimmed, title: title, section: h2, into: &col)
                }
                continue
            }
            if trimmed.hasPrefix("```") {
                inFence = true
                fenceLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                inTable = false
                continue
            }
            if trimmed.hasPrefix("|") {
                let cells = splitRow(trimmed)
                if !inTable {
                    inTable = true
                    if cells == ["App", "Version", "Source", "Folder"] { tableKind = .apps }
                    else if cells == ["Browser", "Profile", "Extension", "Version"] { tableKind = .browser }
                    else if cells == mailTableHeader { tableKind = .mail }
                    else { tableKind = .none }
                    continue
                }
                if cells.allSatisfy({ isSeparatorCell($0) }) { continue }
                switch tableKind {
                case .apps where cells.count >= 3: handleAppRow(cells, into: &col)
                case .browser where cells.count >= 3: handleBrowserRow(cells, into: &col)
                case .mail where cells.count >= 7: handleMailRow(cells, into: &col)
                default: break
                }
                continue
            }
            inTable = false
            tableKind = .none

            if line.hasPrefix("## ") {
                h2 = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces); h3 = nil
            } else if line.hasPrefix("### ") {
                h3 = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Generated ") {
                var g = String(line.dropFirst("Generated ".count))
                if let r = g.range(of: " on macOS") ?? g.range(of: " on ") { g = String(g[..<r.lowerBound]) }
                g = g.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
                if generated == nil, !g.isEmpty { generated = g }
            }
        }

        if let dir = sidecarDirectory { readSidecars(in: dir, into: &col) }
        return Inventory(machine: machine, generated: generated, sourceURL: sourceURL, items: tidyIOSApps(col.items))
    }

    // MARK: iPhone and iPad apps

    /// Source written by the scanner for iPhone/iPad apps.
    static let iosSource = "App Store (iPhone/iPad app)"

    /// Repairs older reports and lists: gives iPhone/iPad apps their own kind, drops the "File Doesn't Exist…"
    /// text that older scanners wrote as version, and folds in the same app from `mas list` or a Brewfile.
    static func tidyIOSApps(_ items: [InventoryItem]) -> [InventoryItem] {
        var out = items.map { item -> InventoryItem in
            var it = item
            for i in it.sightings.indices where it.sightings[i].version?.hasPrefix("File Doesn't Exist") == true {
                it.sightings[i].version = nil
            }
            if it.kind == .masApp, it.sightings.contains(where: { $0.detail?.hasPrefix(iosSource) == true }) {
                it.kind = .iosApp
                it.key = InventoryItem.makeKey(kind: .iosApp, identifier: it.identifier, host: it.host)
            }
            return it
        }
        for twin in out where twin.kind == .masApp {
            guard let i = out.firstIndex(where: { $0.kind == .iosApp && $0.name.lowercased() == twin.name.lowercased() })
            else { continue }
            if isNumeric(twin.hint) { out[i].hint = twin.hint }
            if out[i].sightings.first?.version == nil, !out[i].sightings.isEmpty {
                out[i].sightings[0].version = twin.sightings.first?.version
            }
            out.removeAll { $0.key == twin.key }
        }
        return out
    }

    // MARK: Collector (dedupes items inside one report)

    private struct Collector {
        var machine = ""
        var items: [InventoryItem] = []
        var index: [String: Int] = [:]

        /// `replace`: a later duplicate overrides version/detail of the earlier one (default: fill blanks only).
        mutating func add(kind: ItemKind, name: String, identifier: String, host: String? = nil,
                          hint: String? = nil, version: String? = nil, detail: String? = nil, replace: Bool = false,
                          mail: MailAccount? = nil) {
            let identifier = identifier.trimmingCharacters(in: .whitespaces)
            guard !identifier.isEmpty else { return }
            let key = InventoryItem.makeKey(kind: kind, identifier: identifier, host: host)
            if let i = index[key] {
                var it = items[i]
                var s = it.sightings[0]
                if replace {
                    s.version = version ?? s.version
                    s.detail = detail ?? s.detail
                } else {
                    if s.version == nil { s.version = version }
                    if s.detail == nil { s.detail = detail }
                }
                it.sightings[0] = s
                if it.mail == nil { it.mail = mail }
                if it.hint == nil || (kind == .masApp && !isNumeric(it.hint) && isNumeric(hint)) {
                    it.hint = hint ?? it.hint
                }
                items[i] = it
            } else {
                index[key] = items.count
                items.append(InventoryItem(key: key, kind: kind, name: name, identifier: identifier, host: host, hint: hint,
                                           sightings: [Sighting(machine: machine, version: version, detail: detail)],
                                           mail: mail))
            }
        }
    }

    private static func isNumeric(_ s: String?) -> Bool {
        guard let s = s, !s.isEmpty else { return false }
        return s.allSatisfy { $0.isNumber }
    }

    // MARK: Tables

    /// Split a Markdown table row; `\|` is an escaped pipe inside a cell.
    static func splitRow(_ row: String) -> [String] {
        var cells: [String] = []
        var cur = ""
        let chars = Array(row)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count, chars[i + 1] == "|" {
                cur.append("|"); i += 2; continue
            }
            if c == "|" { cells.append(cur); cur = "" } else { cur.append(c) }
            i += 1
        }
        cells.append(cur)
        if let f = cells.first, f.trimmingCharacters(in: .whitespaces).isEmpty { cells.removeFirst() }
        if let l = cells.last, l.trimmingCharacters(in: .whitespaces).isEmpty { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isSeparatorCell(_ c: String) -> Bool {
        !c.isEmpty && c.allSatisfy { $0 == "-" || $0 == ":" }
    }

    private static func handleAppRow(_ cells: [String], into col: inout Collector) {
        let name = cells[0]
        let version = cells[1] == "?" || cells[1].isEmpty ? nil : cells[1]
        let source = cells[2]
        let folder = cells.count > 3 ? cells[3] : ""
        let detail = folder.isEmpty ? source : "\(source) — \(folder)"
        var kind = ItemKind.app
        var hint: String?
        if source.hasPrefix(iosSource) {
            kind = .iosApp
        } else if source == "Mac App Store" || source.hasPrefix("App Store") {
            kind = .masApp; hint = "Mac App Store"
        } else if source.hasPrefix("Homebrew cask") {
            if let a = source.firstIndex(of: "`"), let b = source.lastIndex(of: "`"), a < b {
                let tok = String(source[source.index(after: a)..<b])
                if !tok.isEmpty { hint = tok }
            }
        } else if source == "Apple" {
            hint = "Apple"
        }
        col.add(kind: kind, name: name, identifier: name, hint: hint, version: version, detail: detail)
    }

    private static func handleBrowserRow(_ cells: [String], into col: inout Collector) {
        let browser = cells[0], profile = cells[1], ext = cells[2]
        let version = cells.count > 3 && !cells[3].isEmpty ? cells[3] : nil
        col.add(kind: .browserExtension, name: ext, identifier: ext, host: browser,
                version: version, detail: profile.isEmpty ? nil : profile)
    }

    /// Columns of the "Email accounts" table written by mac-inventory.command.
    public static let mailTableHeader = ["App", "Account", "Name", "Address", "Type", "Incoming", "Outgoing"]

    private static func handleMailRow(_ cells: [String], into col: inout Collector) {
        func cell(_ i: Int) -> String? {
            let c = cells[i]
            return c.isEmpty || c == "—" ? nil : c
        }
        guard let app = cell(0) else { return }
        let account = MailAccount(app: app, type: MailAccountType(label: cells[4]), label: cell(1), fullName: cell(2),
                                  email: cell(3), incoming: MailServer(cell: cells[5]), outgoing: MailServer(cell: cells[6]))
        guard let id = account.email ?? account.label else { return }
        col.add(kind: .mailAccount, name: account.displayName, identifier: id, host: app, detail: account.type.label,
                mail: account)
    }

    // MARK: Code blocks

    private static func handleBlockLine(line: String, title: String, section: String, into col: inout Collector) {
        guard !line.isEmpty else { return }
        let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let first = words.first else { return }
        let rest = words.dropFirst().joined(separator: " ")

        func nameAndVersion(_ token: String, separator: Character) -> (String, String?) {
            // Split on the LAST separator that is not at index 0 (handles @scope/name@1.0).
            if let idx = token.lastIndex(of: separator), idx != token.startIndex {
                let n = String(token[..<idx]), v = String(token[token.index(after: idx)...])
                return (n, v.isEmpty ? nil : v)
            }
            return (token, nil)
        }

        if title.hasPrefix("Formulae you installed") {
            col.add(kind: .brewFormula, name: line, identifier: line)
        } else if title.hasPrefix("All formulae") || title.hasPrefix("Services (") || title.hasPrefix("All installed ports")
                    || title.hasPrefix("Mac App Store apps") {
            return
        } else if title.hasPrefix("Casks (") {
            col.add(kind: .brewCask, name: first, identifier: first, version: rest.isEmpty ? nil : rest)
        } else if title.hasPrefix("Taps (") {
            col.add(kind: .brewTap, name: line, identifier: line)
        } else if title.hasPrefix("Ports you installed") {
            var v: String?
            if words.count > 1 {
                v = words[1]
                if v!.hasPrefix("@") { v = String(v!.dropFirst()) }
                if let plus = v!.firstIndex(of: "+") { v = String(v![..<plus]) }   // drop variants (+x11)
            }
            col.add(kind: .macPort, name: first, identifier: first, version: v, replace: line.contains("(active)"))
        } else if title.hasPrefix("Mac App Store (from") {
            guard let m = line.range(of: #"^\s*(\d+)\s+(.+?)\s+\(([^)]*)\)"#, options: .regularExpression) else { return }
            let matched = String(line[m])
            let parts = matched.trimmingCharacters(in: .whitespaces)
            guard let sp = parts.firstIndex(of: " ") else { return }
            let id = String(parts[..<sp])
            var remainder = String(parts[sp...]).trimmingCharacters(in: .whitespaces)
            var version: String?
            if remainder.hasSuffix(")"), let open = remainder.lastIndex(of: "(") {
                version = String(remainder[remainder.index(after: open)..<remainder.index(before: remainder.endIndex)])
                remainder = String(remainder[..<open]).trimmingCharacters(in: .whitespaces)
            }
            col.add(kind: .masApp, name: remainder, identifier: remainder, hint: id, version: version)
        } else if title.hasPrefix("pip — top-level") || title.hasPrefix("pip — packages installed with") {
            let (n, v) = nameAndVersion(line, separator: "=")
            let name = n.hasSuffix("=") ? String(n.dropLast()) : n
            col.add(kind: .pip, name: name, identifier: name, version: v)
        } else if title.hasPrefix("pipx") {
            col.add(kind: .pipx, name: first, identifier: first, version: words.count > 1 ? words[1] : nil)
        } else if title.hasPrefix("npm global packages") {
            let (n, v) = nameAndVersion(first, separator: "@")
            if n == "npm" || n == "corepack" { return }
            col.add(kind: .npm, name: n, identifier: n, version: v)
        } else if title.hasPrefix("pnpm") || title.hasPrefix("yarn") || title.hasPrefix("bun") {
            guard title.contains("global") else { col.add(kind: .reference, name: line, identifier: line, host: title); return }
            var token = first
            if token.hasPrefix("info"), let q1 = line.firstIndex(of: "\""),
               let q2 = line[line.index(after: q1)...].firstIndex(of: "\"") {
                token = String(line[line.index(after: q1)..<q2])
            }
            token = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"',:"))
            if token.isEmpty || token.hasSuffix(":") || token.hasPrefix("/") || token.hasPrefix("Legend") { return }
            let (n, v) = nameAndVersion(token, separator: "@")
            let version = v ?? (words.count > 1 && words[1].first?.isNumber == true ? words[1] : nil)
            col.add(kind: .npm, name: n, identifier: n, version: version)
        } else if title.hasPrefix("cargo install") {
            var v: String? = words.count > 1 ? words[1] : nil
            if let x = v { v = String(x.drop(while: { $0 == "v" })).trimmingCharacters(in: CharacterSet(charactersIn: ":")) }
            col.add(kind: .cargo, name: first, identifier: first, version: v)
        } else if title.hasPrefix("Ruby gems") {
            if words.count > 1, rest.hasPrefix("("), let close = rest.firstIndex(of: ")") {
                let v = String(rest[rest.index(after: rest.startIndex)..<close])
                    .split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) }
                col.add(kind: .gem, name: first, identifier: first, version: v)
            } else if let m = line.range(of: #"^(.+)-(\d[^-]*)$"#, options: .regularExpression) {
                let s = String(line[m])
                if let dash = s.lastIndex(of: "-") {
                    col.add(kind: .gem, name: String(s[..<dash]), identifier: String(s[..<dash]),
                            version: String(s[s.index(after: dash)...]))
                }
            } else {
                col.add(kind: .gem, name: first, identifier: first)
            }
        } else if title.hasSuffix(" extensions"), title != "Browser extensions",
                  section == "Editor and browser extensions" {
            guard line.contains(".") else { return }
            let host = String(title.dropLast(" extensions".count))
            var id = line, version: String?
            if let m = line.range(of: #"-\d.*$"#, options: .regularExpression) {
                id = String(line[..<m.lowerBound])
                version = String(line[m].dropFirst())
            }
            guard id.contains(".") else { return }
            col.add(kind: .editorExtension, name: id, identifier: id, host: host, version: version, replace: true)
        } else {
            col.add(kind: .reference, name: line, identifier: line, host: title)
        }
    }

    // MARK: Sidecars

    private static func readSidecars(in dir: URL, into col: inout Collector) {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
        for n in names {
            let url = dir.appendingPathComponent(n)
            if n.hasPrefix("Brewfile-") {
                guard let data = try? Data(contentsOf: url) else { continue }
                for raw in String(decoding: data, as: UTF8.self).components(separatedBy: .newlines) {
                    let line = raw.trimmingCharacters(in: .whitespaces)
                    if line.hasPrefix("#") || line.isEmpty { continue }
                    if let m = firstMatch(#"^(brew|cask|tap)\s+"([^"]+)""#, in: line) {
                        let name = m[2]
                        switch m[1] {
                        case "brew": col.add(kind: .brewFormula, name: name, identifier: name)
                        case "cask": col.add(kind: .brewCask, name: name, identifier: name)
                        default: col.add(kind: .brewTap, name: name, identifier: name)
                        }
                    } else if let m = firstMatch(#"^mas\s+"([^"]+)"\s*,\s*id:\s*(\d+)"#, in: line) {
                        col.add(kind: .masApp, name: m[1], identifier: m[1], hint: m[2])
                    }
                }
            } else if n == "macports-requested.txt" {
                guard let data = try? Data(contentsOf: url) else { continue }
                for raw in String(decoding: data, as: UTF8.self).components(separatedBy: .newlines) {
                    let name = raw.trimmingCharacters(in: .whitespaces)
                    if name.isEmpty || name.hasPrefix("#") { continue }
                    col.add(kind: .macPort, name: name, identifier: name)
                }
            }
        }
    }

    private static func firstMatch(_ pattern: String, in s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}
