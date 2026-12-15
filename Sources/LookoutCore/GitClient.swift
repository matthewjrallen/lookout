import CryptoKit
import Foundation
import os

public protocol RepositoryChecking: Sendable {
    var isGitAvailable: Bool { get }
    func check(_ repository: Repository, fetch: Bool, force: Bool) async -> Repository
    func check(_ repository: Repository, fetch: Bool, force: Bool, batch: RemoteFetchBatch) async -> Repository
}

public extension RepositoryChecking {
    func check(_ repository: Repository, fetch: Bool, force: Bool, batch: RemoteFetchBatch) async -> Repository {
        await check(repository, fetch: fetch, force: force)
    }
}

public actor RemoteFetchBatch {
    private var operations: [String: Task<Result<String, CheckIssue>?, Never>] = [:]
    private var tails: [String: Task<Result<String, CheckIssue>?, Never>] = [:]
    private var cancelled = false

    func commit(for key: String, in directory: String, operation: @escaping @Sendable () async -> Result<String, CheckIssue>?) async
        -> Result<String, CheckIssue>? {
        if let pending = operations[key] { return await pending.value }
        guard !cancelled, !Task.isCancelled else { return nil }
        let predecessor = tails[directory]
        let pending = Task<Result<String, CheckIssue>?, Never> {
            if let predecessor { _ = await predecessor.value }
            guard !Task.isCancelled else { return nil }
            return await operation()
        }
        operations[key] = pending
        tails[directory] = pending
        return await pending.value
    }

    func cancel() {
        cancelled = true
        for operation in operations.values { operation.cancel() }
    }
}

protocol IndependentRemoteChecking: RepositoryChecking {
    func observeRemote(_ repository: Repository, force: Bool, batch: RemoteFetchBatch) async -> RemoteObservation?
    func applyRemote(_ observation: RemoteObservation, to repository: Repository) async -> RemoteStatus?
}

struct RemoteObservation: Sendable {
    let upstream: Upstream
    let trackingAtStart: String?
    let checkedAt: Date
    let result: Result<String, CheckIssue>
}

public struct GitClient: IndependentRemoteChecking {
    let executable: String?
    private let localTimeout: TimeInterval
    private let remoteTimeout: TimeInterval
    let operationLocks = GitOperationLocks()
    private let networkSlots = GitProcessSlots()

    public init(executable: String? = nil, localTimeout: TimeInterval = 15, remoteTimeout: TimeInterval = 45) {
        self.executable = executable ?? Self.installedGit()
        self.localTimeout = localTimeout
        self.remoteTimeout = remoteTimeout
    }

    public var isGitAvailable: Bool { executable != nil }

    public func check(_ repository: Repository, fetch: Bool, force: Bool) async -> Repository {
        let batch = RemoteFetchBatch()
        return await withTaskCancellationHandler {
            await check(repository, fetch: fetch, force: force, batch: batch)
        } onCancel: {
            Task { await batch.cancel() }
        }
    }

