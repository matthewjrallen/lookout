import Foundation
@testable import LookoutCore
import Testing

struct WebsiteTests {
    @Test(arguments: [
        "https://example.com", "HTTPS://example.com", "http://localhost:8080/site",
        "http://127.0.0.1:9999", "http://[::1]:8020/path", "https://my-project.ddev.site",
        " https://example.com/docs?q=two%20words#top "
    ])
    func acceptsWebAddresses(_ text: String) {
        #expect(WebsiteURL(text) != nil)
    }

    @Test(arguments: [
        "", "example.com", "//example.com", "https:/example.com", "http://",
        "file:///tmp/Example", "javascript:alert(1)", "ssh://example.com",
        "https://alice:password@example.com", "https://@example.com", "http://lo calhost:80",
        "http://localhost:70000", "https://example.com:99999999999999999",
        "http://localhost:-1", "http://localhost:nope", "https://evil.example\\@trusted.example",
        "https://exa%0Ample.com", "https://examp\nle.com"
    ])
    func rejectsInvalidOrNonWebAddresses(_ text: String) {
        #expect(WebsiteURL(text) == nil)
    }

    @Test @MainActor func preferencesPersistEditsMovesRemovalAndSeparateWorktrees() throws {
        let suite = "Lookout.websites.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "showCount")
        defaults.set(false, forKey: "includesPreReleases")
        let prefs = Preferences(defaults: defaults)
        #expect(prefs.menuBarIcon == .binoculars)
        prefs.menuBarIcon = .radar
        var main = Repository(path: "/tmp/orchard")
        main.identity = "main-worktree"
        var other = Repository(path: "/tmp/orchard-release")
        other.identity = "release-worktree"
        let local = try #require(WebsiteURL("https://orchard.ddev.site"))
        let live = try #require(WebsiteURL("https://example.com"))
        let manuallyOverridden = try #require(WebsiteURL("http://localhost:8888"))
        prefs.setWebsites(RepositoryWebsites(development: local, live: live), for: main)
        prefs.setWebsites(RepositoryWebsites(development: manuallyOverridden), for: other)
        prefs.setWebsites(RepositoryWebsites(development: manuallyOverridden, live: live), for: main)

        let relaunched = Preferences(defaults: defaults)
        #expect(relaunched.menuBarIcon == .radar)
        #expect(!relaunched.showCount && !relaunched.includesPreReleases)
        #expect(relaunched.websites(for: main)[.development] == manuallyOverridden)
        #expect(relaunched.websites(for: main)[.live] == live)
        #expect(relaunched.websites(for: other)[.live] == nil)

        relaunched.updatePaths(["main-worktree": "/tmp/orchard-moved"])
        var moved = Repository(path: "/tmp/orchard-moved")
        moved.identity = main.identity
        #expect(relaunched.websites(for: moved)[.live] == live)
        #expect(relaunched.websites(for: Repository(path: moved.path))[.live] == live)
        let replacement = Repository(path: main.path)
        #expect(relaunched.websites(for: replacement) == RepositoryWebsites())
        relaunched.setWebsites(RepositoryWebsites(live: live), for: moved)
        #expect(Preferences(defaults: defaults).websites(for: moved)[.development] == nil)
        relaunched.setWebsites(RepositoryWebsites(), for: moved)
        #expect(Preferences(defaults: defaults).websites(for: moved) == RepositoryWebsites())
        #expect(Preferences(defaults: defaults).websites(for: other).development == manuallyOverridden)
    }

