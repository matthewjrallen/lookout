import Foundation
import Darwin

public struct BranchRequest: Equatable, Sendable {
    public var action: GitAction
    public var name: String
    public var start = "HEAD"
    public var remote = ""
    public var stash: StashInfo?
    public var message = ""
    public var includeUntracked = false
    public var restoreIndex = false
    public var saveFirst = false

    public init(_ action: GitAction, name: String = "") {
        self.action = action
        self.name = name
    }

    public var switches: Bool { [.switchBranch, .createSwitch, .track].contains(action) }
}

public struct BranchPlan: Equatable, Sendable {
    public let request: BranchRequest
    public let target: GitOperationTarget
    public let tree: WorkingTree
    public let files: [InspectedFile]
    public let stashFiles: StashFiles?
    public let commit: String
    public let upstream: String?
    public let integration: BranchInfo?
    public let rules: BranchRules
    let status: Data
    let config: String
    let stashes: [StashInfo]
    public var action: GitAction { request.saveFirst ? .stashSwitch : request.action }
}

extension GitOperationService {
    private func checkName(_ name: String, in path: String, using reader: BranchIntelligence) async throws {
        guard !name.isEmpty, !name.hasPrefix("-"), name != "HEAD", name != "@", !name.contains("\0"),
              !name.contains("@{"), name.utf8.count <= 1024,
              let checked = try? await reader.read(path, ["check-ref-format", "--branch", name]),
              checked == Data((name + "\n").utf8) else { throw BranchProblem("Enter a valid Git branch name.") }
    }

    // A successful, exact ls-remote query is distinct from a missing tracking ref.
    func advertisedBranch(_ path: String, remote: String, location: String, source: String) async throws -> Bool {
        guard let executable = git.executable else { throw InspectionError.command(.gitUnavailable) }
        let address = await self.location(executable, path, remote: remote, pushing: false) == location ? remote : location
        guard oneLine(await git.run(executable, path, ["ls-remote", "--get-url", "--", address])) == location else {
            throw BranchProblem("The remote address could not be verified.")
        }
        let result = await git.run(executable, path, ["-c", "credential.interactive=false", "ls-remote", "--exit-code",
            "--refs", "--", address, source], network: true, localTransport: isFileRemote(location), outputLimit: 65536)
        if result.code == 2 && result.output.isEmpty { return false }
        guard result.code == 0 else { throw InspectionError.command(git.classify(result)) }
        guard result.output.split(separator: 10).contains(where: {
            $0.split(separator: 9).last == Data(source.utf8)
        }) else { throw BranchProblem("The destination is ambiguous.") }
        return true
    }

    public func verifyUpstream(_ branch: BranchInfo, in path: String) async throws -> Bool {
        guard let executable = git.executable, branch.local,
              let remote = await config(executable, path, key: "branch.\(branch.name).remote")?.last, remote != ".",
              let source = await config(executable, path, key: "branch.\(branch.name).merge")?.first, source.hasPrefix("refs/heads/"),
              let location = await location(executable, path, remote: remote, pushing: false) else {
            throw BranchProblem("Upstream information is unavailable.")
        }
        return try await advertisedBranch(path, remote: remote, location: location, source: source)
    }

