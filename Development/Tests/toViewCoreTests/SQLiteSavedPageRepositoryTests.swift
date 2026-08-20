import Foundation
import SQLite3
import XCTest
@testable import toViewCore

@MainActor
final class SQLiteSavedPageRepositoryTests: XCTestCase {
    func testDuplicateUpsertKeepsIdentityRefreshesAndRestores() async throws {
        try await withRepository { repository, _ in
            let firstDate = Date(timeIntervalSince1970: 1_700_000_000)
            let secondDate = firstDate.addingTimeInterval(60)
            let first = try await repository.save(
                SavedPageDraft(
                    url: "https://Example.com:443/article#intro",
                    title: "Original title",
                    faviconURL: "https://example.com/old.ico",
                    sourceBrowser: .safari
                ),
                at: firstDate
            )
            XCTAssertEqual(first.disposition, .inserted)

            let tag = try await repository.createTag(
                name: "Reference",
                at: firstDate
            )
            _ = try await repository.updateMetadata(
                pageID: first.page.id,
                note: "Keep this note",
                tagIDs: [tag.id]
            )

            let archived = try await repository.archive(
                id: first.page.id,
                at: firstDate.addingTimeInterval(30)
            )
            XCTAssertEqual(archived?.status, .archived)
            XCTAssertNotNil(archived?.archivedAt)

            let duplicate = try await repository.save(
                SavedPageDraft(
                    url: "https://example.com/article",
                    title: "Updated title",
                    sourceBrowser: .chrome
                ),
                at: secondDate
            )

            XCTAssertEqual(duplicate.disposition, .updatedExisting)
            XCTAssertTrue(duplicate.wasExisting)
            XCTAssertEqual(duplicate.page.id, first.page.id)
            XCTAssertEqual(duplicate.page.title, "Updated title")
            XCTAssertEqual(duplicate.page.savedAt, secondDate)
            XCTAssertEqual(duplicate.page.sourceBrowser, .chrome)
            XCTAssertEqual(duplicate.page.status, .pending)
            XCTAssertNil(duplicate.page.archivedAt)
            XCTAssertEqual(duplicate.page.note, "Keep this note")
            XCTAssertEqual(duplicate.page.tags, [tag])
            XCTAssertEqual(
                duplicate.page.faviconURL,
                "https://example.com/old.ico",
                "A missing refreshed favicon should retain the known one."
            )
            let pendingCount = try await repository.pendingCount()
            let totalCount = try await repository.count()
            XCTAssertEqual(pendingCount, 1)
            XCTAssertEqual(totalCount, 1)
        }
    }

    func testArchiveRestoreOpenedAndDeleteLifecycle() async throws {
        try await withRepository { repository, _ in
            let saved = try await repository.save(
                SavedPageDraft(
                    url: "https://example.com/lifecycle",
                    title: "Lifecycle",
                    sourceBrowser: .safari
                )
            ).page

            let archiveDate = Date(timeIntervalSince1970: 1_710_000_000)
            let archived = try await repository.archive(
                id: saved.id,
                at: archiveDate
            )
            XCTAssertEqual(archived?.status, .archived)
            XCTAssertEqual(archived?.archivedAt, archiveDate)
            let pendingCount = try await repository.pendingCount()
            XCTAssertEqual(pendingCount, 0)

            let restored = try await repository.restore(id: saved.id)
            XCTAssertEqual(restored?.status, .pending)
            XCTAssertNil(restored?.archivedAt)

            let openedDate = archiveDate.addingTimeInterval(10)
            let opened = try await repository.markOpened(
                id: saved.id,
                at: openedDate
            )
            XCTAssertEqual(opened?.lastOpenedAt, openedDate)
            XCTAssertEqual(opened?.status, .pending)

            let firstDelete = try await repository.delete(id: saved.id)
            let secondDelete = try await repository.delete(id: saved.id)
            let deletedPage = try await repository.page(id: saved.id)
            XCTAssertTrue(firstDelete)
            XCTAssertFalse(secondDelete)
            XCTAssertNil(deletedPage)
        }
    }

