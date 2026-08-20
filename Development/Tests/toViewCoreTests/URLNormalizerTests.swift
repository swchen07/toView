import XCTest
@testable import toViewCore

final class URLNormalizerTests: XCTestCase {
    func testCanonicalizesEquivalentHTTPURLPieces() throws {
        let normalized = try URLNormalizer.normalize(
            "  HTTPS://Example.COM.:443/path?q=One#section  "
        )

        XCTAssertEqual(normalized, "https://example.com/path?q=One")
    }

    func testAddsRootPathAndPreservesQueryOrdering() throws {
        XCTAssertEqual(
            try URLNormalizer.normalize("http://EXAMPLE.com:80?b=2&a=1"),
            "http://example.com/?b=2&a=1"
        )
    }

    func testRejectsRestrictedBrowserURLs() {
        XCTAssertThrowsError(try URLNormalizer.normalize("safari://settings")) {
            XCTAssertEqual(
                $0 as? URLNormalizationError,
                .unsupportedScheme("safari")
            )
        }
        XCTAssertThrowsError(try URLNormalizer.normalize("chrome://settings"))
        XCTAssertThrowsError(try URLNormalizer.normalize("about:blank"))
    }
}
