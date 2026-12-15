import Foundation
@testable import LookoutCore
import Testing

@MainActor
struct GitOperationQueueTests {
    @Test func commitAndPushKeepsSeparateApprovalsAndHistory() async throws {
        let remote = try OperationRemote()
        try remote.fixture.write("staged", "initial", in: remote.work)
        try remote.fixture.run(remote.work, "add", "initial")
        try remote.fixture.write("still private", "initial", in: remote.work)
        let context = try OperationMonitor(paths: [remote.work])
        defer { context.stop() }
        try await context.ready(count: 1)
        let repo = try #require(context.monitor.repositories.first)
        let original = try remote.ref("HEAD", in: remote.bare)
        let draft = CommitDraft(message: "Review queue\n\nPrivate message")
        context.preferences.saveCommitDraft(draft, for: repo, branch: "trunk")
        let plan = try await context.service.prepareCommit(repo, draft: draft, pushing: true)
        #expect(context.queue.confirm(plan, including: Set(plan.files.map(\.id))))
        let preview = try await context.awaitPreview()
        #expect(preview.followsCommit)
        #expect(try remote.ref("HEAD", in: remote.bare) == original)
        #expect(context.preferences.commitDraft(for: repo, branch: "trunk") == CommitDraft())
        #expect(context.queue.history.first?.affectedFileCount == 1)
        #expect(context.queue.history.first?.state == .partial)
        let commit = try #require(context.queue.history.first?.objectID)
        let destination = try #require(preview.candidates.first?.eligibility.target)
        #expect(destination.divergence?.ahead == 1)
        context.queue.confirm(selected: [repo.path], acceptsDefaultBranch: true)
        let batch = try await context.awaitBatch()
        #expect(batch.entries.first?.state == .succeeded)
        #expect(try remote.ref("HEAD", in: remote.bare) == commit)
        #expect(context.queue.history.map(\.action) == [.push, .commitPush])
        #expect(context.queue.history.allSatisfy { $0.state == .succeeded })
        #expect(context.queue.history.allSatisfy { !$0.message.contains(draft.details) })
        #expect(context.monitor.repositories.first?.tree?.unstaged == 1)
        #expect(context.monitor.summary.attention == 1)
    }

    @Test func stashSwitchReconcilesAndRecordsBothSteps() async throws {
        let remote = try OperationRemote()
        try remote.fixture.run(remote.work, "branch", "elsewhere")
        try remote.fixture.write("unfinished", "new", in: remote.work)
        let context = try OperationMonitor(paths: [remote.work])
        defer { context.stop() }
        try await context.ready(count: 1)
        let original = try #require(context.monitor.repositories.first)
        let key = original.notificationID
        context.preferences.branches.repositories[key, default: BranchRules()].days = 14
        let loaded = Preferences(defaults: context.defaults)
        #expect(loaded.branches.rules(original).days == 14)
        var request = BranchRequest(.switchBranch, name: "elsewhere")
        request.saveFirst = true
        request.includeUntracked = true
        request.message = "private draft"
        let plan = try await context.service.review(request, in: original, rules: loaded.branches.rules(original))
        #expect(context.queue.confirm(plan))
        context.queue.request(.fetch)
        #expect(context.queue.preview == nil)
        let batch = try await context.awaitBatch()
        #expect(batch.count(.succeeded) == 2)
        let updated = try #require(context.monitor.repositories.first)
        #expect(updated.notificationID == key && updated.tree?.branch == "elsewhere")
        #expect(updated.tree?.stashCount == 1 && context.monitor.summary.attention == 0)
        #expect(context.queue.history.map(\.action) == [.stashSwitch, .stash])
        #expect(context.queue.history.allSatisfy { $0.objectID != nil && !$0.message.contains("private draft") })
    }

