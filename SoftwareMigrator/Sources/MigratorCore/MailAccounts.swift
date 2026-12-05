import Foundation

/// One mail server (incoming or outgoing) as the scanner found it. Passwords are never read or stored.
public struct MailServer: Codable, Hashable, Sendable {
    public enum Security: String, Codable, Sendable { case ssl, starttls, none }

    public var host: String
    public var port: Int?
    public var security: Security?
    public var username: String?

    public init(host: String, port: Int? = nil, security: Security? = nil, username: String? = nil) {
        self.host = host
        self.port = port
        self.security = security
        self.username = username
    }

    /// "imap.example.com:993 · SSL · bob" — the cell format used in inventory.md.
    public var cellText: String {
        var parts = [port.map { "\(host):\($0)" } ?? host]
        if let s = security { parts.append(s.label) }
        if let u = username, !u.isEmpty { parts.append(u) }
        return parts.joined(separator: " · ")
    }

    public init?(cell: String) {
        let c = cell.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty, c != "—", c != "-" else { return nil }
        let parts = c.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }
        var hostPart = parts[0]
        var port: Int?
        if let colon = hostPart.lastIndex(of: ":"), let p = Int(hostPart[hostPart.index(after: colon)...]) {
            port = p
            hostPart = String(hostPart[..<colon])
        }
        guard !hostPart.isEmpty else { return nil }
        var security: Security?
        var user: String?
        for p in parts.dropFirst() {
            if let s = Security(label: p) { security = s } else if !p.isEmpty { user = p }
        }
        self.init(host: hostPart, port: port, security: security, username: user)
    }
}

extension MailServer.Security {
    public var label: String {
        switch self {
        case .ssl: return "SSL"
        case .starttls: return "STARTTLS"
        case .none: return "no encryption"
        }
    }

    init?(label: String) {
        switch label.lowercased() {
        case "ssl", "tls", "ssl/tls": self = .ssl
        case "starttls": self = .starttls
        case "no encryption", "none", "plain": self = .none
        default: return nil
        }
    }
}

/// What kind of account it is, which decides how it can be set up on the new Mac.
public enum MailAccountType: String, Codable, CaseIterable, Sendable {
    case imap, pop, exchange, google, icloud, microsoft, yahoo, aol, other

    public var label: String {
        switch self {
        case .imap: return "IMAP"
        case .pop: return "POP"
        case .exchange: return "Exchange"
        case .google: return "Google"
        case .icloud: return "iCloud"
        case .microsoft: return "Microsoft"
        case .yahoo: return "Yahoo"
        case .aol: return "AOL"
        case .other: return "Other"
        }
    }

    public init(label: String) {
        let l = label.trimmingCharacters(in: .whitespaces).lowercased()
        self = MailAccountType.allCases.first { $0.label.lowercased() == l || $0.rawValue == l } ?? .other
    }

    /// Big providers sign in through their own web page, so a plain IMAP set-up would need an app password.
    /// Returns nil when the host belongs to no known provider.
    public static func provider(forHost host: String) -> MailAccountType? {
        let h = host.lowercased()
        if h.hasSuffix("gmail.com") || h.hasSuffix("googlemail.com") || h.hasSuffix("google.com") { return .google }
        if h.hasSuffix("mail.me.com") || h.hasSuffix("icloud.com") { return .icloud }
        if h.hasSuffix("office365.com") || h.hasSuffix("outlook.com") || h.hasSuffix("hotmail.com")
            || h.hasSuffix("live.com") { return .microsoft }
        if h.hasSuffix("yahoo.com") { return .yahoo }
        if h.hasSuffix("aol.com") { return .aol }
        return nil
    }
}

/// A mail account found on an old Mac: enough to set it up again, never the password.
public struct MailAccount: Codable, Hashable, Sendable {
    /// The app the account was found in: "Apple Mail", "Outlook", "Thunderbird", "Vivaldi".
    public var app: String
    public var type: MailAccountType
    /// The account's name in the app ("Work", "Gmail").
    public var label: String?
    /// The sender name ("Jane Appleseed").
    public var fullName: String?
    public var email: String?
    public var incoming: MailServer?
    public var outgoing: MailServer?

    public init(app: String, type: MailAccountType, label: String? = nil, fullName: String? = nil,
                email: String? = nil, incoming: MailServer? = nil, outgoing: MailServer? = nil) {
        self.app = app
        self.type = type
        self.label = label
        self.fullName = fullName
        self.email = email
        self.incoming = incoming
        self.outgoing = outgoing
    }

