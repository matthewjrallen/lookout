import AppKit
import SwiftUI
import Testing
@testable import Lookout
@testable import LookoutCore

struct SyntheticTrees: RepositoryChecking {
    var isGitAvailable: Bool { true }
    func check(_ repository: Repository, fetch: Bool, force: Bool) async -> Repository {
        var value = repository
        var tree = WorkingTree()
        tree.branch = "restore"
        tree.head = "abc123"
        tree.upstream = "work/restore"
        value.tree = tree
        value.localCheckedAt = Date()
        value.remote.checkedAt = Date()
        value.remote.divergence = .init(ahead: 0, behind: 0)
        value.remote.upstream = Upstream(branch: "restore", remote: "work", source: "refs/heads/restore",
                                         label: "work/restore", urlFingerprint: nil, isFileRemote: false)
        let project = repository.name == "Beacon" ? "beacon" : "atlas"
        let host = repository.name == "Local" ? "gitlab.com" : "github.com"
        value.developmentRemotes = [RemoteLink(name: "work", location: "git@\(host):studio/\(project).git")]
        return value
    }
}

@MainActor
struct GitHubNativeTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func nativeDashboardAndSheets() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let key = "GitHubTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        defer {
            defaults.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: fixture)
        }
        for name in ["Atlas", "Beacon", "Local", "Atlas Clone"] {
            let directory = fixture.appendingPathComponent(name + "/.git")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("ref: refs/heads/restore\n".utf8).write(to: directory.appendingPathComponent("HEAD"))
        }
        let prefs = Preferences(defaults: defaults)
        prefs.appearance.family = .emberCoast
        prefs.appearance.mode = .light
        prefs.add([fixture])
        let monitor = Monitor(preferences: prefs, checker: SyntheticTrees())
        let delivery = GHDelivery()
        let service = NotificationService(monitor: monitor, preferences: prefs, delivery: delivery, defaults: defaults)
        let store = GitHubStore(monitor: monitor, preferences: prefs, notifications: service,
                                defaults: defaults, credentials: TestVault(),
                                makeClient: { _ in try GitHubFixture.client() })
        monitor.start()
        defer { monitor.willSleep() }
        for _ in 1...100 where store.names.count < 2 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(monitor.repositories.count == 4)
        #expect(store.names == ["studio/atlas", "studio/beacon"])
        store.settings.enabled = true
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.contentViewController = nil; window.close() }
        func show<V: View>(_ view: V, width: CGFloat, height: CGFloat) {
            let host = NSHostingController(rootView: ThemedScene(preferences: prefs) { view.environment(store) })
            host.sizingOptions = []
            window.contentViewController = host
            window.setContentSize(NSSize(width: width, height: height))
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
        func capture(_ name: String, sheet: Bool = false) async throws {
            try await Task.sleep(for: .milliseconds(750))
            let target = try #require(sheet ? window.attachedSheet : window)
            try LookoutNativeCapture.write(target, named: name, version: "0.6.0")
        }
        let navigation = SettingsNavigation(defaults: defaults)
        navigation.page = .github
        let updates = Updates(preferences: prefs)
        let apps = DeveloperApplications()
        show(SettingsView(preferences: prefs, monitor: monitor, updates: updates, login: LoginRegistration(),
                          applications: apps, addFolder: {}, navigation: navigation, notifications: service),
             width: 940, height: 740)
        try await capture("settings")
        await store.connect()
        for _ in 1...100 where store.busy { try await Task.sleep(for: .milliseconds(50)) }
        #expect(store.feeds.count == 2 && store.user?.login == "alex")
        try await capture("account")
        show(PopoverView(monitor: monitor, updates: updates, preferences: prefs, applications: apps,
                         keyboard: PopoverKeyboard(), dismiss: {}, addFolder: {}, settings: {}, about: {},
                         editWebsites: { _ in }, inspect: { _ in }), width: 460, height: 590)
        try await capture("indicators")
        let atlas = try #require(monitor.repositories.first { $0.name == "Atlas" })
        let rowState = MainRepositoryState()
        rowState.expandedRepository = atlas.id
        show(PopoverView(monitor: monitor, updates: updates, preferences: prefs, applications: apps,
                         keyboard: PopoverKeyboard(), dismiss: {}, addFolder: {}, settings: {}, about: {},
                         editWebsites: { _ in }, inspect: { _ in }, interaction: rowState), width: 460, height: 590)
        try await capture("github-toolbar")
        let toolbar = LookoutNativeCapture.text(window)
        #expect(toolbar.contains("GitHub") && toolbar.contains("Terminal") && toolbar.contains("More"))
        #expect(rowState.expandedRepository == atlas.id)
        #expect(monitor.summary.attention == 0)
        show(GitHubDashboard(store: store), width: 1160, height: 765)
        try await capture("overview")
        #expect(LookoutNativeCapture.text(window).localizedCaseInsensitiveContains("issues"))
        let repo = GitHubFixture.repository
        let issue = try #require(store.feeds[repo]?[.issues]?.items.first)
        #expect(IssueBranchSource.matches(repo, in: monitor.repositories).map(\.name) == ["Atlas", "Atlas Clone"])
        #expect(IssueBranchSource.matches("studio/missing", in: monitor.repositories).isEmpty)
        let pull = try #require(store.feeds[repo]?[.pulls]?.items.first)
        let run = try #require(store.feeds[repo]?[.runs]?.items.first)
        store.open(nil, .issues, item: issue)
        try await capture("issues")
        store.query = "missing directory"
        try await capture("issue")
        store.query = ""
        store.open(repo, .issues)
        let size = try #require(window.contentView)
        for (width, height) in [(920.0, 555.0), (1170.0, 740.0)] {
            window.setContentSize(NSSize(width: width, height: height))
            try await Task.sleep(for: .milliseconds(450))
            let button = try #require(LookoutNativeCapture.point(of: "Generate Codex Prompt", in: window))
            let firstRow = try #require(LookoutNativeCapture.point(of: "Remember", in: window))
            let listOffset = size.isFlipped ? firstRow.y - button.y : button.y - firstRow.y
            #expect((35...235).contains(listOffset))
        }
        prefs.appearance.family = .violetFrequency
        prefs.appearance.mode = .dark
        try await capture("issues-after")
        store.open(repo, .issues, item: issue)
        try await capture("issue-detail-after")
        #expect(LookoutNativeCapture.text(window).contains("Create Branch from Issue"))
        store.issueBranchItem = issue
        try await Task.sleep(for: .milliseconds(750))
        let branchSheet = try #require(window.attachedSheet)
        #expect(LookoutNativeCapture.text(branchSheet).contains("Local working directory"))
        try LookoutNativeCapture.write(branchSheet, named: "issue-branch-working-tree", version: "0.7.0")
        store.issueBranchItem = nil
        try await Task.sleep(for: .milliseconds(450))
        prefs.appearance.family = .emberCoast
        prefs.appearance.mode = .light
        func dismiss() async throws {
            store.editor = nil
            store.prompt = nil
            try await Task.sleep(for: .milliseconds(450))
        }
        store.compose(.issue, repo: repo)
        store.editor?.title = "Restore the last selected folder"
        store.editor?.body = "## Steps to reproduce\n1. Choose a folder\n2. Quit and reopen Atlas"
        try await capture("create-issue", sheet: true)
        try await dismiss()
        store.prompt = GitHubPrompt(items: [issue])
        try await capture("prompt", sheet: true)
        try await dismiss()
        prefs.appearance.mode = .dark
        store.open(repo, .milestones, item: store.feeds[repo]?[.milestones]?.items.first)
        try await capture("milestone")
        store.open(nil, .pulls, item: pull)
        try await capture("pulls")
        store.open(repo, .pulls, item: pull)
        try await capture("pull")
        store.compose(.pull, repo: repo)
        try await capture("create-pull", sheet: true)
        try await dismiss()
        store.compose(.merge, repo: repo, item: pull)
        try await capture("merge", sheet: true)
        #expect(LookoutNativeCapture.text(try #require(window.attachedSheet)).localizedCaseInsensitiveContains("merge"))
        try await dismiss()
        store.open(repo, .runs, item: run)
        try await capture("actions")
        store.selectedJob = 18
        try await capture("logs")
        #expect(LookoutNativeCapture.text(window).localizedCaseInsensitiveContains("WorkspaceTests"))
        store.open(repo, .releases, item: store.feeds[repo]?[.releases]?.items.first)
        try await capture("release")
        await store.disconnect()
        #expect(store.feeds.isEmpty && store.selected == nil)
    }
}
