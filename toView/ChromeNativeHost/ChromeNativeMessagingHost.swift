import Foundation
import Network

/// Chrome Native Messaging uses the platform's native byte order for its
/// four-byte payload length. This is deliberately separate from
/// `LocalBridgeProtocol`, whose TCP length prefix is network byte order.
public enum ChromeNativeMessageFraming {
    public static let headerSize = MemoryLayout<UInt32>.size
    public static var maximumPayloadSize: Int {
        LocalBridgeProtocol.maximumPayloadSize
    }

    public static func frame(_ payload: Data) throws -> Data {
        try validatePayload(payload)

        var byteCount = UInt32(payload.count)
        var result = Data(bytes: &byteCount, count: headerSize)
        result.append(payload)
        return result
    }

    public static func payloadLength(from header: Data) throws -> Int {
        guard header.count == headerSize else {
            throw ChromeNativeHostError.incompleteHeader(
                expected: headerSize,
                actual: header.count
            )
        }

        // Copy into an aligned value instead of loading UInt32 directly from
        // Data. Leaving the value in native byte order matches Chrome's wire
        // format on every supported macOS architecture.
        var byteCount = UInt32.zero
        _ = withUnsafeMutableBytes(of: &byteCount) { destination in
            header.copyBytes(to: destination)
        }
        let length = Int(byteCount)

        guard length > 0 else {
            throw ChromeNativeHostError.emptyPayload
        }

        guard length <= maximumPayloadSize else {
            throw ChromeNativeHostError.payloadTooLarge(
                maximum: maximumPayloadSize,
                actual: length
            )
        }

        return length
    }

    static func readPayload(from fileHandle: FileHandle) throws -> Data {
        let header = try readExactly(headerSize, from: fileHandle)

        guard header.count == headerSize else {
            throw ChromeNativeHostError.incompleteHeader(
                expected: headerSize,
                actual: header.count
            )
        }

        let payloadLength = try payloadLength(from: header)
        let payload = try readExactly(payloadLength, from: fileHandle)

        guard payload.count == payloadLength else {
            throw ChromeNativeHostError.incompletePayload(
                expected: payloadLength,
                actual: payload.count
            )
        }

        return payload
    }

    static func writePayload(_ payload: Data, to fileHandle: FileHandle) throws {
        try fileHandle.write(contentsOf: frame(payload))
    }

    private static func readExactly(_ count: Int, from fileHandle: FileHandle) throws -> Data {
        var result = Data()
        result.reserveCapacity(count)

        while result.count < count {
            let chunk = try fileHandle.read(upToCount: count - result.count) ?? Data()

            guard !chunk.isEmpty else {
                break
            }

            result.append(chunk)
        }

        return result
    }

    private static func validatePayload(_ payload: Data) throws {
        guard !payload.isEmpty else {
            throw ChromeNativeHostError.emptyPayload
        }

        guard payload.count <= maximumPayloadSize else {
            throw ChromeNativeHostError.payloadTooLarge(
                maximum: maximumPayloadSize,
                actual: payload.count
            )
        }
    }
}

/// Reads one Chrome Native Messaging request, forwards it to the local app,
/// writes one response, and then returns so the executable can exit. No bytes
/// other than the framed JSON response are written to stdout.
public enum ChromeNativeMessagingHost {
    public typealias Forwarder = (Data) throws -> Data

    /// Runs against the production loopback bridge.
    @discardableResult
    public static func run(
        input: FileHandle = .standardInput,
        output: FileHandle = .standardOutput
    ) -> Int32 {
        run(input: input, output: output) { payload in
            try LocalBridgeTCPForwarder().forward(payload)
        }
    }

    /// Injectable overload used by the independent SwiftPM tests.
    @discardableResult
    public static func run(
        input: FileHandle,
        output: FileHandle,
        forward: Forwarder
    ) -> Int32 {
        do {
            let requestPayload = try ChromeNativeMessageFraming.readPayload(from: input)
            try validateJSONObject(requestPayload, role: "请求")

            let responsePayload = try forward(requestPayload)
            try validateJSONObject(responsePayload, role: "响应")
            try ChromeNativeMessageFraming.writePayload(responsePayload, to: output)
            return 0
        } catch {
            writeFailure(for: error, to: output)
            return 1
        }
    }

    private static func validateJSONObject(_ payload: Data, role: String) throws {
        let object: Any

        do {
            object = try LocalBridgeProtocol.decodeJSONObject(from: payload)
        } catch {
            throw ChromeNativeHostError.invalidJSON(
                "Chrome 本机消息\(role)无效：\(readableMessage(for: error))"
            )
        }

        guard object is [String: Any] else {
            throw ChromeNativeHostError.invalidJSON(
                "Chrome 本机消息\(role)的顶层必须是 JSON 对象"
            )
        }
    }

    private static func writeFailure(for error: Error, to output: FileHandle) {
        let response = LocalBridgeResponse.failure(readableMessage(for: error))

        guard let payload = try? JSONEncoder().encode(response) else {
            return
        }

        try? ChromeNativeMessageFraming.writePayload(payload, to: output)
    }