    /// IMAP and POP accounts with both servers known can go in a configuration profile.
    public var fitsInProfile: Bool {
        (type == .imap || type == .pop) && incoming != nil && outgoing != nil && !(email ?? "").isEmpty
    }

    /// What is missing for a profile, in words ("no outgoing server"), or nil when it fits.
    public var profileProblem: String? {
        switch type {
        case .imap, .pop: break
        case .other: return "unknown account type"
        default: return "signs in with \(type.label)"
        }
        if (email ?? "").isEmpty { return "no email address" }
        if incoming == nil { return "no incoming server" }
        if outgoing == nil { return "no outgoing server" }
        return nil
    }

    public var displayName: String {
        if let l = label, !l.isEmpty { return l }
        return email ?? "Mail account"
    }

    /// The settings as text, for setting the account up by hand.
    public var settingsText: String {
        var lines = ["\(displayName) (\(app), \(type.label))"]
        if let e = email { lines.append("Email address: \(e)") }
        if let n = fullName, !n.isEmpty { lines.append("Name: \(n)") }
        func server(_ title: String, _ s: MailServer?) {
            guard let s else { return }
            var l = "\(title): \(s.host)"
            if let p = s.port { l += ", port \(p)" }
            if let sec = s.security { l += ", \(sec.label)" }
            if let u = s.username, !u.isEmpty { l += ", user name \(u)" }
            lines.append(l)
        }
        server("Incoming server (\(type == .pop ? "POP" : "IMAP"))", incoming)
        server("Outgoing server (SMTP)", outgoing)
        return lines.joined(separator: "\n")
    }
}

/// Builds an Apple configuration profile (.mobileconfig) that adds IMAP and POP accounts to Mail.
/// Passwords are left out on purpose: macOS asks for each one while the profile is installed.
public enum MailProfile {
    public static let identifierBase = "io.github.kiischti.softwaremigrator.mail"

    public static func make(_ accounts: [MailAccount], title: String = "Email accounts",
                            uuid: () -> UUID = UUID.init) throws -> Data {
        let usable = accounts.filter(\.fitsInProfile)
        var payloads: [[String: Any]] = []
        for (i, a) in usable.enumerated() {
            guard let inc = a.incoming, let out = a.outgoing, let email = a.email else { continue }
            let pop = a.type == .pop
            let inUser = nonEmpty(inc.username) ?? email
            let outUser = nonEmpty(out.username) ?? inUser
            let inSSL = inc.security.map { $0 != .none } ?? true
            let outSSL = out.security.map { $0 != .none } ?? true
            var p: [String: Any] = [
                "PayloadType": "com.apple.mail.managed",
                "PayloadVersion": 1,
                "PayloadIdentifier": "\(identifierBase).account\(i + 1)",
                "PayloadUUID": uuid().uuidString,
                "PayloadDisplayName": a.displayName,
                "EmailAccountDescription": a.displayName,
                "EmailAccountType": pop ? "EmailTypePOP" : "EmailTypeIMAP",
                "EmailAddress": email,
                "IncomingMailServerAuthentication": "EmailAuthPassword",
                "IncomingMailServerHostName": inc.host,
                "IncomingMailServerPortNumber": inc.port ?? defaultIncomingPort(pop: pop, ssl: inSSL),
                "IncomingMailServerUseSSL": inSSL,
                "IncomingMailServerUsername": inUser,
                "OutgoingMailServerAuthentication": "EmailAuthPassword",
                "OutgoingMailServerHostName": out.host,
                "OutgoingMailServerPortNumber": out.port ?? 587,
                "OutgoingMailServerUseSSL": outSSL,
                "OutgoingMailServerUsername": outUser,
                "OutgoingPasswordSameAsIncomingPassword": outUser == inUser,
            ]
            if let n = nonEmpty(a.fullName) { p["EmailAccountName"] = n }
            payloads.append(p)
        }
        let profile: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadVersion": 1,
            "PayloadIdentifier": "\(identifierBase).profile",
            "PayloadUUID": uuid().uuidString,
            "PayloadDisplayName": title,
            "PayloadDescription": "Adds \(usable.count) email account\(usable.count == 1 ? "" : "s") to Mail. "
                + "You are asked for each account's password while the profile is installed. "
                + "Made by Software Migrator.",
            "PayloadOrganization": "Software Migrator",
            "PayloadScope": "User",
            "PayloadRemovalDisallowed": false,
            "PayloadContent": payloads,
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }

    static func defaultIncomingPort(pop: Bool, ssl: Bool) -> Int {
        pop ? (ssl ? 995 : 110) : (ssl ? 993 : 143)
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        return s
    }
}
