import XCTest
@testable import ThisJellyFixCore

/// Seek step preferences: defaults match the historical 15 s back / 30 s
/// forward actions, survive round-trip and reject nonsensical stored values.
final class SeekSettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "seek.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testDefaultsAreBack15Forward30() {
        let settings = SeekSettings.current(defaults)
        XCTAssertEqual(settings.backwardSeconds, 15)
        XCTAssertEqual(settings.forwardSeconds, 30)
    }

    func testRoundTripPersistsBothSteps() {
        defaults.set(10, forKey: SeekSettings.Key.backward)
        defaults.set(60, forKey: SeekSettings.Key.forward)
        let settings = SeekSettings.current(defaults)
        XCTAssertEqual(settings.backwardSeconds, 10)
        XCTAssertEqual(settings.forwardSeconds, 60)
    }

    func testInvalidStoredValuesFallBackToDefaults() {
        defaults.set(0, forKey: SeekSettings.Key.backward)
        defaults.set(-5, forKey: SeekSettings.Key.forward)
        let settings = SeekSettings.current(defaults)
        XCTAssertEqual(settings.backwardSeconds, 15)
        XCTAssertEqual(settings.forwardSeconds, 30)
    }

    func testOutOfRangeValuesAreClamped() {
        XCTAssertEqual(SeekSettings(forwardSeconds: 999, backwardSeconds: 1).forwardSeconds, 120)
        XCTAssertEqual(SeekSettings(forwardSeconds: 999, backwardSeconds: 1).backwardSeconds, 5)
    }

    func testOptionsAreAscendingAndSane() {
        XCTAssertEqual(SeekSettings.options, SeekSettings.options.sorted())
        XCTAssertTrue(SeekSettings.options.allSatisfy { $0 >= 5 && $0 <= 60 })
        XCTAssertTrue(SeekSettings.options.contains(15))
        XCTAssertTrue(SeekSettings.options.contains(30))
    }

    func testSymbolNamesUseNumberedGlyphsWhenAvailable() {
        XCTAssertEqual(SeekSettings.symbolName(seconds: 15, forward: false), "gobackward.15")
        XCTAssertEqual(SeekSettings.symbolName(seconds: 30, forward: true), "goforward.30")
        XCTAssertEqual(SeekSettings.symbolName(seconds: 5, forward: true), "goforward")
    }
}
