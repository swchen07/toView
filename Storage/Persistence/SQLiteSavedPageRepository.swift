import Foundation
import SQLite3

public enum SavedPageRepositoryError: Error, Equatable, LocalizedError, Sendable {
    case sqlite(code: Int32, message: String)
    case invalidDatabaseURL
    case corruptRow(String)
    case invalidLimit(Int)
    case invalidTagName
    case tagNameAlreadyExists(String)
    case unsupportedDatabaseVersion(Int)

    public var errorDescription: String? {
        switch self {
        case let .sqlite(code, message):
            return "SQLite error \(code): \(message)"
        case .invalidDatabaseURL:
            return "The database URL must be a local file URL."
        case let .corruptRow(reason):
            return "A saved page could not be decoded: \(reason)"
        case let .invalidLimit(limit):
            return "The page limit cannot be negative: \(limit)"
        case .invalidTagName:
            return "A tag name cannot be empty."
        case let .tagNameAlreadyExists(name):
            return "A tag named \(name) already exists."
        case let .unsupportedDatabaseVersion(version):
            return "The database schema version \(version) is newer than this app supports."
        }
    }
}

/// Actor-isolated SQLite storage for the macOS app and its native bridge.
///
/// Each operation uses a short-lived SQLite connection. That keeps the actor
/// fully Sendable under Swift 6 strict concurrency while WAL mode and a busy
/// timeout allow another process to use the database safely.
public actor SQLiteSavedPageRepository {
    public let databaseURL: URL

    public init(databaseURL: URL) throws {
        guard databaseURL.isFileURL else {
            throw SavedPageRepositoryError.invalidDatabaseURL
        }

        self.databaseURL = databaseURL.standardizedFileURL
        try Self.prepareParentDirectory(for: self.databaseURL)
        let database = try SQLiteDatabase(path: self.databaseURL.path)
        try Self.configure(database)
        try Self.migrate(database)
    }

    public static func defaultDatabaseURL(
        fileManager: FileManager = .default
    ) throws -> URL {
        let applicationSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return applicationSupport
            .appendingPathComponent("toView", isDirectory: true)
            .appendingPathComponent("toView.sqlite3", isDirectory: false)
    }

    public func save(
        _ draft: SavedPageDraft,
        at savedAt: Date = .now
    ) throws -> SaveResult {
        try upsert(draft, at: savedAt)
    }

    public func upsert(
        _ draft: SavedPageDraft,
        at savedAt: Date = .now
    ) throws -> SaveResult {
        let normalizedURL = try URLNormalizer.normalize(draft.url)
        let cleanURL = draft.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = normalizedTitle(draft.title, fallbackURL: cleanURL)
        let cleanFaviconURL = normalizedOptionalText(draft.faviconURL)

        return try withDatabase { database in
            try database.inTransaction {
                let existingID = try Self.existingID(
                    for: normalizedURL,
                    database: database
                )
                let id = existingID ?? UUID()

                let statement = try database.prepare(
                    """
                    INSERT INTO saved_pages (
                        id, url, normalized_url, title, favicon_url, saved_at,
                        source_browser, status, archived_at, last_opened_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, 'pending', NULL, NULL)
                    ON CONFLICT(normalized_url) DO UPDATE SET
                        url = excluded.url,
                        title = excluded.title,
                        favicon_url = COALESCE(
                            excluded.favicon_url,
                            saved_pages.favicon_url
                        ),
                        saved_at = excluded.saved_at,
                        source_browser = excluded.source_browser,
                        status = 'pending',
                        archived_at = NULL
                    """
                )
                try statement.bind(id.uuidString, at: 1)
                try statement.bind(cleanURL, at: 2)
                try statement.bind(normalizedURL, at: 3)
                try statement.bind(cleanTitle, at: 4)
                try statement.bind(cleanFaviconURL, at: 5)
                try statement.bind(savedAt.timeIntervalSince1970, at: 6)
                try statement.bind(draft.sourceBrowser.rawValue, at: 7)
                try statement.runToCompletion()

                guard let page = try Self.fetchPage(id: id, database: database) else {
                    throw SavedPageRepositoryError.corruptRow(
                        "The upserted page is missing."
                    )
                }
                return SaveResult(
                    page: page,
                    disposition: existingID == nil ? .inserted : .updatedExisting
                )
            }
        }
    }

    public func pages(
        status: SavedPageStatus? = nil,
        search: String? = nil,
        limit: Int? = nil
    ) throws -> [SavedPage] {
        if let limit, limit < 0 {
            throw SavedPageRepositoryError.invalidLimit(limit)
        }

        let cleanSearch = normalizedOptionalText(search)
        return try withDatabase { database in
            var clauses: [String] = []
            if status != nil {
                clauses.append("status = ?")
            }
            if cleanSearch != nil {
                clauses.append(
                    "(title LIKE ? ESCAPE '\\' COLLATE NOCASE "
                        + "OR url LIKE ? ESCAPE '\\' COLLATE NOCASE "
                        + "OR note LIKE ? ESCAPE '\\' COLLATE NOCASE "
                        + "OR EXISTS ("
                        + "SELECT 1 FROM saved_page_tags "
                        + "JOIN tags ON tags.id = saved_page_tags.tag_id "
                        + "WHERE saved_page_tags.saved_page_id = saved_pages.id "
                        + "AND tags.name LIKE ? ESCAPE '\\' COLLATE NOCASE"
                        + "))"
                )
            }

            var sql = "SELECT \(Self.pageColumns) FROM saved_pages"
            if !clauses.isEmpty {
                sql += " WHERE " + clauses.joined(separator: " AND ")
            }
            sql += " ORDER BY saved_at DESC, id ASC"
            if limit != nil {
                sql += " LIMIT ?"
            }

            let statement = try database.prepare(sql)
            var index: Int32 = 1
            if let status {
                try statement.bind(status.rawValue, at: index)
                index += 1
            }
            if let cleanSearch {
                let pattern = "%\(Self.escapedLikePattern(cleanSearch))%"
                try statement.bind(pattern, at: index)
                index += 1
                try statement.bind(pattern, at: index)
                index += 1
                try statement.bind(pattern, at: index)
                index += 1
                try statement.bind(pattern, at: index)
                index += 1
            }
            if let limit {
                try statement.bind(Int64(limit), at: index)
            }

            var result: [SavedPage] = []
            while try statement.step() {
                result.append(
                    try Self.decodePage(from: statement, database: database)
                )
            }
            return result
        }
    }

    public func page(id: UUID) throws -> SavedPage? {
        try withDatabase { database in
            try Self.fetchPage(id: id, database: database)
        }
    }

    public func pendingCount() throws -> Int {
        try count(status: .pending)
    }

    public func count(status: SavedPageStatus? = nil) throws -> Int {
        try withDatabase { database in
            var sql = "SELECT COUNT(*) FROM saved_pages"
            if status != nil {
                sql += " WHERE status = ?"
            }
            let statement = try database.prepare(sql)
            if let status {
                try statement.bind(status.rawValue, at: 1)
            }
            guard try statement.step() else {
                throw SavedPageRepositoryError.corruptRow(
                    "The count query returned no row."
                )
            }
            return Int(statement.int64(at: 0))
        }
    }

    @discardableResult
    public func archive(
        id: UUID,
        at archivedAt: Date = .now
    ) throws -> SavedPage? {
        try updatePage(
            id: id,
            sql: """
            UPDATE saved_pages
            SET status = 'archived', archived_at = COALESCE(archived_at, ?)
            WHERE id = ?
            """
        ) { statement in
            try statement.bind(archivedAt.timeIntervalSince1970, at: 1)
            try statement.bind(id.uuidString, at: 2)
        }
    }

    @discardableResult
    public func restore(id: UUID) throws -> SavedPage? {
        try updatePage(
            id: id,
            sql: """
            UPDATE saved_pages
            SET status = 'pending', archived_at = NULL
            WHERE id = ?
            """
        ) { statement in
            try statement.bind(id.uuidString, at: 1)
        }
    }

    @discardableResult
    public func markOpened(
        id: UUID,
        at openedAt: Date = .now
    ) throws -> SavedPage? {
        try updatePage(
            id: id,
            sql: "UPDATE saved_pages SET last_opened_at = ? WHERE id = ?"
        ) { statement in
            try statement.bind(openedAt.timeIntervalSince1970, at: 1)
            try statement.bind(id.uuidString, at: 2)
        }
    }

    @discardableResult
    public func delete(id: UUID) throws -> Bool {
        try withDatabase { database in
            let statement = try database.prepare(
                "DELETE FROM saved_pages WHERE id = ?"
            )
            try statement.bind(id.uuidString, at: 1)
            try statement.runToCompletion()
            return database.changedRowCount > 0
        }
    }

    @discardableResult
    public func archive(
        ids: [UUID],
        at archivedAt: Date = .now
    ) throws -> Int {
        try mutate(ids: ids) { database, id in
            let statement = try database.prepare(
                """
                UPDATE saved_pages
                SET status = 'archived', archived_at = COALESCE(archived_at, ?)
                WHERE id = ?
                """
            )
            try statement.bind(archivedAt.timeIntervalSince1970, at: 1)
            try statement.bind(id.uuidString, at: 2)
            try statement.runToCompletion()
        }
    }

    @discardableResult
    public func delete(ids: [UUID]) throws -> Int {
        try mutate(ids: ids) { database, id in
            let statement = try database.prepare(
                "DELETE FROM saved_pages WHERE id = ?"
            )
            try statement.bind(id.uuidString, at: 1)
            try statement.runToCompletion()
        }
    }

    public func tags() throws -> [PageTag] {
        try withDatabase { database in
            try Self.fetchTags(database: database)
        }
    }

    public func createTag(
        name: String,
        at createdAt: Date = .now
    ) throws -> PageTag {
        let tagName = try normalizedTagName(name)

        return try withDatabase { database in
            try database.inTransaction {
                if let existing = try Self.fetchTag(
                    normalizedName: tagName.normalized,
                    database: database
                ) {
                    return existing
                }

                let id = UUID()
                let statement = try database.prepare(
                    """
                    INSERT INTO tags (id, name, normalized_name, created_at)
                    VALUES (?, ?, ?, ?)
                    """
                )
                try statement.bind(id.uuidString, at: 1)
                try statement.bind(tagName.display, at: 2)
                try statement.bind(tagName.normalized, at: 3)
                try statement.bind(createdAt.timeIntervalSince1970, at: 4)
                try statement.runToCompletion()

                guard let tag = try Self.fetchTag(id: id, database: database) else {
                    throw SavedPageRepositoryError.corruptRow(
                        "The created tag is missing."
                    )
                }
                return tag
            }
        }
    }

    @discardableResult
    public func renameTag(id: UUID, name: String) throws -> PageTag? {
        let tagName = try normalizedTagName(name)

        return try withDatabase { database in
            try database.inTransaction {
                guard try Self.fetchTag(id: id, database: database) != nil else {
                    return nil
                }

                if let duplicate = try Self.fetchTag(
                    normalizedName: tagName.normalized,
                    database: database
                ), duplicate.id != id {
                    throw SavedPageRepositoryError.tagNameAlreadyExists(
                        duplicate.name
                    )
                }

                let statement = try database.prepare(
                    "UPDATE tags SET name = ?, normalized_name = ? WHERE id = ?"
                )
                try statement.bind(tagName.display, at: 1)
                try statement.bind(tagName.normalized, at: 2)
                try statement.bind(id.uuidString, at: 3)
                try statement.runToCompletion()
                return try Self.fetchTag(id: id, database: database)
            }
        }
    }

    @discardableResult
    public func deleteTag(id: UUID) throws -> Bool {
        try withDatabase { database in
            let statement = try database.prepare("DELETE FROM tags WHERE id = ?")
            try statement.bind(id.uuidString, at: 1)
            try statement.runToCompletion()
            return database.changedRowCount > 0
        }
    }

    @discardableResult
    public func updateMetadata(
        pageID: UUID,
        note: String,
        tagIDs: Set<UUID>
    ) throws -> SavedPage? {
        try withDatabase { database in
            try database.inTransaction {
                guard try Self.pageExists(id: pageID, database: database) else {
                    return nil
                }

                let noteStatement = try database.prepare(
                    "UPDATE saved_pages SET note = ? WHERE id = ?"
                )
                try noteStatement.bind(note, at: 1)
                try noteStatement.bind(pageID.uuidString, at: 2)
                try noteStatement.runToCompletion()

                let deleteStatement = try database.prepare(
                    "DELETE FROM saved_page_tags WHERE saved_page_id = ?"
                )
                try deleteStatement.bind(pageID.uuidString, at: 1)
                try deleteStatement.runToCompletion()

                for tagID in tagIDs.sorted(by: {
                    $0.uuidString < $1.uuidString
                }) {
                    let insertStatement = try database.prepare(
                        """
                        INSERT INTO saved_page_tags (saved_page_id, tag_id)
                        VALUES (?, ?)
                        """
                    )
                    try insertStatement.bind(pageID.uuidString, at: 1)
                    try insertStatement.bind(tagID.uuidString, at: 2)
                    try insertStatement.runToCompletion()
                }

                return try Self.fetchPage(id: pageID, database: database)
            }
        }
    }
}

