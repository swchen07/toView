import Foundation

public enum URLNormalizationError: Error, Equatable, LocalizedError, Sendable {
    case emptyURL
    case invalidURL(String)
    case unsupportedScheme(String)
    case missingHost

    public var errorDescription: String? {
        switch self {
        case .emptyURL:
            return "The page URL is empty."
        case let .invalidURL(value):
            return "The page URL is invalid: \(value)"
        case let .unsupportedScheme(scheme):
            return "URLs using the \(scheme) scheme cannot be saved."
        case .missingHost:
            return "The page URL does not contain a host."
        }
    }
}

/// Produces the stable key used to de-duplicate saved pages.
///
/// The normalizer deliberately preserves paths and query-item ordering because
/// servers are allowed to assign meaning to both. It only canonicalizes pieces
/// that are equivalent for HTTP navigation.
public enum URLNormalizer {
    public static func normalize(_ rawValue: String) throws -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw URLNormalizationError.emptyURL
        }

        guard var components = URLComponents(string: trimmed) else {
            throw URLNormalizationError.invalidURL(trimmed)
        }

        let rawScheme = components.scheme ?? ""
        let scheme = rawScheme.lowercased()
        guard scheme == "http" || scheme == "https" else {
            throw URLNormalizationError.unsupportedScheme(
                rawScheme.isEmpty ? "unknown" : rawScheme
            )
        }

        guard var host = components.host, !host.isEmpty else {
            throw URLNormalizationError.missingHost
        }

        host = host.lowercased()
        if host.hasSuffix("."), host.count > 1 {
            host.removeLast()
        }

        components.scheme = scheme
        components.host = host
        components.fragment = nil

        if (scheme == "http" && components.port == 80)
            || (scheme == "https" && components.port == 443) {
            components.port = nil
        }

        if components.percentEncodedPath.isEmpty {
            components.percentEncodedPath = "/"
        }

        guard let normalized = components.string,
              URL(string: normalized) != nil else {
            throw URLNormalizationError.invalidURL(trimmed)
        }
        return normalized
    }

    public static func normalize(_ url: URL) throws -> String {
        try normalize(url.absoluteString)
    }
}
