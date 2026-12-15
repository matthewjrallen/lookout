import CryptoKit
import Darwin
import Foundation

public struct CommitDraft: Codable, Equatable, Sendable {
    public var summary = ""
    public var details = ""

    public init() {}

    public init(message: String) {
        let lines = message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        summary = lines.first.map(String.init) ?? ""
        details = lines.dropFirst().first.map(String.init) ?? ""
        if details.hasPrefix("\n") { details.removeFirst() }
    }

    public var isValid: Bool {
        !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !summary.contains("\n") && !summary.contains("\0") && !details.contains("\0")
    }

    public var message: String {
        let text = summary + (details.isEmpty ? "" : "\n\n" + details)
        return text.hasSuffix("\n") ? text : text + "\n"
    }
}

public struct WorkingTreeProblem: LocalizedError, Sendable {
    public let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

public struct WorkingTreePlan: Identifiable, Sendable {
    public let id = UUID()
    public let action: GitAction
    public let files: [InspectedFile]
    public let draft: CommitDraft?
    public let author: String?
    public let signing: Bool?
    public let statistics: DiffStatistics?
    public let outgoing: [InspectedCommit]
    public let pushTarget: GitOperationTarget?
    public let needsPublication: Bool
    public var branch: String { target.branch ?? "Detached HEAD" }

    let target: GitOperationTarget
    let configuration: String?
    let staged: String?
    let pushes: Bool
}

public struct DiffStatistics: Equatable, Sendable {
    public let additions: Int
    public let deletions: Int
}

extension InspectedFile {
    public var mayContainSecrets: Bool {
        guard section == .untracked else { return false }
        let name = path.name.lowercased()
        return name == ".env" || name.hasPrefix(".env.") ||
            ["id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", ".netrc", ".npmrc", ".pypirc",
             "credentials", "credentials.json", "service-account.json", "secrets.json",
             "secrets.yml", "secrets.yaml", "kubeconfig"].contains(name) ||
            [".pem", ".key", ".p12", ".pfx", ".p8", ".keychain"].contains(where: { name.hasSuffix($0) })
    }
}

extension GitOperationService {
    private struct FileStatus: Hashable {
        let id: InspectedFile.ID
        let original: InspectionPath?
        let code: String
        let submodule: Bool
        let link: Bool

        init(_ file: InspectedFile) {
            id = file.id
            original = file.original
            code = file.code
            submodule = file.submodule
            link = file.symbolicLink
        }
    }

    private static let reviewLimit = 8 * 1024 * 1024
    private static let rawDiff = ["--raw", "--no-abbrev", "-z", "--no-renames", "--no-ext-diff",
                                  "--no-textconv", "--ignore-submodules=none", "-O/dev/null"]

    public func prepareIndexChange(_ repository: Repository, action: GitAction, files selected: [InspectedFile])
        async throws -> WorkingTreePlan {
        let stages = [.stageFile, .stageSelected, .stageAll].contains(action)
        guard stages || [.unstageFile, .unstageSelected, .unstageAll].contains(action) else {
            throw WorkingTreeProblem("Choose a stage or unstage action.")
        }
        let (target, files) = try await workingTree(repository)
        let applicable = files.filter { stages ? [.unstaged, .untracked].contains($0.section) : $0.section == .staged }
        let approved = Set(selected.map(\.id))
        let chosen = applicable.filter { approved.contains($0.id) }
        guard !chosen.isEmpty, Set(chosen.map(\.id)) == approved,
              Set(chosen.map(FileStatus.init)) == Set(selected.map(FileStatus.init)) else {
            throw WorkingTreeProblem("The selected changes are no longer current. Review the updated files.")
        }
        return WorkingTreePlan(action: action, files: chosen, draft: nil, author: nil, signing: nil,
                               statistics: nil, outgoing: [], pushTarget: nil, needsPublication: false,
                               target: target, configuration: nil, staged: nil, pushes: false)
    }

