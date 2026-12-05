import XCTest
@testable import MigratorCore

final class UpdateCheckTests: XCTestCase {
    func testVersionParsingAndOrder() {
        XCTAssertEqual(AppVersion("v1.1.0"), AppVersion("1.1"))
        XCTAssertLessThan(AppVersion("1.1")!, AppVersion("1.2")!)
        XCTAssertLessThan(AppVersion("1.9")!, AppVersion("1.10")!)
        XCTAssertLessThan(AppVersion("1.1")!, AppVersion("v1.1.1")!)
        XCTAssertGreaterThan(AppVersion("2.0")!, AppVersion("1.99.9")!)
        XCTAssertEqual(AppVersion("1.2.0-beta1"), AppVersion("1.2"))
        XCTAssertNil(AppVersion("latest"))
        XCTAssertNil(AppVersion(""))
        XCTAssertEqual(AppVersion("v1.2.0")!.description, "1.2")
        XCTAssertEqual(AppVersion("1.2.3")!.description, "1.2.3")
    }

    private let json = """
    {"tag_name":"v1.2.0","name":"Software Migrator 1.2","body":"**New:** things",
     "html_url":"https://github.com/kiischti/mac-software-migrator/releases/tag/v1.2.0",
     "draft":false,"prerelease":false,
     "assets":[{"name":"mac-inventory.command","size":23914,
                "browser_download_url":"https://example.com/mac-inventory.command"},
               {"name":"Software-Migrator.zip","size":2340236,
                "browser_download_url":"https://example.com/Software-Migrator.zip"}]}
    """

    func testDecodeRelease() throws {
        let r = try JSONDecoder().decode(ReleaseInfo.self, from: Data(json.utf8))
        XCTAssertEqual(r.version, AppVersion("1.2"))
        XCTAssertEqual(r.appAsset?.name, "Software-Migrator.zip")
        XCTAssertEqual(r.appAsset?.size, 2340236)
    }

    func testNewer() throws {
        let r = try JSONDecoder().decode(ReleaseInfo.self, from: Data(json.utf8))
        XCTAssertTrue(UpdateCheck.newer(r, than: "1.1"))
        XCTAssertFalse(UpdateCheck.newer(r, than: "1.2"))
        XCTAssertFalse(UpdateCheck.newer(r, than: "1.3"))
        XCTAssertFalse(UpdateCheck.newer(r, than: "1.1", skipping: "1.2"))
        XCTAssertTrue(UpdateCheck.newer(r, than: "1.1", skipping: "1.1.5"))
        let pre = ReleaseInfo(tagName: "v9.0", htmlURL: r.htmlURL, prerelease: true)
        XCTAssertFalse(UpdateCheck.newer(pre, than: "1.1"))
    }

    func testNoZipAsset() {
        let r = ReleaseInfo(tagName: "v2.0", htmlURL: URL(string: "https://example.com")!)
        XCTAssertNil(r.appAsset)
    }

    /// Live check against GitHub; skipped offline.
    func testFetchLatestLive() async throws {
        guard ProcessInfo.processInfo.environment["MIGRATOR_LIVE"] != nil else { throw XCTSkip("set MIGRATOR_LIVE=1") }
        let r = try await UpdateCheck.fetchLatest()
        XCTAssertNotNil(r.version)
        XCTAssertNotNil(r.appAsset)
    }
}
