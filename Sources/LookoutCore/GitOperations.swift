import CryptoKit
import Foundation

public enum GitAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case fetch = "Fetch", pull = "Pull", push = "Push"
    case switchBranch = "Switch Branch", create = "Create Branch", createSwitch = "Create and Switch Branch"
    case track = "Track Remote Branch", publish = "Publish Branch", deleteBranch = "Delete Merged Branch"
    case stash = "Create Stash", apply = "Apply Stash", drop = "Delete Stash", stashSwitch = "Stash and Switch"

    case stageFile = "Stage File", stageSelected = "Stage Selected", stageAll = "Stage All"
    case unstageFile = "Unstage File", unstageSelected = "Unstage Selected", unstageAll = "Unstage All"
    case commit = "Create Commit", commitPush = "Commit & Push"

    public static let quick: [Self] = [.fetch, .pull, .push]

    public var id: Self { self }
    public var symbol: String {
        switch self {
        case .stageFile, .stageSelected, .stageAll: "plus.circle"
        case .unstageFile, .unstageSelected, .unstageAll: "minus.circle"
        case .commit, .commitPush: "checkmark.circle"
        case .fetch: "arrow.clockwise"
        case .pull: "arrow.down.circle"
        case .push, .publish: "arrow.up.circle"
        case .deleteBranch, .drop: "trash"
        case .stash, .stashSwitch: "archivebox"
        case .apply: "tray.and.arrow.down"
        case .create, .createSwitch: "plus.circle"
        case .switchBranch, .track: "arrow.triangle.branch"
        }
    }
}

public enum GitOperationState: String, CaseIterable, Codable, Identifiable, Sendable {
    case queued = "Queued", running = "Running", succeeded = "Succeeded", failed = "Failed"
    case partial = "Partial success", skipped = "Skipped", cancelled = "Cancelled", uncertain = "Uncertain"

    public var id: Self { self }
    public var isFinished: Bool { self != .queued && self != .running }
}

public struct GitOperationTarget: Identifiable, Equatable, Sendable {
    public let path: String
    public let name: String
    public let branch: String?
    public let remote: String
    public let destination: String
    public var destinationBranch: String? { source.map { String($0.dropFirst("refs/heads/".count)) } }
    public let divergence: Divergence?
    public let freshness: String
    public let hasLocalChanges: Bool
    public let warnsAboutDefaultBranch: Bool

    public var id: String { path }

    let layout: GitLayout
    let identity: String?
    let head: String?
    let source: String?
    let comparison: String?
    let statusFingerprint: String
    let endpoint: String
    let refspecs: [String]

    var fetchKey: [String] { [layout.commonDirectory, remote, endpoint] + refspecs }

    func matches(_ other: Self, action: GitAction) -> Bool {
        guard path == other.path, layout == other.layout, identity == other.identity, remote == other.remote,
              endpoint == other.endpoint, refspecs == other.refspecs else { return false }
        if action == .fetch { return true }
        return branch == other.branch && head == other.head && source == other.source &&
            comparison == other.comparison && statusFingerprint == other.statusFingerprint &&
            warnsAboutDefaultBranch == other.warnsAboutDefaultBranch
    }
}

public enum GitEligibility: Equatable, Sendable {
    case eligible(GitOperationTarget)
    case chooseRemote([String])
    case skipped(String)

    public var target: GitOperationTarget? {
        if case .eligible(let target) = self { return target }
        return nil
    }

    public var explanation: String? {
        switch self {
        case .eligible: nil
        case .chooseRemote: "Several remotes are configured. Choose a remote for this repository."
        case .skipped(let reason): reason
        }
    }
}