    public func prepareCommit(_ repository: Repository, draft: CommitDraft, pushing: Bool) async throws -> WorkingTreePlan {
        guard draft.isValid else { throw WorkingTreeProblem("Enter a commit summary.") }
        let (target, files) = try await workingTree(repository)
        guard let executable = git.executable, let branch = target.branch else {
            throw WorkingTreeProblem("Check out a branch before creating a commit.")
        }
        let path = repository.path
        let stagedFiles = files.filter { $0.section == .staged }
        let delta = try await stagedDelta(executable, path)
        guard !stagedFiles.isEmpty, !delta.isEmpty else {
            throw WorkingTreeProblem("Stage changes before creating a commit.")
        }
        let metadata = try await commitConfiguration(executable, path)
        let statistics = await stagedStatistics(in: path)
        var pushTarget: GitOperationTarget?
        var outgoing: [InspectedCommit] = []
        var needsPublication = false
        if pushing {
            guard let remotes = await config(executable, path, key: "branch.\(branch).remote"),
                  let merges = await config(executable, path, key: "branch.\(branch).merge") else {
                throw WorkingTreeProblem("Could not verify the configured upstream.")
            }
            needsPublication = remotes.isEmpty && merges.isEmpty
            if !needsPublication {
                let eligibility = await preflight(repository, action: .push, includesProposedCommit: true)
                guard let destination = eligibility.target, destination.head == target.head else {
                    throw WorkingTreeProblem(eligibility.explanation ?? "The push destination changed.")
                }
                pushTarget = destination
                outgoing = try await RepositoryInspector(git: git).commits(in: path,
                    range: InspectionRange(.outgoing, target: destination)).commits
            }
        }
        guard try await stagedDelta(executable, path) == delta else {
            throw WorkingTreeProblem("The staged contents changed while preparing the review.")
        }
        return WorkingTreePlan(action: pushing ? .commitPush : .commit, files: stagedFiles, draft: draft,
            author: metadata.author, signing: metadata.signing, statistics: statistics,
            outgoing: outgoing, pushTarget: pushTarget, needsPublication: needsPublication, target: target,
            configuration: metadata.fingerprint, staged: SHA256.hash(data: delta).description, pushes: pushing)
    }

    func execute(_ plan: WorkingTreePlan, files: [InspectedFile], in repository: Repository,
                 eligible: @Sendable () async -> Bool) async -> GitOperationResult {
        do {
            if let draft = plan.draft {
                return try await createCommit(plan, draft: draft, repository: repository, eligible: eligible)
            }
            return try await updateIndex(plan, files: files, repository: repository, eligible: eligible)
        } catch {
            return .init(state: .failed, message: error.localizedDescription)
        }
    }

    func commitPushMatches(_ fresh: GitOperationTarget, approved: GitOperationTarget, commit: String) -> Bool {
        fresh.head == commit && fresh.identity == approved.identity && fresh.layout == approved.layout &&
        fresh.branch == approved.branch && fresh.remote == approved.remote && fresh.source == approved.source &&
        fresh.endpoint == approved.endpoint && fresh.comparison == approved.comparison
    }

    private func workingTree(_ repository: Repository) async throws -> (GitOperationTarget, [InspectedFile]) {
        let path = repository.path
        guard !repository.isUnavailable, !repository.isPaused, repository.localIssue == nil,
              let executable = git.executable, let layout = await git.resolveLayout(executable, path) else {
            throw WorkingTreeProblem("Working tree status is unavailable.")
        }
        let identity = RepositoryDiscovery.identity(at: path)
        guard repository.identity == nil || repository.identity == identity else {
            throw WorkingTreeProblem("The repository moved or was replaced.")
        }
        if let reason = conflictingState(layout) { throw WorkingTreeProblem(reason) }
        let reference = await git.run(executable, path, ["symbolic-ref", "--quiet", "HEAD"])
        let head = await git.resolveCommit(executable, path, "HEAD")
        let branch = oneLine(reference).flatMap { ref in
            ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : nil
        }
        guard branch != nil || (reference.code == 1 && head != nil) else {
            throw WorkingTreeProblem("Could not verify the checked-out branch.")
        }
        let files = try await RepositoryInspector(git: git).status(path)
        guard !files.contains(where: { $0.section == .conflicted }) else {
            throw WorkingTreeProblem("Resolve the index conflicts in your Git client first.")
        }
        let index = try await indexEntries(executable, path)
        if let reason = conflictingState(layout) { throw WorkingTreeProblem(reason) }
        let target = GitOperationTarget(path: path, name: repository.name, branch: branch, remote: "", destination: "",
            divergence: repository.remote.divergence, freshness: "", hasLocalChanges: !files.isEmpty,
            warnsAboutDefaultBranch: false, layout: layout, identity: identity, head: head, source: nil,
            comparison: nil, statusFingerprint: SHA256.hash(data: index).description,
            endpoint: "", refspecs: [])
        return (target, files)
    }

