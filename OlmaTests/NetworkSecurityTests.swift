import XCTest
@testable import Olma

// MARK: - SecureHTTPClient error mapping

final class SecureHTTPErrorTests: XCTestCase {
    func testInvalidStatusDescriptionMentionsCode() {
        let err = SecureHTTPError.invalidStatus(503)
        XCTAssertNotNil(err.errorDescription)
        XCTAssertTrue(err.errorDescription!.contains("503"),
                      "User-facing error must surface the HTTP code so logs are debuggable")
    }

    func testInvalidStatusDescriptionMentionsCodeForClientError() {
        let err = SecureHTTPError.invalidStatus(404)
        XCTAssertTrue(err.errorDescription!.contains("404"))
    }

    func testOversizedResponseHasNonEmptyDescription() {
        let err = SecureHTTPError.oversizedResponse(10_000_000)
        XCTAssertFalse(err.errorDescription?.isEmpty ?? true,
                       "Oversized error must be presentable to user/logs")
    }
}

// MARK: - SecureHTTPClient with mocked URLProtocol

final class URLProtocolMock: URLProtocol {
    static var responseStatus: Int = 200
    static var responseBody: Data = Data()
    static var responseHeaders: [String: String] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url ?? URL(string: "https://test.invalid")!
        let response = HTTPURLResponse(
            url: url,
            statusCode: Self.responseStatus,
            httpVersion: "HTTP/1.1",
            headerFields: Self.responseHeaders
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class SecureHTTPClientStatusGateTests: XCTestCase {
    private func mockClient() -> SecureHTTPClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [URLProtocolMock.self]
        let session = URLSession(configuration: config)
        return SecureHTTPClient(session: session)
    }

    override func setUp() {
        super.setUp()
        URLProtocolMock.responseStatus = 200
        URLProtocolMock.responseBody = Data()
        URLProtocolMock.responseHeaders = [:]
    }

    func test200IsAcceptedByDefault() async throws {
        URLProtocolMock.responseStatus = 200
        URLProtocolMock.responseBody = Data("{}".utf8)
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        let data = try await mockClient().data(for: req)
        XCTAssertEqual(data, Data("{}".utf8))
    }

    func test299IsAcceptedByDefault() async throws {
        URLProtocolMock.responseStatus = 299
        URLProtocolMock.responseBody = Data("ok".utf8)
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        let data = try await mockClient().data(for: req)
        XCTAssertEqual(data, Data("ok".utf8))
    }

    func test199IsRejectedByDefault() async {
        URLProtocolMock.responseStatus = 199
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        do {
            _ = try await mockClient().data(for: req)
            XCTFail("Expected SecureHTTPError.invalidStatus(199)")
        } catch SecureHTTPError.invalidStatus(let code) {
            XCTAssertEqual(code, 199)
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func test300IsRejectedByDefault() async {
        URLProtocolMock.responseStatus = 300
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        do {
            _ = try await mockClient().data(for: req)
            XCTFail("Expected invalidStatus(300)")
        } catch SecureHTTPError.invalidStatus(let code) {
            XCTAssertEqual(code, 300)
        } catch {
            XCTFail("Wrong error: \(error)")
        }
    }

    func test4xxIsRejectedByDefault() async {
        URLProtocolMock.responseStatus = 404
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        do {
            _ = try await mockClient().data(for: req)
            XCTFail("Expected invalidStatus")
        } catch SecureHTTPError.invalidStatus { /* ok */ } catch {
            XCTFail("Wrong error: \(error)")
        }
    }

    func test4xxIsAcceptedWhenCallerOptsIntoExpandedRange() async throws {
        // MailingListService accepts 200..<500 so a structured rejection isn't a transport failure.
        URLProtocolMock.responseStatus = 400
        URLProtocolMock.responseBody = Data(#"{"valid":false}"#.utf8)
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        let data = try await mockClient().data(for: req, acceptedStatuses: 200..<500)
        XCTAssertEqual(data, Data(#"{"valid":false}"#.utf8))
    }

    func test5xxRejectedEvenWhenCallerExpandsTo500() async {
        URLProtocolMock.responseStatus = 500
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        do {
            _ = try await mockClient().data(for: req, acceptedStatuses: 200..<500)
            XCTFail("500 should be rejected")
        } catch SecureHTTPError.invalidStatus(let code) {
            XCTAssertEqual(code, 500)
        } catch {
            XCTFail("Wrong error: \(error)")
        }
    }
}

final class SecureHTTPClientBodyCapTests: XCTestCase {
    private func mockClient() -> SecureHTTPClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [URLProtocolMock.self]
        let session = URLSession(configuration: config)
        return SecureHTTPClient(session: session)
    }

    func testBodyAtCapIsAccepted() async throws {
        let body = Data(repeating: 0x41, count: 1000)
        URLProtocolMock.responseStatus = 200
        URLProtocolMock.responseBody = body
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        let result = try await mockClient().data(for: req, maxResponseBytes: 1000)
        XCTAssertEqual(result.count, 1000)
    }

    func testBodyOneByteOverCapIsRejected() async {
        let body = Data(repeating: 0x41, count: 1001)
        URLProtocolMock.responseStatus = 200
        URLProtocolMock.responseBody = body
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        do {
            _ = try await mockClient().data(for: req, maxResponseBytes: 1000)
            XCTFail("Should be rejected")
        } catch SecureHTTPError.oversizedResponse(let size) {
            XCTAssertEqual(size, 1001)
        } catch {
            XCTFail("Wrong error: \(error)")
        }
    }

    func testTinyBodyWellUnderCapIsAccepted() async throws {
        URLProtocolMock.responseStatus = 200
        URLProtocolMock.responseBody = Data([0x42])
        let req = URLRequest(url: URL(string: "https://test.invalid/x")!)
        let result = try await mockClient().data(for: req, maxResponseBytes: 1_000_000)
        XCTAssertEqual(result, Data([0x42]))
    }
}
