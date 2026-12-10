import Foundation
@testable import LookoutCore
import Testing

struct GitTests {
    @Test func testCleanUntrackedModifiedStagedAndBothWithUnicodeAndSpaces() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("special repo")
        let file = "Résumé 🎷\nwith space.txt"
        let client = GitClient(executable: fixture.git)
        let initial = try await checked(client, repo)
        #expect(initial.tree?.branch == "trunk")
        #expect(initial.tree?.isClean == true)
        #expect(initial.remote.issue == .noRemote)

        try fixture.write("initial", file, in: repo)
        let untracked = try await checked(client, repo)
        #expect(untracked.tree?.untracked == 1)
        _ = try fixture.run(repo, "add", "--", file)
        let staged = try await checked(client, repo)
        #expect(staged.tree?.staged == 1)
        #expect(staged.tree?.unstaged == 0)

        try fixture.write("different", file, in: repo)
        let both = try await checked(client, repo)
        #expect(both.tree?.staged == 1)
        #expect(both.tree?.unstaged == 1)
        #expect(both.tree?.changed == 1)

        _ = try fixture.run(repo, "add", "--", file)
        _ = try fixture.run(repo, "commit", "-m", "Track unusual filename")
        try fixture.write("modified", file, in: repo)
        let modified = try await checked(client, repo)
        #expect(modified.tree?.staged == 0)
        #expect(modified.tree?.unstaged == 1)
        #expect(modified.localCheckedAt != nil)
    }

    @Test func testParserSkipsRenameSourceAndCountsConflictsOnce() {
        let output = [
            "# branch.oid deadbeef", "# branch.head trunk", "# branch.upstream host/trunk",
            "2 R. N... 100644 100644 100644 a b R100 new", "? old",
            "u UU N... 100644 100644 100644 100644 a b c conflict", "? another"
        ].joined(separator: "\0") + "\0"
        let tree = Porcelain.parse(Data(output.utf8))
        #expect(tree.upstream == "host/trunk")
        #expect(tree.changed == 3)
        #expect(tree.staged == 2)
        #expect(tree.unstaged == 1)
        #expect(tree.untracked == 1)
        #expect(tree.conflicts == 1)
    }

    @Test func testUnbornDetachedAndMissingUpstream() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("empty", initialCommit: false)
        let client = GitClient(executable: fixture.git)
        let unborn = try await checked(client, repo)
        #expect(unborn.tree?.branch == "trunk")
        #expect(unborn.tree?.head == nil)
        #expect(unborn.remote.issue == .unborn)
        try fixture.commit("local", in: repo)
        _ = try fixture.run(repo, "remote", "add", "server", fixture.root.path + "/unreachable")
        let noUpstream = try await checked(client, repo)
        #expect(noUpstream.remote.issue == .noUpstream)
        _ = try fixture.run(repo, "checkout", "--detach")
        let detached = try await checked(client, repo)
        #expect(detached.remote.issue == .detached)
        #expect(detached.tree?.branch == nil)
    }

    @Test func testFetchUsesConfiguredRemoteAndReportsDivergenceAndOfflineStaleness() async throws {
        let fixture = try Fixture()
        let local = try fixture.repository("initial")
        let bare = fixture.root.appendingPathComponent("server.git")
        _ = try fixture.run(fixture.root, "init", "--bare", "--initial-branch=trunk", bare.path)
        _ = try fixture.run(local, "remote", "add", "server", bare.path)
        _ = try fixture.run(local, "push", "-u", "server", "trunk")
        let peer = fixture.root.appendingPathComponent("peer")
        _ = try fixture.run(fixture.root, "clone", bare.path, peer.path)

        let client = GitClient(executable: fixture.git)
        var result = try await checked(client, local, fetch: true)
        #expect(result.isSynchronized)
        #expect(result.remote.upstream?.remote == "server")
        #expect(result.remote.upstream?.label == "server/trunk")
        let tracking = try fixture.run(local, "rev-parse", "refs/remotes/server/trunk")
        let fetchHeadURL = local.appendingPathComponent(".git/FETCH_HEAD")
        let fetchHead = try? Data(contentsOf: fetchHeadURL)

        try fixture.commit("incoming", in: peer)
        _ = try fixture.run(peer, "push")
        result = await client.check(result, fetch: true, force: false)
        #expect(result.remote.divergence == Divergence(ahead: 0, behind: 1))

        try fixture.commit("outgoing", in: local)
        let localHead = try fixture.run(local, "rev-parse", "HEAD")
        result = await client.check(result, fetch: false, force: false)
        #expect(result.remote.divergence == Divergence(ahead: 1, behind: 1))
        #expect(result.remote.divergence?.isDiverged == true)
        #expect(try fixture.run(local, "rev-parse", "HEAD") == localHead)
        #expect(try fixture.run(local, "rev-parse", "refs/remotes/server/trunk") == tracking)
        #expect((try? Data(contentsOf: fetchHeadURL)) == fetchHead)

        try FileManager.default.moveItem(at: bare, to: fixture.root.appendingPathComponent("offline.git"))
        let checkedAt = result.remote.checkedAt
        let failed = await client.check(result, fetch: true, force: false)
        #expect(failed.remote.issue == .remoteUnavailable)
        #expect(failed.remote.isStale)
        #expect(failed.remote.divergence == result.remote.divergence)
        #expect(failed.remote.checkedAt == checkedAt)
        #expect(RepositorySummary([failed]).attention == 1)
        #expect(RepositorySummary([failed]).incoming == 1)
        #expect(RepositorySummary([failed]).outgoing == 1)

        _ = try fixture.run(local, "remote", "remove", "server")
        let noRemote = await client.check(failed, fetch: true, force: false)
        #expect(noRemote.remote.issue == .noRemote)
        #expect(noRemote.remote.divergence == nil)
    }

    @Test func externalFetchAndPullRefreshCountsWithoutClearingNetworkFailure() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("local")
        let bare = fixture.root.appendingPathComponent("remote.git")
        try fixture.run(fixture.root, "init", "--bare", "--initial-branch=trunk", bare.path)
        try fixture.run(repo, "remote", "add", "custom", bare.path)
        try fixture.run(repo, "push", "-u", "custom", "trunk")
        let peer = fixture.root.appendingPathComponent("peer")
        try fixture.run(fixture.root, "clone", bare.path, peer.path)

        let client = GitClient(executable: fixture.git)
        let localOnly = try await checked(client, repo)
        #expect(localOnly.remote.divergence == Divergence(ahead: 0, behind: 0))
        #expect(localOnly.remote.needsRemoteCheck)
        #expect(!localOnly.isSynchronized)
        var result = try await checked(client, repo, fetch: true)
        let lastFetch = try #require(result.remote.checkedAt)
        try fixture.commit("peer change", in: peer)
        try fixture.run(peer, "push")
        try fixture.run(repo, "fetch", "custom")
        result = await client.check(result, fetch: false, force: false)
        #expect(result.remote.divergence == Divergence(ahead: 0, behind: 1))
        try fixture.run(repo, "pull", "--ff-only")
        let offline = fixture.root.appendingPathComponent("offline.git")
        try FileManager.default.moveItem(at: bare, to: offline)
        result = await client.check(result, fetch: true, force: false)
        #expect(result.remote.divergence == Divergence(ahead: 0, behind: 0))
        #expect(result.remote.isStale)
        result = await client.check(result, fetch: false, force: false)
        #expect(result.remote.checkedAt == lastFetch)
        #expect(result.remote.issue == .remoteUnavailable)
        #expect(!result.isSynchronized)
    }

    @Test func testLocalUpstreamReportsOutgoingCommits() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("local tracking")
        _ = try fixture.run(repo, "branch", "comparison")
        _ = try fixture.run(repo, "branch", "--set-upstream-to=comparison", "trunk")
        try fixture.commit("outgoing", in: repo)
        let result = try await checked(GitClient(executable: fixture.git), repo, fetch: true)
        #expect(result.remote.upstream?.remote == ".")
        #expect(result.remote.divergence == Divergence(ahead: 1, behind: 0))
    }

    @Test func testAuthenticationIsNoninteractiveAndBacksOff() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("auth")
        _ = try fixture.run(repo, "remote", "add", "server", "https://example.invalid/repo")
        _ = try fixture.run(repo, "config", "branch.trunk.remote", "server")
        _ = try fixture.run(repo, "config", "branch.trunk.merge", "refs/heads/trunk")
        let counter = fixture.root.appendingPathComponent("fetches")
        let wrapper = try fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = fetch ]; then
                [ "$GIT_TERMINAL_PROMPT" = 0 ] || exit 98
                [ "$GIT_ASKPASS" = /usr/bin/false ] || exit 99
                [ "$GIT_SSH_COMMAND" = "/usr/bin/ssh -o BatchMode=yes" ] || exit 97
                echo attempted >> '\(counter.path)'
                echo 'fatal: Authentication failed' >&2
                exit 128
            fi
        done
        exec '\(fixture.git)' "$@"
        """)
        let client = GitClient(executable: wrapper.path)
        var result = try await checked(client, repo, fetch: true)
        #expect(result.remote.issue == .authentication)
        #expect(result.remote.checkedAt == nil)
        result = await client.check(result, fetch: true, force: false)
        #expect(result.remote.issue == .authentication)
        #expect(try String(contentsOf: counter, encoding: .utf8) == "attempted\n")
        _ = await client.check(result, fetch: true, force: true)
        #expect(try String(contentsOf: counter, encoding: .utf8) == "attempted\nattempted\n")
    }

    @Test func testTimeoutStopsGitProcessGroup() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("slow")
        let marker = fixture.root.appendingPathComponent("child-escaped")
        let wrapper = try fixture.script("(/bin/sleep 1; /usr/bin/touch '\(marker.path)') & wait")
        let client = GitClient(executable: wrapper.path, localTimeout: 0.12)
        let result = await client.check(Repository(path: repo.path), fetch: false, force: false)
        #expect(result.localIssue == .timedOut)
        try await Task.sleep(for: .milliseconds(1100))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    private func checked(_ client: GitClient, _ url: URL, fetch: Bool = false) async throws -> Repository {
        let result = await client.check(Repository(path: url.path), fetch: fetch, force: false)
        #expect(result.localIssue == nil)
        _ = try #require(result.tree)
        return result
    }
}

final class Fixture {
    let root: URL
    let git = "/usr/bin/git"

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lookout-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    func repository(_ name: String, initialCommit: Bool = true) throws -> URL {
        let path = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        _ = try run(path, "init", "--initial-branch=trunk")
        if initialCommit { try commit("initial", in: path) }
        return path
    }

    func write(_ content: String, _ file: String, in directory: URL) throws {
        try content.write(to: directory.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }

    func commit(_ name: String, in directory: URL) throws {
        try write(name, name, in: directory)
        _ = try run(directory, "add", name)
        _ = try run(directory, "commit", "-m", name)
    }

    func script(_ content: String) throws -> URL {
        try write("#!/bin/sh\n" + content, "git-wrapper", in: root)
        let url = root.appendingPathComponent("git-wrapper")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    @discardableResult
    func run(_ directory: URL, _ arguments: String...) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = ["-C", directory.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                             "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": root.path,
                               "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0"]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        if process.terminationStatus != 0 { throw FixtureError.commandFailed(arguments.joined(separator: " "), text) }
        return text
    }

    enum FixtureError: Error { case commandFailed(String, String) }
}