actor GitOperationLocks {
    private var occupied: Set<String> = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    func tryAcquireBackground(_ directory: String) -> Bool {
        occupied.insert(directory).inserted
    }

    func acquire(_ directory: String) async {
        guard !occupied.insert(directory).inserted else { return }
        await withCheckedContinuation { waiting[directory, default: []].append($0) }
    }

    func release(_ directory: String) {
        if let next = waiting[directory]?.first {
            waiting[directory]?.removeFirst()
            if waiting[directory]?.isEmpty == true { waiting.removeValue(forKey: directory) }
            next.resume()
        } else {
            occupied.remove(directory)
        }
    }
}

struct GitOperationResult: Sendable {
    let state: GitOperationState
    let message: String
    var objectID: String?
    var observation: ExplicitRemoteObservation?
    var needsRemoteRefresh = false
    var terminalOutput: String?
    var reviewedCommitVerified = false
}

struct ExplicitRemoteObservation: Sendable {
    let remote: String
    let endpoint: String
    let branches: [String: String]
    var issue: CheckIssue?
    var isFetch = false
    let checkedAt = Date()
}

public struct GitOperationService: Sendable {
    let git: GitClient

    public init(git: GitClient) { self.git = git }

    public func preflight(_ repository: Repository, action: GitAction, bulk: Bool = false,
                          remote selectedRemote: String? = nil, includesProposedCommit: Bool = false) async -> GitEligibility {
        guard GitAction.quick.contains(action) else { return .skipped("Review this action in the branch or stash window.") }
        guard !repository.isPaused else { return .skipped("Monitoring is paused.") }
        guard !repository.isUnavailable, let executable = git.executable else {
            return .skipped(repository.isUnavailable ? "Repository is unavailable." : CheckIssue.gitUnavailable.label)
        }
        let path = repository.path
        guard let layout = await git.resolveLayout(executable, path) else {
            return .skipped("Could not verify the working tree and Git directory.")
        }
        let local = await git.check(repository, fetch: false, force: false)
        guard local.localIssue == nil, let tree = local.tree else {
            return .skipped(local.localIssue?.label ?? "Working tree status is unavailable.")
        }
        let remotes = local.remoteLinks.map(\.name)
        let upstream = local.remote.upstream
        let identity = RepositoryDiscovery.identity(at: path)
        if let expected = repository.identity, identity != expected {
            return .skipped("The repository was replaced or moved.")
        }
        let remote: String
        if action == .fetch {
            if let selectedRemote, remotes.contains(selectedRemote) { remote = selectedRemote }
            else if selectedRemote != nil { return .skipped("The selected remote is no longer configured.") }
            else if let name = upstream?.remote, remotes.contains(name) { remote = name }
            else if remotes.count == 1, let only = remotes.first { remote = only }
            else if remotes.isEmpty { return .skipped("No remote is configured.") }
            else { return .chooseRemote(remotes) }
        } else {
            guard tree.branch != nil else { return .skipped("Detached HEAD.") }
            guard tree.head != nil else { return .skipped("Waiting for the first commit.") }
            guard let upstream, upstream.remote != ".", remotes.contains(upstream.remote),
                  validBranchRef(upstream.source) else {
                return .skipped("A single remote branch must be configured as the upstream.")
            }
            remote = upstream.remote
        }

        guard let location = await location(executable, path, remote: remote, pushing: action == .push) else {
            return .skipped("The remote must resolve to one usable destination.")
        }
        let endpoint = endpointIdentity(location, path: path)
        let source = upstream?.remote == remote && upstream.map({ validBranchRef($0.source) }) == true
            ? upstream?.source : nil
        var refspecs: [String] = []
        var fingerprint = ""
        var hasLocalChanges = !tree.isClean
        var divergence = local.remote.divergence
        var comparison = local.remote.comparisonCommit
        var warns = false
        if action == .fetch {
            guard let safe = await fetchRefspecs(executable, path, remote: remote) else {
                return .skipped("The fetch refspec must map branches to this remote’s tracking refs.")
            }
            refspecs = safe
        } else {
            guard let head = tree.head, let branch = tree.branch, let source else {
                return .skipped("The local branch or upstream could not be verified.")
            }
            let merges = await config(executable, path, key: "branch.\(branch).merge")
            guard merges == [source] else { return .skipped("More than one upstream branch is configured.") }
            if tree.conflicts > 0 { return .skipped("The index has unresolved conflicts.") }
            if let problem = conflictingState(layout) { return .skipped(problem) }
            if !tree.isClean && (action == .pull || bulk) {
                return .skipped("Uncommitted changes are present.")
            }
            if action == .push {
                // The push URL may point to a different server than the fetch URL.
                switch await advertised(executable, path, remote: remote, location: location, source: source) {
                case .success(let advertised):
                    comparison = advertised.commit
                    divergence = await git.compare(executable, path, head, advertised.commit)
                    warns = advertised.isDefault || ["refs/heads/main", "refs/heads/master"].contains(source)
                case .failure(let issue):
                    return .skipped(issue == .authentication
                        ? "Remote authentication failed. Configure Git credentials in your terminal and try again."
                        : issue.label + ".")
                }
            }
            if let problem = conflictingState(layout) { return .skipped(problem) }
            let status = await git.run(executable, path, ["-c", "core.fsmonitor=false", "-c", "core.ignoreStat=false",
                "status", "--porcelain=v2",
                "--branch", "--no-ahead-behind", "-z", "--untracked-files=all", "--ignore-submodules=none"])
            guard status.code == 0 else { return .skipped("Could not verify the working tree and index.") }
            let strict = Porcelain.parse(status.output)
            guard strict.head == head, strict.branch == branch else {
                return .skipped("The checked-out branch or HEAD changed during preflight.")
            }
            guard strict.conflicts == 0 else { return .skipped("The index has unresolved conflicts.") }
            hasLocalChanges = !strict.isClean
            if action == .pull || bulk {
                if hasLocalChanges { return .skipped("Uncommitted changes are present.") }
                let index = await git.run(executable, path, ["-c", "core.fsmonitor=false", "ls-files", "-v", "-z"])
                guard index.code == 0 else { return .skipped("Could not verify every tracked file in the index.") }
                if index.output.split(separator: 0).contains(where: { entry in
                    entry.first.map { $0 == 83 || (97...122).contains($0) } ?? false
                }) {
                    return .skipped("The index skips working-tree checks for some tracked files.")
                }
            }
            // Git changes the branch.ab header when tracking moves, even with --no-ahead-behind.
            // The branch, HEAD and upstream comparison are checked separately.
            let branchHeaders = status.output.split(separator: 0).prefix { $0.first == 35 }
            let offset = branchHeaders.reduce(0) { $0 + $1.count + 1 }
            fingerprint = SHA256.hash(data: status.output.dropFirst(offset)).description

            if action == .pull {
                guard let tracking = await trackingRef(executable, path, branch: branch, remote: remote) else {
                    return .skipped("The upstream must use the remote’s ordinary tracking refs.")
                }
                refspecs = ["+\(source):\(tracking)"]
            }

            guard let counts = divergence, comparison != nil else {
                return .skipped("Remote status is unknown. Fetch the upstream and try again.")
            }
            if counts.isDiverged { return .skipped("The local and upstream branches have diverged.") }
            if action == .pull, counts.behind == 0 { return .skipped("There are no incoming commits.") }
            if action == .push, counts.behind > 0 { return .skipped("The destination has commits missing locally.") }
            if action == .push, counts.ahead == 0, !includesProposedCommit { return .skipped("There are no outgoing commits.") }
        }
        let freshness: String
        if action == .push {
            freshness = "Destination verified during preflight"
        } else if local.remote.isStale {
            freshness = "Stale remote comparison"
        } else if let checked = local.remote.checkedAt {
            freshness = "Remote checked " + checked.formatted(date: .abbreviated, time: .shortened)
        } else {
            freshness = "Local tracking information"
        }
        return .eligible(GitOperationTarget(
            path: path, name: repository.name, branch: tree.branch, remote: remote,
            destination: RemoteLink(name: remote, location: location).copyURL ?? remote,
            divergence: divergence, freshness: freshness, hasLocalChanges: hasLocalChanges,
            warnsAboutDefaultBranch: warns, layout: layout, identity: identity, head: tree.head,
            source: source, comparison: comparison, statusFingerprint: fingerprint,
            endpoint: endpoint, refspecs: refspecs
        ))
    }

