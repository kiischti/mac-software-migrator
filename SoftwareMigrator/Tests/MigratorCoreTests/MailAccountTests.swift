import XCTest
@testable import MigratorCore

final class MailAccountTests: XCTestCase {
    /// The "Email accounts" section exactly as mac-inventory.command writes it.
    private func report(machine: String, rows: String) -> String {
        """
        # Software inventory — \(machine)

        Generated 2026-12-05 15:00 on macOS 15.1 by `mac-inventory`.

        ## Email accounts

        | App | Account | Name | Address | Type | Incoming | Outgoing |
        |---|---|---|---|---|---|---|
        \(rows)

        _Passwords are not included._
        """
    }

    private let rows = """
    | Apple Mail | Example Mail | Ann Example | ann@example.net | IMAP | imap.example.net:993 · SSL · ann | smtp.example.net:587 · ann@example.net |
    | Apple Mail | Google | — | ann@gmail.com | Google | imap.gmail.com · ann@gmail.com | — |
    | Thunderbird | Work | Jane \\| Doe | jane@example.org | IMAP | imap.example.org:993 · SSL · jane | smtp.example.org:587 · STARTTLS · jane |
    | Vivaldi | — | Bob B | bob@fastmail.com | POP | pop.fastmail.com · no encryption | smtp.fastmail.com:465 · SSL |
    """

    private func parse(_ machine: String = "Mercury") -> Inventory {
        InventoryParser.parse(markdown: report(machine: machine, rows: rows), machineFallback: "x",
                              sourceURL: URL(fileURLWithPath: "/tmp/inventory.md"), sidecarDirectory: nil)
    }

    func testServerCellRoundTrip() {
        let s = MailServer(host: "imap.example.net", port: 993, security: .ssl, username: "ann")
        XCTAssertEqual(s.cellText, "imap.example.net:993 · SSL · ann")
        XCTAssertEqual(MailServer(cell: s.cellText), s)
        XCTAssertEqual(MailServer(cell: "smtp.x.org · no encryption"), MailServer(host: "smtp.x.org", security: MailServer.Security.none))
        XCTAssertNil(MailServer(cell: "—"))
        XCTAssertNil(MailServer(cell: ""))
    }

    func testParsesEmailTable() throws {
        let inv = parse()
        XCTAssertEqual(inv.count(.mailAccount), 4)
        let ann = try XCTUnwrap(inv.item(.mailAccount, "ann@example.net", host: "Apple Mail"))
        XCTAssertEqual(ann.category, .email)
        XCTAssertEqual(ann.name, "Example Mail")
        let m = try XCTUnwrap(ann.mail)
        XCTAssertEqual(m.type, .imap)
        XCTAssertEqual(m.fullName, "Ann Example")
        XCTAssertEqual(m.incoming, MailServer(host: "imap.example.net", port: 993, security: .ssl, username: "ann"))
        XCTAssertEqual(m.outgoing, MailServer(host: "smtp.example.net", port: 587, username: "ann@example.net"))
        XCTAssertTrue(m.fitsInProfile)

        let google = try XCTUnwrap(inv.item(.mailAccount, "ann@gmail.com", host: "Apple Mail")?.mail)
        XCTAssertEqual(google.type, .google)
        XCTAssertNil(google.outgoing)
        XCTAssertFalse(google.fitsInProfile)
        XCTAssertEqual(google.profileProblem, "signs in with Google")

        let jane = try XCTUnwrap(inv.item(.mailAccount, "jane@example.org", host: "Thunderbird")?.mail)
        XCTAssertEqual(jane.fullName, "Jane | Doe")                // escaped pipe survives
        XCTAssertEqual(jane.outgoing?.security, .starttls)

        let bob = try XCTUnwrap(inv.item(.mailAccount, "bob@fastmail.com", host: "Vivaldi")?.mail)
        XCTAssertNil(bob.label)
        XCTAssertEqual(bob.type, .pop)
        XCTAssertEqual(bob.incoming?.security, MailServer.Security.none)
    }

