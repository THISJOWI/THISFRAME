import XCTest
import ThisJellyFixCore
@testable import ThisJellyFixNetworking

final class StreamURLResolverTests: XCTestCase {
    private let server = URL(string: "http://localhost:8096")!

    // MARK: - Relative resolution

    func testResolvesRelativePathAgainstServer() throws {
        let url = try XCTUnwrap(
            StreamURLResolver.resolve("/Videos/i1/stream?static=true", serverURL: server, token: "tok")
        )
        XCTAssertEqual(url.absoluteString, "http://localhost:8096/Videos/i1/stream?static=true&ApiKey=tok")
    }

    func testKeepsAbsoluteUrlAndAddsApiKey() throws {
        let url = try XCTUnwrap(
            StreamURLResolver.resolve("http://localhost:8096/Videos/i1/stream", serverURL: server, token: "tok")
        )
        XCTAssertEqual(url.host, "localhost")
        XCTAssertTrue(url.absoluteString.contains("ApiKey=tok"))
    }

    func testServerTrailingSlashIsNotDoubled() throws {
        let base = URL(string: "http://localhost:8096/")!
        let url = try XCTUnwrap(StreamURLResolver.resolve("/Videos/x", serverURL: base, token: "t"))
        XCTAssertFalse(url.absoluteString.contains("//Videos"))
        XCTAssertTrue(url.absoluteString.hasPrefix("http://localhost:8096/Videos/x"))
    }

    func testDoesNotPercentEncodeQuerySeparator() throws {
        let url = try XCTUnwrap(
            StreamURLResolver.resolve("/Videos/i1/m.m3u8?DeviceId=d1&MediaSourceId=i1", serverURL: server, token: "tok")
        )
        XCTAssertFalse(url.absoluteString.contains("%3F"))
        XCTAssertTrue(url.absoluteString.contains("DeviceId=d1"))
    }

    func testReturnsNilForUnparseableString() {
        XCTAssertNil(StreamURLResolver.resolve("ht tp://bad url", serverURL: server, token: "tok"))
    }

    // MARK: - ApiKey

    func testDoesNotDuplicateExistingApiKeyVariants() throws {
        for name in ["ApiKey", "api_key", "apiKey", "APIKEY"] {
            let url = try XCTUnwrap(
                StreamURLResolver.resolve("http://localhost:8096/s?\(name)=abc", serverURL: server, token: "tok")
            )
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let keys = items.filter { StreamURLResolver.isApiKey($0.name) }
            XCTAssertEqual(keys.count, 1, "item \(name) must keep a single ApiKey")
            XCTAssertEqual(keys.first?.value, "abc", "item \(name): existing key wins")
        }
    }

    // MARK: - playbackURL (DetailView / DirectPlayer branches)

    func testPlaybackURLPrefersDirectStreamUrlAndAuthenticates() throws {
        let url = try XCTUnwrap(
            StreamURLResolver.playbackURL(
                directStreamUrl: "/Videos/i1/stream?static=true",
                transcodingUrl: "/Videos/i1/master.m3u8",
                serverURL: server,
                itemId: "i1",
                token: "tok"
            )
        )
        XCTAssertEqual(url.absoluteString, "http://localhost:8096/Videos/i1/stream?static=true&ApiKey=tok")
    }

    func testPlaybackURLFallsBackToTranscodingUrlWhenRelative() throws {
        // Regression: the transcoding branch used to hand the RELATIVE string
        // straight to VLC (no scheme) and never attached the ApiKey.
        let url = try XCTUnwrap(
            StreamURLResolver.playbackURL(
                directStreamUrl: nil,
                transcodingUrl: "/Videos/i1/master.m3u8?DeviceId=d1",
                serverURL: server,
                itemId: "i1",
                token: "tok"
            )
        )
        XCTAssertEqual(url.absoluteString, "http://localhost:8096/Videos/i1/master.m3u8?DeviceId=d1&ApiKey=tok")
    }

    func testPlaybackURLFallsBackToStaticStreamWhenNothingProvided() throws {
        let url = try XCTUnwrap(
            StreamURLResolver.playbackURL(
                directStreamUrl: nil,
                transcodingUrl: nil,
                serverURL: server,
                itemId: "i1",
                token: "tok"
            )
        )
        XCTAssertEqual(url.absoluteString, "http://localhost:8096/Videos/i1/stream?static=true&ApiKey=tok")
    }

