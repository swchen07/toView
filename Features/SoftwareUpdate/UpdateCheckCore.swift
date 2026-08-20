import Foundation

struct ReleaseVersion: Comparable, CustomStringConvertible, Sendable {
    let components: [Int]

    init?(_ rawValue: String) {
        var candidate = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.hasPrefix("v") || candidate.hasPrefix("V") {
            candidate.removeFirst()
        }

        guard let numericPart = candidate.split(
            maxSplits: 1,
            omittingEmptySubsequences: false,
            whereSeparator: { $0 == "-" || $0 == "+" }
        ).first else {
            return nil
        }

        let segments = numericPart.split(separator: ".", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return nil }

        var parsedComponents: [Int] = []
        parsedComponents.reserveCapacity(segments.count)
        for segment in segments {
            guard !segment.isEmpty,
                  segment.allSatisfy(\.isNumber),
                  let value = Int(segment)
            else {
                return nil
            }
            parsedComponents.append(value)
        }

        components = parsedComponents
    }

    var description: String {
        components.map(String.init).joined(separator: ".")
    }

    static func == (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        compare(lhs, rhs) == 0
    }

    static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        compare(lhs, rhs) < 0
    }

    private static func compare(_ lhs: ReleaseVersion, _ rhs: ReleaseVersion) -> Int {
        let componentCount = max(lhs.components.count, rhs.components.count)
        for index in 0..<componentCount {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right {
                return left < right ? -1 : 1
            }
        }
        return 0
    }
}

struct GitHubReleaseMetadata: Decodable, Equatable, Sendable {
    let tagName: String
    let name: String?
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case draft
        case prerelease
    }

    func hasTrustedReleasePage(owner: String, repository: String) -> Bool {
        guard htmlURL.scheme?.lowercased() == "https",
              htmlURL.host?.lowercased() == "github.com"
        else {
            return false
        }

        let components = htmlURL.pathComponents
        guard components.count == 6 else { return false }

        return components[1].lowercased() == owner.lowercased()
            && components[2].lowercased() == repository.lowercased()
            && components[3].lowercased() == "releases"
            && components[4].lowercased() == "tag"
            && !components[5].isEmpty
    }
}