    func testSameAddressInTwoAppsStaysSeparateAndMergesAcrossMacs() throws {
        let merged = Merger.merge([parse("Mercury"), parse("Venus")])
        let mail = merged.filter { $0.kind == .mailAccount }
        XCTAssertEqual(mail.count, 4)
        XCTAssertTrue(mail.allSatisfy { Set($0.sightings.map(\.machine)) == ["Mercury", "Venus"] && $0.mail != nil })
        XCTAssertNotEqual(InventoryItem.makeKey(kind: .mailAccount, identifier: "a@b.c", host: "Apple Mail"),
                          InventoryItem.makeKey(kind: .mailAccount, identifier: "a@b.c", host: "Thunderbird"))
    }

    func testProfileHoldsOnlyFittingAccountsAndNoPasswords() throws {
        let accounts = parse().items.compactMap(\.mail)
        var n = 0
        let data = try MailProfile.make(accounts, title: "Email accounts from Mercury") {
            n += 1
            return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
        }

        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["PayloadType"] as? String, "Configuration")
        XCTAssertEqual(plist["PayloadScope"] as? String, "User")
        XCTAssertEqual(plist["PayloadDisplayName"] as? String, "Email accounts from Mercury")
        let payloads = try XCTUnwrap(plist["PayloadContent"] as? [[String: Any]])
        XCTAssertEqual(payloads.count, 3)                          // the Google account is left out
        XCTAssertEqual(Set(payloads.compactMap { $0["PayloadUUID"] as? String }).count, 3)
        for p in payloads {                                        // macOS asks for passwords at install
            XCTAssertNil(p["IncomingPassword"])
            XCTAssertNil(p["OutgoingPassword"])
            XCTAssertTrue(p.values.allSatisfy { !($0 is String) || !(($0 as! String).contains("NEVER")) })
        }

        let ann = try XCTUnwrap(payloads.first { $0["EmailAddress"] as? String == "ann@example.net" })
        XCTAssertEqual(ann["PayloadType"] as? String, "com.apple.mail.managed")
        XCTAssertEqual(ann["EmailAccountType"] as? String, "EmailTypeIMAP")
        XCTAssertEqual(ann["EmailAccountName"] as? String, "Ann Example")
        XCTAssertEqual(ann["IncomingMailServerHostName"] as? String, "imap.example.net")
        XCTAssertEqual(ann["IncomingMailServerPortNumber"] as? Int, 993)
        XCTAssertEqual(ann["IncomingMailServerUseSSL"] as? Bool, true)
        XCTAssertEqual(ann["IncomingMailServerUsername"] as? String, "ann")
        XCTAssertEqual(ann["OutgoingMailServerUsername"] as? String, "ann@example.net")
        XCTAssertEqual(ann["OutgoingPasswordSameAsIncomingPassword"] as? Bool, false)

        let bob = try XCTUnwrap(payloads.first { $0["EmailAddress"] as? String == "bob@fastmail.com" })
        XCTAssertEqual(bob["EmailAccountType"] as? String, "EmailTypePOP")
        XCTAssertEqual(bob["IncomingMailServerPortNumber"] as? Int, 110)   // default for POP without SSL
        XCTAssertEqual(bob["IncomingMailServerUseSSL"] as? Bool, false)
        XCTAssertEqual(bob["IncomingMailServerUsername"] as? String, "bob@fastmail.com")  // falls back to the address
        XCTAssertEqual(bob["OutgoingPasswordSameAsIncomingPassword"] as? Bool, true)
        XCTAssertEqual(bob["EmailAccountDescription"] as? String, "bob@fastmail.com")
    }

    func testSavedListKeepsMailSettings() throws {
        let inv = parse()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mail-\(UUID().uuidString).json")
        try ListFile(generator: "test", machines: ["Mercury"], items: inv.items).encoded().write(to: url)
        let back = try InventoryParser.parseAll(url: url)
        XCTAssertEqual(back.first?.items.compactMap(\.mail), inv.items.compactMap(\.mail))
    }

    func testProviderHosts() {
        XCTAssertEqual(MailAccountType.provider(forHost: "imap.gmail.com"), .google)
        XCTAssertEqual(MailAccountType.provider(forHost: "outlook.office365.com"), .microsoft)
        XCTAssertEqual(MailAccountType.provider(forHost: "imap.mail.me.com"), .icloud)
        XCTAssertNil(MailAccountType.provider(forHost: "mail.example.org"))
        XCTAssertEqual(MailAccountType(label: "STARTTLS"), .other)
        XCTAssertEqual(MailAccountType(label: "Exchange"), .exchange)
    }
}
