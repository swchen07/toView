import Foundation

public enum LibraryExportFormat: String, CaseIterable, Sendable {
    case json
    case markdown

    public var fileExtension: String {
        switch self {
        case .json: "json"
        case .markdown: "md"
        }
    }
}

public enum LibraryExporter {
    public static func data(
        for pages: [SavedPage],
        format: LibraryExportFormat
    ) throws -> Data {
        switch format {
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(pages)
        case .markdown:
            return Data(markdown(for: pages).utf8)
        }
    }

    public static func string(
        for pages: [SavedPage],
        format: LibraryExportFormat
    ) throws -> String {
        let output = try data(for: pages, format: format)
        guard let string = String(data: output, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return string
    }

    public static func export(
        _ pages: [SavedPage],
        format: LibraryExportFormat,
        to destinationURL: URL
    ) throws {
        try data(for: pages, format: format).write(
            to: destinationURL,
            options: .atomic
        )
    }
}

private extension LibraryExporter {
    static func markdown(for pages: [SavedPage]) -> String {
        var lines = [
            "# toView Library",
            "",
            "| Status | Title | URL | Saved | Archived | Source | Tags | Note |",
            "| --- | --- | --- | --- | --- | --- | --- | --- |"
        ]

        for page in pages {
            lines.append(
                "| \(page.status.rawValue) "
                    + "| \(escapedTableText(page.title)) "
                    + "| \(markdownLink(title: page.url, url: page.url)) "
                    + "| \(formatted(page.savedAt)) "
                    + "| \(page.archivedAt.map(formatted) ?? "") "
                    + "| \(page.sourceBrowser.rawValue) "
                    + "| \(formattedTags(page.tags)) "
                    + "| \(escapedMultilineTableText(page.note)) |"
            )
        }

        return lines.joined(separator: "\n") + "\n"
    }

    static func markdownLink(title: String, url: String) -> String {
        let escapedTitle = escapedTableText(title)
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
        let escapedURL = url
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
        return "[\(escapedTitle)](\(escapedURL))"
    }

    static func escapedTableText(_ value: String) -> String {
        value
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    static func formattedTags(_ tags: [PageTag]) -> String {
        tags
            .map(\.name)
            .map(escapedTableText)
            .joined(separator: ", ")
    }

    static func escapedMultilineTableText(_ value: String) -> String {
        value
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    static func formatted(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