private extension SQLiteSavedPageRepository {
    static let pageColumns = """
    id, url, normalized_url, title, favicon_url, saved_at, source_browser,
    status, archived_at, last_opened_at, note
    """

    static func prepareParentDirectory(for databaseURL: URL) throws {
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    static func configure(_ database: SQLiteDatabase) throws {
        try database.execute("PRAGMA busy_timeout = 5000")
        try database.execute("PRAGMA foreign_keys = ON")
        try database.execute("PRAGMA journal_mode = WAL")
    }

    static func migrate(_ database: SQLiteDatabase) throws {
        let version = try userVersion(database)
        guard version <= 2 else {
            throw SavedPageRepositoryError.unsupportedDatabaseVersion(version)
        }

        try database.inTransaction {
            if version < 1 {
                try createVersion1Schema(database)
            }

            if version < 2 {
                try database.execute(
                    """
                    ALTER TABLE saved_pages
                    ADD COLUMN note TEXT NOT NULL DEFAULT ''
                    """
                )
                try database.execute(
                    """
                    CREATE TABLE tags (
                        id TEXT PRIMARY KEY NOT NULL,
                        name TEXT NOT NULL,
                        normalized_name TEXT NOT NULL UNIQUE,
                        created_at REAL NOT NULL
                    )
                    """
                )
                try database.execute(
                    """
                    CREATE TABLE saved_page_tags (
                        saved_page_id TEXT NOT NULL
                            REFERENCES saved_pages(id) ON DELETE CASCADE,
                        tag_id TEXT NOT NULL
                            REFERENCES tags(id) ON DELETE CASCADE,
                        PRIMARY KEY (saved_page_id, tag_id)
                    )
                    """
                )
                try database.execute(
                    """
                    CREATE INDEX saved_page_tags_tag_id
                    ON saved_page_tags(tag_id)
                    """
                )
                try database.execute("PRAGMA user_version = 2")
            }
        }
    }

    static func userVersion(_ database: SQLiteDatabase) throws -> Int {
        let statement = try database.prepare("PRAGMA user_version")
        guard try statement.step() else {
            throw SavedPageRepositoryError.corruptRow(
                "The database did not report a schema version."
            )
        }
        return Int(statement.int64(at: 0))
    }

    static func createVersion1Schema(_ database: SQLiteDatabase) throws {
        try database.execute(
            """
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
            )
            """
        )
        try database.execute(
            """
            CREATE INDEX saved_pages_status_saved_at
            ON saved_pages(status, saved_at DESC)
            """
        )
        try database.execute("PRAGMA user_version = 1")
    }

    func withDatabase<T>(
        _ operation: (SQLiteDatabase) throws -> T
    ) throws -> T {
        let database = try SQLiteDatabase(path: databaseURL.path)
        try Self.configure(database)
        return try operation(database)
    }

    func normalizedTitle(_ title: String, fallbackURL: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallbackURL : trimmed
    }

    func normalizedOptionalText(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func normalizedTagName(
        _ rawName: String
    ) throws -> (display: String, normalized: String) {
        let display = rawName
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !display.isEmpty else {
            throw SavedPageRepositoryError.invalidTagName
        }

        let locale = Locale(identifier: "en_US_POSIX")
        let normalized = display
            .precomposedStringWithCanonicalMapping
            .folding(
                options: [.caseInsensitive, .widthInsensitive],
                locale: locale
            )
            .lowercased(with: locale)
        return (display, normalized)
    }

    func updatePage(
        id: UUID,
        sql: String,
        bind: (SQLiteStatement) throws -> Void
    ) throws -> SavedPage? {
        try withDatabase { database in
            try database.inTransaction {
                let statement = try database.prepare(sql)
                try bind(statement)
                try statement.runToCompletion()
                guard database.changedRowCount > 0 else {
                    return nil
                }
                return try Self.fetchPage(id: id, database: database)
            }
        }
    }

    func mutate(
        ids: [UUID],
        operation: (SQLiteDatabase, UUID) throws -> Void
    ) throws -> Int {
        guard !ids.isEmpty else { return 0 }
        return try withDatabase { database in
            try database.inTransaction {
                var changed = 0
                for id in Set(ids) {
                    try operation(database, id)
                    changed += Int(database.changedRowCount)
                }
                return changed
            }
        }
    }

    static func existingID(
        for normalizedURL: String,
        database: SQLiteDatabase
    ) throws -> UUID? {
        let statement = try database.prepare(
            "SELECT id FROM saved_pages WHERE normalized_url = ?"
        )
        try statement.bind(normalizedURL, at: 1)
        guard try statement.step() else { return nil }
        let rawID = try statement.requiredText(at: 0, column: "id")
        guard let id = UUID(uuidString: rawID) else {
            throw SavedPageRepositoryError.corruptRow("Invalid UUID: \(rawID)")
        }
        return id
    }

    static func pageExists(
        id: UUID,
        database: SQLiteDatabase
    ) throws -> Bool {
        let statement = try database.prepare(
            "SELECT 1 FROM saved_pages WHERE id = ?"
        )
        try statement.bind(id.uuidString, at: 1)
        return try statement.step()
    }

    static func fetchPage(
        id: UUID,
        database: SQLiteDatabase
    ) throws -> SavedPage? {
        let statement = try database.prepare(
            "SELECT \(pageColumns) FROM saved_pages WHERE id = ?"
        )
        try statement.bind(id.uuidString, at: 1)
        guard try statement.step() else { return nil }
        return try decodePage(from: statement, database: database)
    }

    static func decodePage(
        from statement: SQLiteStatement,
        database: SQLiteDatabase
    ) throws -> SavedPage {
        let rawID = try statement.requiredText(at: 0, column: "id")
        guard let id = UUID(uuidString: rawID) else {
            throw SavedPageRepositoryError.corruptRow("Invalid UUID: \(rawID)")
        }

        let rawBrowser = try statement.requiredText(
            at: 6,
            column: "source_browser"
        )
        guard let sourceBrowser = SourceBrowser(rawValue: rawBrowser) else {
            throw SavedPageRepositoryError.corruptRow(
                "Invalid source browser: \(rawBrowser)"
            )
        }

        let rawStatus = try statement.requiredText(at: 7, column: "status")
        guard let status = SavedPageStatus(rawValue: rawStatus) else {
            throw SavedPageRepositoryError.corruptRow(
                "Invalid page status: \(rawStatus)"
            )
        }

        return SavedPage(
            id: id,
            url: try statement.requiredText(at: 1, column: "url"),
            normalizedURL: try statement.requiredText(
                at: 2,
                column: "normalized_url"
            ),
            title: try statement.requiredText(at: 3, column: "title"),
            faviconURL: statement.optionalText(at: 4),
            savedAt: Date(timeIntervalSince1970: statement.double(at: 5)),
            sourceBrowser: sourceBrowser,
            status: status,
            archivedAt: statement.optionalDate(at: 8),
            lastOpenedAt: statement.optionalDate(at: 9),
            note: try statement.requiredText(at: 10, column: "note"),
            tags: try fetchTags(forPageID: id, database: database)
        )
    }

    static func fetchTags(database: SQLiteDatabase) throws -> [PageTag] {
        let statement = try database.prepare(
            """
            SELECT id, name, created_at
            FROM tags
            ORDER BY name COLLATE NOCASE ASC, id ASC
            """
        )
        var result: [PageTag] = []
        while try statement.step() {
            result.append(try decodeTag(from: statement))
        }
        return result
    }

    static func fetchTags(
        forPageID pageID: UUID,
        database: SQLiteDatabase
    ) throws -> [PageTag] {
        let statement = try database.prepare(
            """
            SELECT tags.id, tags.name, tags.created_at
            FROM tags
            JOIN saved_page_tags ON saved_page_tags.tag_id = tags.id
            WHERE saved_page_tags.saved_page_id = ?
            ORDER BY tags.name COLLATE NOCASE ASC, tags.id ASC
            """
        )
        try statement.bind(pageID.uuidString, at: 1)

        var result: [PageTag] = []
        while try statement.step() {
            result.append(try decodeTag(from: statement))
        }
        return result
    }

    static func fetchTag(
        id: UUID,
        database: SQLiteDatabase
    ) throws -> PageTag? {
        let statement = try database.prepare(
            "SELECT id, name, created_at FROM tags WHERE id = ?"
        )
        try statement.bind(id.uuidString, at: 1)
        guard try statement.step() else { return nil }
        return try decodeTag(from: statement)
    }

    static func fetchTag(
        normalizedName: String,
        database: SQLiteDatabase
    ) throws -> PageTag? {
        let statement = try database.prepare(
            """
            SELECT id, name, created_at
            FROM tags
            WHERE normalized_name = ?
            """
        )
        try statement.bind(normalizedName, at: 1)
        guard try statement.step() else { return nil }
        return try decodeTag(from: statement)
    }

    static func decodeTag(from statement: SQLiteStatement) throws -> PageTag {
        let rawID = try statement.requiredText(at: 0, column: "tag.id")
        guard let id = UUID(uuidString: rawID) else {
            throw SavedPageRepositoryError.corruptRow(
                "Invalid tag UUID: \(rawID)"
            )
        }
        return PageTag(
            id: id,
            name: try statement.requiredText(at: 1, column: "tag.name"),
            createdAt: Date(timeIntervalSince1970: statement.double(at: 2))
        )
    }

    static func escapedLikePattern(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}

private final class SQLiteDatabase {
    private var handle: OpaquePointer?

    var changedRowCount: Int32 {
        sqlite3_changes(handle)
    }

    init(path: String) throws {
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &handle, flags, nil)
        guard result == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) }
                ?? "Unable to open the SQLite database."
            if let handle {
                sqlite3_close(handle)
                self.handle = nil
            }
            throw SavedPageRepositoryError.sqlite(code: result, message: message)
        }
    }

    deinit {
        if let handle {
            sqlite3_close(handle)
        }
    }

    func execute(_ sql: String) throws {
        var errorPointer: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(handle, sql, nil, nil, &errorPointer)
        guard result == SQLITE_OK else {
            let message: String
            if let errorPointer {
                message = String(cString: errorPointer)
                sqlite3_free(errorPointer)
            } else {
                message = errorMessage
            }
            throw SavedPageRepositoryError.sqlite(code: result, message: message)
        }
    }

    func prepare(_ sql: String) throws -> SQLiteStatement {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            throw SavedPageRepositoryError.sqlite(
                code: result,
                message: errorMessage
            )
        }
        return SQLiteStatement(statement: statement, database: self)
    }

    func inTransaction<T>(_ operation: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE TRANSACTION")
        do {
            let value = try operation()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    fileprivate var errorMessage: String {
        guard let handle else { return "The SQLite database is closed." }
        return String(cString: sqlite3_errmsg(handle))
    }
}

private final class SQLiteStatement {
    private var statement: OpaquePointer?
    // Retaining the database guarantees the connection outlives the statement.
    private let database: SQLiteDatabase

    init(statement: OpaquePointer, database: SQLiteDatabase) {
        self.statement = statement
        self.database = database
    }

    deinit {
        if let statement {
            sqlite3_finalize(statement)
        }
    }

    func bind(_ value: String?, at index: Int32) throws {
        let result: Int32
        if let value {
            result = sqlite3_bind_text(
                statement,
                index,
                value,
                -1,
                unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            )
        } else {
            result = sqlite3_bind_null(statement, index)
        }
        try check(result)
    }

    func bind(_ value: Double, at index: Int32) throws {
        try check(sqlite3_bind_double(statement, index, value))
    }

    func bind(_ value: Int64, at index: Int32) throws {
        try check(sqlite3_bind_int64(statement, index, value))
    }

    func step() throws -> Bool {
        let result = sqlite3_step(statement)
        switch result {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            throw SavedPageRepositoryError.sqlite(
                code: result,
                message: database.errorMessage
            )
        }
    }

    func runToCompletion() throws {
        while try step() {}
    }

    func requiredText(at index: Int32, column: String) throws -> String {
        guard let value = optionalText(at: index) else {
            throw SavedPageRepositoryError.corruptRow(
                "The \(column) column is NULL."
            )
        }
        return value
    }

    func optionalText(at index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let text = sqlite3_column_text(statement, index) else {
            return nil
        }
        return String(cString: text)
    }

    func int64(at index: Int32) -> Int64 {
        sqlite3_column_int64(statement, index)
    }

    func double(at index: Int32) -> Double {
        sqlite3_column_double(statement, index)
    }

    func optionalDate(at index: Int32) -> Date? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return Date(timeIntervalSince1970: double(at: index))
    }

    private func check(_ result: Int32) throws {
        guard result == SQLITE_OK else {
            throw SavedPageRepositoryError.sqlite(
                code: result,
                message: database.errorMessage
            )
        }
    }
}
