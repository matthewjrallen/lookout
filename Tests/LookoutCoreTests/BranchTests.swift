import Foundation
@testable import LookoutCore
import Testing

@Suite(.serialized)
struct BranchTests {
    @Test @MainActor func issueBranchNamingCreationAndAssociation() async throws {
        let r = try OperationRemote()
        let git = BranchIntelligence(git: r.client)
        var naming = IssueBranchNaming()
        #expect(naming.name(number: 28, title: "München: folder? & path", labels: ["Bug"]) == "fix/28-munchen-folder-path")
        #expect(naming.name(number: 29, title: "Create branches", labels: ["enhancement"]) == "feature/29-create-branches")
        #expect(naming.name(number: 35, title: "Install", labels: ["documentation"]) == "docs/35-install")
        naming.defaultPrefix = "task"
        naming.template = "work/{number}/{prefix}-{slug}"
        let name = try #require(naming.name(number: 29, title: String(repeating: "Long title! ", count: 150), labels: []))
        #expect(name.hasPrefix("work/29/task-long-title"))
        #expect(name.utf8.count < 95)
        #expect(await git.isValidName(name, in: r.work.path))
        #expect(await !git.isValidName("work/invalid..name", in: r.work.path))

        let suite = "Lookout.IssueBranch." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.issueBranchNaming = naming
        let issue = try #require(BranchIssue(repository: "studio/example", number: 29))
        try r.fixture.write("untouched", "draft.txt", in: r.work)
        var request = BranchRequest(.create, name: name)
        request.start = "refs/remotes/server/trunk"
        let plan = try await r.plan(request)
        let result = await r.service.execute(plan, in: r.repository, createdBranch: { branch in
            await preferences.associate(issue, with: r.repository, branch: branch)
        })
        #expect(result.state == .succeeded)
        #expect(try await r.status().tree?.branch == "trunk")
        #expect(try String(contentsOf: r.work.appendingPathComponent("draft.txt"), encoding: .utf8) == "untouched")
        try await r.reject(request)
        let reloaded = Preferences(defaults: defaults)
        #expect(reloaded.issueBranchNaming == naming)
        #expect(reloaded.issue(for: r.repository, branch: name)?.reference == "Refs studio/example#29")
        #expect(reloaded.issue(for: r.repository, branch: "trunk") == nil)
    }

    @Test func classifiesUnpublishedBranchesAndReconcilesPublication() async throws {
        let r = try OperationRemote()
        func group(_ repository: Repository, filter: RepositoryFilter = .all) -> String? {
            RepositoryList(repositories: [repository], folders: [], favourites: [], query: "", filter: filter,
                           sort: .priority, grouping: .status, visibility: .show,
                           separateFavourites: false).groups.first?.id
        }

        try r.fixture.run(r.work, "switch", "-c", "external")
        let unpublished = try await r.status()
        #expect(group(unpublished) == "unpublished")
        #expect(RepositorySummary([unpublished]).attention == 0)

        try r.fixture.write("edit", "untracked", in: r.work)
        let dirty = try await r.status()
        #expect(group(dirty) == "attention")
        #expect(group(dirty, filter: .unpublished) == "attention")
        #expect(RepositorySummary([dirty]).attention == 1)
        try FileManager.default.removeItem(at: r.work.appendingPathComponent("untracked"))

        var publish = BranchRequest(.publish, name: "external")
        publish.remote = "server"
        try await r.perform(publish)
        let published = await r.client.check(unpublished, fetch: true, force: true)
        #expect(group(published) == "current")
        #expect(group(published, filter: .unpublished) == nil)

        try r.fixture.run(r.work, "branch", "--unset-upstream")
        #expect(group(try await r.status()) == "no-upstream")
        try r.fixture.run(r.work, "branch", "--set-upstream-to=server/external")
        try r.fixture.run(r.bare, "update-ref", "-d", "refs/heads/external")
        let local = await r.client.check(published, fetch: false, force: false)
        let upstream = try #require(local.remote.upstream)
        let branch = try await BranchIntelligence(git: r.client).snapshot(local, rules: .init()).current
        #expect(try await !r.service.verifyUpstream(#require(branch), in: r.work.path))
        // Git reports an exact fetch of the deleted ref as absent. A timed-out
        // fetch or a missing local tracking ref alone cannot establish that.
        let report = CommandResult(code: 128, output: Data(),
                                   error: Data("fatal: couldn't find remote ref refs/heads/external\n".utf8), expired: false)
        let observation = RemoteObservation(upstream: upstream, trackingAtStart: local.remote.trackingCommit,
                                            checkedAt: Date(), result: .failure(r.client.classify(report)))
        var missing = local
        missing.remote = try #require(await r.client.applyRemote(observation, to: local))
        #expect(group(missing) == "upstream-missing")
        #expect(!missing.isSynchronized)
        try r.fixture.run(r.work, "remote", "remove", "server")
        #expect(group(try await r.status()) == "no-remote")
        #expect(group(Repository(path: "/not-yet-checked")) == "unknown")
    }