    private func verify(_ target: GitOperationTarget, current: GitOperationTarget) throws {
        guard current.path == target.path, current.identity == target.identity, current.layout == target.layout,
              current.branch == target.branch, current.head == target.head,
              current.statusFingerprint == target.statusFingerprint else {
            throw WorkingTreeProblem("The branch, HEAD or index changed. Review the current changes and try again.")
        }
    }

    private func updateIndex(_ plan: WorkingTreePlan, files: [InspectedFile], repository: Repository,
                             eligible: @Sendable () async -> Bool) async throws -> GitOperationResult {
        let (current, latest) = try await workingTree(repository)
        try verify(plan.target, current: current)
        let approved = Set(plan.files.map(\.id))
        guard let executable = git.executable, !files.isEmpty,
              files.allSatisfy({ approved.contains($0.id) }),
              Set(files.map(FileStatus.init)).isSubset(of: Set(latest.map(FileStatus.init))), await eligible() else {
            throw WorkingTreeProblem("The approved files are no longer available. Review the current changes.")
        }
        let stages = files[0].section != .staged
        var paths = Set<InspectionPath>()
        for file in files {
            paths.insert(file.path)
            if file.code == "R", let source = file.original { paths.insert(source) }
            if stages {
                try validateStagePath(file.path, in: current.path, allowsDirectory: file.submodule)
                if file.code == "R", let source = file.original {
                    try validateStagePath(source, in: current.path, allowsDirectory: false)
                }
            }
        }
        var input = Data()
        for path in paths.sorted(by: { $0.bytes.lexicographicallyPrecedes($1.bytes) }) {
            input.append(path.bytes)
            input.append(0)
        }
        let index = try ReviewedIndex(directory: current.layout.directory)
        let initial = try await lockedIndexEntries(index, target: current, executable: executable)
        let command: [String]
        if stages { command = ["add", "-A"] }
        else if let head = current.head { command = ["restore", "--staged", "--source=" + head] }
        else { command = ["rm", "--cached", "-f", "--quiet"] }
        let result = await git.run(executable, current.path,
            ["--literal-pathspecs", "-c", "core.fsmonitor=false", "-c", "submodule.recurse=false"] + command +
            ["--pathspec-from-file=-", "--pathspec-file-nul"], outputLimit: 512 * 1024, input: input,
            reviewedIndex: index.path)
        let count = files.count
        guard result.code == 0 else {
            return .init(state: result.code < 0 ? .uncertain : .failed,
                message: "Git could not update the index. Check the refreshed changes before retrying.",
                terminalOutput: Self.operationOutput(result))
        }
        let updated = try await indexEntries(executable, current.path, index: index.path)
        let previousEntries = Self.indexRecords(initial)
        let nextEntries = Self.indexRecords(updated)
        let changed = Set(previousEntries.keys).union(nextEntries.keys).filter { previousEntries[$0] != nextEntries[$0] }
        guard !changed.isEmpty, Set(changed).isSubset(of: Set(paths.map(\.bytes))),
              await matchesBranch(current, executable: executable) else {
            throw WorkingTreeProblem("Git’s index update no longer matches the approved paths. Review the current changes.")
        }
        try index.install()
        return .init(state: .succeeded, message: "\(stages ? "Staged" : "Unstaged") \(count) \(count == 1 ? "file" : "files").")
    }

    private func validateStagePath(_ path: InspectionPath, in root: String, allowsDirectory: Bool) throws {
        // Literal Git pathspecs can still match descendants of a directory. Permit directories only for Git pointers.
        let bytes = Array(root.utf8) + [47] + Array(path.bytes) + [0]
        var info = stat()
        let result = bytes.withUnsafeBytes { lstat($0.baseAddress!.assumingMemoryBound(to: CChar.self), &info) }
        if result != 0, errno == ENOENT || errno == ENOTDIR { return }
        guard result == 0 else { throw WorkingTreeProblem("Could not verify the file type for \(path.text).") }
        let type = info.st_mode & S_IFMT
        guard type == S_IFREG || type == S_IFLNK || (type == S_IFDIR && allowsDirectory) else {
            throw WorkingTreeProblem("The path \(path.text) no longer refers to a supported file.")
        }
    }

    private func indexEntries(_ executable: String, _ path: String, index: String? = nil) async throws -> Data {
        let result = await git.run(executable, path, ["ls-files", "--stage", "-z"],
                                   outputLimit: Self.reviewLimit, reviewedIndex: index)
        guard result.code == 0 else { throw WorkingTreeProblem("Could not verify the index.") }
        return result.output
    }