    public func check(_ repository: Repository, fetch: Bool, force: Bool, batch: RemoteFetchBatch) async -> Repository {
        var result = repository
        guard let executable else {
            result.localIssue = .gitUnavailable
            return result
        }
        guard FileManager.default.fileExists(atPath: repository.path + "/.git") else {
            result.localIssue = .folderUnavailable
            return result
        }

        let status = await run(executable, repository.path, [
            "-c", "core.fsmonitor=false", "status", "--porcelain=v2", "--branch", "--show-stash", "--no-ahead-behind",
            "-z", "--untracked-files=all", "--ignore-submodules=dirty"
        ])
        guard status.code == 0 else {
            result.localIssue = status.expired ? .timedOut : .localFailure
            return result
        }

        if result.layout == nil {
            result.layout = await resolveLayout(executable, repository.path)
            guard result.layout != nil else {
                result.localIssue = .localFailure
                return result
            }
        }

        var tree = Porcelain.parse(status.output)
        if let layout = result.layout { tree.operationWarning = GitOperationService(git: self).conflictingState(layout) }
        result.tree = tree
        result.hasMatchingRemoteBranch = nil
        result.localCheckedAt = Date()
        result.localIssue = nil
        let path = result.path
        let config = await run(executable, path, [
            "config", "--null", "--get-regexp", #"^(branch\..*\.(remote|merge)|remote\..*\.url)$"#
        ])
        let settings = config.output.split(separator: 0).compactMap { item -> (key: String, value: String)? in
            guard let separator = item.firstIndex(of: 10) else { return nil }
            return (String(decoding: item[..<separator], as: UTF8.self),
                    String(decoding: item[item.index(after: separator)...], as: UTF8.self))
        }
        if [0, 1].contains(config.code) {
            var links: [String: RemoteLink] = [:]
            for (key, location) in settings where key.hasPrefix("remote.") && key.hasSuffix(".url") {
                let name = String(key.dropFirst(7).dropLast(4))
                if links[name] == nil { links[name] = RemoteLink(name: name, location: location) }
            }
            result.developmentRemotes = links.values.sorted { $0.name < $1.name }
        }
        let fingerprint = SHA256.hash(data: status.output).description
        result.localStatusFingerprint = fingerprint
        if repository.tree != nil, let previous = repository.localStatusFingerprint, previous != fingerprint {
            result.lastActivity = result.localCheckedAt
            if repository.tree?.branch == tree.branch, !tree.isClean || repository.tree?.isClean == false {
                result.lastModification = result.localCheckedAt
            }
        } else if repository.tree == nil, !tree.isClean {
            result.lastActivity = result.localCheckedAt
            result.lastModification = result.localCheckedAt
        }
        if repository.tree?.head != tree.head || (tree.head != nil && result.lastCommit == nil) {
            result.lastCommit = tree.head == nil ? nil : await commitDate(executable, path)
        }
        switch await resolveUpstream(executable, path, tree, settings: settings, config: config) {
        case .failure(let issue):
            if issue == .noUpstream, let branch = tree.branch, let links = result.developmentRemotes, !links.isEmpty {
                let refs = Set(links.map { "refs/remotes/\($0.name)/\(branch)" })
                let tracked = await run(executable, path, ["for-each-ref", "--format=%(refname)", "--"] + refs.sorted())
                if tracked.code == 0 {
                    result.hasMatchingRemoteBranch = tracked.output.split(separator: 10).contains {
                        refs.contains(String(decoding: $0, as: UTF8.self))
                    }
                }
            }
            if issue.isConfiguration {
                result.remote = RemoteStatus(issue: issue)
            } else {
                let sameBranch = repository.tree?.branch == tree.branch
                    && repository.tree?.upstream == tree.upstream
                result.remote = sameBranch ? result.remote : RemoteStatus()
                result.remote.issue = issue
            }
        case .success(let upstream):
            if result.remote.upstream != upstream {
                result.remote = RemoteStatus(upstream: upstream)
            }
            let head = tree.head ?? ""
            let tracking = tree.upstream == nil ? nil : await resolveCommit(
                executable, path, "\(upstream.branch)@{upstream}"
            )
            let previousComparison = result.remote.comparisonCommit
            let trackingChanged = result.remote.trackingCommit != tracking
            if trackingChanged, result.remote.trackingCommit != nil { result.lastActivity = result.localCheckedAt }
            result.remote.trackingCommit = tracking

            // A successful fetch supersedes the tracking snapshot. An unchanged tracking
            // ref on the next poll must not roll that newer observation back.
            if let tracking, trackingChanged || previousComparison == nil {
                result.remote.comparisonCommit = tracking
                result.remote.comparisonIsLocal = true
            } else if trackingChanged, result.remote.comparisonIsLocal {
                result.remote.comparisonCommit = nil
            }
            if upstream.remote == "." {
                result.remote.comparisonCommit = tracking
                result.remote.comparisonIsLocal = tracking != nil
            }
            if let commit = result.remote.comparisonCommit {
                if previousComparison != commit || repository.tree?.head != tree.head || result.remote.divergence == nil {
                    let comparison = await monitoredComparison(executable, path, head, commit)
                    result.remote.divergence = comparison?.divergence
                    result.remote.incomingCommitIDs = comparison?.incoming
                }
            } else {
                result.remote.divergence = nil
                result.remote.incomingCommitIDs = nil
            }
        }
        if fetch, let observation = await observeRemote(result, force: force, batch: batch),
           let remote = await applyRemote(observation, to: result) {
            result.remote = remote
        }
        return result
    }