    func testSearchEscapesWildcardsAndFiltersStatus() async throws {
        try await withRepository { repository, _ in
            let first = try await repository.save(
                SavedPageDraft(
                    url: "https://example.com/swift_100",
                    title: "Swift 100% guide",
                    sourceBrowser: .safari
                ),
                at: Date(timeIntervalSince1970: 100)
            ).page
            _ = try await repository.save(
                SavedPageDraft(
                    url: "https://other.test/not-a-match",
                    title: "Other",
                    sourceBrowser: .safari
                ),
                at: Date(timeIntervalSince1970: 200)
            )
            _ = try await repository.archive(id: first.id)

            let percentMatch = try await repository.pages(search: "100%")
            XCTAssertEqual(percentMatch.map(\.id), [first.id])

            let underscoreMatch = try await repository.pages(search: "swift_100")
            XCTAssertEqual(underscoreMatch.map(\.id), [first.id])

            let pendingMatches = try await repository.pages(
                status: .pending,
                search: "Swift"
            )
            let archivedMatches = try await repository.pages(status: .archived)
            XCTAssertTrue(pendingMatches.isEmpty)
            XCTAssertEqual(archivedMatches.map(\.id), [first.id])
        }
    }

    func testDataPersistsAcrossRepositoryInstances() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.cleanup() }

        let id: UUID
        do {
            let firstRepository = try SQLiteSavedPageRepository(
                databaseURL: fixture.databaseURL
            )
            id = try await firstRepository.save(
                SavedPageDraft(
                    url: "https://example.com/persistent",
                    title: "Persistent page",
                    sourceBrowser: .safari
                ),
                at: Date(timeIntervalSince1970: 1_720_000_000)
            ).page.id
        }

        let reopenedRepository = try SQLiteSavedPageRepository(
            databaseURL: fixture.databaseURL
        )
        let reopened = try await reopenedRepository.page(id: id)
        XCTAssertEqual(reopened?.title, "Persistent page")
        XCTAssertEqual(reopened?.status, .pending)
    }

    func testVersion1MigrationPreservesPagesAndCreatesVersion2Schema() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.cleanup() }
        let pageID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        try createVersion1Database(at: fixture.databaseURL, pageID: pageID)

        let repository = try SQLiteSavedPageRepository(
            databaseURL: fixture.databaseURL
        )
        let migrated = try await repository.page(id: pageID)

        XCTAssertEqual(migrated?.url, "https://example.com/legacy")
        XCTAssertEqual(migrated?.title, "Legacy page")
        XCTAssertEqual(migrated?.faviconURL, "https://example.com/legacy.ico")
        XCTAssertEqual(migrated?.sourceBrowser, .safari)
        XCTAssertEqual(migrated?.status, .archived)
        XCTAssertEqual(
            migrated?.savedAt,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        XCTAssertEqual(
            migrated?.archivedAt,
            Date(timeIntervalSince1970: 1_700_000_100)
        )
        XCTAssertEqual(
            migrated?.lastOpenedAt,
            Date(timeIntervalSince1970: 1_700_000_050)
        )
        XCTAssertEqual(migrated?.note, "")
        XCTAssertEqual(migrated?.tags, [])
        XCTAssertEqual(try databaseUserVersion(at: fixture.databaseURL), 2)

        let tag = try await repository.createTag(name: "Migrated")
        let updated = try await repository.updateMetadata(
            pageID: pageID,
            note: "Added after migration",
            tagIDs: [tag.id]
        )
        XCTAssertEqual(updated?.note, "Added after migration")
        XCTAssertEqual(updated?.tags, [tag])

        let reopened = try SQLiteSavedPageRepository(
            databaseURL: fixture.databaseURL
        )
        let reopenedPage = try await reopened.page(id: pageID)
        XCTAssertEqual(reopenedPage, updated)
    }

    func testTagCRUDNormalizesDuplicatesAndKeepsStableOrdering() async throws {
        try await withRepository { repository, _ in
            let firstDate = Date(timeIntervalSince1970: 1_730_000_000)
            let duplicateDate = firstDate.addingTimeInterval(60)
            let swift = try await repository.createTag(
                name: "  Swift   Tips  ",
                at: firstDate
            )
            let duplicate = try await repository.createTag(
                name: "ＳＷＩＦＴ tips",
                at: duplicateDate
            )

            XCTAssertEqual(swift.name, "Swift Tips")
            XCTAssertEqual(duplicate, swift)
            XCTAssertEqual(duplicate.createdAt, firstDate)

            let alpha = try await repository.createTag(
                name: "Alpha",
                at: firstDate.addingTimeInterval(120)
            )
            let initialTags = try await repository.tags()
            XCTAssertEqual(initialTags.map(\.name), ["Alpha", "Swift Tips"])

            let renamed = try await repository.renameTag(
                id: alpha.id,
                name: "Beta"
            )
            XCTAssertEqual(renamed?.id, alpha.id)
            XCTAssertEqual(renamed?.name, "Beta")
            XCTAssertEqual(renamed?.createdAt, alpha.createdAt)
            let renamedTags = try await repository.tags()
            XCTAssertEqual(renamedTags.map(\.name), ["Beta", "Swift Tips"])

            do {
                _ = try await repository.renameTag(
                    id: alpha.id,
                    name: " swift tips "
                )
                XCTFail("Renaming to a normalized duplicate should fail.")
            } catch {
                XCTAssertEqual(
                    error as? SavedPageRepositoryError,
                    .tagNameAlreadyExists("Swift Tips")
                )
            }

            let missing = try await repository.renameTag(
                id: UUID(),
                name: "Missing"
            )
            XCTAssertNil(missing)
            let firstDelete = try await repository.deleteTag(id: alpha.id)
            let secondDelete = try await repository.deleteTag(id: alpha.id)
            XCTAssertTrue(firstDelete)
            XCTAssertFalse(secondDelete)

            do {
                _ = try await repository.createTag(name: "  \n  ")
                XCTFail("An empty normalized tag name should fail.")
            } catch {
                XCTAssertEqual(
                    error as? SavedPageRepositoryError,
                    .invalidTagName
                )
            }
        }
    }

    func testMetadataReplacementTagLoadingCascadeAndExpandedSearch() async throws {
        try await withRepository { repository, _ in
            let page = try await repository.save(
                SavedPageDraft(
                    url: "https://example.com/metadata",
                    title: "Ordinary title",
                    sourceBrowser: .safari
                )
            ).page
            _ = try await repository.save(
                SavedPageDraft(
                    url: "https://example.com/unrelated",
                    title: "Unrelated",
                    sourceBrowser: .safari
                )
            )
            let zeta = try await repository.createTag(name: "Zeta Research")
            let alpha = try await repository.createTag(name: "alpha")

            let updated = try await repository.updateMetadata(
                pageID: page.id,
                note: "A private reading phrase",
                tagIDs: [zeta.id, alpha.id]
            )
            XCTAssertEqual(updated?.note, "A private reading phrase")
            XCTAssertEqual(updated?.tags.map(\.name), ["alpha", "Zeta Research"])

            let noteMatches = try await repository.pages(search: "private reading")
            let tagMatches = try await repository.pages(search: "Zeta Research")
            XCTAssertEqual(noteMatches.map(\.id), [page.id])
            XCTAssertEqual(tagMatches.map(\.id), [page.id])

            let replaced = try await repository.updateMetadata(
                pageID: page.id,
                note: "Replacement note",
                tagIDs: [alpha.id]
            )
            XCTAssertEqual(replaced?.tags, [alpha])
            let removedTagMatches = try await repository.pages(
                search: "Zeta Research"
            )
            let replacementMatches = try await repository.pages(
                search: "Replacement note"
            )
            XCTAssertTrue(removedTagMatches.isEmpty)
            XCTAssertEqual(replacementMatches.map(\.id), [page.id])

            let deleted = try await repository.deleteTag(id: alpha.id)
            let pageAfterTagDelete = try await repository.page(id: page.id)
            XCTAssertTrue(deleted)
            XCTAssertEqual(pageAfterTagDelete?.tags, [])

            let missing = try await repository.updateMetadata(
                pageID: UUID(),
                note: "Missing",
                tagIDs: []
            )
            XCTAssertNil(missing)
        }
    }
}

