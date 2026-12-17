import XCTest
@testable import ThisJellyFixDiscovery
@testable import ThisJellyFixCore

/// Post-playback related shelf: genre affinity, no self/duplicate, deterministic
/// ordering and a graceful top-rated fallback.
final class LibraryRecommenderRelatedTests: XCTestCase {
    private func item(
        _ id: String,
        name: String,
        type: String = "Movie",
        genres: [String] = [],
        rating: Double? = nil,
        tmdbId: String? = nil
    ) -> JellyfinMediaItem {
        JellyfinMediaItem(
            id: id,
            name: name,
            type: type,
            communityRating: rating,
            genres: genres,
            providerIds: tmdbId.map { ["Tmdb": $0] }
        )
    }

    func testSharedGenresRankAboveUnrelatedTitles() {
        let seed = item("seed", name: "Seed", genres: ["Sci-Fi", "Drama"])
        let library = [
            seed,
            item("sci", name: "Other SciFi", genres: ["Sci-Fi"], rating: 8.0),
            item("drama", name: "Other Drama", genres: ["Drama"], rating: 7.0),
            item("comedy", name: "Comedy", genres: ["Comedy"], rating: 9.9),
        ]
        let result = LibraryRecommender.related(to: seed, from: library)
        XCTAssertEqual(result.map(\.id), ["sci", "drama"])
    }

    func testSameTypeBreaksTieAndRatingDecidesNext() {
        let seed = item("seed", name: "Seed", type: "Series", genres: ["Drama"])
        let library = [
            item("movie", name: "Movie Same Genre", type: "Movie", genres: ["Drama"], rating: 9.0),
            item("series", name: "Series Same Genre", type: "Series", genres: ["Drama"], rating: 7.0),
            item("series2", name: "Series Same Genre 2", type: "Series", genres: ["Drama"], rating: 8.5),
        ]
        let result = LibraryRecommender.related(to: seed, from: library)
        XCTAssertEqual(result.map(\.id), ["series2", "series", "movie"])
    }

    func testSeedAndSameTmdbAreExcluded() {
        let seed = item("seed", name: "Seed", genres: ["Drama"], tmdbId: "42")
        let duplicate = item("dup", name: "Duplicate", genres: ["Drama"], tmdbId: "42")
        let library = [seed, duplicate, item("ok", name: "Ok", genres: ["Drama"])]
        XCTAssertEqual(LibraryRecommender.related(to: seed, from: library).map(\.id), ["ok"])
    }

    func testOnlyMoviesAndSeriesAreCandidates() {
        let seed = item("seed", name: "Seed", genres: ["Drama"])
        let library = [
            seed,
            item("ep", name: "Episode", type: "Episode", genres: ["Drama"]),
            item("movie", name: "Movie", genres: ["Drama"]),
        ]
        XCTAssertEqual(LibraryRecommender.related(to: seed, from: library).map(\.id), ["movie"])
    }

    func testNoGenreSeedFallsBackToTopRated() {
        let seed = item("seed", name: "Seed")
        let library = [
            seed,
            item("low", name: "Low", rating: 5.0),
            item("high", name: "High", rating: 9.0),
        ]
        XCTAssertEqual(LibraryRecommender.related(to: seed, from: library).map(\.id), ["high", "low"])
    }

    func testLimitAndEmptyLibrary() {
        let seed = item("seed", name: "Seed", genres: ["Drama"])
        let many = (1...10).map { item("m\($0)", name: "Movie \($0)", genres: ["Drama"]) }
        XCTAssertEqual(LibraryRecommender.related(to: seed, from: [seed] + many, limit: 3).count, 3)
        XCTAssertTrue(LibraryRecommender.related(to: seed, from: [], limit: 3).isEmpty)
        XCTAssertTrue(LibraryRecommender.related(to: seed, from: [seed], limit: 0).isEmpty)
    }

    func testDownloadedItemsMatchFinishedEntriesByTmdbOrTitle() {
        let library = [
            item("movie1", name: "Dune", genres: ["Sci-Fi"], tmdbId: "438631"),
            item("series1", name: "Andor", type: "Series", genres: ["Drama"]),
            item("ep", name: "Episode", type: "Episode"),
            item("other", name: "Otra", genres: ["Drama"], tmdbId: "99"),
        ]
        let entries = [
            DownloadEntry(id: "1", service: .radarr, title: "Dune 2021", tmdbId: "438631", state: .available),
            DownloadEntry(id: "2", service: .sonarr, title: "Andor", tmdbId: nil, state: .completed),
            DownloadEntry(id: "3", service: .radarr, title: "Otra", tmdbId: "99", state: .downloading(progress: 0.5)),
        ]
        let result = LibraryRecommender.downloadedItems(from: library, entries: entries)
        XCTAssertEqual(Set(result.map(\.id)), ["movie1", "series1"])
    }

    func testDownloadedItemsEmptyWithoutFinishedEntries() {
        let library = [item("movie1", name: "Dune", tmdbId: "1")]
        let pending = [DownloadEntry(id: "1", service: .radarr, title: "Dune", state: .queued)]
        XCTAssertTrue(LibraryRecommender.downloadedItems(from: library, entries: pending).isEmpty)
        XCTAssertTrue(LibraryRecommender.downloadedItems(from: library, entries: []).isEmpty)
    }
}
