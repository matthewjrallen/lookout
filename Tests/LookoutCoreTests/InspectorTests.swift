import Foundation
@testable import LookoutCore
import Testing

struct InspectorTests {
    @Test func separatesIndexAndWorkingTreeWithLiteralPaths() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("changes")
        let file = ":(glob)résumé 🎷 [*]\n plan.txt"
        let lookalike = "another.txt"
        try fixture.write("one\noriginal\nthree\n", file, in: repo)
        try fixture.write("other\n", lookalike, in: repo)
        try fixture.run(repo, "--literal-pathspecs", "add", "--", file, lookalike)
        try fixture.run(repo, "commit", "-m", "Track files")
        try fixture.write("one\nstaged\nthree\n", file, in: repo)
        try fixture.run(repo, "--literal-pathspecs", "add", "--", file)
        try fixture.write("one\nworking\nthree\n", file, in: repo)
        try fixture.write("unrelated edit\n", lookalike, in: repo)
        let index = repo.appendingPathComponent(".git/index")
        let before = try Data(contentsOf: index)

        let reader = RepositoryInspector(git: GitClient(executable: fixture.git))
        let files = try await reader.changes(in: repo.path)
        let both = files.filter { $0.path.text == file }
        #expect(both.map(\.section) == [.staged, .unstaged])
        #expect(both.allSatisfy { $0.change == "Modified" })
        #expect(Set(files.map(\.path)).count == 2)
        let staged = try await reader.diff(for: #require(both.first), in: repo.path, options: DiffOptions())
        let unstaged = try await reader.diff(for: #require(both.last), in: repo.path, options: DiffOptions())
        #expect(staged.text.contains("-original\n+staged"))
        #expect(unstaged.text.contains("-staged\n+working"))
        #expect(!unstaged.text.contains("unrelated edit"))
        #expect(staged.lines.first { $0.kind == .deletion }?.old == 2)
        #expect(staged.lines.first { $0.kind == .addition }?.new == 2)
        #expect(staged.lines.contains { $0.kind == .context && $0.old == 3 && $0.new == 3 })
        #expect(try Data(contentsOf: index) == before)
    }

    @Test func additionsDeletionsRenamesTypeChangesAndUntrackedText() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("kinds")
        try fixture.write("original\n", "rename source", in: repo)
        try fixture.write("old\n", "deleted", in: repo)
        try fixture.write("typical\n", "type", in: repo)
        try fixture.run(repo, "add", ".")
        try fixture.run(repo, "commit", "-m", "Track files")
        try fixture.run(repo, "mv", "rename source", "renamed")
        try fixture.run(repo, "rm", "--", "deleted")
        try fixture.write("added\n", "added", in: repo)
        try fixture.run(repo, "add", "added")
        try FileManager.default.removeItem(at: repo.appendingPathComponent("type"))
        try FileManager.default.createSymbolicLink(atPath: repo.path + "/type", withDestinationPath: "added")
        try fixture.write("untracked text\nwithout newline", "untracked", in: repo)
        try fixture.write("", "empty", in: repo)

        let reader = RepositoryInspector(git: GitClient(executable: fixture.git))
        let files = try await reader.changes(in: repo.path)
        func entry(_ name: String) throws -> InspectedFile { try #require(files.first { $0.path.text == name }) }
        let rename = try entry("renamed")
        #expect(rename.section == .staged && rename.change == "Renamed")
        #expect(rename.original?.text == "rename source")
        #expect(try await reader.diff(for: rename, in: repo.path, options: DiffOptions()).text.contains("rename from rename source"))
        let deleted = try entry("deleted")
        #expect(deleted.change == "Deleted")
        #expect(try await reader.diff(for: deleted, in: repo.path, options: DiffOptions()).text.contains("-old"))
        let added = try entry("added")
        #expect(added.change == "Added")
        #expect(try await reader.diff(for: added, in: repo.path, options: DiffOptions()).text.contains("+added"))
        #expect(try entry("type").change == "Type changed")
        let preview = try await reader.diff(for: entry("untracked"), in: repo.path, options: DiffOptions())
        #expect(preview.isPreview && !preview.isTruncated)
        #expect(preview.lines.first { $0.kind == .addition }?.new == 1)
        #expect(preview.text.contains("+without newline\n\\ No newline at end of file"))
        #expect(try await reader.diff(for: entry("empty"), in: repo.path, options: DiffOptions()).text.isEmpty)
    }

    @Test func identifiesConflictsSubmodulesAndReportedCopies() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("parent")
        let child = try fixture.repository("child")
        try fixture.run(repo, "-c", "protocol.file.allow=always", "submodule", "add", child.path, "module")
        try fixture.run(repo, "commit", "-m", "Add module")
        let childCheckout = repo.appendingPathComponent("module")
        let marker = fixture.root.appendingPathComponent("child-filter-executed")
        let filter = try fixture.script("touch '\(marker.path)'\ncat")
        try fixture.run(childCheckout, "config", "filter.child.clean", filter.path)
        try fixture.write("initial filter=child\n", ".gitattributes", in: childCheckout)
        try fixture.write("modified\n", "initial", in: childCheckout)
        let reader = RepositoryInspector(git: GitClient(executable: fixture.git))
        let response = try await reader.changes(in: repo.path)
        #expect(response.contains { $0.path.text == "module" && $0.submodule && $0.section == .unstaged })
        #expect(!FileManager.default.fileExists(atPath: marker.path))

        try fixture.run(repo, "branch", "conflict")
        try fixture.write("ours\n", "initial", in: repo)
        try fixture.run(repo, "commit", "-am", "Ours")
        try fixture.run(repo, "switch", "conflict")
        try fixture.write("theirs\n", "initial", in: repo)
        try fixture.run(repo, "commit", "-am", "Theirs")
        try fixture.run(repo, "switch", "trunk")
        #expect(throws: Fixture.FixtureError.self) { try fixture.run(repo, "merge", "conflict") }
        let files = try await reader.changes(in: repo.path)
        let conflict = try #require(files.first { $0.path.text == "initial" })
        #expect(conflict.section == .conflicted && conflict.code == "UU")
        #expect(try await reader.diff(for: conflict, in: repo.path, options: DiffOptions()).text.contains("ours"))
        let copy = InspectorStatus.files(Data("2 C. N... 100644 100644 100644 a b C100 copy\0source\0".utf8))
        #expect(copy.first?.change == "Copied")
        #expect(copy.first?.original?.text == "source")
    }

