import Foundation
import XCTest
@testable import HawkNetworking

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.path == "/offline" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/octet-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(repeating: 42, count: 4096))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class HTTPFailureTests: XCTestCase {
    private func client() -> HawkHttpClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        return HawkHttpClient(configuration: configuration)
    }

    func testResponseByteBudget() async {
        do {
            _ = try await client().request(url: URL(string: "https://fixture.invalid/large")!, maxRetries: 0, maximumBytes: 32)
            XCTFail("Oversized response must fail before it becomes an accepted payload")
        } catch {}
    }

    func testAllowedResponseBytesArePreserved() async throws {
        let (data, response) = try await client().request(url: URL(string: "https://fixture.invalid/small")!, maxRetries: 0, maximumBytes: 8192)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(data, Data(repeating: 42, count: 4096))
    }

    func testSearchCanRecognizeOfflineFailure() async {
        do {
            _ = try await client().request(url: URL(string: "https://fixture.invalid/offline")!)
            XCTFail("Offline request unexpectedly succeeded")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
    }

    func testCancellationIsNotRetried() async {
        let client = client()
        let task = Task { try await client.request(url: URL(string: "https://fixture.invalid/cancel")!, maxRetries: 2) }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled request must throw") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}
