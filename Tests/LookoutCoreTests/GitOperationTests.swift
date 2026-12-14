import Foundation
@testable import LookoutCore
import Testing

struct GitOperationTests {
    @Test func fetchRefreshesOrdinaryAndMonitoredStatusWithoutPruningOrFetchingTags() async throws {
        let remote = try OperationRemote()
        let baseline = try await remote.status()
        try remote.incoming("incoming")
        try remote.fixture.run(remote.peer, "tag", "peer-tag")
        try remote.fixture.run(remote.peer, "push", "origin", "refs/tags/peer-tag")
        try remote.fixture.run(remote.work, "branch", "private")
        try remote.fixture.run(remote.work, "update-ref", "refs/remotes/server/kept", "HEAD")
        try remote.fixture.run(remote.work, "config", "fetch.prune", "true")
        try remote.fixture.run(remote.work, "config", "remote.server.tagOpt", "--tags")

        let target = try await remote.target(.fetch, repository: baseline)
        #expect(target.remote == "server")
        let result = await remote.run(.fetch, target: target, repository: baseline)
        #expect(result.state == .succeeded)
        let updated = await remote.service.reconcile(baseline, observation: result.observation)
        #expect(updated.remote.divergence == Divergence(ahead: 0, behind: 1))
        #expect(updated.remote.checkedAt != nil)
        let fetchedTracking = try remote.ref("server/trunk")
        let peerHead = try remote.head(remote.peer)
        #expect(fetchedTracking == peerHead)
        let headAfterFetch = try remote.ref("HEAD")
        #expect(headAfterFetch == baseline.tree?.head)
        let privateBranch = try remote.ref("private")
        #expect(privateBranch == baseline.tree?.head)
        let keptTrackingBranch = try remote.ref("server/kept")
        #expect(keptTrackingBranch == baseline.tree?.head)
        let fetchedNoTags = try remote.fixture.run(remote.work, "tag", "--list").isEmpty
        #expect(fetchedNoTags)
    }

    @Test func fetchSelectsCustomUpstreamAndRequiresChoiceForAmbiguousRemotes() async throws {
        let remote = try OperationRemote()
        try remote.fixture.run(remote.work, "remote", "add", "second", remote.bare.path)
        let upstreamRemote = try await remote.target(.fetch).remote
        #expect(upstreamRemote == "server")
        try remote.fixture.run(remote.work, "branch", "--unset-upstream")
        #expect(await remote.service.preflight(remote.repository, action: .fetch) == .chooseRemote(["second", "server"]))
        let chosenRemote = try await remote.target(.fetch, remoteName: "second").remote
        #expect(chosenRemote == "second")
        try remote.fixture.run(remote.work, "remote", "remove", "server")
        try remote.fixture.run(remote.work, "remote", "remove", "second")
        #expect(await remote.service.preflight(remote.repository, action: .fetch) == .skipped("No remote is configured."))
    }

    @Test func operationTargetsStripURLCredentialsAndQueryParameters() async throws {
        let remote = try OperationRemote()
        try remote.fixture.run(remote.work, "remote", "set-url", "server",
                               "https://account:private-token@example.invalid/team/project.git?token=hidden#secret")
        let target = try await remote.target(.fetch)
        #expect(target.destination == "https://example.invalid/team/project.git")
    }

    @Test func fetchRejectsRefspecsThatWriteOtherNamespaces() async throws {
        let remote = try OperationRemote()
        try remote.fixture.run(remote.work, "config", "--add", "remote.server.fetch", "+refs/heads/*:refs/heads/*")
        let report = await remote.service.preflight(remote.repository, action: .fetch)
        #expect(report.target == nil)
        #expect(report.explanation?.contains("tracking refs") == true)
    }

