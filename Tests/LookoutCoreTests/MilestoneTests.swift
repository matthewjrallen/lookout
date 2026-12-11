import Foundation
import ServiceManagement
@testable import LookoutCore
import Testing

@Suite(.serialized)
struct MilestoneTests {
    @Test func defaultAndCustomRulesMatchWholeDirectoriesAndReconcilePermissionFailures() throws {
        let fixture = try Fixture()
        let root = try fixture.repository("collection")
        let names = [".next", ".nuxt", "__pycache__", "node_modules", "vendor", "Pods", "DerivedData", ".ddev",
                     ".build", ".venv", ".cache"]
        for name in names { _ = try fixture.repository("collection/\(name)/inside", initialCommit: false) }
        let sibling = try fixture.repository("collection/vendor-copy/München 项目")
        let custom = try fixture.repository("collection/custom/repo")
        let absolute = try fixture.repository("collection/site/build/repo")
        let other = try fixture.repository("collection/other/build/repo")
        let bare = root.appendingPathComponent("bare")
        try fixture.run(root, "init", "--bare", bare.path)
        _ = try fixture.repository("collection/bare/objects/ignore-metadata", initialCommit: false)
        let unreadable = root.appendingPathComponent("custom")
        let monitored = MonitoredFolder(path: RepositoryDiscovery.canonicalPath(root))
        let initial = RepositoryDiscovery.scan(monitored)
        let expected = [root, sibling, custom, absolute, other].map(RepositoryDiscovery.canonicalPath)
        #expect(initial.repositories == Set(expected))

        var rules = DirectoryExclusions()
        rules.disabledDefaults = ["vendor"]
        rules.names = ["custom"]
        rules.paths = [RepositoryDiscovery.canonicalPath(absolute.deletingLastPathComponent())]
        let result = RepositoryDiscovery.scan(initial, exclusions: rules)
        #expect(result.repositories == Set([root, sibling, other, root.appendingPathComponent("vendor/inside")]
            .map(RepositoryDiscovery.canonicalPath)))

        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: unreadable.path) }
        let partial = RepositoryDiscovery.scan(initial)
        #expect(partial.availability == .partial)
        #expect(partial.unavailableRepositories == [RepositoryDiscovery.canonicalPath(custom)])
        #expect(partial.repositories == initial.repositories)
    }

    @Test func worktreeFetchesAreSharedWithSeparateBranchesAndWorkingStates() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("work")
        let linked = fixture.root.appendingPathComponent("linked tree")
        let bare = fixture.root.appendingPathComponent("bare.git")
        try fixture.run(fixture.root, "init", "--bare", bare.path)
        try fixture.run(repo, "remote", "add", "server", bare.path)
        try fixture.run(repo, "push", "-u", "server", "trunk")
        try fixture.run(repo, "worktree", "add", "-b", "linked", linked.path, "trunk")
        try fixture.run(linked, "branch", "--set-upstream-to=server/trunk")
        try fixture.write("staged", "staged", in: linked)
        try fixture.run(linked, "add", "staged")
        try fixture.write("unstaged", "initial", in: linked)
        let folders = RepositoryDiscovery.scan(MonitoredFolder(path: RepositoryDiscovery.canonicalPath(fixture.root)))
        let paths = [repo, linked].map(RepositoryDiscovery.canonicalPath)
        #expect(folders.repositories == Set(paths))

        let calls = fixture.root.appendingPathComponent("fetches")
        let wrapper = try fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = fetch ]; then
                echo fetch >> '\(calls.path)'
                break
            fi
        done
        exec '\(fixture.git)' "$@"
        """)
        let client = GitClient(executable: wrapper.path)
        let batch = RemoteFetchBatch()
        async let main = client.check(Repository(path: paths[0]), fetch: true, force: false, batch: batch)
        async let secondary = client.check(Repository(path: paths[1]), fetch: true, force: false, batch: batch)
        let (first, second) = await (main, secondary)
        #expect(first.layout?.kind == .repository)
        #expect(second.layout?.kind == .worktree)
        #expect(first.layout?.commonDirectory == second.layout?.commonDirectory)
        #expect(first.layout?.directory != second.layout?.directory)
        #expect(first.tree?.branch == "trunk")
        #expect(second.tree?.branch == "linked")
        #expect(first.isSynchronized)
        #expect(second.remote.checkedAt != nil)
        #expect(second.tree?.staged == 1)
        #expect(second.tree?.unstaged == 1)
        #expect(try String(contentsOf: calls, encoding: .utf8) == "fetch\n")
    }

    @MainActor
    @Test func nativeSharedReferenceEventsRefreshBothWorktreesWithoutFetching() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("collection/primary")
        let linked = repo.deletingLastPathComponent().appendingPathComponent("secondary")
        let bare = fixture.root.appendingPathComponent("bare.git")
        try fixture.run(fixture.root, "init", "--bare", "--initial-branch=trunk", bare.path)
        try fixture.run(repo, "remote", "add", "server", bare.path)
        try fixture.run(repo, "push", "-u", "server", "trunk")
        try fixture.run(repo, "worktree", "add", "-b", "linked", linked.path, "trunk")
        try fixture.run(linked, "branch", "--set-upstream-to=server/trunk")

        let (preferences, defaults, suite) = try settings(for: repo.deletingLastPathComponent())
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = Monitor(preferences: preferences, checker: GitClient(executable: fixture.git))
        monitor.start()
        try await until { monitor.repositories.count == 2 && monitor.repositories.allSatisfy(\.isSynchronized) }
        let fetches = monitor.repositories.map { $0.remote.checkedAt }
        try fixture.commit("published", in: repo)
        try fixture.run(repo, "push")
        try fixture.run(repo, "pack-refs", "--all")
        try await until {
            monitor.repositories.first { $0.name == "secondary" }?.remote.divergence?.behind == 1
                && monitor.repositories.first { $0.name == "primary" }?.isSynchronized == true
        }
        #expect(monitor.repositories.map { $0.remote.checkedAt } == fetches)
        #expect(monitor.summary.incoming == 1)
    }

    @Test func initialisedAndNestedSubmodulesCanBeDetachedAndRemainIndependent() async throws {
        let fixture = try Fixture()
        let leaf = try fixture.repository("leaf")
        let middle = try fixture.repository("middle")
        try fixture.run(middle, "-c", "protocol.file.allow=always", "submodule", "add", leaf.path, "leaf")
        try fixture.run(middle, "commit", "-am", "Add leaf")
        let parent = try fixture.repository("parent")
        try fixture.run(parent, "-c", "protocol.file.allow=always", "submodule", "add", middle.path, "modules/middle")
        try fixture.run(parent, "-c", "protocol.file.allow=always", "submodule", "add", leaf.path, "dormant")
        try fixture.run(parent, "commit", "-am", "Add submodules")
        try fixture.run(parent, "submodule", "deinit", "--", "dormant")
        try fixture.run(parent, "-c", "protocol.file.allow=always", "submodule", "update", "--init", "--recursive")
        try fixture.run(parent, "submodule", "deinit", "--", "dormant")

        let paths = ["", "modules/middle", "modules/middle/leaf"].map {
            RepositoryDiscovery.canonicalPath(parent.appendingPathComponent($0))
        }
        let scan = RepositoryDiscovery.scan(MonitoredFolder(path: paths[0]))
        #expect(scan.repositories == Set(paths))
        let nested = URL(fileURLWithPath: paths[2], isDirectory: true)
        try fixture.run(nested, "switch", "--detach")
        let client = GitClient(executable: fixture.git)
        let submodule = await client.check(Repository(path: paths[2]), fetch: false, force: false)
        #expect(submodule.layout?.kind == .submodule)
        #expect(submodule.localIssue == nil)
        #expect(submodule.tree?.branch == nil)
        #expect(submodule.tree?.head != nil)
        #expect(submodule.remote.issue == .detached)
        try fixture.write("dirty", "initial", in: nested)
        let changed = await client.check(submodule, fetch: false, force: false)
        #expect(changed.tree?.unstaged == 1)
        let parentStatus = await client.check(Repository(path: paths[0]), fetch: false, force: false)
        #expect(parentStatus.tree?.isClean == true)
    }

    @MainActor
    @Test func pauseExcludeRestoreAndMovePreserveIndependentPreferences() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("collection/parent")
        let nested = try fixture.repository("collection/parent/nested")
        try fixture.write("changed", "initial", in: repo)
        let parent = RepositoryDiscovery.canonicalPath(repo)
        let nestedPath = RepositoryDiscovery.canonicalPath(nested)
        let (preferences, defaults, suite) = try settings(for: repo.deletingLastPathComponent())
        defer { defaults.removePersistentDomain(forName: suite) }
        let checker = GitClient(executable: fixture.git)
        let monitor = Monitor(preferences: preferences, checker: checker, watcher: TestWatcher())
        monitor.start()
        try await until { !monitor.isRefreshing && monitor.repositories.count == 2 }
        #expect(monitor.summary.attention == 1)
        monitor.setPaused(parent, true)
        let cachedAt = try #require(monitor.repositories.first { $0.path == parent }?.localCheckedAt)
        #expect(monitor.summary.attention == 0)
        monitor.refresh()
        try await until { !monitor.isRefreshing }
        #expect(monitor.repositories.first { $0.path == parent }?.localCheckedAt == cachedAt)
        let restored = Monitor(preferences: Preferences(defaults: defaults), checker: checker, watcher: TestWatcher())
        #expect(restored.repositories.first { $0.path == parent }?.isPaused == true)
        #expect(restored.repositories.first { $0.path == parent }?.localCheckedAt == cachedAt)

        let destination = repo.deletingLastPathComponent().appendingPathComponent("renamed")
        try FileManager.default.moveItem(at: repo, to: destination)
        let moved = RepositoryDiscovery.canonicalPath(destination)
        monitor.scan()
        try await until { !monitor.isRefreshing && monitor.repositories.contains { $0.path == moved } }
        #expect(monitor.repositories.first { $0.path == moved }?.isPaused == true)
        #expect(!monitor.repositories.contains { $0.path == parent || $0.path == nestedPath })
        #expect(monitor.repositories.count == 2)

        monitor.exclude(moved)
        try await until { !monitor.isRefreshing }
        #expect(monitor.repositories.map(\.name) == ["nested"])
        let record = try #require(Preferences(defaults: defaults).excluded.first)
        #expect(record.path == moved)
        #expect(monitor.excludedAvailability[record.id] == true)
        monitor.restore(record)
        try await until { !monitor.isRefreshing && monitor.summary.attention == 1 }
        #expect(monitor.repositories.count == 2)
        #expect(preferences.excluded.isEmpty)
        #expect(monitor.repositories.first { $0.path == moved }?.isPaused == false)
    }

    @MainActor
    @Test func debouncesAffectedRepositoriesAndReconcilesDroppedEventsAndWake() async throws {
        let fixture = try Fixture()
        let first = try fixture.repository("one")
        let second = try fixture.repository("two")
        let (preferences, defaults, suite) = try settings(for: fixture.root)
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = TestWatcher()
        let checker = RecordingChecker(client: GitClient(executable: fixture.git))
        let monitor = Monitor(preferences: preferences, checker: checker, watcher: source)
        monitor.start()
        try await until { !monitor.isRefreshing && monitor.repositories.count == 2 }
        await checker.reset()
        let file = RepositoryDiscovery.canonicalPath(first.appendingPathComponent("initial"))
        let excluded = RepositoryDiscovery.canonicalPath(second.appendingPathComponent("node_modules/file"))
        let metadata = RepositoryDiscovery.canonicalPath(second.appendingPathComponent(".git/refs/lookout/private"))
        try fixture.write("modified", "initial", in: first)
        for _ in 0..<200 {
            source.send([FilesystemEvent(path: file), FilesystemEvent(path: excluded), FilesystemEvent(path: metadata)])
        }
        try await until { monitor.summary.uncommitted == 1 && !monitor.isRefreshing }
        #expect(await checker.paths == [RepositoryDiscovery.canonicalPath(first)])
        #expect(await checker.fetches == 0)

        _ = try fixture.repository("created")
        source.send([FilesystemEvent(path: fixture.root.path, requiresReconciliation: true)])
        try await until { monitor.repositories.count == 3 && !monitor.isRefreshing }
        monitor.willSleep()
        try FileManager.default.removeItem(at: second)
        #expect(source.paths.isEmpty)
        monitor.didWake()
        try await until { monitor.repositories.count == 2 && !monitor.isRefreshing }
        #expect(await checker.fetches == 0)
    }

    @MainActor
    @Test func nativeEventsObserveExternalPushStashAndRepositoryChangesWithoutPolling() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("collection/work")
        let bare = fixture.root.appendingPathComponent("bare.git")
        try fixture.run(fixture.root, "init", "--bare", bare.path)
        try fixture.run(repo, "remote", "add", "server", bare.path)
        try fixture.run(repo, "push", "-u", "server", "trunk")
        let (preferences, defaults, suite) = try settings(for: repo.deletingLastPathComponent())
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = Monitor(preferences: preferences, checker: GitClient(executable: fixture.git))
        monitor.start()
        try await until { monitor.repositories.first?.isSynchronized == true }
        let checkedAt = try #require(monitor.repositories.first?.remote.checkedAt)
        try fixture.commit("outgoing", in: repo)
        try await until { monitor.summary.outgoing == 1 }
        try fixture.run(repo, "push")
        try await until { monitor.summary.outgoing == 0 }
        #expect(monitor.repositories.first?.remote.checkedAt == checkedAt)
        try fixture.write("edit", "initial", in: repo)
        try await until { monitor.summary.uncommitted == 1 }
        try fixture.run(repo, "stash", "push")
        try await until { monitor.summary.uncommitted == 0 }
        try fixture.run(repo, "stash", "apply")
        try await until { monitor.summary.uncommitted == 1 }
        try fixture.run(repo, "restore", "initial")
        let peer = fixture.root.appendingPathComponent("peer")
        try fixture.run(fixture.root, "clone", "--branch", "trunk", bare.path, peer.path)
        try fixture.commit("incoming", in: peer)
        try fixture.run(peer, "push")
        try fixture.run(repo, "pull", "--ff-only")
        let pulled = try fixture.run(repo, "rev-parse", "HEAD").trimmingCharacters(in: .newlines)
        try await until { monitor.repositories.first?.tree?.head == pulled && monitor.summary.uncommitted == 0 }
        #expect(monitor.repositories.first?.remote.checkedAt == checkedAt)
        let new = try fixture.repository("collection/new repo")
        try await until { monitor.repositories.count == 2 }
        try FileManager.default.removeItem(at: new)
        try await until { monitor.repositories.count == 1 }
    }

    @MainActor
    @Test func slowNetworkFetchDoesNotBlockLocalChecksOrOverwriteANewerBranch() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("collection/work")
        let bare = fixture.root.appendingPathComponent("bare.git")
        try fixture.run(fixture.root, "init", "--bare", bare.path)
        try fixture.run(repo, "remote", "add", "server", bare.path)
        try fixture.run(repo, "push", "-u", "server", "trunk")
        let gate = fixture.root.appendingPathComponent("release-fetch")
        let started = fixture.root.appendingPathComponent("started-fetch")
        let wrapper = try fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = fetch ]; then
                /usr/bin/touch '\(started.path)'
                while [ ! -f '\(gate.path)' ]; do /bin/sleep 0.05; done
                break
            fi
        done
        exec '\(fixture.git)' "$@"
        """)
        let (preferences, defaults, suite) = try settings(for: repo.deletingLastPathComponent())
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = Monitor(preferences: preferences, checker: GitClient(executable: wrapper.path, remoteTimeout: 15))
        monitor.start()
        try await until { FileManager.default.fileExists(atPath: started.path) }
        try fixture.run(repo, "switch", "-c", "local-only")
        try fixture.write("edited", "initial", in: repo)
        try await until { monitor.repositories.first?.tree?.branch == "local-only" && monitor.summary.uncommitted == 1 }
        #expect(monitor.isRefreshing)
        try fixture.write("", "release-fetch", in: fixture.root)
        try await until { !monitor.isRefreshing }
        #expect(monitor.repositories.first?.remote.issue == .noUpstream)
        #expect(monitor.repositories.first?.remote.checkedAt == nil)
        #expect(monitor.summary.uncommitted == 1)
    }

    @MainActor
    @Test func remoteComparisonUsesTheLatestLocalStatusWhenRefreshesOverlap() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("collection/work")
        let bare = fixture.root.appendingPathComponent("remote.git")
        let peer = fixture.root.appendingPathComponent("peer")
        try fixture.run(fixture.root, "init", "--bare", "--initial-branch=trunk", bare.path)
        try fixture.run(repo, "remote", "add", "origin", bare.path)
        try fixture.run(repo, "push", "-u", "origin", "trunk")
        try fixture.run(fixture.root, "clone", bare.path, peer.path)
        try fixture.commit("incoming", in: peer)
        try fixture.run(peer, "push")

        let fetching = fixture.root.appendingPathComponent("fetching").path
        let comparing = fixture.root.appendingPathComponent("remote-comparison").path
        let release = fixture.root.appendingPathComponent("release-comparison").path
        let wrapper = try fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = fetch ]; then
                /usr/bin/touch '\(fetching)'
            elif [ "$argument" = rev-list ] && [ -f '\(fetching)' ] && /bin/mkdir '\(comparing)' 2>/dev/null; then
                while [ ! -f '\(release)' ]; do /bin/sleep 0.05; done
            fi
        done
        exec '\(fixture.git)' "$@"
        """)
        let (preferences, defaults, suite) = try settings(for: repo.deletingLastPathComponent())
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = Monitor(preferences: preferences, checker: GitClient(executable: wrapper.path))
        monitor.start()
        defer { monitor.willSleep() }

        try await until { FileManager.default.fileExists(atPath: comparing) }
        try fixture.commit("outgoing", in: repo)
        try fixture.write("uncommitted", "new.txt", in: repo)
        try await until {
            monitor.repositories.first?.tree?.untracked == 1 && monitor.repositories.first?.remote.divergence?.ahead == 1
        }
        #expect(monitor.isRefreshing)
        try fixture.write("", "release-comparison", in: fixture.root)
        try await until { !monitor.isRefreshing }

        let result = try #require(monitor.repositories.first)
        #expect(result.tree?.changed == 1)
        #expect(result.remote.divergence == Divergence(ahead: 1, behind: 1))
        #expect(!result.isSynchronized)
        #expect(monitor.summary.attention == 1)
    }

    @Test func transientFailuresBackOffAndExplicitRetryRecovers() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("work")
        let bare = fixture.root.appendingPathComponent("bare.git")
        try fixture.run(fixture.root, "init", "--bare", bare.path)
        try fixture.run(repo, "remote", "add", "server", bare.path)
        try fixture.run(repo, "push", "-u", "server", "trunk")
        let online = fixture.root.appendingPathComponent("online")
        let calls = fixture.root.appendingPathComponent("fetches")
        let wrapper = try fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = fetch ]; then
                echo fetch >> '\(calls.path)'
                [ -f '\(online.path)' ] || { echo 'Could not resolve host' >&2; exit 128; }
            fi
        done
        exec '\(fixture.git)' "$@"
        """)
        let client = GitClient(executable: wrapper.path)
        let initial = await client.check(Repository(path: repo.path), fetch: true, force: false)
        #expect(initial.remote.issue == .dns)
        #expect(initial.remote.divergence == Divergence(ahead: 0, behind: 0))
        #expect(initial.remote.checkedAt == nil)
        #expect(!initial.isSynchronized)
        let automatic = await client.check(initial, fetch: true, force: false)
        #expect(automatic.remote.retryAfter == initial.remote.retryAfter)
        #expect(try String(contentsOf: calls, encoding: .utf8) == "fetch\n")
        let retried = await client.check(automatic, fetch: true, force: true)
        #expect(retried.remote.failureCount == 2)
        #expect(try #require(retried.remote.retryAfter).timeIntervalSince(#require(initial.remote.retryAfter)) >= 59)
        try fixture.write("", "online", in: fixture.root)
        let recovered = await client.check(retried, fetch: true, force: true)
        #expect(recovered.isSynchronized)
        #expect(recovered.remote.retryAfter == nil)
        #expect(recovered.remote.failureCount == 0)
    }

    @Test func remoteTimeoutKillsItsProcessGroupWhileRetainingLocalStatus() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("work")
        let bare = fixture.root.appendingPathComponent("bare.git")
        try fixture.run(fixture.root, "init", "--bare", bare.path)
        try fixture.run(repo, "remote", "add", "server", bare.path)
        try fixture.run(repo, "push", "-u", "server", "trunk")
        let marker = fixture.root.appendingPathComponent("timed-out-child")
        let wrapper = try fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = fetch ]; then
                (/bin/sleep 1; /usr/bin/touch '\(marker.path)') & wait
                exit 128
            fi
        done
        exec '\(fixture.git)' "$@"
        """)
        let result = await GitClient(executable: wrapper.path, remoteTimeout: 0.15)
            .check(Repository(path: repo.path), fetch: true, force: false)
        #expect(result.localIssue == nil)
        #expect(result.localCheckedAt != nil)
        #expect(result.remote.issue == .timedOut)
        #expect(result.remote.retryAfter != nil)
        #expect(result.remote.checkedAt == nil)
        try await Task.sleep(for: .seconds(1))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @MainActor
    @Test func launchAtLoginUsesRegistrationStatusAndHandlesFailure() {
        enum Denied: Error { case registration }
        var status = SMAppService.Status.notRegistered
        var registrations = 0
        let login = LoginRegistration(read: { status }, register: {
            registrations += 1
            if registrations == 1 { throw Denied.registration }
            status = .requiresApproval
        }, unregister: { status = .notRegistered })
        #expect(!login.isRegistered)
        login.setEnabled(true)
        #expect(!login.isRegistered)
        #expect(login.message != nil)
        login.setEnabled(true)
        #expect(login.isRegistered && login.needsApproval)
        login.setEnabled(true)
        #expect(registrations == 2)
        status = .enabled
        login.refresh()
        #expect(!login.needsApproval)
        login.setEnabled(false)
        #expect(!login.isRegistered)
    }

    @MainActor private func settings(for root: URL) throws -> (Preferences, UserDefaults, String) {
        let suite = "LookoutTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let preferences = Preferences(defaults: defaults)
        preferences.add([root])
        preferences.intervals.local = 120
        preferences.intervals.discovery = 180
        return (preferences, defaults, suite)
    }

    @MainActor private func until(_ condition: () -> Bool, line: Int = #line, test: String = #function) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(condition(), "Timed out in \(test) at line \(line).")
    }
}

@MainActor
private final class TestWatcher: FilesystemWatching {
    private(set) var paths: Set<String> = []
    private var handler: (@MainActor ([FilesystemEvent]) -> Void)?

    func watch(_ paths: Set<String>, handler: @escaping @MainActor ([FilesystemEvent]) -> Void) {
        self.paths = paths
        self.handler = handler
    }

    func stop() {
        paths = []
        handler = nil
    }

    func send(_ events: [FilesystemEvent]) { handler?(events) }
}

private actor RecordingChecker: RepositoryChecking {
    let client: GitClient
    nonisolated let isGitAvailable = true
    private(set) var paths: [String] = []
    private(set) var fetches = 0

    init(client: GitClient) { self.client = client }

    func reset() {
        paths = []
        fetches = 0
    }

    func check(_ repository: Repository, fetch: Bool, force: Bool) async -> Repository {
        paths.append(repository.path)
        if fetch { fetches += 1 }
        return await client.check(repository, fetch: fetch, force: force)
    }
}