    func observeRemote(_ repository: Repository, force: Bool, batch: RemoteFetchBatch) async -> RemoteObservation? {
        guard let executable, let upstream = repository.remote.upstream, upstream.remote != ".",
              repository.localIssue == nil,
              force || repository.remote.retryAfter.map({ $0 <= Date() }) != false else { return nil }
        let path = repository.path
        let commonDirectory = repository.layout?.commonDirectory ?? path
        let key = [commonDirectory, upstream.remote, upstream.source, upstream.urlFingerprint ?? ""].joined(separator: "\0")
        let result = await batch.commit(for: key, in: commonDirectory) {
            guard await operationLocks.tryAcquireBackground(commonDirectory) else {
                return nil
            }
            let result = await fetchRemote(executable, path, upstream)
            await operationLocks.release(commonDirectory)
            return result
        }
        guard !Task.isCancelled, let result else { return nil }
        return RemoteObservation(upstream: upstream, trackingAtStart: repository.remote.trackingCommit,
                                 checkedAt: Date(), result: result)
    }

    func applyRemote(_ observation: RemoteObservation, to repository: Repository) async -> RemoteStatus? {
        guard let executable, let tree = repository.tree, let head = tree.head,
              repository.remote.upstream == observation.upstream, repository.localIssue == nil else { return nil }
        var remote = repository.remote
        remote.attemptedAt = observation.checkedAt
        switch observation.result {
        case .success(let commit):
            // A user push or fetch may have updated the ordinary ref during our fetch.
            let tracking = tree.upstream == nil ? nil : await resolveCommit(
                executable, repository.path, "\(observation.upstream.branch)@{upstream}"
            )
            remote.comparisonIsLocal = tracking != nil && tracking != observation.trackingAtStart
            remote.trackingCommit = tracking
            remote.comparisonCommit = remote.comparisonIsLocal ? tracking : commit
            if let reference = remote.comparisonCommit {
                if reference != repository.remote.comparisonCommit || remote.divergence == nil || remote.incomingCommitIDs == nil {
                    let comparison = await monitoredComparison(executable, repository.path, head, reference)
                    remote.divergence = comparison?.divergence
                    remote.incomingCommitIDs = comparison?.incoming
                }
            }
            remote.checkedAt = observation.checkedAt
            remote.issue = remote.divergence == nil ? .upstreamUnavailable : nil
            remote.retryAfter = nil
            remote.failureCount = 0
        case .failure(let issue):
            remote.issue = issue
            remote.failureCount = min(remote.failureCount + 1, 8)
            let base = issue == .authentication ? 1800.0 : 60.0
            let delay = min(3600, base * pow(2, Double(remote.failureCount - 1)))
            remote.retryAfter = observation.checkedAt.addingTimeInterval(delay)
        }
        return remote
    }

