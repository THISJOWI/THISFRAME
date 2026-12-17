import XCTest
@testable import ThisJellyFixNetworking

/// Payload parsing of the Jellyfin UDP discovery announcements.
final class JellyfinServerDiscoveryTests: XCTestCase {
    private func decode(_ json: String) -> DiscoveredServer? {
        JellyfinServerDiscovery.decode(Data(json.utf8))
    }

    func testDecodesReadyAddress() {
        let server = decode(#"{"Address":"http://192.168.1.10:8096","Id":"abc","Name":"Casa"}"#)

        XCTAssertEqual(server?.id, "abc")
        XCTAssertEqual(server?.name, "Casa")
        XCTAssertEqual(server?.url.absoluteString, "http://192.168.1.10:8096")
    }

    func testAssumesHTTPAndUsesAdvertisedPort() {
        let server = decode(#"{"Address":"192.168.1.10","Id":"abc","Name":"Casa","HttpPort":8096}"#)

        XCTAssertEqual(server?.url.absoluteString, "http://192.168.1.10:8096")
    }

    func testHTTPSAddressKeepsSecurePort() {
        let server = decode(#"{"Address":"https://jelly.example.com","Id":"abc","Name":"Remoto","HttpPort":8096,"HttpsPort":8920}"#)

        XCTAssertEqual(server?.url.absoluteString, "https://jelly.example.com:8920")
    }

    func testEndpointAddressFallback() {
        let server = decode(#"{"EndpointAddress":"http://10.0.0.2:8096","Id":"abc","Name":"Nave"}"#)

        XCTAssertEqual(server?.url.absoluteString, "http://10.0.0.2:8096")
    }

    func testNameFallsBackToHost() {
        let server = decode(#"{"Address":"http://192.168.1.10:8096","Id":"abc"}"#)

        XCTAssertEqual(server?.name, "192.168.1.10")
    }

    func testMissingAddressIsIgnored() {
        XCTAssertNil(decode(#"{"Id":"abc","Name":"Casa"}"#))
    }

    func testGarbageIsIgnored() {
        XCTAssertNil(decode("not json"))
    }
}
