import Foundation
import Network
import OSLog

/// Receives one length-prefixed JSON request per loopback TCP connection and
/// returns one response before closing that connection.
final class LocalBridgeServer {
    typealias RequestHandler = @Sendable (LocalBridgeRequest) async throws -> LocalBridgeResponse

    private let queue = DispatchQueue(label: "com.shawn.toview.local-bridge.server")
    private let requestHandler: RequestHandler
    private let logger = Logger(subsystem: "com.shawn.toview", category: "LocalBridge")
    private var listener: NWListener?

    init(requestHandler: @escaping RequestHandler) {
        self.requestHandler = requestHandler
    }

    /// The app's production request router. Keeping the closure initializer
    /// above also makes the transport independently testable.
    convenience init(repository: SQLiteSavedPageRepository) {
        self.init { request in
            guard request.command == "savePage" else {
                throw LocalBridgeServerError.unsupportedCommand(request.command)
            }

            guard let page = request.page else {
                throw LocalBridgeServerError.missingPage
            }

            guard
                let url = URL(string: page.url),
                let scheme = url.scheme?.lowercased(),
                (scheme == "http" || scheme == "https"),
                url.host != nil
            else {
                throw LocalBridgeServerError.unsupportedURL
            }

            guard let sourceBrowser = SourceBrowser(rawValue: page.sourceBrowser) else {
                throw LocalBridgeServerError.unsupportedBrowser(page.sourceBrowser)
            }

            let draft = SavedPageDraft(
                url: page.url,
                title: page.title,
                faviconURL: page.faviconURL,
                sourceBrowser: sourceBrowser
            )
            let result = try await repository.save(draft)
            return .saved(wasExisting: result.wasExisting)
        }
    }

    func start() throws {
        guard listener == nil else {
            return
        }

        guard let port = NWEndpoint.Port(rawValue: LocalBridgeProtocol.port) else {
            throw LocalBridgeServerError.invalidPort(LocalBridgeProtocol.port)
        }

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(
            host: NWEndpoint.Host(LocalBridgeProtocol.host),
            port: port
        )

        let listener = try NWListener(using: parameters)
        let queue = self.queue
        let requestHandler = self.requestHandler
        let logger = self.logger

        listener.newConnectionHandler = { connection in
            LocalBridgeServerConnection(
                connection: connection,
                queue: queue,
                requestHandler: requestHandler,
                logger: logger
            ).start()
        }
        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready:
                logger.info(
                    "Local bridge listening on \(LocalBridgeProtocol.host, privacy: .public):\(LocalBridgeProtocol.port, privacy: .public)"
                )
            case let .waiting(error):
                logger.warning("Local bridge waiting: \(String(describing: error), privacy: .public)")
            case let .failed(error):
                logger.error("Local bridge failed: \(String(describing: error), privacy: .public)")
                listener?.cancel()
            case .cancelled:
                logger.info("Local bridge stopped")
            case .setup:
                break
            @unknown default:
                logger.warning("Local bridge entered an unknown state")
            }
        }

        self.listener = listener
        listener.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    deinit {
        listener?.cancel()
    }
}

private final class LocalBridgeServerConnection: @unchecked Sendable {
    private enum State {
        case active
        case replying
        case finished
    }

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let requestHandler: LocalBridgeServer.RequestHandler
    private let logger: Logger
    private var state = State.active
    private var didStartReading = false

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        requestHandler: @escaping LocalBridgeServer.RequestHandler,
        logger: Logger
    ) {
        self.connection = connection
        self.queue = queue
        self.requestHandler = requestHandler
        self.logger = logger
    }

    func start() {
        connection.stateUpdateHandler = { state in
            self.handleConnectionState(state)
        }
        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + LocalBridgeProtocol.timeout) {
            guard self.state == .active else { return }
            self.logger.warning("Local bridge request timed out")
            self.reply(.failure("保存请求超时（3 秒），请重试"))
        }
    }

    private func handleConnectionState(_ connectionState: NWConnection.State) {
        guard state == .active else { return }

        switch connectionState {
        case .ready:
            guard !didStartReading else { return }
            didStartReading = true
            receiveHeader()
        case let .failed(error):
            logger.warning("Local bridge connection failed: \(String(describing: error), privacy: .public)")
            finish()
        case .cancelled:
            finish()
        case .setup, .preparing, .waiting:
            break
        @unknown default:
            finish()
        }
    }

    private func receiveHeader() {
        connection.receive(
            minimumIncompleteLength: LocalBridgeProtocol.headerSize,
            maximumLength: LocalBridgeProtocol.headerSize
        ) { data, _, _, error in
            guard self.state == .active else { return }

            if let error {
                self.reply(.failure("读取保存请求失败：\(String(describing: error))"))
                return
            }

            let header = data ?? Data()

            do {
                let payloadLength = try LocalBridgeProtocol.payloadLength(from: header)
                self.receivePayload(length: payloadLength)
            } catch {
                self.reply(.failure(error.localizedDescription))
            }
        }
    }

    private func receivePayload(length: Int) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) {
            data, _, _, error in
            guard self.state == .active else { return }

            if let error {
                self.reply(.failure("读取保存请求失败：\(String(describing: error))"))
                return
            }

            let payload = data ?? Data()

            guard payload.count == length else {
                self.reply(
                    .failure(
                        LocalBridgeProtocolError.incompletePayload(
                            expected: length,
                            actual: payload.count
                        ).localizedDescription
                    )
                )
                return
            }

            let request: LocalBridgeRequest

            do {
                request = try LocalBridgeProtocol.decode(LocalBridgeRequest.self, from: payload)
            } catch {
                self.reply(.failure(error.localizedDescription))
                return
            }

            Task { [requestHandler = self.requestHandler, weak self] in
                let response: LocalBridgeResponse

                do {
                    response = try await requestHandler(request)
                } catch {
                    response = .failure(error.localizedDescription)
                }

                self?.queue.async { [weak self] in
                    self?.reply(response)
                }
            }
        }
    }

    private func reply(_ response: LocalBridgeResponse) {
        guard state == .active else { return }
        state = .replying

        let frame: Data

        do {
            frame = try LocalBridgeProtocol.encode(response)
        } catch {
            logger.error("Could not encode local bridge response: \(error.localizedDescription, privacy: .public)")
            finish()
            return
        }

        connection.send(
            content: frame,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { error in
                if let error {
                    self.logger.warning(
                        "Could not send local bridge response: \(String(describing: error), privacy: .public)"
                    )
                }

                self.finish()
            }
        )
    }

    private func finish() {
        guard state != .finished else { return }
        state = .finished
        connection.stateUpdateHandler = nil
        connection.cancel()
    }
}

enum LocalBridgeServerError: LocalizedError {
    case invalidPort(UInt16)
    case unsupportedCommand(String)
    case missingPage
    case unsupportedURL
    case unsupportedBrowser(String)

    var errorDescription: String? {
        switch self {
        case let .invalidPort(port):
            return "本机通信端口无效：\(port)"
        case let .unsupportedCommand(command):
            return "不支持的本机命令：\(command)"
        case .missingPage:
            return "保存请求缺少网页信息"
        case .unsupportedURL:
            return "仅支持保存 http 或 https 网页"
        case let .unsupportedBrowser(browser):
            return "不支持的来源浏览器：\(browser)"
        }
    }
}
