import XCTest
@testable import ThisJellyFixFeature
import ThisJellyFixCore
import ThisJellyFixNetworking
import ThisJellyFixPlayback

/// Auto-advance to the next episode (Netflix-style): the REAL end arms a
/// short countdown when a successor is wired, and any user interaction with
/// the episode that just ended (screen tap, seek) cancels it for good.
@MainActor
final class PlayerViewModelAutoAdvanceTests: XCTestCase {

    private func makeVM(
        hasNextEpisode: Bool = true
    ) -> (PlayerViewModel, StubPlaybackReporter, Counter) {
        let vm = PlayerViewModel()
        let reporter = StubPlaybackReporter()
        let counter = Counter()
        vm.reporter = reporter
        vm.configureReporting(
            userId: "u1",
            serverURL: URL(string: "http://localhost:1")!,
            token: "tok",
            itemId: "ep-1",
            playSessionId: "ps-1"
        )
        vm.duration = 2400
        vm.currentTime = 2399
        vm.hasNextEpisode = hasNextEpisode
        if hasNextEpisode {
            vm.onPlayNextEpisode = { counter.value += 1 }
        }
        return (vm, reporter, counter)
    }

    // MARK: - Arming

    func testNaturalEndArmsCountdownWhenNextEpisodeIsWired() async {
        let (vm, _, _) = makeVM()

        vm.handleEngineState(.ended(itemID: "ep-1"))

        XCTAssertEqual(vm.autoAdvanceCountdown, PlayerViewModel.autoAdvanceDelay)
        XCTAssertTrue(vm.playbackCompleted)
    }

    func testNaturalEndWithoutNextEpisodeDoesNotArm() async {
        let (vm, _, _) = makeVM(hasNextEpisode: false)

        vm.handleEngineState(.ended(itemID: "ep-1"))

        XCTAssertNil(vm.autoAdvanceCountdown, "a movie/last episode must not count down")
    }

    func testStaleEndFromAnotherItemDoesNotArm() async {
        let (vm, _, _) = makeVM()

        vm.handleEngineState(.ended(itemID: "ep-previous"))

        XCTAssertNil(vm.autoAdvanceCountdown)
    }

    // MARK: - Firing

    func testCountdownDecrementsPerTickAndFiresOnce() async {
        let (vm, _, counter) = makeVM()
        vm.handleEngineState(.ended(itemID: "ep-1"))

        vm.tickAutoAdvance(delta: 4)
        XCTAssertEqual(vm.autoAdvanceCountdown ?? 0, 6, accuracy: 0.001)
        XCTAssertEqual(counter.value, 0, "must not advance early")

        vm.tickAutoAdvance(delta: 6) // reaches zero
        XCTAssertNil(vm.autoAdvanceCountdown)
        XCTAssertEqual(counter.value, 1)

        // Later ticks must not fire it a second time.
        vm.tickAutoAdvance(delta: 0.5)
        XCTAssertEqual(counter.value, 1)
    }

    // MARK: - Cancellation

    func testScreenTapCancelsCountdownPermanently() async {
        let (vm, _, counter) = makeVM()
        vm.handleEngineState(.ended(itemID: "ep-1"))

        vm.cancelAutoAdvance() // what the tap gesture calls

        XCTAssertNil(vm.autoAdvanceCountdown)
        vm.tickAutoAdvance(delta: 10)
        XCTAssertEqual(counter.value, 0, "a cancelled countdown must stay off")
    }

    func testForwardSeekCancelsCountdown() async {
        let (vm, _, counter) = makeVM()
        vm.handleEngineState(.ended(itemID: "ep-1"))

        await vm.seek(to: 1200)

        XCTAssertNil(vm.autoAdvanceCountdown, "seeking means the user is still on this episode")
        vm.tickAutoAdvance(delta: 10)
        XCTAssertEqual(counter.value, 0)
        XCTAssertFalse(vm.isSeeking, "the seek itself must settle")
    }

    func testBackwardSeekAlsoCancelsCountdown() async {
        let (vm, _, counter) = makeVM()
        vm.handleEngineState(.ended(itemID: "ep-1"))

        await vm.seekRelative(-30)

        XCTAssertNil(vm.autoAdvanceCountdown)
        vm.tickAutoAdvance(delta: 10)
        XCTAssertEqual(counter.value, 0)
    }

    func testCancellingIsAOneWayDoorForTheItem() async {
        let (vm, _, counter) = makeVM()
        vm.handleEngineState(.ended(itemID: "ep-1"))

        vm.cancelAutoAdvance()
        XCTAssertNil(vm.autoAdvanceCountdown)

        // A stray tick with a fresh budget must not resurrect it.
        vm.tickAutoAdvance(delta: -100)
        XCTAssertNil(vm.autoAdvanceCountdown)
        XCTAssertEqual(counter.value, 0)
    }

    func testEpisodeSwapClearsCountdownAndRearmsCleanForTheNewItem() async {
        let (vm, _, counter) = makeVM()
        vm.handleEngineState(.ended(itemID: "ep-1"))
        XCTAssertNotNil(vm.autoAdvanceCountdown)

        // The swap path resets per-item state before configuring the new one.
        vm.resetItemState()
        XCTAssertNil(vm.autoAdvanceCountdown, "the countdown must not leak into the next episode")
        XCTAssertFalse(vm.playbackCompleted)

        // The new episode ends later → a fresh countdown arms again.
        vm.configureReporting(
            userId: "u1",
            serverURL: URL(string: "http://localhost:1")!,
            token: "tok",
            itemId: "ep-2"
        )
        vm.handleEngineState(.ended(itemID: "ep-2"))
        XCTAssertEqual(vm.autoAdvanceCountdown, PlayerViewModel.autoAdvanceDelay)

        vm.tickAutoAdvance(delta: PlayerViewModel.autoAdvanceDelay)
        XCTAssertEqual(counter.value, 1)
    }