    func execute(_ action: GitAction, target: GitOperationTarget, repository: Repository, bulk: Bool,
                 isEligible: @Sendable () async -> Bool) async -> GitOperationResult {
        let eligibility = await preflight(repository, action: action, bulk: bulk, remote: target.remote)
        guard let current = eligibility.target else {
            return .init(state: .skipped, message: eligibility.explanation ?? "Repository is no longer eligible.",
                         needsRemoteRefresh: action == .push)
        }
        guard target.matches(current, action: action) else {
            return .init(state: .skipped,
                         message: "The branch, commits, working tree or destination changed. Review the operation again.",
                         needsRemoteRefresh: action == .push)
        }
        guard let executable = git.executable,
              let location = await location(executable, target.path, remote: target.remote, pushing: action == .push),
              endpointIdentity(location, path: target.path) == target.endpoint, await isEligible() else {
            return .init(state: .skipped, message: "The repository or remote changed after confirmation.")
        }
        let path = target.path
        let isLocal = isFileRemote(location)
        if action == .fetch {
            let fetched = await fetch(executable, path, remote: target.remote, refspecs: target.refspecs,
                                      localTransport: isLocal)
            guard fetched.code == 0 else { return fetchFailure(fetched, target: target) }
            return .init(state: .succeeded, message: "Successfully fetched.",
                         observation: .init(remote: target.remote, endpoint: target.endpoint,
                                            branches: fetchedBranches(in: target.layout), isFetch: true))
        }
        guard let branch = target.branch, let expectedHead = target.head, let source = target.source,
              let comparison = target.comparison else {
            return .init(state: .skipped, message: "Could not verify the exact commits and branch.")
        }

        if action == .push {
            guard await config(executable, path, key: "branch.\(branch).remote")?.last == target.remote,
                  await config(executable, path, key: "branch.\(branch).merge") == [source],
                  conflictingState(target.layout) == nil else {
                return .init(state: .skipped, message: "The upstream configuration or Git operation state changed.")
            }
            // Pin the source commit. A concurrent local commit cannot enlarge the push.
            let result = await git.run(executable, path, [
                "--no-replace-objects", "-c", "credential.interactive=false", "-c", "remote.\(target.remote).mirror=false",
                "-c", "push.autoSetupRemote=false", "push", "--porcelain", "--no-mirror", "--no-follow-tags",
                "--no-recurse-submodules",
                "--", target.remote, "\(expectedHead):\(source)"
            ], network: true, localTransport: isLocal, outputLimit: 64 * 1024)
            guard result.code == 0 else { return commandFailure(result, action: action) }
            return .init(state: .succeeded, message: "Push completed.",
                         observation: .init(remote: target.remote, endpoint: target.endpoint, branches: [source: expectedHead]))
        }

        let fetched = await fetch(executable, path, remote: target.remote, refspecs: target.refspecs,
                                  localTransport: isLocal)
        guard fetched.code == 0 else { return fetchFailure(fetched, target: target) }
        let branches = fetchedBranches(in: target.layout)
        let fetchedHead = branches[source]
        let observation = ExplicitRemoteObservation(remote: target.remote, endpoint: target.endpoint,
                                                     branches: branches, isFetch: true)
        guard fetchedHead == comparison else {
            return .init(state: .skipped, message: "The remote branch changed after confirmation. Review the incoming commits again.",
                         observation: observation)
        }
        let verified = await preflight(repository, action: .pull, bulk: bulk)
        guard let verified = verified.target, target.matches(verified, action: .pull), await isEligible() else {
            return .init(state: .skipped, message: "The local branch, working tree or upstream changed while fetching.",
                         observation: observation)
        }
        // Merge the single confirmed commit instead of asking Git to choose a pull strategy.
        let merged = await git.run(executable, path, [
            "--no-replace-objects", "-c", "submodule.recurse=false", "-c", "merge.autostash=false",
            "-c", "branch.\(branch).mergeOptions=", "merge", "--ff-only", "--no-autostash",
            "--no-overwrite-ignore", "--", comparison
        ], outputLimit: 64 * 1024)
        guard merged.code == 0 else {
            var failure = commandFailure(merged, action: .pull)
            failure.observation = observation
            return failure
        }
        let head = await git.resolveCommit(executable, path, "HEAD")
        let currentBranch = oneLine(await git.run(executable, path, ["symbolic-ref", "--quiet", "HEAD"]))
        guard head == comparison, currentBranch == "refs/heads/" + branch else {
            return .init(state: .uncertain, message: "Git completed but the checked-out branch or commit changed.",
                         observation: observation)
        }
        return .init(state: .succeeded, message: "Fast-forward pull completed.", observation: observation)
    }