    @Test func failedFetchPreservesFreshnessAndClassifiesAuthenticationAndTimeout() async throws {
        let remote = try OperationRemote()
        let baseline = try await remote.status(fetch: true)
        let moved = remote.fixture.root.appendingPathComponent("offline.git")
        try FileManager.default.moveItem(at: remote.bare, to: moved)
        let target = try await remote.target(.fetch, repository: baseline)
        let failure = await remote.run(.fetch, target: target, repository: baseline)
        #expect(failure.state == .failed)
        let updated = await remote.service.reconcile(baseline, observation: failure.observation)
        #expect(updated.remote.checkedAt == baseline.remote.checkedAt)

        let wrapper = try remote.fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = fetch ]; then
                printf 'fatal: Authentication failed for https://account:secret@example.invalid/repo?token=private\n' >&2
                exit 128
            fi
        done
        exec '\(remote.fixture.git)' "$@"
        """)
        let auth = GitOperationService(git: GitClient(executable: wrapper.path))
        let authResult = await auth.execute(.fetch, target: target, repository: baseline, bulk: false) { true }
        #expect(authResult.state == .failed)
        #expect(authResult.message == CheckIssue.authentication.label)
        #expect(!authResult.message.contains("secret") && !authResult.message.contains("private"))

        _ = try remote.fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = fetch ]; then /bin/sleep 5; fi
        done
        exec '\(remote.fixture.git)' "$@"
        """)
        let slow = GitOperationService(git: GitClient(executable: wrapper.path, remoteTimeout: 0.2))
        let timeout = await slow.execute(.fetch, target: target, repository: baseline, bulk: false) { true }
        #expect(timeout.state == .uncertain)
        #expect(timeout.message.contains("timed out"))
    }

    @Test func pullFastForwardsConfirmedCommitWithRebaseAndAutostashConfigured() async throws {
        let remote = try OperationRemote()
        try remote.incoming("incoming")
        let sample = try await remote.status(fetch: true)
        try remote.fixture.run(remote.work, "config", "pull.rebase", "true")
        try remote.fixture.run(remote.work, "config", "merge.autostash", "true")
        try remote.fixture.run(remote.work, "config", "pull.ff", "false")
        try remote.fixture.run(remote.work, "config", "branch.trunk.mergeOptions", "--squash")
        try remote.fixture.run(remote.work, "config", "submodule.recurse", "true")
        let target = try await remote.target(.pull, repository: sample)
        let result = await remote.run(.pull, target: target, repository: sample)
        #expect(result.state == .succeeded, Comment(rawValue: result.message))
        let updated = await remote.service.reconcile(sample, observation: result.observation)
        #expect(updated.isSynchronized)
        let headAfterPull = try remote.ref("HEAD")
        let peerHead = try remote.head(remote.peer)
        #expect(headAfterPull == peerHead)
        let trackingAfterPull = try remote.ref("server/trunk")
        #expect(trackingAfterPull == peerHead)
        let parentCount = try remote.fixture.run(remote.work, "log", "-1", "--format=%P").split(whereSeparator: \.isWhitespace).count
        #expect(parentCount == 1)
        let pulledContents = try String(contentsOf: remote.work.appendingPathComponent("incoming"), encoding: .utf8)
        #expect(pulledContents == "incoming")
        let stashIsEmpty = try remote.fixture.run(remote.work, "stash", "list").isEmpty
        #expect(stashIsEmpty)
    }

    @Test func pullSkipsDirtyStagedUntrackedAndHiddenIndexEntries() async throws {
        let remote = try OperationRemote()
        try remote.incoming("incoming")
        let sample = try await remote.status(fetch: true)
        let target = try await remote.target(.pull, repository: sample)
        let originalHead = try remote.ref("HEAD")

        try remote.fixture.write("edited", "initial", in: remote.work)
        #expect(await remote.service.preflight(sample, action: .pull).explanation?.contains("Uncommitted") == true)
        try remote.fixture.run(remote.work, "add", "initial")
        #expect(await remote.service.preflight(sample, action: .pull).target == nil)
        let result = await remote.run(.pull, target: target, repository: sample)
        #expect(result.state == .skipped)
        let headAfterSkip = try remote.ref("HEAD")
        #expect(headAfterSkip == originalHead)
        let stagedContents = try remote.fixture.run(remote.work, "show", ":initial")
        #expect(stagedContents == "edited")
        try remote.fixture.run(remote.work, "restore", "--source=HEAD", "--staged", "--worktree", "initial")
        try remote.fixture.write("untracked", "new", in: remote.work)
        #expect(await remote.service.preflight(sample, action: .pull).target == nil)
        try FileManager.default.removeItem(at: remote.work.appendingPathComponent("new"))
        try remote.fixture.run(remote.work, "update-index", "--assume-unchanged", "initial")
        #expect(await remote.service.preflight(sample, action: .pull).explanation?.contains("index skips") == true)
    }

    @Test func pullSkipsNoIncomingMissingUpstreamDetachedDivergenceAndInProgressStates() async throws {
        let remote = try OperationRemote()
        #expect(await remote.service.preflight(remote.repository, action: .pull).explanation?.contains("no incoming") == true)
        try remote.incoming("incoming")
        let sample = try await remote.status(fetch: true)
        for (marker, shouldMention) in [("MERGE_HEAD", "merge"), ("rebase-merge", "rebase"),
                                        ("CHERRY_PICK_HEAD", "cherry-pick"), ("REVERT_HEAD", "revert")] {
            let url = remote.work.appendingPathComponent(".git/" + marker)
            if marker == "rebase-merge" { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
            else { try remote.head(remote.work).write(to: url, atomically: true, encoding: .utf8) }
            #expect(await remote.service.preflight(sample, action: .pull).explanation?.contains(shouldMention) == true)
            try FileManager.default.removeItem(at: url)
        }
        try remote.fixture.commit("outgoing", in: remote.work)
        #expect(await remote.service.preflight(sample, action: .pull).explanation?.contains("diverged") == true)
        try remote.fixture.run(remote.work, "checkout", "--detach")
        #expect(await remote.service.preflight(sample, action: .pull) == .skipped("Detached HEAD."))
        try remote.fixture.run(remote.work, "checkout", "trunk")
        try remote.fixture.run(remote.work, "branch", "--unset-upstream")
        #expect(await remote.service.preflight(sample, action: .pull).explanation?.contains("upstream") == true)
        #expect(await remote.service.preflight(sample, action: .push).explanation?.contains("upstream") == true)
    }

    @Test func pullSkipsRemoteChangesAfterConfirmationAndRefreshesComparison() async throws {
        let remote = try OperationRemote()
        try remote.incoming("first")
        let sample = try await remote.status(fetch: true)
        let target = try await remote.target(.pull, repository: sample)
        try remote.incoming("second")
        let originalHead = try remote.ref("HEAD")
        let result = await remote.run(.pull, target: target, repository: sample)
        #expect(result.state == .skipped)
        #expect(result.message.contains("remote branch changed"))
        let headAfterRemoteChange = try remote.ref("HEAD")
        #expect(headAfterRemoteChange == originalHead)
        let stillClean = try remote.fixture.run(remote.work, "status", "--porcelain").isEmpty
        #expect(stillClean)
        let updated = await remote.service.reconcile(sample, observation: result.observation)
        #expect(updated.remote.divergence == Divergence(ahead: 0, behind: 2))
    }

    @Test func pullRefusesToOverwriteIgnoredFiles() async throws {
        let remote = try OperationRemote()
        // An exclude file changes Git's view without introducing a local commit.
        try remote.fixture.write("collision\n", ".git/info/exclude", in: remote.work)
        try remote.fixture.write("my ignored file", "collision", in: remote.work)
        try remote.incoming("collision")
        let sample = try await remote.status(fetch: true)
        let target = try await remote.target(.pull, repository: sample)
        let originalHead = try remote.ref("HEAD")
        let result = await remote.run(.pull, target: target, repository: sample)
        #expect(result.state == .failed, Comment(rawValue: result.message))
        let headAfterRefusal = try remote.ref("HEAD")
        #expect(headAfterRefusal == originalHead)
        let ignoredContents = try String(contentsOf: remote.work.appendingPathComponent("collision"), encoding: .utf8)
        #expect(ignoredContents == "my ignored file")
    }

    @Test func pushSendsOnlyConfirmedCommitsAndDestinationDespiteConfiguredDefaults() async throws {
        let remote = try OperationRemote()
        try remote.fixture.run(remote.work, "checkout", "-b", "topic", "--track", "server/trunk")
        try remote.fixture.commit("outgoing-one", in: remote.work)
        try remote.fixture.commit("outgoing-two", in: remote.work)
        try remote.fixture.run(remote.work, "branch", "private")
        try remote.fixture.run(remote.work, "tag", "-a", "private-tag", "-m", "local only")
        try remote.fixture.run(remote.work, "config", "remote.server.mirror", "true")
        try remote.fixture.run(remote.work, "config", "remote.server.push", "+refs/heads/*:refs/heads/*")
        try remote.fixture.run(remote.work, "config", "push.followTags", "true")
        try remote.fixture.run(remote.work, "config", "push.recurseSubmodules", "on-demand")
        try remote.fixture.write("new staged contents", "initial", in: remote.work)
        try remote.fixture.run(remote.work, "add", "initial")
        try remote.fixture.write("further change", "initial", in: remote.work)
        try remote.fixture.write("untracked", "untracked", in: remote.work)
        let sample = try await remote.status()
        let before = try remote.fixture.run(remote.work, "status", "--porcelain")
        let target = try await remote.target(.push, repository: sample)
        #expect(target.branch == "topic")
        #expect(target.destinationBranch == "trunk")
        #expect(target.warnsAboutDefaultBranch)
        #expect(target.hasLocalChanges)
        #expect(target.divergence == Divergence(ahead: 2, behind: 0))
        #expect(await remote.service.preflight(sample, action: .push, bulk: true).target == nil)
        let result = await remote.run(.push, target: target, repository: sample)
        #expect(result.state == .succeeded, Comment(rawValue: result.message))
        let pushedHead = try remote.ref("trunk", in: remote.bare)
        let localHead = try remote.ref("HEAD")
        #expect(pushedHead == localHead)
        let remoteRefs = try remote.fixture.run(remote.bare, "for-each-ref", "--format=%(refname)")
        #expect(remoteRefs == "refs/heads/trunk\n")
        let afterPush = try remote.fixture.run(remote.work, "status", "--porcelain")
        #expect(afterPush == before)
        let updated = await remote.service.reconcile(sample, observation: result.observation)
        #expect(updated.remote.divergence == Divergence(ahead: 0, behind: 0))
        #expect(updated.needsAttention)
    }

    @Test func pushSkipsChangedHeadChangedDestinationAndDivergedRemote() async throws {
        let remote = try OperationRemote()
        try remote.fixture.commit("outgoing-one", in: remote.work)
        let target = try await remote.target(.push)
        try remote.fixture.commit("outgoing-two", in: remote.work)
        #expect(await remote.run(.push, target: target).state == .skipped)
        let serverHead = try remote.ref("trunk", in: remote.bare)
        let localHead = try remote.ref("HEAD")
        #expect(serverHead != localHead)
        let next = try await remote.target(.push)
        let different = remote.fixture.root.appendingPathComponent("different.git")
        try remote.fixture.run(remote.fixture.root, "clone", "--bare", remote.bare.path, different.path)
        try remote.fixture.run(remote.work, "remote", "set-url", "--push", "server", different.path)
        #expect(await remote.run(.push, target: next).state == .skipped)
        let otherServerHead = try remote.ref("trunk", in: different)
        #expect(otherServerHead != localHead)
        try remote.fixture.run(remote.work, "remote", "set-url", "--push", "server", remote.bare.path)
        try remote.incoming("conflicting branch history")
        try remote.fixture.run(remote.work, "fetch", "server")
        #expect(await remote.service.preflight(remote.repository, action: .push).explanation?.contains("diverged") == true)
    }

    @Test func pushRespectsRemoteRejectionAndScrubsHookOutput() async throws {
        let remote = try OperationRemote()
        try remote.fixture.commit("outgoing", in: remote.work)
        let target = try await remote.target(.push)
        let original = try remote.ref("trunk", in: remote.bare)
        let hook = remote.bare.appendingPathComponent("hooks/pre-receive")
        try "#!/bin/sh\nprintf 'token=should-never-appear private output\\n' >&2\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hook.path)
        let result = await remote.run(.push, target: target)
        #expect(result.state == .failed, Comment(rawValue: result.message))
        #expect(result.message.contains("rejected"))
        #expect(!result.message.contains("should-never-appear"))
        let remoteHeadAfterRejection = try remote.ref("trunk", in: remote.bare)
        #expect(remoteHeadAfterRejection == original)
    }

    @Test func remoteChangingBetweenPreflightAndPushIsRejectedWithoutForce() async throws {
        let remote = try OperationRemote()
        try remote.fixture.commit("confirmed-local", in: remote.work)
        try remote.fixture.commit("new-remote", in: remote.peer)
        let script = try remote.fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = push ]; then
                '\(remote.fixture.git)' -C '\(remote.peer.path)' push origin trunk >/dev/null 2>&1 || exit 2
                break
            fi
        done
        exec '\(remote.fixture.git)' "$@"
        """)
        let service = GitOperationService(git: GitClient(executable: script.path))
        let report = await service.preflight(remote.repository, action: .push)
        let target = try #require(report.target)
        let result = await service.execute(.push, target: target, repository: remote.repository, bulk: false) { true }
        #expect(result.state == .failed)
        #expect(result.message.contains("rejected"))
        let remoteHead = try remote.ref("trunk", in: remote.bare)
        let peerHead = try remote.head(remote.peer)
        #expect(remoteHead == peerHead)
    }

    @Test func parentPullDoesNotUpdateAnInitialisedSubmoduleRecursively() async throws {
        let remote = try OperationRemote()
        let child = try remote.fixture.repository("child")
        try remote.fixture.run(remote.work, "-c", "protocol.file.allow=always", "submodule", "add", child.path, "module")
        try remote.fixture.run(remote.work, "commit", "-am", "Initial submodule")
        try remote.fixture.run(remote.work, "push", "server", "trunk")
        try remote.fixture.run(remote.peer, "pull", "--ff-only")
        try remote.fixture.run(remote.peer, "-c", "protocol.file.allow=always", "submodule", "update", "--init")

        let childWorktree = remote.work.appendingPathComponent("module")
        let originalChild = try remote.head(childWorktree)
        try remote.fixture.commit("later-child", in: child)
        try remote.fixture.run(remote.peer, "-c", "protocol.file.allow=always", "submodule", "update", "--remote")
        try remote.fixture.run(remote.peer, "commit", "-am", "Move submodule pointer")
        try remote.fixture.run(remote.peer, "push", "origin", "trunk")
        try remote.fixture.run(remote.work, "config", "submodule.recurse", "true")
        let sample = try await remote.status(fetch: true)
        let target = try await remote.target(.pull, repository: sample)
        let result = await remote.run(.pull, target: target, repository: sample)
        #expect(result.state == .succeeded, Comment(rawValue: result.message))
        let childAfter = try remote.head(childWorktree)
        #expect(childAfter == originalChild)
        try remote.fixture.run(childWorktree, "checkout", "--detach")
        #expect(await remote.service.preflight(Repository(path: childWorktree.path), action: .pull) == .skipped("Detached HEAD."))
    }

}

struct OperationRemote {
    let fixture: Fixture
    let work: URL
    let peer: URL
    let bare: URL
    let client: GitClient
    var service: GitOperationService { GitOperationService(git: client) }
    var repository: Repository { Repository(path: work.path) }

    init() throws {
        fixture = try Fixture()
        work = try fixture.repository("working tree")
        try fixture.run(work, "config", "user.name", "Lookout Test")
        try fixture.run(work, "config", "user.email", "test@example.invalid")
        peer = fixture.root.appendingPathComponent("peer")
        bare = fixture.root.appendingPathComponent("server.git")
        try fixture.run(fixture.root, "init", "--bare", "--initial-branch=trunk", bare.path)
        try fixture.run(work, "remote", "add", "server", bare.path)
        try fixture.run(work, "push", "-u", "server", "trunk")
        try fixture.run(fixture.root, "clone", bare.path, peer.path)
        client = GitClient(executable: fixture.git)
    }

    func incoming(_ name: String) throws {
        try fixture.commit(name, in: peer)
        try fixture.run(peer, "push", "origin", "trunk")
    }

    func ref(_ name: String, in directory: URL? = nil) throws -> String {
        try fixture.run(directory ?? work, "rev-parse", name).trimmingCharacters(in: .newlines)
    }

    func head(_ directory: URL) throws -> String { try ref("HEAD", in: directory) }

    func status(fetch: Bool = false) async throws -> Repository {
        let checked = await client.check(repository, fetch: fetch, force: true)
        try #require(checked.localIssue == nil)
        return checked
    }

    func target(_ action: GitAction, repository sample: Repository? = nil, remoteName: String? = nil) async throws -> GitOperationTarget {
        let eligibility = await service.preflight(sample ?? repository, action: action, remote: remoteName)
        return try #require(eligibility.target, Comment(rawValue: eligibility.explanation ?? "Unexpected eligibility"))
    }

    func run(_ action: GitAction, target: GitOperationTarget, repository sample: Repository? = nil) async -> GitOperationResult {
        await service.execute(action, target: target, repository: sample ?? repository, bulk: false) { true }
    }
}