    // MARK: - playbackURL(source:) — AVPlayer ladder

    private func source(
        container: String?,
        direct: String?,
        transcoding: String?,
        streams: [[String: Any]]
    ) -> MediaSource {
        try! JSONDecoder().decode(MediaSource.self, from: JSONSerialization.data(withJSONObject: [
            "Id": "i1",
            "Name": "file",
            "Container": container as Any,
            "DirectStreamUrl": direct as Any,
            "TranscodingUrl": transcoding as Any,
            "MediaStreams": streams,
        ]))
    }

    func testSourcePlaybackURLPicksMp4Direct() throws {
        let src = source(
            container: "mp4",
            direct: "/Videos/i1/stream?static=true",
            transcoding: "/Videos/i1/master.m3u8",
            streams: [["Type": "Video", "Codec": "h264"], ["Type": "Audio", "Codec": "aac"]]
        )
        let url = try XCTUnwrap(
            StreamURLResolver.playbackURL(source: src, serverURL: server, itemId: "i1", token: "tok")
        )
        XCTAssertTrue(url.absoluteString.hasPrefix("http://localhost:8096/Videos/i1/stream?static=true"))
        XCTAssertTrue(url.absoluteString.contains("ApiKey=tok"))
    }

    func testSourcePlaybackURLSkipsUnplayableDirectForHls() throws {
        // mp4 direct but dts audio: AVPlayer can't decode it → HLS branch.
        let src = source(
            container: "mp4",
            direct: "/Videos/i1/stream?static=true",
            transcoding: "/Videos/i1/master.m3u8",
            streams: [["Type": "Video", "Codec": "h264"], ["Type": "Audio", "Codec": "dts"]]
        )
        let url = try XCTUnwrap(
            StreamURLResolver.playbackURL(source: src, serverURL: server, itemId: "i1", token: "tok")
        )
        XCTAssertTrue(url.absoluteString.contains("master.m3u8"))
    }

    func testSourcePlaybackURLFallsBackToStaticWhenEmpty() throws {
        let src = source(container: nil, direct: nil, transcoding: nil, streams: [])
        let url = try XCTUnwrap(
            StreamURLResolver.playbackURL(source: src, serverURL: server, itemId: "i1", token: "tok")
        )
        XCTAssertEqual(url.absoluteString, "http://localhost:8096/Videos/i1/stream?static=true&ApiKey=tok")
    }

    // MARK: - SEC-02: token never leaks to a foreign host

    func testDoesNotAddApiKeyToForeignAbsoluteUrl() throws {
        let url = try XCTUnwrap(
            StreamURLResolver.resolve(
                "https://attacker.example.com/video.mp4",
                serverURL: server,
                token: "secret"
            )
        )
        XCTAssertEqual(url.host, "attacker.example.com")
        XCTAssertFalse(url.absoluteString.contains("secret"))
        XCTAssertFalse(url.absoluteString.lowercased().contains("apikey"))
    }

    func testPlaybackURLKeepsForeignUrlButStripsOurToken() throws {
        let url = try XCTUnwrap(
            StreamURLResolver.playbackURL(
                directStreamUrl: "https://elsewhere.example.com/Videos/i1/stream",
                transcodingUrl: nil,
                serverURL: server,
                itemId: "i1",
                token: "secret"
            )
        )
        XCTAssertEqual(url.host, "elsewhere.example.com")
        XCTAssertFalse(url.absoluteString.contains("secret"))
    }

    func testForeignUrlWithItsOwnApiKeyIsLeftUntouched() throws {
        // The server's own key is not ours to remove; we just never ADD ours.
        let url = try XCTUnwrap(
            StreamURLResolver.resolve(
                "https://elsewhere.example.com/v.mp4?ApiKey=server-key",
                serverURL: server,
                token: "secret"
            )
        )
        XCTAssertTrue(url.absoluteString.contains("ApiKey=server-key"))
        XCTAssertFalse(url.absoluteString.contains("secret"))
    }

    func testHostMatchIsCaseInsensitive() throws {
        let base = URL(string: "http://LocalHost:8096")!
        let url = try XCTUnwrap(
            StreamURLResolver.resolve("http://localhost:8096/Videos/x", serverURL: base, token: "tok")
        )
        XCTAssertTrue(url.absoluteString.contains("ApiKey=tok"))
    }
}
