import Foundation
import XCTest
@testable import toViewCore

final class SavedPageCodableTests: XCTestCase {
    func testLegacyPayloadDefaultsMissingNoteAndTags() throws {
        let json = """
        {
          "id": "20000000-0000-0000-0000-000000000001",
          "url": "https://example.com/legacy-json",
          "normalizedURL": "https://example.com/legacy-json",
          "title": "Legacy JSON",
          "savedAt": "2024-01-01T00:00:00Z",
          "sourceBrowser": "safari",
          "status": "pending"
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let page = try decoder.decode(SavedPage.self, from: Data(json.utf8))

        XCTAssertEqual(page.note, "")
        XCTAssertEqual(page.tags, [])
        XCTAssertNil(page.faviconURL)
        XCTAssertNil(page.archivedAt)
        XCTAssertNil(page.lastOpenedAt)
    }
}