    public func review(_ request: BranchRequest, in repository: Repository, rules: BranchRules) async throws -> BranchPlan {
        let path = repository.path
        let identity = RepositoryDiscovery.identity(at: path)
        guard !repository.isPaused, !repository.isUnavailable, repository.identity == nil || repository.identity == identity,
              let executable = git.executable, let layout = await git.resolveLayout(executable, path) else {
            throw BranchProblem("Repository unavailable, replaced or paused.")
        }
        let reader = BranchIntelligence(git: git)
        let action = request.action
        let snapshot = try await reader.snapshot(repository, rules: rules, includeMerged: action == .deleteBranch)
        if let warning = snapshot.warning { throw BranchProblem(warning) }
        let tree = snapshot.tree
        guard let head = tree.head, BranchIntelligence.hash(head),
              tree.branch == nil || snapshot.current?.commit.id == head else { throw BranchProblem("HEAD could not be verified.") }
        let files = InspectorStatus.files(snapshot.status)
        let index = try await reader.read(path, ["ls-files", "-v", "-z", "--stage"])
        guard !index.split(separator: 0).contains(where: { $0.first != 72 }) else {
            throw BranchProblem("The index has hidden changes, sparse entries or conflicts.")
        }
        let name = request.name
        let branch = snapshot.branches.first { $0.local && $0.name == name }
        let saves = request.saveFirst || action == .stash
        var commit = head
        var upstream: String?
        var remote = request.remote
        var destination = ""
        var endpoint = ""
        var stashFiles: StashFiles?
        var stashes: [StashInfo] = []
        guard !request.saveFirst || request.switches else { throw BranchProblem("Choose a branch before stashing.") }

        switch action {
        case .switchBranch, .deleteBranch:
            try await checkName(name, in: path, using: reader)
            guard let branch, branch.name != tree.branch, !branch.occupied else {
                throw BranchProblem("This branch is missing, current or already checked out in a worktree.")
            }
            commit = branch.commit.id
            upstream = branch.upstream
            if action == .deleteBranch {
                guard snapshot.canDelete(branch, rules: rules), let base = snapshot.comparison,
                      !FileManager.default.fileExists(atPath: layout.commonDirectory + "/info/grafts"),
                      await git.run(executable, path, ["--no-replace-objects", "merge-base", "--is-ancestor", commit, base.commit.id]).code == 0 else {
                    throw BranchProblem("The branch is protected or integration cannot be proved.")
                }
            }
        case .create, .createSwitch, .track:
            try await checkName(name, in: path, using: reader)
            guard !snapshot.branches.contains(where: {
                $0.local && ($0.name == name || $0.name.hasPrefix(name + "/") || name.hasPrefix($0.name + "/"))
            }), await config(executable, path, key: "branch.\(name).remote") == [],
                await config(executable, path, key: "branch.\(name).merge") == [] else {
                throw BranchProblem("A local branch or its configuration conflicts with that name.")
            }
            if action == .track {
                guard let source = snapshot.branches.first(where: { $0.id == request.start && !$0.local }),
                      let owner = source.remote else { throw BranchProblem("The remote-tracking branch is missing or ambiguous.") }
                remote = owner
                upstream = source.id
                commit = source.commit.id
            } else if request.start != "HEAD" {
                if let source = snapshot.branches.first(where: { $0.id == request.start || ($0.local && $0.name == request.start) }) {
                    commit = source.commit.id
                } else {
                    guard (7...64).contains(request.start.count), request.start.allSatisfy(\.isHexDigit),
                          let resolved = await git.resolveCommit(executable, path, request.start),
                          resolved.hasPrefix(request.start.lowercased()) else {
                        throw BranchProblem("Choose a branch or enter an unambiguous commit hash.")
                    }
                    commit = resolved
                }
            }
        case .publish:
            try await checkName(name, in: path, using: reader)
            guard let local = tree.branch, snapshot.current?.unpublished == true, snapshot.remotes.contains(remote),
                  await config(executable, path, key: "branch.\(local).remote") == [],
                  await config(executable, path, key: "branch.\(local).merge") == [],
                  let location = await location(executable, path, remote: remote, pushing: true),
                  let safe = RemoteLink(name: remote, location: location).copyURL else {
                throw BranchProblem("Choose one configured destination for the checked-out unpublished branch.")
            }
            guard try await !advertisedBranch(path, remote: remote, location: location, source: "refs/heads/" + name) else {
                throw BranchProblem("The destination branch already exists. Choose a different name.")
            }
            destination = safe
            endpoint = endpointIdentity(location, path: path)
            upstream = "refs/remotes/\(remote)/\(name)"
        case .apply, .drop:
            stashes = try await reader.stashes(path)
            guard let stash = request.stash, stashes.contains(stash) else {
                throw BranchProblem("The stash list changed. Select the stash again.")
            }
            guard action != .apply || tree.isClean else { throw BranchProblem("Applying requires a clean working tree and index.") }
            commit = stash.hash
            stashFiles = try await reader.files(stash, in: path)
        case .stash: break
        default: throw BranchProblem("Unsupported operation.")
        }
        if action == .track || action == .publish {
            let mapping = "refs/heads/*:refs/remotes/\(remote)/*"
            guard !remote.hasPrefix("-"), remote != ".",
                  let specs = await config(executable, path, key: "remote.\(remote).fetch"),
                  specs == ["+" + mapping] || specs == [mapping] else {
                throw BranchProblem("Tracking requires a single standard branch mapping for this remote.")
            }
        }
        if request.switches {
            guard tree.isClean || request.saveFirst else {
                throw BranchProblem("You have uncommitted changes on this branch. Save them to a stash before switching branches.")
            }
            if tree.branch == nil && commit != head {
                let named = try await reader.read(path, ["for-each-ref", "--contains=" + head, "--count=1", "--format=%(refname)", "refs/heads", "refs/tags"])
                guard !named.isEmpty else { throw BranchProblem("This detached commit has no local branch or tag. Create a branch from HEAD first.") }
            }
        }
        if saves {
            guard !tree.isClean, tree.staged + tree.unstaged > 0 || request.includeUntracked else {
                throw BranchProblem("There are no selected changes to stash.")
            }
            guard !files.contains(where: \.submodule), !snapshot.status.split(separator: 0).contains(where: {
                $0.starts(with: "? ".utf8) && $0.last == 47
            }) else { throw BranchProblem("Save changes inside nested repositories or submodules separately.") }
            guard !request.saveFirst || request.includeUntracked || tree.untracked == 0 else {
                throw BranchProblem("Include the untracked files to leave a clean working tree.")
            }
            guard request.message.utf8.count <= 4096, !request.message.contains("\0") else {
                throw BranchProblem("Choose a shorter, valid stash message.")
            }
            stashes = try await reader.stashes(path)
        }
        if saves || request.switches || action == .apply {
            try await protectIgnored(reader, path: path, head: head, target: commit, request: request)
        }
        var fingerprint = snapshot.status + index
        if !tree.isClean {
            // Porcelain alone cannot distinguish two edits to the same path.
            fingerprint += try await reader.read(path, ["diff", "--binary", "--no-ext-diff", "--no-textconv", "--"])
            for file in files where file.section == .untracked {
                try Task.checkCancellation()
                var info = stat()
                let bytes = Array(path.utf8) + [47] + file.path.bytes + [0]
                guard bytes.withUnsafeBytes({ lstat($0.baseAddress!.assumingMemoryBound(to: CChar.self), &info) }) == 0 else {
                    throw BranchProblem("An untracked file changed or became inaccessible.")
                }
                fingerprint += Data("\(info.st_ino):\(info.st_size):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)\0".utf8)
            }
        }
        if let warning = conflictingState(layout) { throw BranchProblem(warning) }
        let target = GitOperationTarget(path: path, name: repository.name, branch: tree.branch, remote: remote,
            destination: destination, divergence: repository.remote.divergence, freshness: "Local references",
            hasLocalChanges: !tree.isClean, warnsAboutDefaultBranch: false, layout: layout, identity: identity, head: head,
            source: name.isEmpty ? nil : "refs/heads/" + name, comparison: commit,
            statusFingerprint: BranchIntelligence.digest(fingerprint), endpoint: endpoint, refspecs: [])
        return BranchPlan(request: request, target: target, tree: tree, files: files, stashFiles: stashFiles, commit: commit,
                          upstream: upstream, integration: action == .deleteBranch ? snapshot.comparison : nil,
                          rules: rules, status: snapshot.status, config: snapshot.configDigest, stashes: stashes)
    }

