import Foundation
import Network
import OSLog
import SafariServices

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    private let logger = Logger(
        subsystem: "com.shawn.toview.Extension",
        category: "LocalBridge"
    )

    func beginRequest(with context: NSExtensionContext) {
        guard
            let item = context.inputItems.first as? NSExtensionItem,
            let message = item.userInfo?[SFExtensionMessageKey]
        else {
            complete(
                context,
                with: .failure("Safari 没有提供可保存的网页信息")
            )
            return
        }

        let command = (message as? [String: Any])?["command"] as? String ?? "unknown"
        logger.info("Forwarding Safari extension command: \(command, privacy: .public)")

        do {
            let client = try LocalBridgeClient(message: message) { result in
                switch result {
                case let .success(response):
                    self.complete(context, with: response)
                case let .failure(error):
                    self.logger.warning(
                        "Safari local bridge failed: \(error.localizedDescription, privacy: .public)"
                    )
                    self.complete(context, with: .failure(error.localizedDescription))
                }
            }
            client.start()
        } catch {
            logger.warning("Could not prepare Safari request: \(error.localizedDescription, privacy: .public)")
            complete(context, with: .failure(error.localizedDescription))
        }
    }

    private func complete(_ context: NSExtensionContext, with response: LocalBridgeResponse) {
        let item = NSExtensionItem()
        item.userInfo = [SFExtensionMessageKey: response.dictionary]
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }
}

/// A single-use client. A fresh TCP connection for each browser request keeps
/// framing and failure recovery deterministic inside the extension process.
private final class LocalBridgeClient: @unchecked Sendable {
    private enum State {
        case active
        case finished
    }

    typealias Completion = (Result<LocalBridgeResponse, Error>) -> Void

    private let queue = DispatchQueue(label: "com.shawn.toview.local-bridge.client")
    private let connection: NWConnection
    private let requestFrame: Data
    private var completion: Completion?
    private var state = State.active
    private var didSendRequest = false
    private var lastConnectionError: NWError?

    init(message: Any, completion: @escaping Completion) throws {
        guard let port = NWEndpoint.Port(rawValue: LocalBridgeProtocol.port) else {
            throw LocalBridgeClientError.invalidPort(LocalBridgeProtocol.port)
        }

        requestFrame = try LocalBridgeProtocol.encodeJSONObject(message)
        connection = NWConnection(
            host: NWEndpoint.Host(LocalBridgeProtocol.host),
            port: port,
            using: .tcp
        )
        self.completion = completion
    }

    func start() {
        connection.stateUpdateHandler = { connectionState in
            self.handleConnectionState(connectionState)
        }
        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + LocalBridgeProtocol.timeout) {
            guard self.state == .active else { return }
            self.finish(
                with: .failure(
                    LocalBridgeClientError.timeout(self.lastConnectionError)
                )
            )
        }
    }

    private func handleConnectionState(_ connectionState: NWConnection.State) {
        guard state == .active else { return }

        switch connectionState {
        case .ready:
            guard !didSendRequest else { return }
            didSendRequest = true
            sendRequest()
        case let .waiting(error):
            lastConnectionError = error
        case let .failed(error):
            finish(with: .failure(LocalBridgeClientError.appUnavailable(error)))
        case .cancelled:
            finish(with: .failure(LocalBridgeClientError.cancelled))
        case .setup, .preparing:
            break
        @unknown default:
            finish(with: .failure(LocalBridgeClientError.unknownConnectionState))
        }
    }

    private func sendRequest() {
        connection.send(
            content: requestFrame,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { error in
                guard self.state == .active else { return }

                if let error {
                    self.finish(with: .failure(LocalBridgeClientError.sendFailed(error)))
                    return
                }

                self.receiveHeader()
            }
        )
    }

    private func receiveHeader() {
        connection.receive(
            minimumIncompleteLength: LocalBridgeProtocol.headerSize,
            maximumLength: LocalBridgeProtocol.headerSize
        ) { data, _, _, error in
            guard self.state == .active else { return }

            if let error {
                self.finish(with: .failure(LocalBridgeClientError.readFailed(error)))
                return
            }

            let header = data ?? Data()

            do {
                let payloadLength = try LocalBridgeProtocol.payloadLength(from: header)
                self.receivePayload(length: payloadLength)
            } catch {
                self.finish(with: .failure(error))
            }
        }
    }

    private func receivePayload(length: Int) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) {
            data, _, _, error in
            guard self.state == .active else { return }

            if let error {
                self.finish(with: .failure(LocalBridgeClientError.readFailed(error)))
                return
            }

            let payload = data ?? Data()

            guard payload.count == length else {
                self.finish(
                    with: .failure(
                        LocalBridgeProtocolError.incompletePayload(
                            expected: length,
                            actual: payload.count
                        )
                    )
                )
                return
            }

            do {
                let response = try LocalBridgeProtocol.decode(
                    LocalBridgeResponse.self,
                    from: payload
                )
                self.finish(with: .success(response))
            } catch {
                self.finish(with: .failure(error))
            }
        }
    }

    private func finish(with result: Result<LocalBridgeResponse, Error>) {
        guard state == .active else { return }
        state = .finished

        connection.stateUpdateHandler = nil
        connection.cancel()

        let callback = completion
        completion = nil
        callback?(result)
    }
}

private enum LocalBridgeClientError: LocalizedError {
    case invalidPort(UInt16)
    case timeout(NWError?)
    case appUnavailable(NWError)
    case sendFailed(NWError)
    case readFailed(NWError)
    case cancelled
    case unknownConnectionState

    var errorDescription: String? {
        switch self {
        case let .invalidPort(port):
            return "本机通信端口无效：\(port)"
        case .timeout:
            return "连接 toView App 超时（3 秒），请确认 App 已启动"
        case let .appUnavailable(error):
            return "无法连接到 toView App，请先启动 App（\(String(describing: error))）"
        case let .sendFailed(error):
            return "发送保存请求失败：\(String(describing: error))"
        case let .readFailed(error):
            return "读取保存结果失败：\(String(describing: error))"
        case .cancelled:
            return "与 toView App 的连接已取消"
        case .unknownConnectionState:
            return "与 toView App 的连接进入未知状态"
        }
    }
}