    @Test func boundsGitOutputPreviewBytesAndRenderedLines() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("large")
        try Data([0, 3, 40]).write(to: repo.appendingPathComponent("binary.bin"))
        try fixture.write(String(repeating: "x", count: RepositoryInspector.previewLimit + 1), "huge.txt", in: repo)
        try fixture.write(String(repeating: "added line\n", count: 9_000), "many-lines", in: repo)
        try fixture.write(String(repeating: "0000000000\n", count: 52_000), "large diff", in: repo)
        try fixture.run(repo, "add", "large diff", "binary.bin")
        try Data([1, 0, 5]).write(to: repo.appendingPathComponent("untracked.bin"))
        try FileManager.default.createSymbolicLink(atPath: repo.path + "/linked", withDestinationPath: "initial")
        let reader = RepositoryInspector(git: GitClient(executable: fixture.git))
        let files = try await reader.changes(in: repo.path)
        func entry(_ name: String) throws -> InspectedFile { try #require(files.first { $0.path.text == name }) }
        let binary = try await reader.diff(for: entry("binary.bin"), in: repo.path, options: DiffOptions())
        #expect(binary.containsBinary)
        #expect(!binary.lines.contains { $0.kind == .addition })
        #expect(try await reader.diff(for: entry("untracked.bin"), in: repo.path, options: DiffOptions()).containsBinary)
        let lineLimited = try await reader.diff(for: entry("many-lines"), in: repo.path, options: DiffOptions())
        #expect(lineLimited.lines.count == InspectionDiff.lineLimit && lineLimited.isTruncated)
        let sizeLimited = try await reader.diff(for: entry("large diff"), in: repo.path, options: DiffOptions())
        #expect(sizeLimited.isTruncated && sizeLimited.text.utf8.count <= RepositoryInspector.diffLimit)
        await #expect(throws: InspectionError.self) { try await reader.diff(for: entry("huge.txt"), in: repo.path, options: DiffOptions()) }
        await #expect(throws: InspectionError.self) { try await reader.diff(for: entry("linked"), in: repo.path, options: DiffOptions()) }

        let raw = await ProcessRunner.run("/bin/echo", ["0123456789"], environment: [:], timeout: 2, outputLimit: 6)
        #expect(raw.truncated)
        #expect(raw.output == Data("012345".utf8))
    }

