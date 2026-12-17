import XCTest
@testable import ThisJellyFixFeature
import ThisJellyFixCore

/// AVPlayer exposes a "CC" legible option with nothing behind it. It must not
/// show up as an empty subtitle row, but a real captions track with a language
/// (or any overlay track) has to stay.
@MainActor
final class PlayerViewModelSubtitleGhostTests: XCTestCase {
    private func track(
        name: String,
        language: String?,
        usesOverlay: Bool = false
    ) -> SubtitleTrack {
        SubtitleTrack(id: 0, name: name, language: language, usesOverlay: usesOverlay)
    }

    func testGhostCCWithoutLanguageIsDropped() {
        XCTAssertTrue(PlayerViewModel.isGhostCaption(track(name: "CC", language: nil)))
        XCTAssertTrue(PlayerViewModel.isGhostCaption(track(name: " cc ", language: "")))
    }

    func testClosedCaptionsWithoutLanguageIsDropped() {
        XCTAssertTrue(PlayerViewModel.isGhostCaption(track(name: "Closed Captions", language: nil)))
    }

    func testCCWithLanguageIsKept() {
        XCTAssertFalse(PlayerViewModel.isGhostCaption(track(name: "CC", language: "en")))
    }

    func testNormalTrackIsKept() {
        XCTAssertFalse(PlayerViewModel.isGhostCaption(track(name: "Español", language: nil)))
    }

    func testOverlayTrackIsNeverDropped() {
        XCTAssertFalse(PlayerViewModel.isGhostCaption(track(name: "CC", language: nil, usesOverlay: true)))
    }
}