    func resolveLayout(_ executable: String, _ path: String) async -> GitLayout? {
        let arguments = ["--show-toplevel", "--absolute-git-dir", "--git-common-dir"]
        let prefix = ["rev-parse", "--path-format=absolute"]
        func canonical(_ bytes: some Collection<UInt8>) -> String {
            RepositoryDiscovery.canonicalPath(URL(fileURLWithPath: String(decoding: bytes, as: UTF8.self)))
        }
        func location(_ argument: String) async -> String? {
            let result = await run(executable, path, prefix + [argument])
            guard result.code == 0, result.output.last == 10, result.output.count > 1 else { return nil }
            return canonical(result.output.dropLast())
        }
        let all = await run(executable, path, prefix + arguments)
        guard all.code == 0 else { return nil }
        let lines = all.output.dropLast().split(separator: 10, omittingEmptySubsequences: false)
        let root: String, directory: String, common: String
        if lines.count == 3 {
            (root, directory, common) = (canonical(lines[0]), canonical(lines[1]), canonical(lines[2]))
        } else {
            // A valid path can contain a newline. Read each location separately in that case.
            guard let top = await location(arguments[0]), let metadata = await location(arguments[1]),
                  let shared = await location(arguments[2]) else { return nil }
            (root, directory, common) = (top, metadata, shared)
        }
        guard root == RepositoryDiscovery.canonicalPath(URL(fileURLWithPath: path)) else { return nil }
        let kind: GitLayout.Kind
        if directory != common {
            kind = .worktree
        } else if directory != root + "/.git", await location("--show-superproject-working-tree") != nil {
            kind = .submodule
        } else {
            kind = .repository
        }
        return GitLayout(directory: directory, commonDirectory: common, kind: kind)
    }

    private func commitDate(_ executable: String, _ path: String) async -> Date? {
        let result = await run(executable, path, ["show", "-s", "--format=%ct", "HEAD", "--"])
        guard result.code == 0,
              let seconds = TimeInterval(String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .newlines))
        else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private func resolveUpstream(
        _ executable: String, _ path: String, _ tree: WorkingTree,
        settings: [(key: String, value: String)], config: CommandResult
    ) async -> Result<Upstream, CheckIssue> {
        guard let branch = tree.branch else { return .failure(.detached) }
        guard tree.head != nil else { return .failure(.unborn) }
        guard [0, 1].contains(config.code) else {
            return .failure(config.expired ? .timedOut : .localFailure)
        }
        guard let remote = settings.last(where: { $0.key == "branch.\(branch).remote" })?.value,
              let source = settings.first(where: { $0.key == "branch.\(branch).merge" })?.value,
              source.hasPrefix("refs/") else {
            let remotes = await run(executable, path, ["remote"])
            guard remotes.code == 0 else {
                return .failure(remotes.expired ? .timedOut : .localFailure)
            }
            return .failure(remotes.output.isEmpty ? .noRemote : .noUpstream)
        }

        var fingerprint: String?
        var isFileRemote = false
        if remote != "." {
            let url = await run(executable, path, ["remote", "get-url", "--", remote])
            guard url.code == 0 else { return .failure(url.expired ? .timedOut : .noRemote) }
            var effectiveURL = url.output
            // Plain relative remotes can point somewhere different from another working tree.
            let location = String(decoding: url.output.dropLast(), as: UTF8.self)
            isFileRemote = location.hasPrefix("/") || location.hasPrefix("file://") || !location.contains(":")
            if !location.hasPrefix("/"), !location.contains(":") {
                effectiveURL = Data(RepositoryDiscovery.canonicalPath(URL(
                    fileURLWithPath: location, relativeTo: URL(fileURLWithPath: path, isDirectory: true)
                )).utf8)
            }
            fingerprint = SHA256.hash(data: effectiveURL).description
        }
        let sourceName = source.hasPrefix("refs/heads/") ? String(source.dropFirst(11)) : source
        return .success(Upstream(
            branch: branch, remote: remote, source: source,
            label: tree.upstream ?? (remote == "." ? sourceName : "\(remote)/\(sourceName)"),
            urlFingerprint: fingerprint, isFileRemote: isFileRemote
        ))
    }