    func testTeardownClearsCountdown() async {
        let (vm, _, counter) = makeVM()
        vm.handleEngineState(.ended(itemID: "ep-1"))

        vm.stopSync(reportStop: true)

        XCTAssertNil(vm.autoAdvanceCountdown)
        vm.tickAutoAdvance(delta: 10)
        XCTAssertEqual(counter.value, 0)
    }

    // MARK: - Credits button race

    /// At the exact duration the credits marker stops containing the
    /// playhead, so a tick can clear `activeSegment` just before the tap
    /// lands. A completed item must still advance from that button.
    func testCreditsButtonStillAdvancesAfterTheSegmentCleared() async {
        let (vm, _, counter) = makeVM()
        vm.handleEngineState(.ended(itemID: "ep-1"))
        vm.activeSegment = nil // the tick cleared it at the exact end

        vm.playNextEpisode()

        XCTAssertEqual(counter.value, 1)
        XCTAssertNil(vm.autoAdvanceCountdown, "an explicit tap supersedes the countdown")
    }

    func testCreditsButtonStaysGatedBeforeTheEnd() async {
        let (vm, _, counter) = makeVM()
        vm.activeSegment = SegmentMarker(type: .intro, start: 0, end: 30)

        vm.playNextEpisode()

        XCTAssertEqual(counter.value, 0, "only the credits/completed state may trigger it")
    }

    // MARK: - Credits start the countdown

    /// Netflix starts the countdown when the credits begin, not at the last
    /// frame. Repeated ticks inside the credits must not restart it.
    func testCreditsArmTheCountdownOnce() async {
        let client = StubCreditsSegmentClient(
            markers: [SegmentMarker(type: .credits, start: 2350, end: 2400)]
        )
        let vm = PlayerViewModel(segmentClient: client)
        vm.configureReporting(
            userId: "u1",
            serverURL: URL(string: "http://localhost:1")!,
            token: "tok",
            itemId: "ep-1"
        )
        let counter = Counter()
        vm.hasNextEpisode = true
        vm.onPlayNextEpisode = { counter.value += 1 }
        vm.duration = 2400
        vm.currentTime = 2360
        vm.isPlaying = true

        await vm.loadSegmentsIfNeeded()
        vm.evaluateSkipState(delta: 0.5)

        XCTAssertEqual(vm.autoAdvanceCountdown, PlayerViewModel.autoAdvanceDelay)

        vm.tickAutoAdvance(delta: 4)
        XCTAssertEqual(vm.autoAdvanceCountdown ?? 0, 6, accuracy: 0.001)

        // Still inside the credits: the countdown must keep its remaining
        // time instead of being re-armed to the full delay each tick.
        vm.evaluateSkipState(delta: 0.5)
        XCTAssertEqual(vm.autoAdvanceCountdown ?? 0, 6, accuracy: 0.001)

        vm.tickAutoAdvance(delta: 6)
        XCTAssertEqual(counter.value, 1)

        // The credits button firing right after the countdown cannot stack
        // a second swap on the player that is already switching.
        vm.playNextNow()
        XCTAssertEqual(counter.value, 1)
    }

    func testCreditsDoNotArmWithoutASuccessor() async {
        let client = StubCreditsSegmentClient(
            markers: [SegmentMarker(type: .credits, start: 2350, end: 2400)]
        )
        let vm = PlayerViewModel(segmentClient: client)
        vm.configureReporting(
            userId: "u1",
            serverURL: URL(string: "http://localhost:1")!,
            token: "tok",
            itemId: "ep-1"
        )
        vm.hasNextEpisode = false
        vm.duration = 2400
        vm.currentTime = 2360
        vm.isPlaying = true

        await vm.loadSegmentsIfNeeded()
        vm.evaluateSkipState(delta: 0.5)

        XCTAssertNil(vm.autoAdvanceCountdown)
    }
}

// MARK: - Segment stub

private final class StubCreditsSegmentClient: JellyfinSegmentProviding, @unchecked Sendable {
    let markers: [SegmentMarker]

    init(markers: [SegmentMarker]) {
        self.markers = markers
    }

    func fetchSegments(
        serverURL: URL,
        token: String,
        userId: String,
        itemId: String
    ) async throws -> [SegmentMarker] {
        markers
    }
}

// MARK: - Stubs

private final class Counter: @unchecked Sendable {
    var value = 0
}

private final class StubPlaybackReporter: JellyfinPlaybackReporting, @unchecked Sendable {
    var playSessionId: String?

    func reportPlaying(
        userId: String,
        serverURL: URL,
        token: String,
        itemId: String,
        mediaSourceId: String
    ) async {}

    func reportProgress(
        userId: String,
        serverURL: URL,
        token: String,
        itemId: String,
        mediaSourceId: String,
        positionTicks: Int64,
        isPaused: Bool
    ) async {}

    func reportStopped(
        userId: String,
        serverURL: URL,
        token: String,
        itemId: String,
        mediaSourceId: String,
        positionTicks: Int64
    ) async {}
}