    @Test func discoveryTrackingAndPublication() async throws {
        let r = try OperationRemote()
        let reader = BranchIntelligence(git: r.client)
        let initial = try await reader.snapshot(r.repository, rules: .init())
        #expect(initial.comparison == nil)
        #expect(initial.current?.name == "trunk")
        try r.fixture.run(r.work, "remote", "add", "fork", r.bare.path)
        try r.fixture.run(r.work, "fetch", "fork")
        try r.fixture.run(r.work, "remote", "set-head", "server", "trunk")
        let snapshot = try await reader.snapshot(r.repository, rules: .init())
        #expect(snapshot.comparison?.name == "server/trunk")
        #expect(snapshot.branches.count == 3)
        var track = BranchRequest(.track, name: "work")
        track.start = "refs/remotes/fork/trunk"
        try await r.perform(track)
        #expect(try r.fixture.run(r.work, "config", "branch.work.remote").contains("fork"))
        try await r.reject(track)
        try await r.perform(.init(.createSwitch, name: "docs/readme"))
        try r.fixture.commit("docs", in: r.work)
        try r.fixture.run(r.work, "tag", "-a", "exclude", "-m", "local")
        try r.fixture.run(r.work, "config", "push.followTags", "true")
        var publish = BranchRequest(.publish, name: "trunk")
        publish.remote = "fork"
        try await r.reject(publish)
        publish.name = "new/docs"
        try await r.perform(publish)
        #expect(try r.ref("new/docs", in: r.bare) == r.head(r.work))
        #expect(try r.fixture.run(r.bare, "tag").isEmpty)
        #expect(try r.fixture.run(r.work, "config", "branch.docs/readme.merge").contains("refs/heads/new/docs"))
        let compared = try await reader.compare(r.repository, tip: r.head(r.work), against: #require(snapshot.comparison))
        #expect(compared.ahead == 1 && compared.behind == 0)
        try r.fixture.run(r.bare, "update-ref", "-d", "refs/heads/new/docs")
        try r.fixture.run(r.work, "update-ref", "-d", "refs/remotes/fork/new/docs")
        let missing = try await reader.snapshot(r.repository, rules: .init())
        #expect(missing.current?.missing == true)
        #expect(try await !r.service.verifyUpstream(#require(missing.current), in: r.work.path))
    }

    @Test func switchingRequiresStableTargetsAndCleanState() async throws {
        let r = try OperationRemote()
        for name in ["a..b", "-d", "refs/heads/.", "@{-1}", "trunk", "trunk/other"] {
            try await r.reject(.init(.create, name: name))
        }
        let old = try r.head(r.work)
        try r.fixture.commit("later", in: r.work)
        var create = BranchRequest(.create, name: "feature/test")
        create.start = old
        try await r.perform(create)
        #expect(try r.head(r.work) != old)
        let move = BranchRequest(.switchBranch, name: create.name)
        let plan = try await r.plan(move)
        try r.fixture.run(r.work, "update-ref", "refs/heads/feature/test", "HEAD")
        let result = await r.service.execute(plan, in: r.repository)
        #expect(result.state == .skipped)
        try r.fixture.write("important", "new", in: r.work)
        try await r.reject(move)
        try r.fixture.run(r.work, "add", "new")
        try await r.reject(move)
        try r.fixture.run(r.work, "commit", "-m", "saved")
        let other = r.fixture.root.appendingPathComponent("linked")
        try r.fixture.run(r.work, "worktree", "add", other.path, create.name)
        try await r.reject(move)
        try await r.reject(.init(.deleteBranch, name: create.name), rules: .trunk)
        try r.fixture.run(r.work, "switch", "--detach")
        try r.fixture.commit("detached", in: r.work)
        try await r.reject(.init(.switchBranch, name: "trunk"))
        try await r.perform(.init(.createSwitch, name: "rescue"))
        try await r.perform(.init(.switchBranch, name: "trunk"))
        try await r.reject(.init(.deleteBranch, name: "rescue"), rules: .trunk)
        #expect(try r.fixture.run(r.work, "show", "HEAD:new").contains("important"))
    }

    @Test func ignoredFilesAndMergedDeletion() async throws {
        let r = try OperationRemote()
        try r.fixture.run(r.work, "switch", "-c", "other")
        try r.fixture.commit("secret", in: r.work)
        try r.fixture.run(r.work, "switch", "trunk")
        try r.fixture.write("secret\n", ".git/info/exclude", in: r.work)
        try r.fixture.write("mine", "secret", in: r.work)
        try await r.reject(.init(.switchBranch, name: "other"))
        #expect(try String(contentsOf: r.work.appendingPathComponent("secret"), encoding: .utf8) == "mine")
        try r.fixture.run(r.work, "branch", "old")
        let delete = BranchRequest(.deleteBranch, name: "old")
        try await r.reject(delete)
        var protected = BranchRules.trunk
        protected.protectedNames = "a, old"
        try await r.reject(delete, rules: protected)
        try await r.reject(.init(.deleteBranch, name: "trunk"), rules: .trunk)
        try await r.perform(delete, rules: .trunk)
        #expect(try r.fixture.run(r.work, "branch", "--list", "old").isEmpty)
    }

    @Test func stashSwitchAndRestoreMixedFiles() async throws {
        let r = try OperationRemote()
        let reader = BranchIntelligence(git: r.client)
        try r.fixture.run(r.work, "branch", "other")
        try r.fixture.write("secret\n", ".git/info/exclude", in: r.work)
        try r.fixture.write("ignored", "secret", in: r.work)
        try r.fixture.write("stage", "initial", in: r.work)
        try r.fixture.run(r.work, "add", "initial")
        try r.fixture.write("edited", "initial", in: r.work)
        try r.fixture.write("new", "odd\nname", in: r.work)
        var move = BranchRequest(.switchBranch, name: "other")
        move.saveFirst = true
        move.includeUntracked = true
        move.message = "unfinished"
        let changed = try await r.plan(move)
        try r.fixture.write("edited again", "initial", in: r.work)
        #expect(await r.service.execute(changed, in: r.repository).state == .skipped)
        try await r.perform(move)
        let status = try await r.status()
        #expect(status.tree?.branch == "other")
        #expect(status.tree?.stashCount == 1)
        #expect(try String(contentsOf: r.work.appendingPathComponent("secret"), encoding: .utf8) == "ignored")
        let entry = try #require(try await reader.stashes(r.work.path).first)
        #expect(entry.origin == "trunk")
        let files = try await reader.files(entry, in: r.work.path)
        #expect(files.staged == ["initial"] && files.unstaged == ["initial"] && files.untracked == ["odd\nname"])
        let patch = try await RepositoryInspector(git: r.client).diff(for: entry, in: r.work.path, options: .init())
        #expect(patch.text.contains("edited again"))
        var apply = BranchRequest(.apply)
        apply.stash = entry
        apply.restoreIndex = true
        try await r.perform(apply)
        let restored = try await r.status()
        #expect(restored.tree?.staged == 1 && restored.tree?.unstaged == 1 && restored.tree?.untracked == 1)
        try await r.reject(apply)
        var drop = BranchRequest(.drop)
        drop.stash = entry
        let stale = try await r.plan(drop)
        try r.fixture.run(r.work, "stash", "push", "-u")
        #expect(await r.service.execute(stale, in: r.repository).state != .succeeded)
        let shared = r.fixture.root.appendingPathComponent("linked")
        try r.fixture.run(r.work, "worktree", "add", shared.path, "trunk")
        let list = try await reader.stashes(shared.path)
        #expect(list.count == 2)
        drop.stash = list.last
        try await r.perform(drop)
        #expect(try await reader.stashes(shared.path) == [list[0]])
    }
}

private extension BranchRules {
    static var trunk: Self {
        var rules = Self()
        rules.comparison = "refs/heads/trunk"
        return rules
    }
}

private extension OperationRemote {
    func plan(_ request: BranchRequest, rules: BranchRules = .init()) async throws -> BranchPlan {
        try await service.review(request, in: repository, rules: rules)
    }
    func reject(_ request: BranchRequest, rules: BranchRules = .init()) async throws {
        await #expect(throws: (any Error).self) { try await plan(request, rules: rules) }
    }
    func perform(_ request: BranchRequest, rules: BranchRules = .init()) async throws {
        let result = await service.execute(try await plan(request, rules: rules), in: repository)
        try #require(result.state == .succeeded, Comment(rawValue: result.message))
    }
}

extension BranchTests {
    @Test func partialSwitchAndConflictingApplicationKeepTheStash() async throws {
        let r = try OperationRemote()
        try r.fixture.run(r.work, "branch", "other")
        try r.fixture.write("unfinished\n", "initial", in: r.work)
        var request = BranchRequest(.switchBranch, name: "other")
        request.saveFirst = true
        let plan = try await r.plan(request)
        let directory = r.work
        let result = await r.service.execute(plan, in: r.repository, saved: { _ in
            try? "more work".write(to: directory.appendingPathComponent("new"), atomically: true, encoding: .utf8)
        })
        #expect(result.state == .partial && result.message.contains("Saved stash"))
        let reader = BranchIntelligence(git: r.client)
        let saved = try await reader.stashes(r.work.path)
        #expect(saved.count == 1)
        try r.fixture.write("different\n", "initial", in: r.work)
        try r.fixture.run(r.work, "add", "new", "initial")
        try r.fixture.run(r.work, "commit", "-m", "Conflicting update")
        var apply = BranchRequest(.apply)
        apply.stash = saved.first
        let conflict = await r.service.execute(try await r.plan(apply), in: r.repository)
        #expect(conflict.state == .partial)
        #expect(try await r.status().tree?.conflicts == 1)
        #expect(try await reader.stashes(r.work.path) == saved)
        try await r.reject(request)
        try await r.reject(.init(.stash))
    }

