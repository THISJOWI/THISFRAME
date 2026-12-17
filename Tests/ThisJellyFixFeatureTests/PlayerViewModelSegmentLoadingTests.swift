import XCTest
@testable import ThisJellyFixFeature
import ThisJellyFixCore
import ThisJellyFixNetworking

/// Segment loading across an episode swap (BUG-006): at most one request at
/// a time per item, and a response that outlives the swap belongs to the
/// PREVIOUS episode — it must never publish its markers on the new one
/// (that latch is what made the next episode open with no "Saltar intro").
@MainActor
final class PlayerViewModelSegmentLoadingTests: XCTestCase {

    private let serverURL = URL(string: "http://localhost:1")!

    private func makeVM(
        itemId: String,
        client: StubSegmentClient
    ) -> PlayerViewModel {
        let vm = PlayerViewModel(segmentClient: client)
        vm.configureReporting(
            userId: "u1",
            serverURL: serverURL,
            token: "tok",
            itemId: itemId
        )
        vm.duration = 2400
        return vm
    }

    /// Polls until `condition` holds (or the budget runs out) so the test
    /// never races the child task that issues the request.
    private func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<400 where !condition() {
            try? await Task.sleep(nanoseconds: 5_000_000) // 2 s budget
        }
    }

    // MARK: - Stale response after a swap

    func testStaleSegmentResponseIsDroppedAfterEpisodeSwap() async {
        // The OLD episode's response is slow: it lands after the swap.
        let client = StubSegmentClient { itemId in
            try? await Task.sleep(nanoseconds: 150_000_000)
            return itemId == "ep-1"
                ? [SegmentMarker(type: .intro, start: 90, end: 150)]
                : [SegmentMarker(type: .intro, start: 30, end: 60)]
        }
        let vm = makeVM(itemId: "ep-1", client: client)

        // A fetch for the first episode is on the wire…
        async let staleLoad: Void = vm.loadSegmentsIfNeeded()
        await waitUntil { client.requestedItemIds == ["ep-1"] }

        // …and the user switches episodes while it is still in flight.
        vm.resetItemState()
        vm.configureReporting(
            userId: "u1", serverURL: serverURL, token: "tok", itemId: "ep-2"
        )
        await staleLoad

        // The new item must fetch its OWN markers: the stale response must
        // not have latched `segmentsLoaded` for ep-2.
        vm.duration = 2400
        await vm.loadSegmentsIfNeeded()

        XCTAssertEqual(
            client.requestedItemIds, ["ep-1", "ep-2"],
            "a stale response must not satisfy the new episode's load"
        )
        XCTAssertEqual(
            vm.segmentTicks, [30.0 / 2400.0],
            "the seek bar must show the NEW episode's markers, not the old ones"
        )
    }

    func testMarkersOfTheCurrentItemArePublished() async {
        let client = StubSegmentClient { _ in
            [SegmentMarker(type: .intro, start: 45, end: 75)]
        }
        let vm = makeVM(itemId: "ep-1", client: client)

        await vm.loadSegmentsIfNeeded()

        XCTAssertEqual(client.requestedItemIds, ["ep-1"])
        XCTAssertEqual(vm.segmentTicks, [45.0 / 2400.0])
    }

    // MARK: - Single request at a time

    func testConcurrentTicksIssueOnlyOneRequest() async {
        // Slow enough that a second caller arrives while the first is in
        // flight — exactly what the 0.5 s timer did.
        let client = StubSegmentClient { _ in
            try? await Task.sleep(nanoseconds: 300_000_000)
            return []
        }
        let vm = makeVM(itemId: "ep-1", client: client)

        async let first: Void = vm.loadSegmentsIfNeeded()
        await waitUntil { client.requestedItemIds.count == 1 }

        // Second tick while the first request is still running.
        await vm.loadSegmentsIfNeeded()

        await first
        XCTAssertEqual(
            client.requestedItemIds.count, 1,
            "overlapping segment fetches burned the retry budget"
        )
    }

    func testSwapMidFlightLetsTheNewItemFetchItsOwnSegments() async {
        let client = StubSegmentClient { itemId in
            if itemId == "ep-1" {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            return [SegmentMarker(type: .intro, start: 20, end: 50)]
        }
        let vm = makeVM(itemId: "ep-1", client: client)

        async let stale: Void = vm.loadSegmentsIfNeeded()
        await waitUntil { client.requestedItemIds.count == 1 }

        vm.resetItemState()
        vm.configureReporting(
            userId: "u1", serverURL: serverURL, token: "tok", itemId: "ep-2"
        )
        vm.duration = 2400

        // The new item can fetch IMMEDIATELY — the in-flight latch belongs
        // to the old generation and must not block it.
        await vm.loadSegmentsIfNeeded()
        XCTAssertEqual(client.requestedItemIds, ["ep-1", "ep-2"])

        await stale
        XCTAssertEqual(vm.segmentTicks, [20.0 / 2400.0])
    }
}

// MARK: - Stub

private final class StubSegmentClient: JellyfinSegmentProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _requestedItemIds: [String] = []
    private let handler: (String) async -> [SegmentMarker]

    init(handler: @escaping (String) async -> [SegmentMarker]) {
        self.handler = handler
    }

    var requestedItemIds: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _requestedItemIds
    }

    func fetchSegments(
        serverURL: URL,
        token: String,
        userId: String,
        itemId: String
    ) async throws -> [SegmentMarker] {
        lock.lock()
        _requestedItemIds.append(itemId)
        lock.unlock()
        return await handler(itemId)
    }
}