    private func fetchRemote(
        _ executable: String, _ path: String, _ upstream: Upstream
    ) async -> Result<String, CheckIssue> {
        let valid = await run(executable, path, ["check-ref-format", upstream.source])
        guard valid.code == 0 else { return .failure(.upstreamUnavailable) }
        let identity = [upstream.remote, upstream.source, upstream.urlFingerprint ?? ""]
        let suffix = SHA256.hash(data: Data(identity.joined(separator: "\0").utf8))
            .map { String(format: "%02x", $0) }.joined()
        let reference = "refs/lookout/\(suffix)"
        let fetched = await run(executable, path, [
            "-c", "credential.interactive=false",
            "-c", "fetch.prune=false",
            "-c", "fetch.pruneTags=false", "-c", "fetch.writeCommitGraph=false",
            "fetch", "--quiet", "--no-tags", "--no-prune", "--no-recurse-submodules",
            "--no-auto-maintenance", "--no-write-fetch-head", "--refmap=",
            "--", upstream.remote, "+\(upstream.source):\(reference)"
        ], network: true, localTransport: upstream.isFileRemote)
        guard fetched.code == 0 else { return .failure(classify(fetched)) }
        guard let commit = await resolveCommit(executable, path, reference) else {
            return .failure(.upstreamUnavailable)
        }
        return .success(commit)
    }