    @Test func incompatibleOperationsAndUnbornRepositories() async throws {
        let r = try OperationRemote()
        let reader = BranchIntelligence(git: r.client)
        let empty = try r.fixture.repository("empty", initialCommit: false)
        let snapshot = try await reader.snapshot(Repository(path: empty.path), rules: .init())
        #expect(snapshot.tree.head == nil && snapshot.warning != nil)
        for marker in ["MERGE_HEAD", "REVERT_HEAD", "CHERRY_PICK_HEAD", "BISECT_START", "rebase-merge/interactive", "rebase-apply"] {
            let path = r.work.appendingPathComponent(".git/" + marker)
            let directory = path.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try r.fixture.write(try r.head(r.work), path.lastPathComponent, in: directory)
            let data = try await reader.snapshot(r.repository, rules: .init())
            #expect(data.warning != nil)
            try await r.reject(.init(.create, name: "wip"))
            try FileManager.default.removeItem(at: marker.contains("/") ? directory : path)
        }
        let sub = try r.fixture.repository("child")
        try r.fixture.run(r.work, "-c", "protocol.file.allow=always", "submodule", "add", sub.path, "module")
        try r.fixture.run(r.work, "commit", "-m", "Add module")
        let child = r.work.appendingPathComponent("module")
        let repo = Repository(path: child.path)
        let checked = await r.client.check(repo, fetch: false, force: false)
        #expect(checked.layout?.kind == .submodule)
        #expect(try await reader.snapshot(checked, rules: .init()).current?.name == "trunk")
        try r.fixture.write("unsaved", "initial", in: child)
        try await r.reject(.init(.stash))
    }