    @Test func bulkPullPreviewDeselectsRepositoriesAndUpdatesTheMonitorWithoutAnotherFetch() async throws {
        let incoming = try OperationRemote()
        let deselected = try OperationRemote()
        let dirty = try OperationRemote()
        let paused = try OperationRemote()
        let missing = try Fixture()
        let noRemote = try missing.repository("no remote")
        for remote in [incoming, deselected, dirty, paused] { try remote.incoming("incoming") }
        try dirty.fixture.write("draft", "untracked", in: dirty.work)
        let monitor = try OperationMonitor(paths: [incoming.work, deselected.work, dirty.work, paused.work, noRemote])
        defer { monitor.stop() }
        try await monitor.ready(count: 5)
        monitor.monitor.setPaused(RepositoryDiscovery.canonicalPath(paused.work), true)
        let queue = monitor.queue
        queue.request(.pull)
        let preview = try await monitor.awaitPreview()
        let selected = RepositoryDiscovery.canonicalPath(incoming.work)
        let eligible = preview.candidates.compactMap(\.eligibility.target)
        #expect(eligible.count == 2)
        #expect(preview.candidates.contains { $0.eligibility.explanation?.contains("Uncommitted") == true })
        #expect(preview.candidates.contains { $0.eligibility.explanation?.contains("paused") == true })
        #expect(preview.candidates.contains { $0.eligibility.explanation?.contains("upstream") == true })
        #expect(queue.batch == nil)
        queue.confirm(selected: [selected])
        let batch = try await monitor.awaitBatch()
        #expect(batch.selectedCount == 1)
        #expect(batch.count(.succeeded) == 1)
        #expect(batch.count(.skipped) == 4)
        #expect(batch.finishedCount == 5)
        #expect(batch.entries.contains { $0.message == "Deselected before confirmation." })
        #expect(batch.entries.filter { $0.path == selected }.first?.after == Divergence(ahead: 0, behind: 0))
        #expect(monitor.monitor.repositories.first { $0.path == selected }?.isSynchronized == true)
        #expect(monitor.monitor.summary.attention == 2)
        #expect(!FileManager.default.fileExists(atPath: deselected.work.appendingPathComponent("incoming").path))
    }

    @Test func bulkPushRequiresDefaultBranchConfirmationAndContinuesAfterFailureAndChangedEligibility() async throws {
        let accepted = try OperationRemote()
        let rejected = try OperationRemote()
        let changed = try OperationRemote()
        let dirty = try OperationRemote()
        for remote in [accepted, rejected, changed, dirty] { try remote.fixture.commit("outgoing", in: remote.work) }
        try dirty.fixture.write("draft", "untracked", in: dirty.work)
        let hook = rejected.bare.appendingPathComponent("hooks/pre-receive")
        try "#!/bin/sh\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hook.path)
        let monitor = try OperationMonitor(paths: [accepted.work, rejected.work, changed.work, dirty.work])
        defer { monitor.stop() }
        try await monitor.ready(count: 4)
        let queue = monitor.queue
        queue.request(.push)
        let preview = try await monitor.awaitPreview()
        let selected = Set(preview.candidates.compactMap(\.eligibility.target).map(\.path))
        #expect(selected.count == 3)
        queue.confirm(selected: selected)
        #expect(queue.batch == nil)
        try changed.fixture.write("now dirty", "draft", in: changed.work)
        queue.confirm(selected: selected, acceptsDefaultBranch: true)
        let batch = try await monitor.awaitBatch()
        #expect(batch.count(.succeeded) == 1)
        #expect(batch.count(.failed) == 1)
        #expect(batch.count(.skipped) == 2)
        #expect(batch.entries.allSatisfy { $0.batchID == batch.id && $0.isBulk })
        let restored = GitOperationQueue(monitor: monitor.monitor, service: monitor.service,
                                         preferences: monitor.preferences, defaults: monitor.defaults)
        #expect(restored.history(action: .push, state: .failed).count == 1)
        #expect(restored.history(repository: "working tree", action: .push).count == 4)
        restored.clearHistory()
        #expect(restored.history.isEmpty)
    }

    @Test func cancellingBulkPullPreservesTheActiveResultAndStopsTheQueue() async throws {
        let first = try OperationRemote()
        let second = try OperationRemote()
        let scripts = try Fixture()
        for remote in [first, second] { try remote.incoming("incoming") }
        let gate = scripts.root.appendingPathComponent("release").path
        let entered = scripts.root.appendingPathComponent("entered").path
        let wrapper = try scripts.script("""
        for argument in "$@"; do
            if [ "$argument" = merge ]; then
                /usr/bin/touch '\(entered)'
                while [ ! -f '\(gate)' ]; do /bin/sleep 0.03; done
                break
            fi
        done
        exec '\(scripts.git)' "$@"
        """)
        let monitor = try OperationMonitor(paths: [first.work, second.work], client: GitClient(executable: wrapper.path))
        defer { monitor.stop() }
        try await monitor.ready(count: 2)
        monitor.queue.request(.pull)
        let preview = try await monitor.awaitPreview()
        monitor.queue.confirm(selected: Set(preview.candidates.compactMap(\.eligibility.target).map(\.path)))
        try await monitor.until { FileManager.default.fileExists(atPath: entered) }

        let interruptedDefaults = try #require(UserDefaults(suiteName: monitor.suite + ".interrupted"))
        defer { interruptedDefaults.removePersistentDomain(forName: monitor.suite + ".interrupted") }
        interruptedDefaults.set(monitor.defaults.data(forKey: "gitOperationJournal"), forKey: "gitOperationJournal")
        let restored = GitOperationQueue(monitor: monitor.monitor, service: monitor.service,
                                         preferences: monitor.preferences, defaults: interruptedDefaults)
        #expect(restored.history(state: .uncertain).count == 1)
        #expect(restored.history(state: .cancelled).count == 1)
        monitor.queue.cancelRemaining()
        #expect(monitor.queue.batch?.count(.queued) == 0)
        #expect(monitor.queue.batch?.count(.running) == 1)
        #expect(monitor.queue.batch?.count(.cancelled) == 1)
        try scripts.write("", "release", in: scripts.root)
        let batch = try await monitor.awaitBatch()
        #expect(batch.count(.succeeded) == 1)
        #expect(batch.count(.cancelled) == 1)
    }