    @Test func contextWhitespaceAndConfiguredHelpers() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("drivers")
        let marker = fixture.root.appendingPathComponent("executed")
        let script = try fixture.script("touch '\(marker.path)'\ncat")
        try fixture.write("before\nvalue\nafter\n", "sample", in: repo)
        try fixture.run(repo, "add", "sample")
        try fixture.run(repo, "commit", "-m", "Track sample")
        try fixture.write("sample diff=test filter=test\n", ".gitattributes", in: repo)
        try fixture.run(repo, "config", "diff.test.textconv", script.path)
        try fixture.run(repo, "config", "diff.external", script.path)
        try fixture.run(repo, "config", "filter.test.clean", script.path)
        try fixture.run(repo, "config", "filter.test.process", script.path)
        try fixture.run(repo, "config", "filter.test.required", "true")
        try fixture.write("before\nv a l u e\nafter\n", "sample", in: repo)
        let reader = RepositoryInspector(git: GitClient(executable: fixture.git))
        let changes = try await reader.changes(in: repo.path)
        let selected = try #require(changes.first { $0.path.text == "sample" })
        var options = DiffOptions()
        let normal = try await reader.diff(for: selected, in: repo.path, options: options)
        #expect(normal.lines.contains { $0.kind == .context })
        options.context = 0
        let noContext = try await reader.diff(for: selected, in: repo.path, options: options)
        #expect(!noContext.lines.contains { $0.kind == .context })
        options.ignoresWhitespace = true
        #expect(try await reader.diff(for: selected, in: repo.path, options: options).text.isEmpty)
        #expect(try await reader.changes(in: repo.path) == changes)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func readsEmptyDetachedRootMergeAndShallowHistory() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("history", initialCommit: false)
        let client = GitClient(executable: fixture.git)
        let inspector = RepositoryInspector(git: client)
        func sample(_ directory: URL) async -> Repository {
            await client.check(Repository(path: directory.path), fetch: false, force: false)
        }
        let unborn = await sample(repo)
        #expect(try await inspector.commits(in: repo.path, range: InspectionRange(.history, repository: unborn)).commits.isEmpty)
        try fixture.write("root contents\n", "root", in: repo)
        try fixture.run(repo, "add", "root")
        try fixture.run(repo, "commit", "-m", "Création 🎷", "-m", "First body line\nSecond body line")
        let first = await sample(repo)
        let root = try #require(first.tree?.head)
        try fixture.run(repo, "tag", "start")
        try fixture.run(repo, "switch", "-c", "topic")
        try fixture.commit("topic-file", in: repo)
        try fixture.run(repo, "switch", "trunk")
        try fixture.commit("trunk-file", in: repo)
        try fixture.run(repo, "merge", "--no-ff", "-m", "Merge topic", "topic")
        try fixture.run(repo, "switch", "--detach")
        let detached = await sample(repo)
        #expect(detached.tree?.branch == nil)
        let page = try await inspector.commits(in: repo.path, range: InspectionRange(.history, repository: detached))
        #expect(page.commits.count == 4)
        #expect(page.commits.first?.subject == "Merge topic")
        #expect(page.commits.first?.author == "Test")
        #expect(page.commits.last?.decorations.contains("tag: start") == true)
        let info = try await inspector.commit(root, in: repo.path)
        #expect(info.message == "Création 🎷\n\nFirst body line\nSecond body line\n")
        #expect(info.parents.isEmpty)
        #expect(info.author == "Test <test@example.invalid>")
        #expect(info.files.map(\.path.text) == ["root"])
        #expect(try await inspector.diff(forCommit: root, firstParent: nil, in: repo.path,
                                        options: DiffOptions()).text.contains("+root contents"))
        let merge = try #require(page.commits.first)
        let merged = try await inspector.commit(merge.id, in: repo.path)
        #expect(merged.parents.count == 2)
        #expect(merged.files.map(\.path.text) == ["topic-file"])
        #expect(try await inspector.diff(forCommit: merge.id, firstParent: merged.parents.first, in: repo.path,
                                        options: DiffOptions()).text.contains("+topic-file"))

        let shallow = fixture.root.appendingPathComponent("shallow")
        try fixture.run(fixture.root, "clone", "--depth=1", "--branch=trunk", repo.absoluteString, shallow.path)
        #expect(try await inspector.details(in: shallow.path).isShallow)
        let boundary = try await inspector.commit(merge.id, in: shallow.path)
        #expect(boundary.parents == merged.parents && boundary.missingParent)
        #expect(boundary.files.isEmpty)
        let shallowSample = await sample(shallow)
        #expect(try await inspector.commits(in: shallow.path, range: InspectionRange(.history, repository: shallowSample)).commits.count == 1)
    }

    @Test func paginatesFromAnImmutableHead() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("pagination")
        try await appendCommits(108, to: repo, git: fixture.git)
        let client = GitClient(executable: fixture.git)
        let reader = RepositoryInspector(git: client)
        let sample = await client.check(Repository(path: repo.path), fetch: false, force: false)
        let range = InspectionRange(.history, repository: sample)
        let first = try await reader.commits(in: repo.path, range: range)
        try fixture.commit("new-head", in: repo)
        let second = try await reader.commits(in: repo.path, range: range, offset: 50)
        let last = try await reader.commits(in: repo.path, range: range, offset: 100)
        #expect(first.commits.count == 50 && first.hasMore)
        #expect(second.commits.count == 50 && second.hasMore)
        #expect(last.commits.count == 9 && !last.hasMore)
        #expect(Set((first.commits + second.commits + last.commits).map(\.id)).count == 109)
        #expect(first.commits.first?.id == sample.tree?.head)
    }

    @Test func comparesTheSameCommitsAsMonitoringAfterExternalPushAndPull() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("comparison")
        let bare = fixture.root.appendingPathComponent("comparison.git")
        try fixture.run(fixture.root, "init", "--bare", "--initial-branch=release", bare.path)
        try fixture.run(repo, "remote", "add", "unrelated", "https://user:secret@github.com/org/repo.git?token=hidden#key")
        try fixture.run(repo, "remote", "add", "team", bare.path)
        try fixture.run(repo, "push", "-u", "team", "trunk:release")
        let peer = fixture.root.appendingPathComponent("peer")
        try fixture.run(fixture.root, "clone", bare.path, peer.path)
        let client = GitClient(executable: fixture.git)
        let reader = RepositoryInspector(git: client)
        var sample = await client.check(Repository(path: repo.path), fetch: true, force: false)
        func page(_ kind: InspectionRange.Kind, _ status: Repository) async throws -> [String] {
            let range = InspectionRange(kind, repository: status)
            let list = try await reader.commits(in: repo.path, range: range)
            #expect(list.commits.count == range.count)
            return list.commits.map(\.subject)
        }
        #expect(try await page(.incoming, sample).isEmpty)
        #expect(sample.remote.upstream?.label == "team/release")
        try fixture.commit("outgoing 1", in: repo)
        try fixture.commit("outgoing 2", in: repo)
        sample = await client.check(sample, fetch: false, force: false)
        #expect(try await page(.outgoing, sample) == ["outgoing 2", "outgoing 1"])
        let fetched = sample.remote.checkedAt
        try fixture.run(repo, "push", "team", "trunk:release")
        sample = await client.check(sample, fetch: false, force: false)
        #expect(try await page(.outgoing, sample).isEmpty)
        #expect(sample.remote.checkedAt == fetched && sample.remote.comparisonIsLocal)
        try fixture.run(peer, "pull", "--ff-only")
        try fixture.commit("incoming", in: peer)
        try fixture.run(peer, "push")
        sample = await client.check(sample, fetch: true, force: false)
        #expect(try await page(.incoming, sample) == ["incoming"])
        #expect(!sample.remote.comparisonIsLocal)
        try fixture.commit("divergent", in: repo)
        sample = await client.check(sample, fetch: false, force: false)
        #expect(try await page(.outgoing, sample) == ["divergent"])
        #expect(try await page(.incoming, sample) == ["incoming"])
        try fixture.run(repo, "reset", "--hard", "HEAD^") // The temporary fixture only.
        try fixture.run(repo, "pull", "--ff-only")
        sample = await client.check(sample, fetch: false, force: false)
        #expect(try await page(.incoming, sample).isEmpty)

        let last = try #require(sample.remote.checkedAt)
        try fixture.commit("still outgoing offline", in: repo)
        try FileManager.default.moveItem(at: bare, to: fixture.root.appendingPathComponent("offline.git"))
        sample = await client.check(sample, fetch: true, force: true)
        #expect(sample.remote.isStale && sample.remote.checkedAt == last)
        #expect(try #require(sample.remote.attemptedAt) >= last)
        #expect(try await page(.outgoing, sample) == ["still outgoing offline"])
        try fixture.run(repo, "branch", "--unset-upstream")
        sample = await client.check(sample, fetch: false, force: false)
        await #expect(throws: InspectionError.self) {
            try await reader.commits(in: repo.path, range: InspectionRange(.incoming, repository: sample))
        }
    }

    @Test func sanitisesConfiguredRemotesAndPersistsInspectorPreferences() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("remotes")
        try fixture.run(repo, "remote", "add", "origin", "https://user:secret@github.com/org/repo.git?token=hidden#frag")
        try fixture.run(repo, "remote", "set-url", "--push", "origin", "ssh://person:key@github.com/org/push.git")
        let info = try await RepositoryInspector(git: GitClient(executable: fixture.git)).details(in: repo.path)
        let remote = try #require(info.remotes.first)
        #expect(remote.fetch.first?.copyURL == "https://github.com/org/repo.git")
        #expect(remote.fetch.first?.webURL?.absoluteString == "https://github.com/org/repo")
        #expect(remote.push.first?.copyURL == "ssh://github.com/org/push.git")
        try await MainActor.run {
            let suite = "lookout.inspector.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(false, forKey: "includesPreReleases")
            defaults.set(true, forKey: "focusSearch")
            let prefs = Preferences(defaults: defaults)
            #expect(prefs.diffOptions == DiffOptions())
            prefs.diffOptions.context = 10
            prefs.diffOptions.fontSize = 16
            prefs.diffOptions.wraps = true
            prefs.diffOptions.ignoresWhitespace = true
            let relaunched = Preferences(defaults: defaults)
            #expect(relaunched.diffOptions == prefs.diffOptions)
            #expect(!relaunched.includesPreReleases && relaunched.focusSearch)
        }
    }

    @Test func cancellationStopsObsoleteGitAndDoesNotBlockNextRequest() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("cancellation")
        try fixture.write("changed", "initial", in: repo)
        let marker = fixture.root.appendingPathComponent("waiting")
        let wrapper = try fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = diff ]; then
                touch '\(marker.path)'
                sleep 20
            fi
        done
        exec '\(fixture.git)' "$@"
        """)
        let inspector = RepositoryInspector(git: GitClient(executable: wrapper.path))
        let files = try await inspector.changes(in: repo.path)
        let file = try #require(files.first)
        let obsolete = Task { try await inspector.diff(for: file, in: repo.path, options: DiffOptions()) }
        defer { obsolete.cancel() }
        for _ in 0..<150 {
            if FileManager.default.fileExists(atPath: marker.path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: marker.path))
        let start = ContinuousClock.now
        obsolete.cancel()
        await #expect(throws: CancellationError.self) { try await obsolete.value }
        #expect(start.duration(to: .now) < .seconds(2))
        #expect(try await inspector.changes(in: repo.path) == files)
    }

    @MainActor
    @Test func backgroundMonitoringContinuesDuringABlockedDiff() async throws {
        let fixture = try Fixture()
        let repo = try fixture.repository("monitoring")
        let suite = "lookout.inspection.monitor.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.add([fixture.root])
        let marker = fixture.root.appendingPathComponent("diff-active")
        let wrapper = try fixture.script("""
        for argument in "$@"; do
            if [ "$argument" = diff ]; then
                touch '\(marker.path)'
                sleep 20
            fi
        done
        exec '\(fixture.git)' "$@"
        """)
        let git = GitClient(executable: wrapper.path)
        // Native event delivery has its own tests. Drive the monitor directly here to isolate the blocked diff.
        let watcher = TestWatcher()
        let monitor = Monitor(preferences: preferences, checker: git, watcher: watcher)
        let changedPath = RepositoryDiscovery.canonicalPath(repo.appendingPathComponent("initial"))
        let reader = RepositoryInspector(git: git)
        monitor.start()
        defer { monitor.willSleep() }
        try await eventually { monitor.repositories.first?.tree != nil }
        try fixture.write("updated", "initial", in: repo)
        watcher.send([FilesystemEvent(path: changedPath)])
        try await eventually { monitor.summary.attention == 1 }
        let files = try await reader.changes(in: repo.path)
        let file = try #require(files.first)
        let diff = Task { try await reader.diff(for: file, in: repo.path, options: DiffOptions()) }
        defer { diff.cancel() }
        try await eventually { FileManager.default.fileExists(atPath: marker.path) }
        try fixture.write("initial", "initial", in: repo)
        watcher.send([FilesystemEvent(path: changedPath)])
        try await eventually { monitor.summary.attention == 0 }
        diff.cancel()
        await #expect(throws: CancellationError.self) { try await diff.value }
    }

    @MainActor private func eventually(line: Int = #line, _ matches: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(12)
        while !matches(), .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(matches(), "Timed out waiting for the condition at line \(line).")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_BENCHMARK"] == "1"))
    func benchmarkInspectorLoads() async throws {
        for isLarge in [false, true] {
            let fixture = try Fixture()
            let repo = try fixture.repository("inspection")
            if isLarge { try await appendCommits(3_000, to: repo, git: fixture.git) }
            for index in 0..<(isLarge ? 1_200 : 4) {
                try fixture.write("fixture", "new-file-\(index)", in: repo)
            }
            let lineCount = isLarge ? 60_000 : 20
            try fixture.write(String(repeating: "modified line\n", count: lineCount), "initial", in: repo)
            let client = GitClient(executable: fixture.git)
            let inspector = RepositoryInspector(git: client)
            let status = await client.check(Repository(path: repo.path), fetch: false, force: false)
            let start = ProcessInfo.processInfo.systemUptime
            let files = try await inspector.changes(in: repo.path)
            let listed = ProcessInfo.processInfo.systemUptime
            let page = try await inspector.commits(in: repo.path, range: InspectionRange(.history, repository: status))
            let paged = ProcessInfo.processInfo.systemUptime
            let selected = try #require(files.first { $0.path.text == "initial" })
            let diff = try await inspector.diff(for: selected, in: repo.path, options: DiffOptions())
            let finished = ProcessInfo.processInfo.systemUptime
            #expect(page.hasMore == isLarge)
            #expect(diff.isTruncated == isLarge)
            print(String(format: "INSPECT changes=%d firstPage=%d renderedLines=%d changesMs=%.1f pageMs=%.1f diffMs=%.1f",
                         files.count, page.commits.count, diff.lines.count,
                         1_000 * (listed - start), 1_000 * (paged - listed), 1_000 * (finished - paged)))
        }
    }

    private func appendCommits(_ count: Int, to repo: URL, git: String) async throws {
        // Commit objects share one tree. Update only this disposable fixture branch afterwards.
        let fixtureInput = repo.appendingPathComponent(".git/inspector-commits")
        var records = ""
        for number in 1...count {
            let subject = "Commit \(number)"
            records += "commit refs/heads/trunk\ncommitter Test <test@example.invalid> \(1_700_000_000 + number) +0000\n"
            records += "data \(subject.utf8.count)\n\(subject)\n"
            if number == 1 { records += "from refs/heads/trunk^0\n" }
            records += "\n"
        }
        try records.write(to: fixtureInput, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = ["-C", repo.path, "fast-import", "--quiet"]
        process.standardInput = try FileHandle(forReadingFrom: fixtureInput)
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }
}