    private func fetch(_ executable: String, _ path: String, remote: String, refspecs: [String],
                       localTransport: Bool) async -> CommandResult {
        await git.run(executable, path, [
            "-c", "credential.interactive=false", "-c", "fetch.prune=false", "-c", "fetch.pruneTags=false",
            "-c", "fetch.writeCommitGraph=false", "fetch", "--quiet", "--atomic", "--no-tags", "--no-prune",
            "--no-recurse-submodules", "--no-auto-maintenance",
            "--write-fetch-head", "--refmap=", "--", remote
        ] + refspecs, network: true, localTransport: localTransport, outputLimit: 64 * 1024)
    }

    private func fetchFailure(_ fetched: CommandResult, target: GitOperationTarget) -> GitOperationResult {
        var failure = commandFailure(fetched, action: .fetch)
        failure.observation = .init(remote: target.remote, endpoint: target.endpoint, branches: [:],
                                    issue: git.classify(fetched), isFetch: true)
        return failure
    }

    func config(_ executable: String, _ path: String, key: String) async -> [String]? {
        let result = await git.run(executable, path, ["config", "--null", "--get-all", key])
        guard [0, 1].contains(result.code) else { return nil }
        return result.output.split(separator: 0, omittingEmptySubsequences: false).dropLast().map {
            String(decoding: $0, as: UTF8.self)
        }
    }