@MainActor
private func withRepository(
    _ operation: (SQLiteSavedPageRepository, DatabaseFixture) async throws -> Void
) async throws {
    let fixture = try DatabaseFixture()
    defer { fixture.cleanup() }
    let repository = try SQLiteSavedPageRepository(
        databaseURL: fixture.databaseURL
    )
    try await operation(repository, fixture)
}

private struct DatabaseFixture {
    let directoryURL: URL
    let databaseURL: URL

    init() throws {
        directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("toViewCoreTests-\(UUID().uuidString)")
        databaseURL = directoryURL.appendingPathComponent("library.sqlite3")
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: directoryURL)
    }
}

private func createVersion1Database(at url: URL, pageID: UUID) throws {
    var database: OpaquePointer?
    let openResult = sqlite3_open(url.path, &database)
    guard openResult == SQLITE_OK, let database else {
        throw sqliteTestError(code: openResult, database: database)
    }
    defer { sqlite3_close(database) }

    let sql = """
    CREATE TABLE saved_pages (
        id TEXT PRIMARY KEY NOT NULL,
        url TEXT NOT NULL,
        normalized_url TEXT NOT NULL UNIQUE,
        title TEXT NOT NULL,
        favicon_url TEXT,
        saved_at REAL NOT NULL,
        source_browser TEXT NOT NULL
            CHECK (source_browser IN ('safari', 'chrome')),
        status TEXT NOT NULL
            CHECK (status IN ('pending', 'archived')),
        archived_at REAL,
        last_opened_at REAL
    );
    CREATE INDEX saved_pages_status_saved_at
        ON saved_pages(status, saved_at DESC);
    INSERT INTO saved_pages (
        id, url, normalized_url, title, favicon_url, saved_at,
        source_browser, status, archived_at, last_opened_at
    ) VALUES (
        '\(pageID.uuidString)',
        'https://example.com/legacy',
        'https://example.com/legacy',
        'Legacy page',
        'https://example.com/legacy.ico',
        1700000000,
        'safari',
        'archived',
        1700000100,
        1700000050
    );
    PRAGMA user_version = 1;
    """
    let result = sqlite3_exec(database, sql, nil, nil, nil)
    guard result == SQLITE_OK else {
        throw sqliteTestError(code: result, database: database)
    }
}

private func databaseUserVersion(at url: URL) throws -> Int {
    var database: OpaquePointer?
    let openResult = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil)
    guard openResult == SQLITE_OK, let database else {
        throw sqliteTestError(code: openResult, database: database)
    }
    defer { sqlite3_close(database) }

    var statement: OpaquePointer?
    let prepareResult = sqlite3_prepare_v2(
        database,
        "PRAGMA user_version",
        -1,
        &statement,
        nil
    )
    guard prepareResult == SQLITE_OK, let statement else {
        throw sqliteTestError(code: prepareResult, database: database)
    }
    defer { sqlite3_finalize(statement) }
    guard sqlite3_step(statement) == SQLITE_ROW else {
        throw sqliteTestError(code: sqlite3_errcode(database), database: database)
    }
    return Int(sqlite3_column_int64(statement, 0))
}

private func sqliteTestError(
    code: Int32,
    database: OpaquePointer?
) -> NSError {
    let message = database.map { String(cString: sqlite3_errmsg($0)) }
        ?? "SQLite test setup failed."
    return NSError(
        domain: "toViewCoreTests.SQLite",
        code: Int(code),
        userInfo: [NSLocalizedDescriptionKey: message]
    )
}