    private func lockedIndexEntries(_ index: ReviewedIndex, target: GitOperationTarget, executable: String) async throws -> Data {
        let entries = try await indexEntries(executable, target.path, index: index.path)
        guard SHA256.hash(data: entries).description == target.statusFingerprint,
              await matchesBranch(target, executable: executable) else {
            throw WorkingTreeProblem("HEAD or the index changed before Git could lock it. Review the current changes.")
        }
        return entries
    }

    private func matchesBranch(_ target: GitOperationTarget, executable: String) async -> Bool {
        let ref = await git.run(executable, target.path, ["symbolic-ref", "--quiet", "HEAD"])
        let head = await git.resolveCommit(executable, target.path, "HEAD")
        let matches = target.branch.map { oneLine(ref) == "refs/heads/" + $0 } ?? (ref.code == 1)
        return matches && head == target.head && conflictingState(target.layout, ownsIndexLock: true) == nil
    }

    private static func indexRecords(_ data: Data) -> [Data: [Data]] {
        Dictionary(grouping: data.split(separator: 0), by: { record in
            record.firstIndex(of: 9).map { Data(record.suffix(from: record.index(after: $0))) } ?? Data()
        })
    }

    private func stagedDelta(_ executable: String, _ path: String, index: String? = nil) async throws -> Data {
        let result = await git.run(executable, path,
            ["--no-replace-objects", "diff", "--cached", "--ita-invisible-in-index"] + Self.rawDiff,
            outputLimit: Self.reviewLimit, reviewedIndex: index)
        guard result.code == 0 else { throw WorkingTreeProblem("Could not verify the staged tree.") }
        return result.output
    }

    private func commitConfiguration(_ executable: String, _ path: String) async throws
        -> (author: String, signing: Bool, fingerprint: String) {
        let all = await git.run(executable, path, ["config", "--null", "--list"], outputLimit: Self.reviewLimit)
        let ident = await git.run(executable, path, ["var", "GIT_AUTHOR_IDENT"], outputLimit: 16 * 1024)
        let sign = await git.run(executable, path, ["config", "--type=bool", "--get", "commit.gpgsign"])
        guard all.code == 0, let line = oneLine(ident), let end = line.lastIndex(of: ">"),
              sign.code == 1 || (sign.code == 0 && ["true", "false"].contains(oneLine(sign))) else {
            throw WorkingTreeProblem("Could not verify the Git author or signing configuration. Check it in your terminal.")
        }
        let author = String(line[...end])
        var configuration = all.output
        configuration.append(contentsOf: author.utf8)
        return (author, oneLine(sign) == "true", SHA256.hash(data: configuration).description)
    }

    private func createCommit(_ plan: WorkingTreePlan, draft: CommitDraft, repository: Repository,
                              eligible: @Sendable () async -> Bool) async throws -> GitOperationResult {
        guard draft.isValid, let executable = git.executable else { throw WorkingTreeProblem("Commit is unavailable.") }
        let path = repository.path
        let metadata = try await commitConfiguration(executable, path)
        let (current, files) = try await workingTree(repository)
        try verify(plan.target, current: current)
        let index = try ReviewedIndex(directory: current.layout.directory)
        _ = try await lockedIndexEntries(index, target: current, executable: executable)
        let delta = try await stagedDelta(executable, path, index: index.path)
        guard metadata.fingerprint == plan.configuration, SHA256.hash(data: delta).description == plan.staged,
              Set(files.filter { $0.section == .staged }.map(\.id)) == Set(plan.files.map(\.id)),
              await eligible(), await matchesBranch(current, executable: executable) else {
            throw WorkingTreeProblem("The staged contents or commit configuration changed. Review the commit again.")
        }
        let result = await git.run(executable, path, ["-c", "core.fsmonitor=false", "commit",
            "--cleanup=verbatim", "--no-status", "--no-verbose", "--file=-"], outputLimit: 512 * 1024,
            input: Data(draft.message.utf8), reviewedIndex: index.path)
        let output = Self.operationOutput(result)
        do {
            _ = try await indexEntries(executable, path, index: index.path)
            try index.install()
        } catch {
            index.retainForRecovery()
            return .init(state: .uncertain,
                         message: "Could not reconcile the index. Check the branch and the copy retained in the Git directory before retrying.",
                         terminalOutput: output)
        }
        guard let branch = current.branch else { return .init(state: .uncertain, message: "Check the current branch.") }
        let commit = await git.resolveCommit(executable, path, "refs/heads/" + branch)
        guard let commit, commit != current.head else {
            return .init(state: result.code < 0 || result.code == 0 ? .uncertain : .failed,
                         message: result.code > 0 ? "Git rejected the commit. Check the hook, signing or Git output."
                                                 : "Could not confirm a new commit. Check the branch before retrying.",
                         terminalOutput: output)
        }
        let parents = await git.run(executable, path, ["--no-replace-objects", "rev-list", "--parents", "-n", "1", commit])
        let changes = await git.run(executable, path,
            ["--no-replace-objects", "diff-tree", "--root", "--no-commit-id", "-r"] + Self.rawDiff + [commit],
            outputLimit: Self.reviewLimit)
        let expectedParents = commit + (current.head.map { " " + $0 } ?? "")
        let short = oneLine(await git.run(executable, path, ["rev-parse", "--short", commit])) ?? commit
        guard result.code == 0, oneLine(parents) == expectedParents, changes.code == 0 else {
            return .init(state: .uncertain, message: "The branch now points to \(short). Check its history before retrying.",
                         objectID: commit, terminalOutput: output)
        }
        guard changes.output == delta else {
            return .init(state: .partial,
                message: "Created \(short). Its contents differ from the review. A hook or another Git client may have changed the index.",
                objectID: commit, terminalOutput: output)
        }
        return .init(state: .succeeded, message: "Created commit \(short).", objectID: commit, terminalOutput: output,
                     reviewedCommitVerified: true)
    }

