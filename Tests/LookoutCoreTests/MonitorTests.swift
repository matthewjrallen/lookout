import Foundation
@testable import LookoutCore
import Testing

struct MonitorTests {
    @MainActor
    @Test func perRepositoryScheduleInheritsDefaultsAndReconcilesAfterWake() async throws {
        let fixture = try Fixture()
        _ = try fixture.repository("Inherited")
        _ = try fixture.repository("Reduced")
        let suite = "Lookout.Intervals." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.add([fixture.root])
        preferences.filesystemMonitoring = false
        preferences.intervals.local = 1
        let monitor = Monitor(preferences: preferences, checker: GitClient(executable: fixture.git))
        monitor.start()
        defer { monitor.willSleep() }
        let reduced = try await waitForStatus(monitor) { $0.name == "Reduced" && $0.localCheckedAt != nil }
        let inherited = try await waitForStatus(monitor) { $0.name == "Inherited" && $0.localCheckedAt != nil }
        preferences.setMonitoring(.init(local: 45, remote: 600), for: reduced)
        monitor.monitoringOverridesChanged()
        #expect(Preferences(defaults: defaults).monitoring(for: reduced) == .init(local: 45, remote: 600))
        #expect(preferences.monitoring(for: inherited).effective(global: preferences.intervals) == preferences.intervals)
        #expect(RepositoryMonitoring(local: 2, remote: 40_000) == .init(local: 15, remote: 1800))
        _ = try await waitForStatus(monitor) { $0.id == inherited.id && $0.localCheckedAt != inherited.localCheckedAt }
        #expect(monitor.repositories.first { $0.id == reduced.id }?.localCheckedAt == reduced.localCheckedAt)
        monitor.willSleep()
        monitor.didWake()
        _ = try await waitForStatus(monitor) { $0.id == reduced.id && $0.localCheckedAt != reduced.localCheckedAt }
        monitor.setPaused(reduced.id, true)
        #expect(monitor.repositories.first { $0.id == reduced.id }?.isPaused == true)
        #expect(preferences.monitoring(for: reduced).local == 45)
    }

    @Test func testDiscoveryHandlesRootsNestingOverlapNewReposAndSymlinks() throws {
        let fixture = try Fixture()
        let root = try fixture.repository("root")
        let nested = try fixture.repository("root/a/b/nested")
        let second = try fixture.repository("other")
        _ = try fixture.repository("root/node_modules/ignored")
        _ = try fixture.repository("root/.git/ignored")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: second)
        let canonical = [root, nested, second].map(RepositoryDiscovery.canonicalPath)
        let firstScan = RepositoryDiscovery.scan(MonitoredFolder(path: canonical[0]))
        #expect(firstScan.repositories == [canonical[0], canonical[1]])
        let overlap = RepositoryDiscovery.scan(MonitoredFolder(path: canonical[1]))
        let otherScan = RepositoryDiscovery.scan(MonitoredFolder(path: canonical[2]))
        #expect(firstScan.repositories.union(overlap.repositories).union(otherScan.repositories) == Set(canonical))

