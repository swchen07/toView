import Foundation
import XCTest
@testable import toViewCore

final class LibraryExporterTests: XCTestCase {
    func testJSONExportRoundTripsAllModelFields() throws {
        let page = fixturePage(
            note: "稍后整理这篇文章。",
            tags: [
                fixtureTag(
                    id: "00000000-0000-0000-0000-000000000002",
                    name: "中文"
                ),
                fixtureTag(
                    id: "00000000-0000-0000-0000-000000000003",
                    name: "稍后阅读"
                )
            ]
        )
        let data = try LibraryExporter.data(for: [page], format: .json)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        XCTAssertEqual(try decoder.decode([SavedPage].self, from: data), [page])

        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        )
        let exportedPage = try XCTUnwrap(root.first)
        XCTAssertEqual(exportedPage["note"] as? String, "稍后整理这篇文章。")
        let exportedTags = try XCTUnwrap(exportedPage["tags"] as? [[String: Any]])
        XCTAssertEqual(
            exportedTags.compactMap { $0["name"] as? String },
            ["中文", "稍后阅读"]
        )
    }

    func testMarkdownExportEscapesTableContent() throws {
        let markdown = try LibraryExporter.string(
            for: [fixturePage(title: "A | title\nwith lines")],
            format: .markdown
        )

        XCTAssertTrue(markdown.hasPrefix("# toView Library\n"))
        XCTAssertTrue(markdown.contains("A \\| title with lines"))
        XCTAssertTrue(
            markdown.contains(
                "[https://example.com/a(b)](https://example.com/a%28b%29)"
            )
        )
        XCTAssertTrue(markdown.contains("| archived |"))
    }

    func testMarkdownExportIncludesMultipleChineseTagsAndMultilineNote() throws {
        let markdown = try LibraryExporter.string(
            for: [
                fixturePage(
                    note: "第一行 | 重点\r\n第二行\n第三行",
                    tags: [
                        fixtureTag(
                            id: "00000000-0000-0000-0000-000000000002",
                            name: "中文"
                        ),
                        fixtureTag(
                            id: "00000000-0000-0000-0000-000000000003",
                            name: "研究|论文"
                        )
                    ]
                )
            ],
            format: .markdown
        )

        XCTAssertTrue(
            markdown.contains(
                "| Status | Title | URL | Saved | Archived | Source | Tags | Note |"
            )
        )
        XCTAssertTrue(
            markdown.contains(
                "| 中文, 研究\\|论文 | 第一行 \\| 重点<br>第二行<br>第三行 |"
            )
        )
    }

    func testExportWritesAtomicallyToDestination() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("toViewExportTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let destination = directory.appendingPathComponent("library.json")

        try LibraryExporter.export(
            [fixturePage()],
            format: .json,
            to: destination
        )

        XCTAssertGreaterThan(try Data(contentsOf: destination).count, 0)
    }
}

private func fixturePage(
    title: String = "Example",
    note: String = "",
    tags: [PageTag] = []
) -> SavedPage {
    SavedPage(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        url: "https://example.com/a(b)",
        normalizedURL: "https://example.com/a(b)",
        title: title,
        faviconURL: "https://example.com/favicon.ico",
        savedAt: Date(timeIntervalSince1970: 1_700_000_000),
        sourceBrowser: .safari,
        status: .archived,
        archivedAt: Date(timeIntervalSince1970: 1_700_000_100),
        lastOpenedAt: Date(timeIntervalSince1970: 1_700_000_050),
        note: note,
        tags: tags
    )
}

private func fixtureTag(id: String, name: String) -> PageTag {
    PageTag(
        id: UUID(uuidString: id)!,
        name: name,
        createdAt: Date(timeIntervalSince1970: 1_699_999_900)
    )
}