    public func stagedStatistics(in path: String) async -> DiffStatistics? {
        guard let executable = git.executable else { return nil }
        let result = await git.run(executable, path, ["diff", "--cached", "--numstat", "-z", "--no-renames",
            "--no-ext-diff", "--no-textconv", "--ignore-submodules=none"], outputLimit: Self.reviewLimit)
        return Self.statistics(result)
    }

    private static func statistics(_ result: CommandResult) -> DiffStatistics? {
        guard result.code == 0 else { return nil }
        var additions = 0
        var deletions = 0
        for record in result.output.split(separator: 0) {
            let fields = record.split(separator: 9, maxSplits: 2)
            guard fields.count == 3 else { return nil }
            additions += Int(String(decoding: fields[0], as: UTF8.self)) ?? 0
            deletions += Int(String(decoding: fields[1], as: UTF8.self)) ?? 0
        }
        return DiffStatistics(additions: additions, deletions: deletions)
    }

    private static func operationOutput(_ result: CommandResult) -> String? {
        let output = String(decoding: result.output.prefix(16 * 1024) + result.error.prefix(32 * 1024), as: UTF8.self)
        let text = output.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) }
        return text.isEmpty ? nil : String(String.UnicodeScalarView(text))
    }
}

public struct CommitSettings: Codable, Equatable, Sendable {
    public var conventional = false
    public var showsCharacterCount = true
    public var remembersDrafts = true
    public var usesRepositoryTemplate = true
    public var showsUntracked = true
    public var confirmsBulkStaging = true
    public var warnsAboutSensitivePaths = true
    public var showsAuthor = true
    public var showsSigning = true
    public var prefersCommitAndPush = false
    public init() {}
}

extension GitOperationService {
    public func commitTemplate(in path: String) async throws -> CommitDraft {
        guard let executable = git.executable else { throw WorkingTreeProblem("Git is unavailable.") }
        let result = await git.run(executable, path, ["config", "--path", "--null", "--get", "commit.template"])
        guard result.code == 0, result.output.last == 0, result.output.count > 1,
              let name = String(data: result.output.dropLast(), encoding: .utf8) else {
            throw WorkingTreeProblem("Git has no readable commit template configured for this repository.")
        }
        let file = name.hasPrefix("/") ? name : path + "/" + name
        return try await Task.detached(priority: .utility) {
            let fd = open(file, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw WorkingTreeProblem("Could not open the configured commit template.") }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                throw WorkingTreeProblem("The commit template must be a regular file.")
            }
            let data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 128 * 1024 + 1) ?? Data()
            guard data.count <= 128 * 1024, !data.contains(0), let text = String(data: data, encoding: .utf8) else {
                throw WorkingTreeProblem("The template must contain UTF-8 text and be at most 128 KiB.")
            }
            return CommitDraft(message: text)
        }.value
    }
}
