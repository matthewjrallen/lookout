import Foundation
import Testing
@testable import LookoutCore

struct WebsiteRepositoryIconTests {
    @Test func discoversDeclarationsAndManifestWithSeparateSourcesAndSharedDownloads() async throws {
        let fixture = try IconFixture()
        let touch = try IconFixture.png(size: 180, red: 0.4)
        let manifest = try IconFixture.png(size: 256, red: 0.5)
        let small = try IconFixture.png(size: 48, red: 0.8)
        let server = IconResponses(routes: [
            "http://local.test/site": .html("""
                <html><head>
                <!-- <link rel=icon href=/ignored.png> -->
                <script>var s = "<link rel=icon href=/ignored.png>"</script>
                <base href="/public/">
                <link REL='Apple-Touch-Icon' href='touch.png' sizes=180x180>
                <link href="../fav.png?skin=1&amp;size=2" rel="shortcut icon">
                <link href='manifest.webmanifest' rel=manifest>
                <link href='file:///tmp/unsafe.png' rel=icon>
                </head><body><link rel=icon href=/body.png>
                """),
            "http://local.test/public/touch.png": touch,
            "http://local.test/fav.png?skin=1&size=2": small,
            "http://local.test/public/manifest.webmanifest": .html("""
                {"icons":[{"src":"../manifest-icon.png","sizes":"256x256"},
                          {"src":"file:///tmp/image.png","sizes":"512x512"}]}
                """),
            "http://local.test/manifest-icon.png": manifest,
            "https://live.test/": .html("""
                <link rel="icon" href="http://local.test/public/touch.png">
                """)
        ])
        let library = RepositoryIconLibrary(directory: fixture.root.appending(path: "managed"), http: server.client)
        let websites = RepositoryWebsites(development: WebsiteURL("http://local.test/site"), live: WebsiteURL("https://live.test/"))
        let before = await library.discovery(path: fixture.path, websites: websites)
        #expect(before.websiteStatus[.localWebsite] == .readyToScan)
        #expect(await server.requests.isEmpty)

        let result = await library.rescan(path: fixture.path, websites: websites)
        #expect(result.websiteStatus[.localWebsite] == .found)
        #expect(result.websiteStatus[.productionWebsite] == .found)
        #expect(result.candidates.filter { $0.origin.source == .localWebsite }.count == 3)
        #expect(result.candidates.filter { $0.origin.source == .productionWebsite }.count == 1)
        #expect(result.recommended?.origin.location == "http://local.test/manifest-icon.png")
        #expect(result.candidates.contains { $0.origin.location == "http://local.test/fav.png" })
        #expect(await server.requests.filter { $0 == "http://local.test/public/touch.png" }.count == 1)
        #expect(await server.requests.count == 6)
    }

    @Test func websiteFallbackAndFailuresKeepLocalAndPersistLastWorkingWebsiteImage() async throws {
        let fixture = try IconFixture()
        try fixture.write(IconFixture.png(size: 180, red: 0.3), "wp-content/themes/starter/site-icon.png")
        let icon = try IconFixture.png(size: 128, red: 0.8)
        let server = IconResponses(routes: ["https://live.test/": .html("<html><head></head></html>"),
                                           "https://live.test/favicon.ico": icon])
        let directory = fixture.root.appending(path: "managed")
        let library = RepositoryIconLibrary(directory: directory, http: server.client)
        let websites = RepositoryWebsites(development: WebsiteURL("http://offline.test/"), live: WebsiteURL("https://live.test/"))
        let result = await library.rescan(path: fixture.path, websites: websites)
        #expect(result.websiteStatus[.localWebsite] == .unavailable)
        #expect(result.websiteStatus[.productionWebsite] == .found)
        #expect(result.recommended?.origin.source == .productionWebsite)
        #expect(result.candidates.count == 2)
        let original = try #require(result.recommended)
        let id = try await library.storeCandidate(original)
        let restarted = RepositoryIconLibrary(directory: directory, http: IconResponses(routes: [:]).client)
        #expect(await restarted.discovery(path: fixture.path, websites: websites).recommended == original)
        let failed = await restarted.rescan(path: fixture.path, websites: websites)
        #expect(failed.websiteStatus[.productionWebsite] == .unavailable)
        #expect(failed.recommended == original)
        #expect(await restarted.displayData(.image(id), path: fixture.path) == original.png)
        #expect(await restarted.displayData(.automatic, path: fixture.path, websites: .init()) == nil)
    }

    @Test func rejectsInvalidURLsAndBoundedResponses() async throws {
        let fixture = try IconFixture()
        let server = IconResponses(routes: [
            "https://sample.test/": .html("<link rel='icon' href='/large.png'><link rel='icon' href='/invalid.png'>"),
            "https://sample.test/large.png": Data(count: RepositoryIconLibrary.maximumBytes + 1),
            "https://sample.test/invalid.png": .html("this is not an image"),
            "https://large.test/": Data(count: 512 * 1024 + 1)
        ])
        #expect(IconHTTPClient.validURL("file:///tmp/icon.png") == nil)
        #expect(IconHTTPClient.validURL("https://user:pass@sample.test/") == nil)
        #expect(IconHTTPClient.validURL("http://sample.test:80000/") == nil)
        #expect(IconHTTPClient.validURL("http://sample.test/foo\\bar") == nil)
        await #expect(throws: IconHTTPClient.Failure.tooLarge) {
            try await server.client.get(URL(string: "https://large.test/")!, limit: 512 * 1024)
        }
        let library = RepositoryIconLibrary(directory: fixture.root.appending(path: "managed"), http: server.client)
        let sites = RepositoryWebsites(live: WebsiteURL("https://sample.test/"))
        let result = await library.rescan(path: fixture.path, websites: sites)
        #expect(result.websiteStatus[.productionWebsite] == .noIcons)
        #expect(result.candidates.isEmpty)
        let calls = await server.requests
        _ = await library.discovery(path: fixture.path, websites: sites)
        #expect(await server.requests == calls)
    }
}

private extension Data {
    static func html(_ content: String) -> Self { Data(content.utf8) }
}

private actor IconResponses {
    let routes: [String: Data]
    private(set) var requests: [String] = []

    init(routes: [String: Data]) { self.routes = routes }

    nonisolated var client: IconHTTPClient {
        IconHTTPClient { url, _ in try await self.response(url) }
    }

    func response(_ url: URL) throws -> IconHTTPResponse {
        requests.append(url.absoluteString)
        guard let data = routes[url.absoluteString] else { throw URLError(.cannotConnectToHost) }
        return .init(url: url, bytes: data)
    }
}
