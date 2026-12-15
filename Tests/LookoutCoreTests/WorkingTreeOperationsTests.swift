import Foundation
@testable import LookoutCore
import Testing

struct WorkingTreeOperationsTests {
    @Test func commitsReviewedIndexAndLeavesLaterEditsInWorkingTree() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("mixed")
        let service = GitOperationService(git: GitClient(executable: fixture.git))
        let repository = Repository(path: repo.path)
        let file = "-résumé [*]\nnotes"
        try fixture.write("reviewed\n", file, in: repo)
        try fixture.run(repo, "--literal-pathspecs", "add", "--", file)
        try fixture.write("draft edit\n", file, in: repo)
        try fixture.write("other\n", "untracked", in: repo)

        let draft = CommitDraft(message: "Résumé 🎷\n\n  Preserve the indent.\nSecond line.")
        let plan = try await service.prepareCommit(repository, draft: draft, pushing: false)
        #expect(plan.files.map(\.path.text) == [file])
        #expect(plan.statistics == DiffStatistics(additions: 1, deletions: 0))
        #expect(plan.signing == false)
        let result = await service.execute(plan, files: plan.files, in: repository) { true }
        #expect(result.state == .succeeded, Comment(rawValue: result.message))
        #expect(result.reviewedCommitVerified)
        #expect(try fixture.run(repo, "show", "HEAD:" + file) == "reviewed\n")
        #expect(try fixture.run(repo, "log", "-1", "--format=%B") == draft.message + "\n")
        #expect(try String(contentsOf: repo.appendingPathComponent(file), encoding: .utf8) == "draft edit\n")
        #expect(try await service.inspectionFiles(repo).map(\.section) == [.unstaged, .untracked])
    }

    @Test func stagesSelectedLiteralPathsAndExcludesNewFiles() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("stage selection")
        let service = GitOperationService(git: GitClient(executable: fixture.git))
        let repository = Repository(path: repo.path)
        let literal = ":(glob)*\n😀"
        try fixture.write("main\n", literal, in: repo)
        try fixture.write("new\n", "next", in: repo)
        try fixture.write("KEY=test\n", ".env.local", in: repo)
        try fixture.run(repo, "config", "core.excludesFile", "/dev/null")
        try fixture.write("ignored\n", ".git/info/exclude", in: repo)
        try fixture.write("ignored\n", "ignored", in: repo)

        let plan = try await service.prepareIndexChange(repository, action: .stageAll, files: service.inspectionFiles(repo))
        #expect(plan.files.contains { $0.path.text == ".env.local" && $0.mayContainSecrets })
        let included = plan.files.filter { !$0.mayContainSecrets }
        try fixture.write("new\n", "after-review", in: repo)
        let staged = await service.execute(plan, files: included, in: repository) { true }
        #expect(staged.state == .succeeded, Comment(rawValue: staged.message))
        let changes = try await service.inspectionFiles(repo)
        #expect(Set(changes.filter { $0.section == .staged }.map(\.path.text)) == [literal, "next"])
        #expect(Set(changes.filter { $0.section == .untracked }.map(\.path.text)) == [".env.local", "after-review"])
        let approved = try await service.prepareIndexChange(repository, action: .unstageSelected,
                                                             files: changes.filter { $0.section == .staged })
        let unstaged = await service.execute(approved, files: approved.files, in: repository) { true }
        #expect(unstaged.state == .succeeded, Comment(rawValue: unstaged.message))
        #expect(try String(contentsOf: repo.appendingPathComponent(literal), encoding: .utf8) == "main\n")
        #expect(try await service.inspectionFiles(repo).allSatisfy { $0.section == .untracked })
    }

    @Test func handlesUnbornIndexesAndInitialCommits() async throws {
        let fixture = try Fixture()
        let repo = fixture.root.appendingPathComponent("unborn")
        try fixture.run(fixture.root, "init", "--initial-branch=first", repo.path)
        try fixture.run(repo, "config", "user.name", "Lookout Test")
        try fixture.run(repo, "config", "user.email", "test@example.invalid")
        try fixture.write("initial\n", "start", in: repo)
        let service = GitOperationService(git: GitClient(executable: fixture.git))
        let repository = Repository(path: repo.path)
        for action in [GitAction.stageFile, .unstageFile, .stageFile] {
            let plan = try await service.prepareIndexChange(repository, action: action, files: service.inspectionFiles(repo))
            let result = await service.execute(plan, files: plan.files, in: repository) { true }
            #expect(result.state == .succeeded, Comment(rawValue: result.message))
        }
        let plan = try await service.prepareCommit(repository, draft: CommitDraft(message: "Initial commit"), pushing: true)
        #expect(plan.needsPublication)
        let result = await service.execute(plan, files: plan.files, in: repository) { true }
        #expect(result.state == .succeeded, Comment(rawValue: result.message))
        #expect(try fixture.run(repo, "rev-list", "--count", "HEAD") == "1\n")
        #expect(try fixture.run(repo, "show", "HEAD:start") == "initial\n")
    }

    @Test func unstagingRenameAndDeletionPreservesAllWorkingFiles() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("rename")
        let service = GitOperationService(git: GitClient(executable: fixture.git))
        let repository = Repository(path: repo.path)
        try fixture.run(repo, "mv", "--", "initial", "-renamed")
        try fixture.write("new edit\n", "-renamed", in: repo)
        let plan = try await service.prepareIndexChange(repository, action: .unstageAll,
            files: service.inspectionFiles(repo).filter { $0.section == .staged })
        #expect(plan.files.first?.original?.text == "initial")
        let result = await service.execute(plan, files: plan.files, in: repository) { true }
        #expect(result.state == .succeeded, Comment(rawValue: result.message))
        #expect(try String(contentsOf: repo.appendingPathComponent("-renamed"), encoding: .utf8) == "new edit\n")
        #expect(!FileManager.default.fileExists(atPath: repo.path + "/initial"))
        #expect(try await service.inspectionFiles(repo).contains { $0.section == .unstaged && $0.code == "D" })
    }

    @Test func rejectsChangedIndexBranchesAndConflictingOperations() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("stale")
        let service = GitOperationService(git: GitClient(executable: fixture.git))
        let repository = Repository(path: repo.path)
        let draft = CommitDraft(message: "Changed")
        await #expect(throws: WorkingTreeProblem.self) {
            try await service.prepareCommit(repository, draft: draft, pushing: false)
        }
        await #expect(throws: WorkingTreeProblem.self) {
            try await service.prepareCommit(repository, draft: CommitDraft(message: "  "), pushing: false)
        }
        try fixture.write("first\n", "initial", in: repo)
        try fixture.run(repo, "add", "initial")
        let old = try await service.prepareCommit(repository, draft: draft, pushing: false)
        try fixture.write("second\n", "initial", in: repo)
        try fixture.run(repo, "add", "initial")
        #expect(await service.execute(old, files: old.files, in: repository) { true }.state == .failed)
        let new = try await service.prepareCommit(repository, draft: draft, pushing: false)
        try fixture.run(repo, "switch", "-c", "other")
        #expect(await service.execute(new, files: new.files, in: repository) { true }.state == .failed)
        try fixture.run(repo, "switch", "--detach")
        await #expect(throws: WorkingTreeProblem.self) {
            try await service.prepareCommit(repository, draft: draft, pushing: false)
        }
        try fixture.run(repo, "switch", "other")
        try fixture.write("trunk\n", ".git/MERGE_HEAD", in: repo)
        await #expect(throws: WorkingTreeProblem.self) {
            try await service.prepareCommit(repository, draft: draft, pushing: false)
        }
        #expect(try fixture.run(repo, "rev-list", "--count", "HEAD") == "1\n")
    }

    @Test func honoursHooksAndSigningAndReportsChangedTrees() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("hooks")
        let service = GitOperationService(git: GitClient(executable: fixture.git))
        let repository = Repository(path: repo.path)
        let draft = CommitDraft(message: "Review hook")
        try fixture.write("staged\n", "initial", in: repo)
        try fixture.run(repo, "add", "initial")
        try fixture.run(repo, "config", "core.hooksPath", "git-hooks")
        let hooks = repo.appendingPathComponent("git-hooks")
        try FileManager.default.createDirectory(at: hooks, withIntermediateDirectories: false)
        let hook = hooks.appendingPathComponent("pre-commit")
        func install(_ body: String) throws {
            try ("#!/bin/sh\n" + body).write(to: hook, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hook.path)
        }
        try install("printf 'hook refused\\n' >&2\nexit 1\n")
        let rejected = try await service.prepareCommit(repository, draft: draft, pushing: false)
        let rejection = await service.execute(rejected, files: rejected.files, in: repository) { true }
        #expect(rejection.state == .failed)
        #expect(rejection.terminalOutput?.contains("hook refused") == true)
        #expect(try fixture.run(repo, "show", ":initial") == "staged\n")

        try FileManager.default.removeItem(at: hook)
        try fixture.run(repo, "config", "commit.gpgsign", "true")
        try fixture.run(repo, "config", "gpg.program", "/usr/bin/false")
        let signing = try await service.prepareCommit(repository, draft: draft, pushing: false)
        #expect(signing.signing == true)
        let failure = await service.execute(signing, files: signing.files, in: repository) { true }
        #expect(failure.state == .failed)
        #expect(try fixture.run(repo, "show", ":initial") == "staged\n")

        try fixture.run(repo, "config", "commit.gpgsign", "false")
        try install("test -f .git/index.lock || exit 4\nprintf 'hook staged\\n' > initial\ngit add -- initial\n")
        let hooked = try await service.prepareCommit(repository, draft: draft, pushing: false)
        let actual = await service.execute(hooked, files: hooked.files, in: repository) { true }
        #expect(actual.state == .partial)
        #expect(actual.objectID != nil && !actual.reviewedCommitVerified)
        #expect(try fixture.run(repo, "show", "HEAD:initial") == "hook staged\n")
        #expect(try fixture.run(repo, "show", ":initial") == "hook staged\n")
        #expect(!FileManager.default.fileExists(atPath: repo.path + "/.git/index.lock"))
    }

    @Test func confirmsExactPushAndPreservesTheCommitWhenTheRemoteRejectsIt() async throws {
        let remote = try OperationRemote()
        let service = remote.service
        try remote.fixture.commit("already outgoing", in: remote.work)
        try remote.fixture.write("reviewed\n", "initial", in: remote.work)
        try remote.fixture.run(remote.work, "add", "initial")
        let draft = CommitDraft(message: "Review then push")
        let plan = try await service.prepareCommit(remote.repository, draft: draft, pushing: true)
        let destination = try #require(plan.pushTarget)
        #expect(plan.outgoing.count == 1)
        let result = await service.execute(plan, files: plan.files, in: remote.repository) { true }
        let id = try #require(result.objectID)
        let approved = try await remote.target(.push)
        #expect(service.commitPushMatches(approved, approved: destination, commit: id))
        #expect(approved.divergence?.ahead == 2)
        let hook = remote.bare.appendingPathComponent("hooks/pre-receive")
        try "#!/bin/sh\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hook.path)
        let failed = await remote.run(.push, target: approved)
        #expect(failed.state == .failed)
        #expect(try remote.ref("HEAD") == id)
        try FileManager.default.removeItem(at: hook)
        let retried = await remote.run(.push, target: approved)
        #expect(retried.state == .succeeded)
        #expect(try remote.ref("HEAD", in: remote.bare) == id)
        #expect(try remote.ref("HEAD") == id)
    }

    @MainActor @Test func draftsPersistAcrossPreferencesAndFollowRepositoryAndBranch() throws {
        let key = "working-tree-tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let preferences = Preferences(defaults: defaults)
        let work = Repository(path: "/fixture/repository")
        let other = Repository(path: "/fixture/another")
        let draft = CommitDraft(message: "Résumé\n\nA description")
        preferences.saveCommitDraft(draft, for: work, branch: "main")
        let restarted = Preferences(defaults: defaults)
        #expect(restarted.commitDraft(for: work, branch: "main") == draft)
        #expect(restarted.commitDraft(for: work, branch: "unrelated") == CommitDraft())
        #expect(restarted.commitDraft(for: other, branch: "main") == CommitDraft())
        restarted.clearCommitDraft(for: work, branch: "main")
        #expect(restarted.previousCommitDraft(for: work, branch: "main") == draft)
        #expect(restarted.commitDraft(for: work, branch: "main") == CommitDraft())
        restarted.commitSettings.remembersDrafts = false
        #expect(Preferences(defaults: defaults).previousCommitDraft(for: work, branch: "main") == nil)
    }

    @Test func loadsConfiguredTemplateAndRejectsBinaryTemplates() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("templates")
        let service = GitOperationService(git: GitClient(executable: fixture.git))
        try fixture.run(repo, "config", "commit.template", "commit template")
        try fixture.write("Résumé\n\n  Body\n", "commit template", in: repo)
        let template = try await service.commitTemplate(in: repo.path)
        #expect(template.summary == "Résumé")
        #expect(template.details == "  Body\n")
        try Data([0, 255]).write(to: repo.appendingPathComponent("commit template"))
        await #expect(throws: WorkingTreeProblem.self) { try await service.commitTemplate(in: repo.path) }
    }
}

private extension GitOperationService {
    func inspectionFiles(_ repo: URL) async throws -> [InspectedFile] {
        try await RepositoryInspector(git: git).changes(in: repo.path)
    }
}