    private static func readableMessage(for error: Error) -> String {
        if let description = (error as? LocalizedError)?.errorDescription,
           !description.isEmpty {
            return description
        }

        return error.localizedDescription
    }
}

private struct LocalBridgeTCPForwarder {
    func forward(_ payload: Data) throws -> Data {
        let framedRequest = try LocalBridgeProtocol.frame(payload)
        let exchange = LocalBridgeTCPExchange(request: framedRequest)
        return try exchange.run().get()
    }
}

/// All Network.framework callbacks and the timeout execute on `queue`; the
/// semaphore only returns the final immutable result to the calling thread.
private final class LocalBridgeTCPExchange: @unchecked Sendable {
    private let connection: NWConnection
    private let request: Data
    private let queue = DispatchQueue(label: "com.shawn.toview.chrome-native-host")
    private let completion = DispatchSemaphore(value: 0)
    private var result: Result<Data, Error>?

    init(request: Data) {
        self.request = request

        let host = NWEndpoint.Host(LocalBridgeProtocol.host)
        let port = NWEndpoint.Port(rawValue: LocalBridgeProtocol.port)!
        connection = NWConnection(host: host, port: port, using: .tcp)
    }

    func run() -> Result<Data, Error> {
        connection.stateUpdateHandler = { [weak self] state in
            self?.handle(state)
        }
        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + LocalBridgeProtocol.timeout) { [weak self] in
            self?.finish(.failure(ChromeNativeHostError.timeout))
        }

        completion.wait()
        return result ?? .failure(ChromeNativeHostError.bridgeUnavailable("未收到本机 App 响应"))
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            sendRequest()
        case let .failed(error):
            finish(.failure(ChromeNativeHostError.bridgeUnavailable(error.localizedDescription)))
        case .cancelled:
            if result == nil {
                finish(.failure(ChromeNativeHostError.bridgeUnavailable("连接已取消")))
            }
        default:
            break
        }
    }

    private func sendRequest() {
        connection.send(
            content: request,
            contentContext: .defaultMessage,
            isComplete: true,
            completion: .contentProcessed {
                [weak self] sendError in
                guard let self else {
                    return
                }

                if let sendError {
                    finish(.failure(
                        ChromeNativeHostError.bridgeUnavailable(sendError.localizedDescription)
                    ))
                } else {
                    receiveHeader()
                }
            }
        )
    }

    private func receiveHeader() {
        receiveExactly(LocalBridgeProtocol.headerSize) { [weak self] headerResult in
            guard let self else {
                return
            }

            switch headerResult {
            case let .failure(error):
                finish(.failure(error))
            case let .success(header):
                do {
                    let payloadLength = try LocalBridgeProtocol.payloadLength(from: header)
                    receiveExactly(payloadLength) { [weak self] payloadResult in
                        self?.finish(payloadResult)
                    }
                } catch {
                    finish(.failure(error))
                }
            }
        }
    }

    private func receiveExactly(
        _ expectedCount: Int,
        accumulated: Data = Data(),
        completion: @escaping @Sendable (Result<Data, Error>) -> Void
    ) {
        connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: expectedCount - accumulated.count
        ) { [weak self] data, _, isComplete, receiveError in
            guard let self else {
                return
            }

            if let receiveError {
                completion(.failure(
                    ChromeNativeHostError.bridgeUnavailable(receiveError.localizedDescription)
                ))
                return
            }

            var received = accumulated
            if let data {
                received.append(data)
            }

            if received.count == expectedCount {
                completion(.success(received))
            } else if isComplete {
                completion(.failure(
                    LocalBridgeProtocolError.incompletePayload(
                        expected: expectedCount,
                        actual: received.count
                    )
                ))
            } else {
                receiveExactly(
                    expectedCount,
                    accumulated: received,
                    completion: completion
                )
            }
        }
    }

    private func finish(_ newResult: Result<Data, Error>) {
        guard result == nil else {
            return
        }

        result = newResult
        connection.stateUpdateHandler = nil
        connection.cancel()
        completion.signal()
    }
}

private enum ChromeNativeHostError: LocalizedError {
    case emptyPayload
    case payloadTooLarge(maximum: Int, actual: Int)
    case incompleteHeader(expected: Int, actual: Int)
    case incompletePayload(expected: Int, actual: Int)
    case invalidJSON(String)
    case bridgeUnavailable(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .emptyPayload:
            return "Chrome 本机消息不能为空"
        case let .payloadTooLarge(maximum, actual):
            return "Chrome 本机消息过大（\(actual) 字节，上限 \(maximum) 字节）"
        case let .incompleteHeader(expected, actual):
            return "Chrome 本机消息头不完整（需要 \(expected) 字节，收到 \(actual) 字节）"
        case let .incompletePayload(expected, actual):
            return "Chrome 本机消息不完整（需要 \(expected) 字节，收到 \(actual) 字节）"
        case let .invalidJSON(message):
            return message
        case let .bridgeUnavailable(reason):
            return "无法连接 toView 本机 App：\(reason)"
        case .timeout:
            return "连接 toView 本机 App 超时（3 秒）"
        }
    }
}
