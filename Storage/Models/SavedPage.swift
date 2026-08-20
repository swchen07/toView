import Foundation

public enum SourceBrowser: String, Codable, CaseIterable, Sendable {
    case safari
    case chrome
}

public enum SavedPageStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case archived
}

/// A shorter compatibility name for UI code that models the page state.
public typealias PageStatus = SavedPageStatus

public struct PageTag: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let createdAt: Date

    public init(id: UUID, name: String, createdAt: Date) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

public struct SavedPage: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let url: String
    public let normalizedURL: String
    public let title: String
    public let faviconURL: String?
    public let savedAt: Date
    public let sourceBrowser: SourceBrowser
    public let status: SavedPageStatus
    public let archivedAt: Date?
    public let lastOpenedAt: Date?
    public let note: String
    public let tags: [PageTag]

    public init(
        id: UUID,
        url: String,
        normalizedURL: String,
        title: String,
        faviconURL: String?,
        savedAt: Date,
        sourceBrowser: SourceBrowser,
        status: SavedPageStatus,
        archivedAt: Date?,
        lastOpenedAt: Date?,
        note: String = "",
        tags: [PageTag] = []
    ) {
        self.id = id
        self.url = url
        self.normalizedURL = normalizedURL
        self.title = title
        self.faviconURL = faviconURL
        self.savedAt = savedAt
        self.sourceBrowser = sourceBrowser
        self.status = status
        self.archivedAt = archivedAt
        self.lastOpenedAt = lastOpenedAt
        self.note = note
        self.tags = tags
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        url = try container.decode(String.self, forKey: .url)
        normalizedURL = try container.decode(String.self, forKey: .normalizedURL)
        title = try container.decode(String.self, forKey: .title)
        faviconURL = try container.decodeIfPresent(String.self, forKey: .faviconURL)
        savedAt = try container.decode(Date.self, forKey: .savedAt)
        sourceBrowser = try container.decode(SourceBrowser.self, forKey: .sourceBrowser)
        status = try container.decode(SavedPageStatus.self, forKey: .status)
        archivedAt = try container.decodeIfPresent(Date.self, forKey: .archivedAt)
        lastOpenedAt = try container.decodeIfPresent(Date.self, forKey: .lastOpenedAt)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        tags = try container.decodeIfPresent([PageTag].self, forKey: .tags) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(url, forKey: .url)
        try container.encode(normalizedURL, forKey: .normalizedURL)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(faviconURL, forKey: .faviconURL)
        try container.encode(savedAt, forKey: .savedAt)
        try container.encode(sourceBrowser, forKey: .sourceBrowser)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(archivedAt, forKey: .archivedAt)
        try container.encodeIfPresent(lastOpenedAt, forKey: .lastOpenedAt)
        try container.encode(note, forKey: .note)
        try container.encode(tags, forKey: .tags)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case url
        case normalizedURL
        case title
        case faviconURL
        case savedAt
        case sourceBrowser
        case status
        case archivedAt
        case lastOpenedAt
        case note
        case tags
    }
}

public struct SavedPageDraft: Hashable, Sendable {
    public let url: String
    public let title: String
    public let faviconURL: String?
    public let sourceBrowser: SourceBrowser

    public init(
        url: String,
        title: String,
        faviconURL: String? = nil,
        sourceBrowser: SourceBrowser
    ) {
        self.url = url
        self.title = title
        self.faviconURL = faviconURL
        self.sourceBrowser = sourceBrowser
    }
}

public enum SaveDisposition: String, Codable, Sendable {
    case inserted
    case updatedExisting
}

public struct SaveResult: Hashable, Sendable {
    public let page: SavedPage
    public let disposition: SaveDisposition

    public var wasExisting: Bool {
        disposition == .updatedExisting
    }

    public init(page: SavedPage, disposition: SaveDisposition) {
        self.page = page
        self.disposition = disposition
    }
}