        let new = try fixture.repository("root/a/new")
        #expect(RepositoryDiscovery.scan(firstScan).repositories.count == 3)
        try FileManager.default.removeItem(at: new)
        #expect(RepositoryDiscovery.scan(firstScan).repositories.count == 2)
    }

    @Test func testUnavailableFolderRetainsPreviousRepositories() throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("removable/demo")
        let root = MonitoredFolder(path: RepositoryDiscovery.canonicalPath(repo.deletingLastPathComponent()))
        let successful = RepositoryDiscovery.scan(root)
        try FileManager.default.moveItem(at: repo.deletingLastPathComponent(), to: fixture.root.appendingPathComponent("away"))
        let unavailable = RepositoryDiscovery.scan(successful)
        #expect(unavailable.availability == .unavailable)
        #expect(unavailable.repositories == successful.repositories)
    }

    @MainActor
    @Test func testPreferencesAndMembershipPersistAcrossLaunchAndRemovalDoesNotDelete() throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("project")
        let suite = "LookoutTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var preferences = Preferences(defaults: defaults)
        let alias = fixture.root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: repo)
        #expect(preferences.add([repo, alias]))
        preferences.includesPreReleases = false
        preferences.showCount = false
        preferences.intervals.local = 45
        let folder = RepositoryDiscovery.scan(preferences.savedFolders()[0])
        preferences.saveMembership([folder])
        preferences = Preferences(defaults: defaults)
        #expect(preferences.paths.count == 1)
        #expect(preferences.savedFolders().first?.repositories == folder.repositories)
        #expect(!preferences.includesPreReleases)
        #expect(!preferences.showCount)
        #expect(preferences.intervals.local == 45)
        preferences.restoreGeneralDefaults()
        #expect(preferences.intervals == .defaults)
        #expect(preferences.showCount)
        preferences.remove(folder.path)
        #expect(preferences.paths.isEmpty)
        #expect(FileManager.default.fileExists(atPath: repo.path + "/.git"))
    }

    @MainActor
    @Test func scheduledLocalChecksSeeExternalGitOperationsWithNoPopoverOrFetch() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("work")
        let bare = fixture.root.appendingPathComponent("remote.git")
        try fixture.run(fixture.root, "init", "--bare", "--initial-branch=trunk", bare.path)
        try fixture.run(repo, "remote", "add", "custom", bare.path)
        try fixture.run(repo, "push", "-u", "custom", "trunk")

        let suite = "LookoutTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.add([repo])
        preferences.intervals.local = 1
        let checker = FetchCounter(GitClient(executable: fixture.git))
        let monitor = Monitor(preferences: preferences, checker: checker)
        monitor.start()

        let initial = try await waitForStatus(monitor) { $0.isSynchronized }
        let lastFetch = try #require(initial.remote.checkedAt)
        try fixture.write("edited", "initial", in: repo)
        _ = try await waitForStatus(monitor) { $0.tree?.unstaged == 1 }
        #expect(monitor.summary.attention == 1)
        try fixture.run(repo, "add", "initial")
        _ = try await waitForStatus(monitor) { $0.tree?.staged == 1 }
        try fixture.run(repo, "restore", "--staged", "initial")
        _ = try await waitForStatus(monitor) { $0.tree?.staged == 0 && $0.tree?.unstaged == 1 }
        try fixture.run(repo, "commit", "-am", "External commit")
        let outgoing = try await waitForStatus(monitor) { $0.remote.divergence?.ahead == 1 }
        #expect(outgoing.tree?.isClean == true)
        try fixture.run(repo, "push")
        try fixture.run(repo, "pack-refs", "--all")
        let synced = try await waitForStatus(monitor) { $0.isSynchronized }
        #expect(synced.tree?.head == outgoing.tree?.head)
        #expect(synced.remote.checkedAt == lastFetch)
        #expect(monitor.summary.attention == 0)

        try fixture.commit("first", in: repo)
        try fixture.commit("second", in: repo)
        _ = try await waitForStatus(monitor) { $0.remote.divergence?.ahead == 2 }
        try fixture.write("uncommitted", "new", in: repo)
        try fixture.run(repo, "push")
        _ = try await waitForStatus(monitor) { $0.remote.divergence?.ahead == 0 && $0.tree?.untracked == 1 }
        #expect(monitor.summary.outgoing == 0)
        #expect(monitor.summary.attention == 1)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("new"))
        try fixture.run(repo, "switch", "-c", "local-only")
        _ = try await waitForStatus(monitor) { $0.tree?.branch == "local-only" && $0.remote.issue == .noUpstream }
        #expect(await checker.fetches == 1)
    }

    @MainActor
    @Test func statusGroupsAndInspectorAgreeThroughAutomaticLocalChecks() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("work")
        let bare = fixture.root.appendingPathComponent("remote.git")
        let peer = fixture.root.appendingPathComponent("peer")
        try fixture.run(fixture.root, "init", "--bare", "--initial-branch=trunk", bare.path)
        try fixture.run(repo, "remote", "add", "origin", bare.path)
        let tracked = (1...5).map { "tracked-\($0).txt" }
        for file in tracked { try fixture.write("original\n", file, in: repo) }
        try fixture.run(repo, "add", ".")
        try fixture.run(repo, "commit", "-m", "Track five files")
        try fixture.run(repo, "push", "-u", "origin", "trunk")
        try fixture.run(fixture.root, "clone", bare.path, peer.path)

        let suite = "LookoutTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.add([repo])
        let client = GitClient(executable: fixture.git)
        let monitor = Monitor(preferences: preferences, checker: client)
        let inspector = RepositoryInspector(git: client)
        monitor.start()
        defer { monitor.willSleep() }

        func check(staged: Int, unstaged: Int, untracked: Int, total: Int,
                   ahead: Int = 0, behind: Int = 0) async throws {
            let divergence = Divergence(ahead: ahead, behind: behind)
            let result = try await waitForStatus(monitor) {
                $0.tree?.staged == staged && $0.tree?.unstaged == unstaged && $0.tree?.untracked == untracked
                    && $0.remote.divergence == divergence && !$0.remote.needsRemoteCheck
            }
            let needsAttention = total > 0 || ahead > 0 || behind > 0
            let list = RepositoryList(repositories: monitor.repositories, folders: monitor.folders, favourites: [],
                                      query: "", filter: .all, sort: .priority, grouping: .status,
                                      visibility: .show, separateFavourites: false)
            #expect(list.groups.first?.id == (needsAttention ? "attention" : "current"))
            #expect(list.groups.first?.repositories == [result])
            #expect(list.counts[.attention, default: 0] == (needsAttention ? 1 : 0))
            #expect(monitor.summary.attention == (needsAttention ? 1 : 0))
            #expect(result.isSynchronized == !needsAttention)
            #expect(result.tree?.changed == total)
            #expect(InspectionRange(.incoming, repository: result).count == behind)
            #expect(InspectionRange(.outgoing, repository: result).count == ahead)
            let files = try await inspector.changes(in: result.path)
            #expect(Set(files.map(\.path)).count == total)
            #expect(files.filter { $0.section == .staged }.count == staged)
            #expect(files.filter { $0.section == .unstaged }.count == unstaged)
            #expect(files.filter { $0.section == .untracked }.count == untracked)
        }

        try await check(staged: 0, unstaged: 0, untracked: 0, total: 0)
        for file in tracked { try fixture.write("edited\n", file, in: repo) }
        try await check(staged: 0, unstaged: 5, untracked: 0, total: 5)
        try fixture.write("new\n", "new.txt", in: repo)
        try await check(staged: 0, unstaged: 5, untracked: 1, total: 6)
        try fixture.run(repo, "add", "--", tracked[0])
        try fixture.write("edited again\n", tracked[0], in: repo)
        try await check(staged: 1, unstaged: 5, untracked: 1, total: 6)
        try fixture.run(repo, "restore", ".")
        try FileManager.default.removeItem(at: repo.appendingPathComponent("new.txt"))
        try await check(staged: 1, unstaged: 0, untracked: 0, total: 1)
        try fixture.run(repo, "restore", "--source=HEAD", "--staged", "--worktree", ".")
        try fixture.write("new\n", "new.txt", in: repo)
        try await check(staged: 0, unstaged: 0, untracked: 1, total: 1)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("new.txt"))
        try await check(staged: 0, unstaged: 0, untracked: 0, total: 0)

        try fixture.commit("incoming", in: peer)
        try fixture.run(peer, "push")
        try fixture.run(repo, "fetch", "origin")
        try await check(staged: 0, unstaged: 0, untracked: 0, total: 0, behind: 1)
        try fixture.commit("outgoing", in: repo)
        try fixture.write("new\n", "new.txt", in: repo)
        try await check(staged: 0, unstaged: 0, untracked: 1, total: 1, ahead: 1, behind: 1)
    }

    @MainActor
    private func waitForStatus(_ monitor: Monitor, matching: (Repository) -> Bool) async throws -> Repository {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(8))
        while clock.now < deadline {
            if !monitor.isRefreshing, let result = monitor.repositories.first(where: matching) { return result }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("Scheduled repository check did not produce the expected status")
        throw CancellationError()
    }

    @MainActor
    @Test func testRepeatedRefreshesCoalesceAndConcurrencyIsBounded() async throws {
        let fixture = try Fixture()
        for index in 0..<7 { _ = try fixture.repository("project-\(index)", initialCommit: false) }
        let suite = "LookoutTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.add([fixture.root, fixture.root.appendingPathComponent("project-0")])
        let checker = Checker()
        let monitor = Monitor(preferences: preferences, checker: checker)
        monitor.refresh()
        monitor.refresh()
        monitor.didWake()
        #expect(monitor.isRefreshing)
        let deadline = ContinuousClock.now + .seconds(15)
        while monitor.isRefreshing && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!monitor.isRefreshing)
        let counts = await checker.counts()
        #expect(counts.total == 7)
        #expect(counts.peak == 3)
        #expect(monitor.repositories.count == 7)
        #expect(monitor.summary.attention == 7)
        #expect(monitor.summary.uncommitted == 7)
        #expect(monitor.summary.incoming == 7)
        #expect(monitor.summary.outgoing == 7)
        #expect(monitor.lastChecked != nil)
        #expect(monitor.folders.first?.repositories.count == 7)
    }
}

private actor Checker: RepositoryChecking {
    nonisolated let isGitAvailable = true
    private var inFlight = 0
    private var total = 0
    private var peak = 0

    func check(_ repository: Repository, fetch: Bool, force: Bool) async -> Repository {
        total += 1
        inFlight += 1
        peak = max(peak, inFlight)
        try? await Task.sleep(for: .milliseconds(70))
        inFlight -= 1
        var repo = repository
        repo.tree = Porcelain.parse(Data("? changed\0".utf8))
        repo.remote.divergence = Divergence(ahead: 2, behind: 1)
        repo.localCheckedAt = Date()
        return repo
    }

    func counts() -> (total: Int, peak: Int) { (total, peak) }
}


private actor FetchCounter: RepositoryChecking {
    nonisolated let isGitAvailable: Bool
    private let client: GitClient
    private(set) var fetches = 0

    init(_ client: GitClient) {
        self.client = client
        isGitAvailable = client.isGitAvailable
    }

    func check(_ repository: Repository, fetch: Bool, force: Bool) async -> Repository {
        if fetch { fetches += 1 }
        return await client.check(repository, fetch: fetch, force: force)
    }
}