    @Test func ddevUsesProjectNameGlobalDomainAndProjectOverrides() async throws {
        let fixture = try Fixture()
        let project = try fixture.repository("orchard")
        let config = project.appendingPathComponent(".ddev")
        let global = fixture.root.appendingPathComponent(".ddev")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: global, withIntermediateDirectories: false)
        try fixture.write("""
        name: "example-project" # Local name
        type: php
        hooks:
          post-start:
            - exec: echo "not a URL"
        """, "config.yaml", in: config)
        #expect(DDEVWebsite.suggestion(for: project, home: fixture.root)?.url.absoluteString == "https://example-project.ddev.site")
        try fixture.write("project_tld: local.test\nrouter_https_port: 8443\n", "global_config.yaml", in: global)
        #expect(DDEVWebsite.suggestion(for: project, home: fixture.root)?.url.absoluteString == "https://example-project.local.test:8443")
        try fixture.write("project_tld: dev.test\nrouter_https_port: 443", "config.local.yaml", in: config)
        #expect(DDEVWebsite.suggestion(for: project, home: fixture.root)?.url.absoluteString == "https://example-project.dev.test")
        try fixture.write("omit_containers:\n- ddev-router", "global_config.local.yaml", in: global)
        #expect(DDEVWebsite.suggestion(for: project, home: fixture.root) == nil)
    }

    @Test func ddevHandlesMissingUnsafeAndUnsupportedConfiguration() throws {
        let fixture = try Fixture()
        let repository = try fixture.repository("test-project")
        let home = fixture.root
        #expect(DDEVWebsite.suggestion(for: repository, home: home) == nil)
        let config = repository.appendingPathComponent(".ddev")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: false)
        let path = config.appendingPathComponent("config.yaml")
        try fixture.write("type: php", "config.yaml", in: config)
        #expect(DDEVWebsite.suggestion(for: repository, home: home)?.url.absoluteString == "https://test-project.ddev.site")
        try fixture.write("name: *alias", "config.yaml", in: config)
        #expect(DDEVWebsite.suggestion(for: repository, home: home) == nil)
        try fixture.write("name: example\nrouter_https_port: 70000", "config.yaml", in: config)
        #expect(DDEVWebsite.suggestion(for: repository, home: home) == nil)
        try fixture.write(String(repeating: "x", count: 65_537), "config.yaml", in: config)
        #expect(DDEVWebsite.suggestion(for: repository, home: home) == nil)
        try FileManager.default.removeItem(at: path)
        try fixture.write("name: different", "outside.yaml", in: fixture.root)
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: fixture.root.appendingPathComponent("outside.yaml"))
        #expect(DDEVWebsite.suggestion(for: repository, home: home) == nil)
    }

    @Test @MainActor func webLinksUseResolvedBrowserAndFallBackWhenItDisappears() async throws {
        let fixture = try Fixture()
        let suite = "Lookout.browser.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func app(_ name: String, id: String, schemes: [String] = []) throws -> URL {
            let root = fixture.root.appendingPathComponent(name + ".app")
            let executable = root.appendingPathComponent("Contents/MacOS/Test")
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "Test",
                                        "CFBundleURLTypes": [["CFBundleURLSchemes": schemes]]]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: root.appendingPathComponent("Contents/Info.plist"))
            return root
        }
        let safari = try app("Safari", id: "com.apple.Safari")
        let chrome = try app("Chrome", id: "com.google.Chrome")
        let firefox = try app("Firefox", id: "org.mozilla.firefox")
        let custom = try app("Custom", id: "example.lookout.web-browser", schemes: ["http", "https"])
        let incompatible = try app("Unrelated", id: "example.lookout.unrelated", schemes: ["localonly"])
        let registered = ["com.apple.Safari": safari, "com.google.Chrome": chrome, "org.mozilla.firefox": firefox]
        var opened: [(URL, URL?)] = []
        func tools() -> DeveloperApplications {
            DeveloperApplications(defaults: defaults, locate: { registered[$0] },
                                  discoverBrowsers: { [custom, incompatible] },
                                  openWebURL: { address, browser in opened.append((address, browser)) })
        }
        let applications = tools()
        let dev = try #require(WebsiteURL("http://localhost:8888")?.url)
        let remote = try #require(RemoteLink(name: "origin", location: "git@github.com:owner/project.git").webURL)
        #expect(applications.usesSystemBrowser)
        #expect(applications.options(.browser).count == 4)
        try await applications.openWebsite(dev)
        #expect(opened.last?.0 == dev && opened.last?.1 == nil)

        for browser in [safari, chrome, firefox, custom] {
            try applications.select(browser, as: .browser)
            let relaunched = tools()
            try await relaunched.openWebsite(remote)
            #expect(opened.last?.0 == remote)
            #expect(opened.last?.1?.standardizedFileURL.path == browser.standardizedFileURL.path)
        }
        #expect(throws: (any Error).self) { try applications.select(incompatible, as: .browser) }
        await #expect(throws: (any Error).self) { try await applications.openWebsite(URL(fileURLWithPath: "/tmp/file")) }
        try FileManager.default.removeItem(at: custom)
        try await applications.openWebsite(dev)
        #expect(opened.last?.0 == dev && opened.last?.1 == nil)
        #expect(!applications.usesSystemBrowser)
        applications.selectSystemBrowser()
        #expect(tools().usesSystemBrowser)
    }
}