    @Test func fetchAllDeduplicatesWorktreesAndUpdatesBothSnapshots() async throws {
        let remote = try OperationRemote()
        let linked = remote.fixture.root.appendingPathComponent("linked")
        try remote.fixture.run(remote.work, "worktree", "add", "-b", "linked", linked.path, "trunk")
        try remote.fixture.run(linked, "branch", "--set-upstream-to=server/trunk")
        let monitor = try OperationMonitor(paths: [remote.work, linked])
        defer { monitor.stop() }
        try await monitor.ready(count: 2)
        try remote.incoming("incoming")
        monitor.queue.request(.fetch)
        let batch = try await monitor.awaitBatch()
        #expect(batch.count(.succeeded) == 1)
        #expect(batch.entries.contains { $0.message.contains("Shares tracking refs") })
        #expect(monitor.monitor.repositories.allSatisfy { $0.remote.divergence?.behind == 1 && $0.lastExplicitFetch != nil })
        #expect(monitor.monitor.summary.attention == 2)
    }

    @Test func operationsSerializeSharedMetadataWhileUnrelatedRepositoriesKeepMonitoring() async throws {
        let active = try OperationRemote()
        let unrelated = try OperationRemote()
        let scripts = try Fixture()
        let hold = scripts.root.appendingPathComponent("hold").path
        let entered = scripts.root.appendingPathComponent("entered").path
        let release = scripts.root.appendingPathComponent("release").path
        let commands = scripts.root.appendingPathComponent("commands").path
        let wrapper = try scripts.script("""
        path=
        read_next=false
        for argument in "$@"; do
            if [ "$read_next" = true ]; then path=$argument; read_next=false; fi
            if [ "$argument" = -C ]; then read_next=true; fi
            if [ "$argument" = fetch ] && [ "$path" = '\(RepositoryDiscovery.canonicalPath(active.work))' ] && [ -f '\(hold)' ]; then
                if /bin/mkdir '\(entered)' 2>/dev/null; then
                    while [ ! -f '\(release)' ]; do /bin/sleep 0.03; done
                fi
                printf 'fetch\n' >> '\(commands)'
                break
            fi
        done
        exec '\(scripts.git)' "$@"
        """)
        let monitor = try OperationMonitor(paths: [active.work, unrelated.work], client: GitClient(executable: wrapper.path))
        defer { monitor.stop() }
        try await monitor.ready(count: 2)
        try scripts.write("", "hold", in: scripts.root)
        let requested = try #require(monitor.monitor.repositories.first { $0.path == RepositoryDiscovery.canonicalPath(active.work) })
        monitor.queue.request(.fetch, repository: requested)
        try await monitor.until { FileManager.default.fileExists(atPath: entered) }
        monitor.monitor.refresh()
        try unrelated.fixture.write("new file", "draft", in: unrelated.work)
        try await monitor.until {
            monitor.monitor.repositories.contains { $0.path == RepositoryDiscovery.canonicalPath(unrelated.work) && $0.tree?.untracked == 1 }
        }
        #expect(monitor.queue.batch?.count(.running) == 1)
        #expect(!FileManager.default.fileExists(atPath: commands))
        try scripts.write("", "release", in: scripts.root)
        let batch = try await monitor.awaitBatch()
        #expect(batch.count(.succeeded) == 1)
        let commandLog = try String(contentsOfFile: commands, encoding: .utf8)
        #expect(commandLog == "fetch\n")
    }