    @Test func publicationRejectionAndPartialOutcome() async throws {
        let r = try OperationRemote()
        try r.fixture.run(r.work, "switch", "-c", "unpublished")
        var request = BranchRequest(.publish, name: "target")
        request.remote = "server"
        let plan = try await r.plan(request)
        let wrapper = try r.fixture.script("""
        case " $* " in
          *" branch --set-upstream-to="*) exit 1 ;;
        esac
        exec /usr/bin/git "$@"
        """)
        let service = GitOperationService(git: GitClient(executable: wrapper.path))
        let result = await service.execute(plan, in: r.repository)
        #expect(result.state == .partial)
        #expect(try r.ref("target", in: r.bare) == r.head(r.work))
        #expect(try await r.status().remote.issue == .noUpstream)
        request.name = "denied"
        let rejection = r.bare.appendingPathComponent("hooks/pre-receive")
        try r.fixture.write("#!/bin/sh\necho private-details >&2\nexit 1\n", rejection.lastPathComponent, in: rejection.deletingLastPathComponent())
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rejection.path)
        let rejected = await r.service.execute(try await r.plan(request), in: r.repository)
        #expect(rejected.state != .succeeded && !rejected.message.contains("private-details"))
        _ = try r.fixture.script("""
        case " $* " in
          *" ls-remote --exit-code "*) echo 'authentication failed' >&2; exit 1 ;;
        esac
        exec /usr/bin/git "$@"
        """)
        await #expect(throws: InspectionError.self) { try await service.review(request, in: r.repository, rules: .init()) }
    }

