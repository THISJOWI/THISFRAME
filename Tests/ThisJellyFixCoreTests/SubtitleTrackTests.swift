import XCTest
@testable import ThisJellyFixCore

final class SubtitleTrackTests: XCTestCase {
    func testServerIndexAndEngineIndexRemainDistinct() {
        let track = SubtitleTrack(
            id: 10_000,
            name: "Español",
            language: "spa",
            isExternal: false,
            usesOverlay: true,
            serverIndex: 7
        )

        XCTAssertEqual(track.serverIndex, 7)
        XCTAssertNil(track.engineIndex)
        XCTAssertTrue(track.usesOverlay)
        XCTAssertFalse(track.isExternal)
    }

    func testNativeTrackCarriesEngineOptionIndexWithoutServerIndex() {
        let track = SubtitleTrack(
            id: 1,
            name: "English",
            language: "en",
            engineIndex: 1
        )

        XCTAssertNil(track.serverIndex)
        XCTAssertEqual(track.engineIndex, 1)
        XCTAssertFalse(track.usesOverlay)
    }
}