    func location(_ executable: String, _ path: String, remote: String, pushing: Bool) async -> String? {
        let options = pushing ? ["--push", "--all"] : ["--all"]
        let result = await git.run(executable, path, ["remote", "get-url"] + options + ["--", remote])
        return oneLine(result)
    }

    func oneLine(_ result: CommandResult) -> String? {
        guard result.code == 0, result.output.last == 10 else { return nil }
        let value = String(decoding: result.output.dropLast(), as: UTF8.self)
        guard !value.isEmpty, value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return value
    }

    func isFileRemote(_ location: String) -> Bool {
        location.hasPrefix("/") || location.hasPrefix("file://") || !location.contains(":")
    }

    func endpointIdentity(_ location: String, path: String) -> String {
        let endpoint = isFileRemote(location) && !location.contains("://")
            ? RepositoryDiscovery.canonicalPath(URL(fileURLWithPath: location, relativeTo: URL(fileURLWithPath: path, isDirectory: true)))
            : location
        return SHA256.hash(data: Data(endpoint.utf8)).description
    }

    private func validBranchRef(_ ref: String) -> Bool { ref.hasPrefix("refs/heads/") && ref.count > "refs/heads/".count }

    func fetchRefspecs(_ executable: String, _ path: String, remote: String) async -> [String]? {
        guard let configured = await config(executable, path, key: "remote.\(remote).fetch") else { return nil }
        let namespace = "refs/remotes/\(remote)/"
        let specs = configured.isEmpty ? ["+refs/heads/*:\(namespace)*"] : configured
        var hasMapping = false
        for spec in specs {
            if spec.hasPrefix("^"), validBranchRef(String(spec.dropFirst())) { continue }
            let mapping = (spec.hasPrefix("+") ? spec.dropFirst() : spec[...]).split(separator: ":", omittingEmptySubsequences: false)
            guard mapping.count == 2, validBranchRef(String(mapping[0])), mapping[1].hasPrefix(namespace),
                  mapping[1].count > namespace.count else { return nil }
            hasMapping = true
        }
        guard hasMapping else { return nil }
        return specs
    }

