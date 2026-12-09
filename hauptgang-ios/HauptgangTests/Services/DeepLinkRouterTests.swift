@testable import Hauptgang
import XCTest

final class DeepLinkRouterTests: XCTestCase {
    func testExtractInvitationToken() throws {
        let cases: [(String, String?)] = [
            (
                "https://cook.hauptgang.app/invite/a1b2c3d4-e5f6-7890-abcd-ef1234567890",
                "a1b2c3d4-e5f6-7890-abcd-ef1234567890"
            ),
            ("https://app.getmaincourse.com/invite/abc123", "abc123"),
            ("https://cook.hauptgang.app/invite/abc123", "abc123"),
            ("http://cook.hauptgang.app/invite/abc123", "abc123"),
            ("hauptgang://invite/abc123", "abc123"),
            ("https://app.getmaincourse.com/recipes/abc123", nil),
            ("https://evil.com/invite/abc123", nil),
            ("https://cook.hauptgang.app/recipes/abc123", nil),
            ("https://cook.hauptgang.app/invite/", nil),
            ("https://cook.hauptgang.app/invite/abc123/extra", nil),
            ("hauptgang://recipes/abc123", nil),
            ("ftp://cook.hauptgang.app/invite/abc123", nil),
            ("https://cook.hauptgang.app/", nil)
        ]

        for (rawURL, expected) in cases {
            let url = try XCTUnwrap(URL(string: rawURL))
            XCTAssertEqual(DeepLinkRouter.extractInvitationToken(from: url), expected, rawURL)
        }
    }

    @MainActor
    func testHandle_setsAndClearsPendingToken() throws {
        let router = DeepLinkRouter()

        try router.handle(XCTUnwrap(URL(string: "https://example.com/something")))
        XCTAssertNil(router.pendingInvitationToken)

        try router.handle(XCTUnwrap(URL(string: "https://cook.hauptgang.app/invite/test-token")))
        XCTAssertEqual(router.pendingInvitationToken, "test-token")

        router.clearPendingInvitation()
        XCTAssertNil(router.pendingInvitationToken)
    }

    @MainActor
    func testStoreAndConsumeToken() {
        let router = DeepLinkRouter()
        UserDefaults.standard.removeObject(forKey: "pendingInvitationToken")
        XCTAssertNil(router.consumeStoredToken())

        router.storePendingToken("stored-token")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "pendingInvitationToken"), "stored-token")

        XCTAssertEqual(router.consumeStoredToken(), "stored-token")
        XCTAssertNil(UserDefaults.standard.string(forKey: "pendingInvitationToken"))
    }
}