    private func protectIgnored(_ reader: BranchIntelligence, path: String, head: String, target: String,
                                request: BranchRequest) async throws {
        let ignored = try await reader.read(path, ["ls-files", "--others", "--ignored", "--exclude-standard", "-z"])
        guard !ignored.isEmpty else { return }
        var paths = Data()
        if request.switches || request.action == .apply {
            paths += try await reader.read(path, ["diff", "--no-renames", "--name-only", "-z", head, target, "--"])
        }
        if request.action == .apply, let stash = request.stash {
            for parent in [stash.hash, stash.parents[1]] {
                paths += try await reader.read(path, ["diff", "--no-renames", "--name-only", "-z", stash.parents[0], parent, "--"])
            }
            if stash.parents.count == 3 { paths += try await reader.read(path, ["ls-tree", "-rz", "--name-only", stash.parents[2]]) }
        } else if request.saveFirst || request.action == .stash {
            paths += try await reader.read(path, ["diff", "--cached", "--no-renames", "--name-only", "-z", head, "--"])
        }
        let changed = Set(paths.split(separator: 0).map { String(decoding: $0, as: UTF8.self).lowercased() })
        var parents = Set<String>()
        func ancestors(_ path: String) -> [String] {
            path.indices.filter { path[$0] == "/" }.map { String(path[..<$0]) }
        }
        for file in changed { parents.formUnion(ancestors(file)) }
        for bytes in ignored.split(separator: 0) {
            let file = String(decoding: bytes, as: UTF8.self).lowercased()
            if changed.contains(file) || parents.contains(file) || ancestors(file).contains(where: changed.contains) {
                throw BranchProblem("An ignored file could be overwritten. Move it to a safe location first.")
            }
        }
    }
}