    @Test func gitOperationPreferencesMigrateAndPersistIndependently() throws {
        let suite = "LookoutGitOperationPreferences." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "showCount")
        defaults.set(false, forKey: "includesPreReleases")
        let oldProfile = Preferences(defaults: defaults)
        #expect(oldProfile.gitOperations == GitOperationPreferences())
        oldProfile.gitOperations.maximumConcurrentFetches = 1
        oldProfile.gitOperations.historyDays = 7
        let newProfile = Preferences(defaults: defaults)
        #expect(newProfile.gitOperations == oldProfile.gitOperations)
        #expect(!newProfile.showCount && !newProfile.includesPreReleases)
    }

    @Test func historyPrunesOldResultsAndKeepsOnlyTheNewestTwoHundred() throws {
        let profile = try OperationMonitor(paths: [])
        defer { profile.stop() }
        let batch = UUID()
        let now = Date()
        struct SavedJournal: Encodable {
            let history: [GitOperationRecord]
            let unfinished: [GitOperationRecord] = []
        }
        let results = (0..<211).map { number in
            GitOperationRecord(id: UUID(), batchID: batch, isBulk: true, action: .fetch, path: "/repo/\(number)",
                               name: "Repo \(number)", branch: "main", destination: nil, destinationBranch: nil, before: nil,
                               state: .succeeded, message: "Successfully fetched.", completedAt: now.addingTimeInterval(-Double(number)))
        }
        var old = results[0]
        old.completedAt = now.addingTimeInterval(-8 * 86_400)
        profile.preferences.gitOperations.historyDays = 7
        profile.defaults.set(try PropertyListEncoder().encode(SavedJournal(history: [old])), forKey: "gitOperationJournal")
        let pruned = GitOperationQueue(monitor: profile.monitor, service: profile.service,
                                       preferences: profile.preferences, defaults: profile.defaults)
        #expect(pruned.history.isEmpty)
        profile.defaults.set(try PropertyListEncoder().encode(SavedJournal(history: results)), forKey: "gitOperationJournal")
        let capped = GitOperationQueue(monitor: profile.monitor, service: profile.service,
                                       preferences: profile.preferences, defaults: profile.defaults)
        #expect(capped.history.map(\.id) == Array(results.prefix(200).map(\.id)))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_BENCHMARK"] == "1"),
          arguments: [10, 50, 100])
    func benchmarkFetchAll(_ count: Int) async throws {
        let remote = try OperationRemote()
        let collection = remote.fixture.root.appendingPathComponent("collection")
        try FileManager.default.createDirectory(at: collection, withIntermediateDirectories: false)
        for index in 0..<count {
            try remote.fixture.run(collection, "clone", "--quiet", remote.bare.path, "project-\(index)")
        }
        let monitor = try OperationMonitor(paths: [collection])
        defer { monitor.stop() }
        try await monitor.ready(count: count, timeout: 40)
        try remote.incoming("collection-update")
        let clock = ContinuousClock()
        let start = clock.now
        monitor.queue.request(.fetch)
        var peak = 0
        try await monitor.until(timeout: 60) {
            peak = max(peak, monitor.queue.batch?.count(.running) ?? 0)
            return monitor.queue.batch?.isRunning == false
        }
        let elapsed = start.duration(to: clock.now)
        let batch = try #require(monitor.queue.batch)
        #expect(peak <= 2)
        #expect(batch.count(.succeeded) == count)
        #expect(monitor.monitor.summary.attention == count)
        print("Fetch All benchmark: \(count) repositories, \(elapsed), peak active fetches \(peak)")
    }
}

@MainActor
private final class OperationMonitor {
    let suite = "LookoutGitOperations." + UUID().uuidString
    let defaults: UserDefaults
    let preferences: Preferences
    let monitor: Monitor
    let service: GitOperationService
    let queue: GitOperationQueue

    init(paths: [URL], client: GitClient = GitClient(executable: "/usr/bin/git")) throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        preferences = Preferences(defaults: defaults)
        preferences.add(paths)
        service = GitOperationService(git: client)
        monitor = Monitor(preferences: preferences, checker: client)
        queue = GitOperationQueue(monitor: monitor, service: service, preferences: preferences, defaults: defaults)
        monitor.start()
    }

    func stop() {
        monitor.willSleep()
        defaults.removePersistentDomain(forName: suite)
    }

    func until(timeout: TimeInterval = 12, _ predicate: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(timeout)
        while !predicate(), clock.now < deadline { try await Task.sleep(for: .milliseconds(35)) }
        try #require(predicate())
    }

    func ready(count: Int, timeout: TimeInterval = 12) async throws {
        try await until(timeout: timeout) {
            monitor.repositories.count == count && !monitor.isRefreshing &&
                monitor.repositories.allSatisfy { $0.tree != nil }
        }
    }

    func awaitPreview() async throws -> GitOperationPreview {
        try await until { queue.preview?.isPreparing == false }
        return try #require(queue.preview)
    }

    func awaitBatch() async throws -> GitOperationBatch {
        try await until { queue.batch?.isRunning == false }
        return try #require(queue.batch)
    }
}