    private func trackingRef(_ executable: String, _ path: String, branch: String, remote: String) async -> String? {
        let result = await git.run(executable, path, ["for-each-ref", "--format=%(upstream)", "--", "refs/heads/\(branch)"])
        guard let tracking = oneLine(result), tracking.hasPrefix("refs/remotes/\(remote)/") else { return nil }
        return tracking
    }

    func conflictingState(_ layout: GitLayout, ownsIndexLock: Bool = false) -> String? {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: layout.directory) else {
            return "Could not read the Git directory."
        }
        if files.contains("rebase-merge"), FileManager.default.fileExists(atPath: layout.directory + "/rebase-merge/interactive") {
            return "An interactive rebase is in progress."
        }
        let markers = Set(files)
        for (marker, action) in [("MERGE_HEAD", "merge"), ("rebase-merge", "rebase"), ("rebase-apply", "rebase or patch application"),
                                 ("CHERRY_PICK_HEAD", "cherry-pick"), ("REVERT_HEAD", "revert"), ("sequencer", "sequenced Git operation"),
                                 ("BISECT_START", "bisect"), ("MERGE_AUTOSTASH", "merge autostash"), ("HEAD.lock", "HEAD update"), ("index.lock", "Git index update")] {
            if markers.contains(marker), marker != "index.lock" || !ownsIndexLock { return "A \(action) is in progress." }
        }
        return nil
    }

    private func advertised(_ executable: String, _ path: String, remote: String, location: String,
                            source: String) async -> Result<(commit: String, isDefault: Bool), CheckIssue> {
        let fetchURL = await self.location(executable, path, remote: remote, pushing: false)
        let address = fetchURL == location ? remote : location
        // Avoid reading an address rewritten a second time by an insteadOf rule.
        let resolved = await git.run(executable, path, ["ls-remote", "--get-url", "--", address])
        guard oneLine(resolved) == location else { return .failure(.remoteUnavailable) }
        let result = await git.run(executable, path, ["-c", "credential.interactive=false", "ls-remote",
            "--symref", "--exit-code", "--", address, "HEAD", source],
            network: true, localTransport: isFileRemote(location), outputLimit: 64 * 1024)
        guard result.code == 0 else { return .failure(result.code == 2 ? .upstreamUnavailable : git.classify(result)) }
        var commit: String?
        var isDefault = false
        for line in String(decoding: result.output, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 2 else { continue }
            if fields[1] == "HEAD", fields[0] == "ref: \(source)" { isDefault = true }
            if fields[1] == source, isObjectID(fields[0]) { commit = String(fields[0]) }
        }
        guard let commit else { return .failure(.upstreamUnavailable) }
        return .success((commit, isDefault))
    }

    private func fetchedBranches(in layout: GitLayout) -> [String: String] {
        let file = URL(fileURLWithPath: layout.directory).appendingPathComponent("FETCH_HEAD")
        guard let reader = try? FileHandle(forReadingFrom: file) else { return [:] }
        defer { try? reader.close() }
        guard let data = try? reader.read(upToCount: 512 * 1024) else { return [:] }
        var branches: [String: String] = [:]
        for line in data.split(separator: 10) {
            let fields = String(decoding: line, as: UTF8.self).split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, isObjectID(fields[0]), fields[2].hasPrefix("branch '"),
                  let ending = fields[2].range(of: "' of ") else { continue }
            branches["refs/heads/" + fields[2][fields[2].index(fields[2].startIndex, offsetBy: 8)..<ending.lowerBound]] = String(fields[0])
        }
        return branches
    }

    private func isObjectID(_ value: Substring) -> Bool {
        [40, 64].contains(value.count) && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func reconcile(_ repository: Repository, observation: ExplicitRemoteObservation?) async -> Repository {
        let trackingBefore = repository.remote.trackingCommit
        var repository = await git.check(repository, fetch: false, force: false)
        guard let executable = git.executable, let observation,
              let fetchURL = await location(executable, repository.path, remote: observation.remote, pushing: false),
              endpointIdentity(fetchURL, path: repository.path) == observation.endpoint else { return repository }
        if observation.isFetch, observation.issue == nil { repository.lastExplicitFetch = observation.checkedAt }
        guard let upstream = repository.remote.upstream, upstream.remote == observation.remote else { return repository }
        repository.remote.attemptedAt = observation.checkedAt
        if let issue = observation.issue {
            repository.remote.issue = issue
            return repository
        }
        guard let head = repository.tree?.head, let observed = observation.branches[upstream.source] else {
            // A fetch can succeed without including the upstream, for example after it was deleted.
            if observation.isFetch { repository.remote.issue = .upstreamUnavailable }
            return repository
        }
        // An external Git command may have advanced the ordinary ref after our operation.
        let tracking = repository.remote.trackingCommit
        let commit = tracking != trackingBefore ? tracking ?? observed : observed
        if commit != repository.remote.comparisonCommit || repository.remote.incomingCommitIDs == nil {
            guard let comparison = await git.monitoredComparison(executable, repository.path, head, commit) else { return repository }
            repository.remote.divergence = comparison.divergence
            repository.remote.incomingCommitIDs = comparison.incoming
        }
        repository.remote.comparisonCommit = commit
        repository.remote.comparisonIsLocal = repository.remote.trackingCommit == commit
        repository.remote.checkedAt = observation.checkedAt
        repository.remote.attemptedAt = observation.checkedAt
        repository.remote.issue = nil
        repository.remote.retryAfter = nil
        repository.remote.failureCount = 0
        return repository
    }

    func commandFailure(_ result: CommandResult, action: GitAction) -> GitOperationResult {
        if result.code < 0 {
            let reason = result.expired ? "Git timed out." : "Git stopped before reporting a result."
            return .init(state: .uncertain, message: "\(reason) Check the refreshed repository status.",
                         needsRemoteRefresh: true)
        }
        // Raw stderr can contain credentials, URLs, private refs and hook output.
        let diagnostic = String(decoding: result.error + result.output, as: UTF8.self).lowercased()
        let issue = action == .pull ? .remoteUnavailable : git.classify(result)
        let message: String
        if issue != .remoteUnavailable { message = issue.label }
        else if diagnostic.contains("hook declined") || diagnostic.contains("pre-push hook") {
            message = "A Git hook rejected the operation. Check the repository’s hooks or contact its maintainer."
        } else if diagnostic.contains("[remote rejected]") || diagnostic.contains("protected branch") || diagnostic.contains("ruleset") {
            message = "The remote rejected the push. Check branch rules and permissions."
        } else if diagnostic.contains("non-fast-forward") || diagnostic.contains("fetch first") {
            message = "The remote branch changed and the push was rejected."
        } else if diagnostic.contains("overwritten") {
            message = "Git stopped because local files would be overwritten."
        } else if action == .push {
            return .init(state: .uncertain,
                         message: "Git did not confirm the push. Verify the destination and check any pre-push hooks.",
                         needsRemoteRefresh: true)
        } else {
            message = "Git reported an error. Check the repository and its hooks in your terminal for details."
        }
        let state: GitOperationState = action == .push && [.network, .ssh].contains(issue) ? .uncertain : .failed
        return .init(state: state, message: message, needsRemoteRefresh: action == .push)
    }
}