    func resolveCommit(_ executable: String, _ path: String, _ reference: String) async -> String? {
        let result = await run(executable, path, ["rev-parse", "--verify", "--quiet", "--end-of-options", "\(reference)^{commit}"])
        guard result.code == 0 else { return nil }
        return String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    func compare(_ executable: String, _ path: String, _ head: String, _ commit: String) async -> Divergence? {
        let result = await run(executable, path, ["rev-list", "--left-right", "--count", "\(head)...\(commit)", "--"])
        let counts = String(decoding: result.output, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard result.code == 0, counts.count == 2,
              let ahead = Int(counts[0]), let behind = Int(counts[1])
        else { return nil }
        return Divergence(ahead: ahead, behind: behind)
    }

    func monitoredComparison(_ executable: String, _ path: String, _ head: String, _ commit: String)
        async -> (divergence: Divergence, incoming: [String])? {
        // Stream the existing comparison. Keep exact counts and a bounded sample of incoming object IDs.
        let comparison = OSAllocatedUnfairLock(initialState: ComparisonOutput())
        let result = await run(executable, path, ["rev-list", "--left-right", "\(head)...\(commit)", "--"]) { bytes in
            comparison.withLock { $0.consume(bytes) }
        }
        guard result.code == 0 else { return nil }
        return comparison.withLock { result in
            guard result.line.isEmpty else { return nil }
            return (Divergence(ahead: result.ahead, behind: result.behind), result.incoming)
        }
    }

    func classify(_ result: CommandResult) -> CheckIssue {
        if result.expired { return .timedOut }
        let message = String(decoding: result.error, as: UTF8.self).lowercased()
        if ["authentication failed", "permission denied", "could not read username",
            "could not read password", "terminal prompts disabled", "access denied", "returned error: 401",
            "returned error: 403"].contains(where: message.contains) {
            return .authentication
        }
        if message.contains("couldn't find remote ref") { return .upstreamMissing }
        if ["could not resolve", "name or service not known", "temporary failure in name resolution"].contains(where: message.contains) {
            return .dns
        }
        if ["host key verification failed", "remote host identification has changed", "ssh:", "kex_exchange_identification"]
            .contains(where: message.contains) { return .ssh }
        if ["failed to connect", "network is unreachable", "connection refused", "connection reset", "couldn't connect"]
            .contains(where: message.contains) { return .network }
        return .remoteUnavailable
    }

    func inspect(
        _ path: String, _ arguments: [String], paths: [Data] = [], limit: Int
    ) async throws -> CommandResult {
        guard let executable else { throw CheckIssue.gitUnavailable }
        guard FileManager.default.fileExists(atPath: path + "/.git") else { throw CheckIssue.folderUnavailable }
        return await run(executable, path, ["--literal-pathspecs", "-c", "core.fsmonitor=false"] + arguments,
                         inspection: true, literalPaths: paths, outputLimit: limit)
    }

    func run(
        _ executable: String, _ path: String, _ arguments: [String], network: Bool = false, localTransport: Bool = false,
        inspection: Bool = false, literalPaths: [Data] = [], outputLimit: Int = 64 * 1024 * 1024,
        consumeOutput: (@Sendable (ArraySlice<UInt8>) -> Void)? = nil, input: Data? = nil, reviewedIndex: String? = nil
    ) async -> CommandResult {
        guard !Task.isCancelled else { return CommandResult(code: -1, output: Data(), error: Data(), expired: false) }
        var environment = ProcessInfo.processInfo.environment
        for key in environment.keys where key == "GIT_DIR" || key == "GIT_WORK_TREE"
            || key == "GIT_COMMON_DIR" || key == "GIT_INDEX_FILE" || key == "GIT_NAMESPACE"
            || key == "GIT_CONFIG_PARAMETERS" || key == "GIT_CONFIG_COUNT" || key.hasPrefix("GIT_TRACE") {
            environment.removeValue(forKey: key)
        }
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        environment["LC_ALL"] = "C"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_ASKPASS"] = "/usr/bin/false"
        environment["SSH_ASKPASS"] = "/usr/bin/false"
        environment["SSH_ASKPASS_REQUIRE"] = "force"
        environment["GCM_INTERACTIVE"] = "Never"
        environment["GIT_NO_LAZY_FETCH"] = "1"
        environment["GIT_PROTOCOL_FROM_USER"] = localTransport ? "1" : "0"
        if inspection { environment["GIT_ALLOW_PROTOCOL"] = "" }
        if let reviewedIndex { environment["GIT_INDEX_FILE"] = reviewedIndex }
        if network, environment["GIT_SSH_COMMAND"] == nil, environment["GIT_SSH"] == nil {
            let command = await ProcessRunner.run(executable,
                ["-C", path, "config", "--get", "core.sshCommand"],
                environment: environment, timeout: localTimeout)
            if command.code == 1 { environment["GIT_SSH_COMMAND"] = "/usr/bin/ssh -o BatchMode=yes" }
        }
        if network {
            do { try await networkSlots.acquire() }
            catch { return CommandResult(code: -1, output: Data(), error: Data(), expired: false) }
        }
        let result = await ProcessRunner.run(
            executable, ["--no-optional-locks", "--no-pager", "-C", path] + arguments,
            environment: environment, timeout: network ? remoteTimeout : localTimeout,
            literalPaths: literalPaths, outputLimit: outputLimit, consumeOutput: consumeOutput, input: input
        )
        if network { await networkSlots.release() }
        return result
    }

    private static func installedGit() -> String? {
        let search = ["/opt/homebrew/bin", "/usr/local/bin"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["/Library/Developer/CommandLineTools/usr/bin", "/Applications/Xcode.app/Contents/Developer/usr/bin",
               "/var/db/xcode_select_link/usr/bin"]
        // /usr/bin/git can request installation of Apple's tools when launched from the background.
        return search.filter { $0 != "/usr/bin" && $0.hasPrefix("/") }.map { $0 + "/git" }
            .first(where: FileManager.default.isExecutableFile(atPath:))
    }
}


private struct ComparisonOutput: Sendable {
    var ahead = 0
    var behind = 0
    var incoming: [String] = []
    var line: [UInt8] = []

    mutating func consume(_ bytes: ArraySlice<UInt8>) {
        var start = bytes.startIndex
        while let end = bytes[start...].firstIndex(of: 10) {
            line.append(contentsOf: bytes[start..<end])
            switch line.first {
            case 60: ahead += 1
            case 62:
                behind += 1
                if incoming.count < 128 { incoming.append(String(decoding: line.dropFirst(), as: UTF8.self)) }
            default: break
            }
            line.removeAll(keepingCapacity: true)
            start = bytes.index(after: end)
        }
        line.append(contentsOf: bytes[start...])
    }
}
