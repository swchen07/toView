import Foundation

/// The small, local-only wire protocol shared by the macOS app and its Safari
/// Web Extension. Each connection carries exactly one request and one response.
///
/// Frame layout:
///
///     4-byte unsigned big-endian JSON byte count + UTF-8 JSON payload
///
/// Keeping framing here avoids relying on TCP packet boundaries and gives both
/// processes the same payload and timeout limits.
enum LocalBridgeProtocol {
    static let host = "127.0.0.1"
    static let port: UInt16 = 49_321
    static let headerSize = MemoryLayout<UInt32>.size
    static let maximumPayloadSize = 64 * 1_024
    static let timeout: TimeInterval = 3

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let payload: Data

        do {
            payload = try JSONEncoder().encode(value)
        } catch {
            throw LocalBridgeProtocolError.invalidJSON(error.localizedDescription)
        }

        return try frame(payload)
    }

    static func encodeJSONObject(_ object: Any) throws -> Data {
        guard JSONSerialization.isValidJSONObject(object) else {
            throw LocalBridgeProtocolError.invalidJSON("消息不是有效的 JSON 对象")
        }

        let payload: Data

        do {
            payload = try JSONSerialization.data(withJSONObject: object)
        } catch {
            throw LocalBridgeProtocolError.invalidJSON(error.localizedDescription)
        }

        return try frame(payload)
    }

    static func decode<T: Decodable>(_ type: T.Type, from payload: Data) throws -> T {
        try validatePayload(payload)

        do {
            return try JSONDecoder().decode(type, from: payload)
        } catch {
            throw LocalBridgeProtocolError.invalidJSON(error.localizedDescription)
        }
    }

    static func decodeJSONObject(from payload: Data) throws -> Any {
        try validatePayload(payload)

        do {
            return try JSONSerialization.jsonObject(with: payload)
        } catch {
            throw LocalBridgeProtocolError.invalidJSON(error.localizedDescription)
        }
    }

    static func frame(_ payload: Data) throws -> Data {
        try validatePayload(payload)

        var byteCount = UInt32(payload.count).bigEndian
        var frame = Data(bytes: &byteCount, count: headerSize)
        frame.append(payload)
        return frame
    }

    static func payloadLength(from header: Data) throws -> Int {
        guard header.count == headerSize else {
            throw LocalBridgeProtocolError.incompleteHeader(
                expected: headerSize,
                actual: header.count
            )
        }

        // Avoid an aligned UInt32 load: Data does not guarantee four-byte
        // alignment, while reducing the four network-order bytes is safe.
        let byteCount = header.reduce(UInt32.zero) { partialResult, byte in
            (partialResult << 8) | UInt32(byte)
        }
        let length = Int(byteCount)

        guard length > 0 else {
            throw LocalBridgeProtocolError.emptyPayload
        }

        guard length <= maximumPayloadSize else {
            throw LocalBridgeProtocolError.payloadTooLarge(
                maximum: maximumPayloadSize,
                actual: length
            )
        }

        return length
    }

    private static func validatePayload(_ payload: Data) throws {
        guard !payload.isEmpty else {
            throw LocalBridgeProtocolError.emptyPayload
        }

        guard payload.count <= maximumPayloadSize else {
            throw LocalBridgeProtocolError.payloadTooLarge(
                maximum: maximumPayloadSize,
                actual: payload.count
            )
        }
    }
}

enum LocalBridgeProtocolError: LocalizedError {
    case emptyPayload
    case payloadTooLarge(maximum: Int, actual: Int)
    case incompleteHeader(expected: Int, actual: Int)
    case incompletePayload(expected: Int, actual: Int)
    case invalidJSON(String)

    var errorDescription: String? {
        switch self {
        case .emptyPayload:
            return "本机通信消息不能为空"
        case let .payloadTooLarge(maximum, actual):
            return "本机通信消息过大（\(actual) 字节，上限 \(maximum) 字节）"
        case let .incompleteHeader(expected, actual):
            return "本机通信消息头不完整（需要 \(expected) 字节，收到 \(actual) 字节）"
        case let .incompletePayload(expected, actual):
            return "本机通信消息不完整（需要 \(expected) 字节，收到 \(actual) 字节）"
        case let .invalidJSON(reason):
            return "本机通信 JSON 无效：\(reason)"
        }
    }
}

struct LocalBridgePage: Codable, Sendable {
    let url: String
    let title: String
    let faviconURL: String?
    let sourceBrowser: String
}

struct LocalBridgeRequest: Codable, Sendable {
    let command: String
    let page: LocalBridgePage?
}

struct LocalBridgeResponse: Codable, Sendable {
    let success: Bool
    let message: String?
    let wasExisting: Bool?

    static func saved(wasExisting: Bool) -> LocalBridgeResponse {
        LocalBridgeResponse(
            success: true,
            message: wasExisting ? "已移到待看列表顶部" : "已保存",
            wasExisting: wasExisting
        )
    }

    static func failure(_ message: String) -> LocalBridgeResponse {
        LocalBridgeResponse(success: false, message: message, wasExisting: nil)
    }

    var dictionary: [String: Any] {
        var result: [String: Any] = ["success": success]

        if let message {
            result["message"] = message
        }

        if let wasExisting {
            result["wasExisting"] = wasExisting
        }

        return result
    }
}
