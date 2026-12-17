import XCTest
@testable import ThisJellyFixNetworking

final class JellyfinServerProbeTests: XCTestCase {
    private let baseURL = URL(string: "http://jellyfin.local:8096")!

    func testProbeHitsPublicInfoEndpointAndDecodes() async throws {
        let session = StubSession(
            data: """
            {"ServerName":"My Jellyfin","Version":"10.10.0","Id":"server-id"}
            """.data(using: .utf8)!,
            statusCode: 200
        )

        let info = try await JellyfinServerProbe(session: session).publicInfo(at: baseURL)

        XCTAssertEqual(info, JellyfinPublicInfo(serverName: "My Jellyfin", version: "10.10.0", id: "server-id"))
        XCTAssertEqual(session.capturedRequest?.url?.path, "/System/Info/Public")
        XCTAssertEqual(session.capturedRequest?.value(forHTTPHeaderField: "Authorization"), "thisjellyfix/0.1")
    }

    func testNonSuccessStatusIsNotAJellyfinServer() async {
        let session = StubSession(data: Data(), statusCode: 404)

        do {
            _ = try await JellyfinServerProbe(session: session).publicInfo(at: baseURL)
            XCTFail("Expected notAJellyfinServer")
        } catch let error as JellyfinConnectionError {
            guard case .notAJellyfinServer = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testUndecodablePayloadIsNotAJellyfinServer() async {
        let session = StubSession(data: Data("not json".utf8), statusCode: 200)

        do {
            _ = try await JellyfinServerProbe(session: session).publicInfo(at: baseURL)
            XCTFail("Expected notAJellyfinServer")
        } catch let error as JellyfinConnectionError {
            guard case .notAJellyfinServer = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testNonHTTPResponseIsInvalidResponse() async {
        let session = StubSession(
            result: .success((Data(), URLResponse(
                url: baseURL,
                mimeType: nil,
                expectedContentLength: 0,
                textEncodingName: nil
            )))
        )

        do {
            _ = try await JellyfinServerProbe(session: session).publicInfo(at: baseURL)
            XCTFail("Expected invalidResponse")
        } catch let error as JellyfinConnectionError {
            guard case .invalidResponse = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}

// MARK: - Test double

private final class StubSession: JellyfinNetworkSession, @unchecked Sendable {
    private let result: Result<(Data, URLResponse), Error>
    private(set) var capturedRequest: URLRequest?

    init(result: Result<(Data, URLResponse), Error>) {
        self.result = result
    }

    convenience init(data: Data, statusCode: Int) {
        let response = HTTPURLResponse(
            url: URL(string: "http://jellyfin.local:8096/System/Info/Public")!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
        self.init(result: .success((data, response)))
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        capturedRequest = request
        return try result.get()
    }
}
