import CryptoKit
import Foundation

public protocol RepositoryChecking: Sendable {
    var isGitAvailable: Bool { get }
    func check(_ repository: Repository, fetch: Bool, force: Bool) async -> Repository
}

public struct GitClient: RepositoryChecking {
    private let executable: String?
    private let localTimeout: TimeInterval
    private let remoteTimeout: TimeInterval

    public init(executable: String? = nil, localTimeout: TimeInterval = 15, remoteTimeout: TimeInterval = 45) {
        self.executable = executable ?? Self.installedGit()
        self.localTimeout = localTimeout
        self.remoteTimeout = remoteTimeout
    }

    public var isGitAvailable: Bool { executable != nil }

    public func check(_ repository: Repository, fetch: Bool, force: Bool) async -> Repository {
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
            "-c", "core.fsmonitor=false", "status", "--porcelain=v2", "--branch", "--no-ahead-behind",
            "-z", "--untracked-files=all", "--ignore-submodules=dirty"
        ])
        guard status.code == 0 else {
            result.localIssue = status.expired ? .timedOut : .localFailure
            return result
        }

        let tree = Porcelain.parse(status.output)
        result.tree = tree
        result.localCheckedAt = Date()
        result.localIssue = nil
        let path = result.path
        switch await resolveUpstream(executable, path, tree) {
        case .failure(let issue):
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
            result.remote.trackingCommit = tracking

            // A successful fetch supersedes the tracking snapshot. An unchanged tracking
            // ref on the next poll must not roll that newer observation back.
            if let tracking, trackingChanged || previousComparison == nil {
                result.remote.comparisonCommit = tracking
            }
            if upstream.remote != ".", fetch, force || result.remote.retryAfter.map({ $0 <= Date() }) != false {
                let checked = await fetchRemote(executable, path, head, upstream)
                switch checked {
                case .success(let value):
                    result.remote.comparisonCommit = value.commit
                    result.remote.divergence = value.divergence
                    result.remote.checkedAt = Date()
                    result.remote.issue = nil
                    result.remote.retryAfter = nil
                    return result
                case .failure(let issue):
                    result.remote.issue = issue
                    result.remote.retryAfter = issue == .authentication ? Date().addingTimeInterval(1800) : nil
                }
            }

            if upstream.remote == "." { result.remote.comparisonCommit = tracking }
            if let commit = result.remote.comparisonCommit {
                if previousComparison != commit || repository.tree?.head != tree.head || result.remote.divergence == nil {
                    result.remote.divergence = await compare(executable, path, head, commit)
                }
            } else {
                result.remote.divergence = nil
            }
        }
        return result
    }

    private func resolveUpstream(
        _ executable: String, _ path: String, _ tree: WorkingTree
    ) async -> Result<Upstream, CheckIssue> {
        guard let branch = tree.branch else { return .failure(.detached) }
        guard tree.head != nil else { return .failure(.unborn) }

        let config = await run(executable, path, [
            "config", "--null", "--get-regexp", "^branch\\..*\\.(remote|merge)$"
        ])
        guard [0, 1].contains(config.code) else {
            return .failure(config.expired ? .timedOut : .localFailure)
        }
        var remote: String?
        var source: String?
        for item in config.output.split(separator: 0) {
            let fields = String(decoding: item, as: UTF8.self).split(separator: "\n", maxSplits: 1)
            guard fields.count == 2 else { continue }
            if fields[0] == "branch.\(branch).remote" { remote = String(fields[1]) }
            if fields[0] == "branch.\(branch).merge", source == nil { source = String(fields[1]) }
        }
        guard let remote, let source, source.hasPrefix("refs/") else {
            let remotes = await run(executable, path, ["remote"])
            guard remotes.code == 0 else {
                return .failure(remotes.expired ? .timedOut : .localFailure)
            }
            return .failure(remotes.output.isEmpty ? .noRemote : .noUpstream)
        }

        var fingerprint: String?
        if remote != "." {
            let url = await run(executable, path, ["remote", "get-url", "--", remote])
            guard url.code == 0 else { return .failure(url.expired ? .timedOut : .noRemote) }
            fingerprint = SHA256.hash(data: url.output).description
        }
        let sourceName = source.hasPrefix("refs/heads/") ? String(source.dropFirst(11)) : source
        return .success(Upstream(
            branch: branch, remote: remote, source: source,
            label: tree.upstream ?? (remote == "." ? sourceName : "\(remote)/\(sourceName)"),
            urlFingerprint: fingerprint
        ))
    }

    private func fetchRemote(
        _ executable: String, _ path: String, _ head: String, _ upstream: Upstream
    ) async -> Result<(commit: String, divergence: Divergence), CheckIssue> {
        let valid = await run(executable, path, ["check-ref-format", upstream.source])
        guard valid.code == 0 else { return .failure(.upstreamUnavailable) }
        let identity = [upstream.branch, upstream.remote, upstream.source, upstream.urlFingerprint ?? ""]
        let suffix = SHA256.hash(data: Data(identity.joined(separator: "\0").utf8))
            .map { String(format: "%02x", $0) }.joined()
        let reference = "refs/lookout/\(suffix)"
        let fetched = await run(executable, path, [
            "-c", "credential.interactive=false", "-c", "protocol.file.allow=always",
            "-c", "fetch.prune=false",
            "-c", "fetch.pruneTags=false", "-c", "fetch.writeCommitGraph=false",
            "fetch", "--quiet", "--no-tags", "--no-prune", "--no-recurse-submodules",
            "--no-auto-maintenance", "--no-write-fetch-head", "--refmap=",
            "--", upstream.remote, "+\(upstream.source):\(reference)"
        ], network: true)
        guard fetched.code == 0 else { return .failure(classify(fetched)) }
        guard let commit = await resolveCommit(executable, path, reference),
              let divergence = await compare(executable, path, head, commit) else {
            return .failure(.upstreamUnavailable)
        }
        return .success((commit, divergence))
    }

    private func resolveCommit(_ executable: String, _ path: String, _ reference: String) async -> String? {
        let result = await run(executable, path, ["rev-parse", "--verify", "--quiet", "--end-of-options", "\(reference)^{commit}"])
        guard result.code == 0 else { return nil }
        return String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    private func compare(_ executable: String, _ path: String, _ head: String, _ commit: String) async -> Divergence? {
        let result = await run(executable, path, ["rev-list", "--left-right", "--count", "\(head)...\(commit)", "--"])
        let counts = String(decoding: result.output, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard result.code == 0, counts.count == 2,
              let ahead = Int(counts[0]), let behind = Int(counts[1])
        else { return nil }
        return Divergence(ahead: ahead, behind: behind)
    }

    private func classify(_ result: CommandResult) -> CheckIssue {
        if result.expired { return .timedOut }
        let message = String(decoding: result.error, as: UTF8.self).lowercased()
        if ["authentication failed", "permission denied", "could not read username",
            "could not read password", "terminal prompts disabled", "access denied", "returned error: 401",
            "returned error: 403"].contains(where: message.contains) {
            return .authentication
        }
        if message.contains("couldn't find remote ref") { return .upstreamUnavailable }
        return .remoteUnavailable
    }

    private func run(
        _ executable: String, _ path: String, _ arguments: [String], network: Bool = false
    ) async -> CommandResult {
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
        environment["GIT_PROTOCOL_FROM_USER"] = "0"
        if network, environment["GIT_SSH_COMMAND"] == nil, environment["GIT_SSH"] == nil {
            let command = await ProcessRunner.run(executable,
                ["-C", path, "config", "--get", "core.sshCommand"],
                environment: environment, timeout: localTimeout)
            if command.code == 1 { environment["GIT_SSH_COMMAND"] = "/usr/bin/ssh -o BatchMode=yes" }
        }
        return await ProcessRunner.run(
            executable, ["--no-optional-locks", "--no-pager", "-C", path] + arguments,
            environment: environment, timeout: network ? remoteTimeout : localTimeout
        )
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
