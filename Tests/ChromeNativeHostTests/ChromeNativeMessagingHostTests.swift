import Foundation
import XCTest
@testable import ChromeNativeHostCore

final class ChromeNativeMessagingHostTests: XCTestCase {
    func testChromeFrameUsesNativeLengthAndRoundTrips() throws {
        let payload = Data("abc".utf8)
        let frame = try ChromeNativeMessageFraming.frame(payload)

        XCTAssertEqual(Array(frame.prefix(4)), [3, 0, 0, 0])
        XCTAssertEqual(
            try ChromeNativeMessageFraming.payloadLength(from: Data(frame.prefix(4))),
            payload.count
        )
        XCTAssertEqual(Data(frame.dropFirst(4)), payload)
    }

    func testRunForwardsOnlyOneMessageAndWritesOneResponse() throws {
        let firstPayload = Data(#"{"command":"save","page":{"url":"https://example.com"}}"#.utf8)
        let secondPayload = Data(#"{"command":"save","page":{"url":"https://ignored.example"}}"#.utf8)
        let input = try ChromeNativeMessageFraming.frame(firstPayload)
            + ChromeNativeMessageFraming.frame(secondPayload)
        let bridgeResponse = Data(#"{"success":true,"message":"已保存","wasExisting":false}"#.utf8)
        var forwardedPayloads: [Data] = []

        let result = try invokeHost(input: input) { payload in
            forwardedPayloads.append(payload)
            return bridgeResponse
        }

        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(forwardedPayloads, [firstPayload])
        XCTAssertEqual(result.payload, bridgeResponse)
        XCTAssertEqual(result.rawOutput.count, 4 + bridgeResponse.count)
    }

    func testOversizedDeclaredLengthReturnsReadableJSONWithoutForwarding() throws {
        var declaredLength = UInt32(ChromeNativeMessageFraming.maximumPayloadSize + 1)
        let input = Data(bytes: &declaredLength, count: 4)
        var didForward = false

        let result = try invokeHost(input: input) { _ in
            didForward = true
            return Data()
        }
        let response = try JSONDecoder().decode(TestResponse.self, from: result.payload)

        XCTAssertEqual(result.status, 1)
        XCTAssertFalse(didForward)
        XCTAssertFalse(response.success)
        XCTAssertTrue(response.message?.contains("上限 65536 字节") == true)
    }

    func testIncompletePayloadReturnsReadableJSONWithoutForwarding() throws {
        var declaredLength = UInt32(12)
        var input = Data(bytes: &declaredLength, count: 4)
        input.append(Data("{}".utf8))
        var didForward = false

        let result = try invokeHost(input: input) { _ in
            didForward = true
            return Data()
        }
        let response = try JSONDecoder().decode(TestResponse.self, from: result.payload)

        XCTAssertEqual(result.status, 1)
        XCTAssertFalse(didForward)
        XCTAssertFalse(response.success)
        XCTAssertTrue(response.message?.contains("需要 12 字节，收到 2 字节") == true)
    }

    func testInvalidJSONReturnsReadableJSONWithoutForwarding() throws {
        let input = try ChromeNativeMessageFraming.frame(Data("not-json".utf8))
        var didForward = false

        let result = try invokeHost(input: input) { _ in
            didForward = true
            return Data()
        }
        let response = try JSONDecoder().decode(TestResponse.self, from: result.payload)

        XCTAssertEqual(result.status, 1)
        XCTAssertFalse(didForward)
        XCTAssertFalse(response.success)
        XCTAssertTrue(response.message?.contains("请求无效") == true)
    }

    func testForwardingFailureBecomesReadableJSONResponse() throws {
        let input = try ChromeNativeMessageFraming.frame(Data(#"{"command":"save"}"#.utf8))

        let result = try invokeHost(input: input) { _ in
            throw TestForwardingError.appUnavailable
        }
        let response = try JSONDecoder().decode(TestResponse.self, from: result.payload)

        XCTAssertEqual(result.status, 1)
        XCTAssertFalse(response.success)
        XCTAssertEqual(response.message, "测试：toView App 未运行")
    }

    private func invokeHost(
        input: Data,
        forward: ChromeNativeMessagingHost.Forwarder
    ) throws -> HostResult {
        let inputPipe = Pipe()
        let outputPipe = Pipe()

        try inputPipe.fileHandleForWriting.write(contentsOf: input)
        inputPipe.fileHandleForWriting.closeFile()

        let status = ChromeNativeMessagingHost.run(
            input: inputPipe.fileHandleForReading,
            output: outputPipe.fileHandleForWriting,
            forward: forward
        )
        outputPipe.fileHandleForWriting.closeFile()

        let rawOutput = outputPipe.fileHandleForReading.readDataToEndOfFile()
        XCTAssertGreaterThanOrEqual(rawOutput.count, 4)

        let header = Data(rawOutput.prefix(4))
        let payloadLength = try ChromeNativeMessageFraming.payloadLength(from: header)
        XCTAssertEqual(rawOutput.count, 4 + payloadLength)

        return HostResult(
            status: status,
            payload: Data(rawOutput.dropFirst(4)),
            rawOutput: rawOutput
        )
    }
}

private struct HostResult {
    let status: Int32
    let payload: Data
    let rawOutput: Data
}

private struct TestResponse: Decodable {
    let success: Bool
    let message: String?
}

private enum TestForwardingError: LocalizedError {
    case appUnavailable

    var errorDescription: String? {
        "测试：toView App 未运行"
    }
}