    @Test func deletionChecksIntegrationAgainAndRespectsGitRefusal() async throws {
        let r = try OperationRemote()
        try r.fixture.run(r.work, "branch", "merged")
        let request = BranchRequest(.deleteBranch, name: "merged")
        let plan = try await r.plan(request, rules: .trunk)
        try r.fixture.run(r.work, "switch", "merged")
        try r.fixture.commit("unmerged", in: r.work)
        try r.fixture.run(r.work, "push", "-u", "server", "merged")
        try r.fixture.run(r.work, "switch", "trunk")
        let result = await r.service.execute(plan, in: r.repository)
        #expect(result.state != .succeeded)
        try await r.reject(request, rules: .trunk)
        try r.fixture.run(r.work, "branch", "--set-upstream-to=trunk", "merged")
        var rules = BranchRules()
        rules.comparison = "refs/remotes/server/merged"
        try await r.reject(request, rules: rules)
        try r.fixture.run(r.work, "branch", "integration", "merged")
        rules.comparison = "refs/heads/integration"
        let refused = await r.service.execute(try await r.plan(request, rules: rules), in: r.repository)
        #expect(refused.state == .failed)
        #expect(try r.ref("merged") == r.ref("integration"))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_BENCHMARK"] == "1"))
    func benchmarkBranchDiscovery() async throws {
        let r = try OperationRemote()
        let hash = try r.head(r.work)
        let script = try r.fixture.script("""
        set -eu
        cd "$1"
        for i in $(seq 1 1000); do echo "create refs/heads/topic/$i \(hash)"; done | /usr/bin/git update-ref --stdin
        for i in $(seq 1 100); do
            echo "$i" > initial
            /usr/bin/git stash push -qm "Draft $i"
        done
        """)
        let child = Process()
        child.executableURL = script
        child.arguments = [r.work.path]
        try child.run()
        child.waitUntilExit()
        try #require(child.terminationStatus == 0)
        let reader = BranchIntelligence(git: r.client)
        let clock = ContinuousClock()
        let start = clock.now
        let data = try await reader.snapshot(r.repository, rules: .trunk)
        let middle = clock.now
        let entries = try await reader.stashes(r.work.path)
        let end = clock.now
        #expect(data.branches.count == 1002 && entries.count == 100)
        print("Branch snapshot \(start.duration(to: middle)), stash list \(middle.duration(to: end))")
    }
}

extension BranchTests {
    @Test func publishingCannotAdvanceABranchCreatedAfterTheLastAdvertisement() async throws {
        let r = try OperationRemote()
        let original = try r.head(r.work)
        try r.fixture.run(r.work, "switch", "-c", "unpublished")
        try r.fixture.commit("newer", in: r.work)
        var request = BranchRequest(.publish, name: "racing")
        request.remote = "server"
        let plan = try await r.plan(request)
        let wrapper = try r.fixture.script("""
        case " $* " in
          *" push --porcelain "*) /usr/bin/git -C "\(r.bare.path)" branch racing trunk || exit 1 ;;
        esac
        exec /usr/bin/git "$@"
        """)
        let service = GitOperationService(git: GitClient(executable: wrapper.path))
        let result = await service.execute(plan, in: r.repository)
        #expect(result.state != .succeeded)
        #expect(try r.ref("racing", in: r.bare) == original)
        #expect(try await r.status().remote.issue == .noUpstream)
    }

    @Test func successfulExitWithoutStashDoesNotSwitch() async throws {
        let r = try OperationRemote()
        try r.fixture.run(r.work, "branch", "other")
        try r.fixture.write("unfinished", "initial", in: r.work)
        var request = BranchRequest(.switchBranch, name: "other")
        request.saveFirst = true
        let plan = try await r.plan(request)
        let wrapper = try r.fixture.script("""
        case " $* " in
          *" stash push "*) exit 0 ;;
        esac
        exec /usr/bin/git "$@"
        """)
        let service = GitOperationService(git: GitClient(executable: wrapper.path))
        let result = await service.execute(plan, in: r.repository)
        #expect(result.state == .uncertain)
        #expect(try await r.status().tree?.branch == "trunk")
        #expect(try String(contentsOf: r.work.appendingPathComponent("initial"), encoding: .utf8) == "unfinished")
    }
}
