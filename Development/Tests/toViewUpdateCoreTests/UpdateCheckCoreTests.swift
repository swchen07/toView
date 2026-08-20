import Foundation
import XCTest
@testable import toViewUpdateCore

final class UpdateCheckCoreTests: XCTestCase {
    func testVersionParserAcceptsGitHubTagPrefixesAndSuffixes() throws {
        XCTAssertEqual(try XCTUnwrap(ReleaseVersion("v1.2.3-preview")).description, "1.2.3")
        XCTAssertEqual(try XCTUnwrap(ReleaseVersion("V2.0+build.9")).description, "2.0")
        XCTAssertEqual(
            try XCTUnwrap(ReleaseVersion("v1.2.3-preview")),
            try XCTUnwrap(ReleaseVersion("1.2.3"))
        )
    }

    func testVersionComparisonUsesNumericComponents() throws {
        XCTAssertLessThan(
            try XCTUnwrap(ReleaseVersion("1.9.9")),
            try XCTUnwrap(ReleaseVersion("1.10.0"))
        )
        XCTAssertEqual(
            try XCTUnwrap(ReleaseVersion("1.2")),
            try XCTUnwrap(ReleaseVersion("1.2.0"))
        )
    }

    func testVersionParserRejectsMalformedTags() {
        XCTAssertNil(ReleaseVersion("release-1.2.3"))
        XCTAssertNil(ReleaseVersion("v1..3"))
        XCTAssertNil(ReleaseVersion(""))
    }

    func testReleaseMetadataDecodesAndValidatesExpectedGitHubPage() throws {
        let payload = #"""
        {
          "tag_name": "v1.2.0",
          "name": "toView 1.2.0",
          "html_url": "https://github.com/swchen07/toView/releases/tag/v1.2.0",
          "draft": false,
          "prerelease": false
        }
        """#.data(using: .utf8)!

        let release = try JSONDecoder().decode(GitHubReleaseMetadata.self, from: payload)

        XCTAssertEqual(release.tagName, "v1.2.0")
        XCTAssertTrue(release.hasTrustedReleasePage(owner: "swchen07", repository: "toView"))
    }

    func testReleaseMetadataRejectsUnexpectedDownloadHost() throws {
        let payload = #"""
        {
          "tag_name": "v9.9.9",
          "name": null,
          "html_url": "https://example.com/fake-release",
          "draft": false,
          "prerelease": false
        }
        """#.data(using: .utf8)!

        let release = try JSONDecoder().decode(GitHubReleaseMetadata.self, from: payload)

        XCTAssertFalse(release.hasTrustedReleasePage(owner: "swchen07", repository: "toView"))
    }

    func testReleaseMetadataRejectsDirectAssetDownloadPath() throws {
        let payload = #"""
        {
          "tag_name": "v9.9.9",
          "name": "Unexpected download",
          "html_url": "https://github.com/swchen07/toView/releases/download/v9.9.9/toView.zip",
          "draft": false,
          "prerelease": false
        }
        """#.data(using: .utf8)!

        let release = try JSONDecoder().decode(GitHubReleaseMetadata.self, from: payload)

        XCTAssertFalse(release.hasTrustedReleasePage(owner: "swchen07", repository: "toView"))
    }
}
