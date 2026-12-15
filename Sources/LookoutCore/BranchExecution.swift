import Foundation

extension GitOperationService {
    func execute(_ approved: BranchPlan, in repository: Repository,
                 eligible: @Sendable () async -> Bool = { true },
                 saved: @Sendable (String) async -> Void = { _ in },
                 createdBranch: @Sendable (String) async -> Void = { _ in }) async -> GitOperationResult {
        var request = approved.request
        guard let executable = git.executable else { return .init(state: .failed, message: CheckIssue.gitUnavailable.label) }
        let path = repository.path
        let reader = BranchIntelligence(git: git)
        let target = approved.target
        var prefix = ""
        var created = false
        var writing = false
        var savedBeforeSwitch = false
        let changed = "Conditions changed. Review the repository and try again."
        func failure(_ message: String, state: GitOperationState = .failed) -> GitOperationResult {
            .init(state: prefix.isEmpty || state == .uncertain ? state : .partial, message: prefix + message)
        }
        func run(_ args: [String]) async -> CommandResult {
            await git.run(executable, path, ["--no-replace-objects", "-c", "submodule.recurse=false",
                                             "-c", "core.fsmonitor=false", "-c", "core.ignoreStat=false"] + args,
                          outputLimit: 65536)
        }
        func checkedOut() async -> String? { oneLine(await run(["symbolic-ref", "--quiet", "HEAD"])) }
        func verifiedTracking(_ branch: String) async -> Bool {
            let namespace = "refs/remotes/\(target.remote)/"
            guard let upstream = approved.upstream, upstream.hasPrefix(namespace),
                  await config(executable, path, key: "branch.\(branch).remote") == [target.remote],
                  await config(executable, path, key: "branch.\(branch).merge") == ["refs/heads/" + upstream.dropFirst(namespace.count)]
            else { return false }
            return true
        }
        do {
            let fresh = try await review(request, in: repository, rules: approved.rules)
            guard fresh == approved, await eligible() else { return failure(changed, state: .skipped) }
            guard try await reader.status(path) == fresh.status,
                  conflictingState(target.layout) == nil else { return failure(changed, state: .skipped) }
            writing = true
            if request.action == .publish {
                guard let branch = approved.tree.branch, let source = target.source,
                      let location = await location(executable, path, remote: target.remote, pushing: true),
                      endpointIdentity(location, path: path) == target.endpoint,
                      await checkedOut() == "refs/heads/" + branch,
                      await git.resolveCommit(executable, path, "HEAD") == approved.commit else { return failure(changed) }
                // An empty expected value is a create-only precondition. Even a fast-forward
                // must fail if another client creates the destination after ls-remote.
                let result = await git.run(executable, path, ["--no-replace-objects", "-c", "credential.interactive=false",
                    "-c", "remote.\(target.remote).mirror=false", "-c", "push.autoSetupRemote=false",
                    "push", "--porcelain", "--no-mirror", "--no-follow-tags", "--no-recurse-submodules",
                    "--no-force", "--force-with-lease=\(source):", "--", target.remote, "\(approved.commit):\(source)"],
                    network: true, localTransport: isFileRemote(location), outputLimit: 65536)
                guard result.code == 0 else { return commandFailure(result, action: .push) }
                guard result.output.split(separator: 10).contains(where: { $0.starts(with: "*\t".utf8) }) else {
                    return failure("Git did not confirm creation of a new remote branch. Check the remote.", state: .uncertain)
                }
                prefix = "Published \(approved.commit.prefix(10)). "
                guard let upstream = approved.upstream, await checkedOut() == "refs/heads/" + branch,
                      await git.resolveCommit(executable, path, "HEAD") == approved.commit,
                      await config(executable, path, key: "branch.\(branch).remote") == [],
                      await config(executable, path, key: "branch.\(branch).merge") == [],
                      await git.resolveCommit(executable, path, upstream) == approved.commit,
                      await run(["-c", "branch.autoSetupRebase=never", "branch", "--set-upstream-to=" + upstream, "--", branch]).code == 0,
                      await verifiedTracking(branch) else {
                    return failure("Could not configure or verify the upstream. Check the branch settings before pushing.")
                }
                return .init(state: .succeeded, message: prefix + "Upstream verified.",
                             observation: .init(remote: target.remote, endpoint: target.endpoint, branches: [source: approved.commit]))
            }
            if request.action == .deleteBranch {
                guard let base = approved.integration, let source = target.source,
                      await git.resolveCommit(executable, path, base.id) == base.commit.id,
                      await git.resolveCommit(executable, path, source) == approved.commit,
                      conflictingState(target.layout) == nil, await eligible() else { return failure(changed) }
                let result = await run(["branch", "-d", "--", request.name])
                guard result.code == 0 else {
                    return failure("Git refused local deletion. Check the merge, upstream and worktree state.",
                                   state: result.code < 0 ? .uncertain : .failed)
                }
                return .init(state: .succeeded, message: "Deleted the merged local branch only.")
            }
            if let stash = request.stash, request.action == .drop || request.action == .apply {
                guard try await reader.stashes(path) == approved.stashes,
                      await git.resolveCommit(executable, path, stash.reference) == stash.hash else { return failure(changed) }
                if request.action == .drop {
                    let result = await run(["stash", "drop", stash.reference])
                    let expected = approved.stashes.filter { $0.reference != stash.reference }.map(\.hash)
                    guard result.code == 0, try await reader.stashes(path).map(\.hash) == expected else {
                        return failure("Could not verify deletion. Check the shared stash list.", state: .uncertain)
                    }
                    return .init(state: .succeeded, message: "Deleted the selected stash.")
                }
                let result = await run(["-c", "stash.index=false", "-c", "rerere.enabled=false", "stash", "apply"]
                                       + (request.restoreIndex ? ["--index"] : []) + [stash.hash])
                let after = Porcelain.parse(try await reader.status(path))
                guard after.conflicts == 0, result.code == 0 else {
                    return failure("Application stopped with conflicts or incomplete changes. The stash was kept. Inspect the working tree before continuing.",
                                   state: result.code < 0 ? .uncertain : .partial)
                }
                return .init(state: .succeeded, message: "Applied changes and kept the original stash.")
            }
            if request.action == .stash || request.saveFirst {
                var args = ["stash", "push"]
                if request.includeUntracked { args.append("--include-untracked") }
                if !request.message.isEmpty { args += ["--message", request.message] }
                let result = await run(args)
                let list = try await reader.stashes(path)
                guard let first = list.first, first.parents.first == approved.tree.head,
                      list.dropFirst().map(\.hash) == approved.stashes.map(\.hash),
                      first.hash != approved.stashes.first?.hash else {
                    return failure("No new stash could be verified. Check the working tree and stash list.",
                                   state: result.code > 0 && list == approved.stashes ? .failed : .uncertain)
                }
                let after = Porcelain.parse(try await reader.status(path))
                prefix = "Saved stash \(first.hash). \(after.staged) staged, \(after.unstaged) unstaged and \(after.untracked) untracked remain. "
                guard result.code == 0, after.staged == 0, after.unstaged == 0,
                      !request.includeUntracked || after.untracked == 0 else {
                    return failure("Git did not finish cleaning the selected changes. No switch was attempted.")
                }
                if !request.saveFirst {
                    return .init(state: .succeeded, message: "Stash verified. \(after.staged) staged, \(after.unstaged) unstaged and \(after.untracked) untracked remain.",
                                 objectID: first.hash)
                }
                savedBeforeSwitch = true
                await saved(first.hash)
                prefix += "The switch did not complete. Open Manage Stashes to review saved work. "
                request.saveFirst = false
                let next = try await review(request, in: repository, rules: approved.rules)
                guard next.tree.isClean, next.tree.branch == approved.tree.branch, next.tree.head == approved.tree.head,
                      next.config == approved.config, next.target.layout == target.layout, next.target.identity == target.identity,
                      next.commit == approved.commit, next.upstream == approved.upstream, await eligible() else { return failure(changed) }
            }
            if [.create, .createSwitch, .track].contains(request.action) {
                let tracks = request.action == .track
                let source = tracks ? request.start : approved.commit
                if tracks, await git.resolveCommit(executable, path, source) != approved.commit { return failure(changed) }
                let result = await run(["-c", "branch.autoSetupRebase=never", "branch", tracks ? "--track=direct" : "--no-track",
                                        "--", request.name, source])
                let local = "refs/heads/" + request.name
                guard await git.resolveCommit(executable, path, local) == approved.commit else {
                    return failure("Git could not verify creation of the local branch.", state: result.code > 0 ? .failed : .uncertain)
                }
                created = true
                prefix += "Created the local branch. "
                guard result.code == 0 else { return failure("Git reported an error. Check its configuration.") }
                if tracks, await !verifiedTracking(request.name) { return failure("Could not verify the upstream. No switch was attempted.") }
                await createdBranch(request.name)
                if !request.switches { return .init(state: .succeeded, message: prefix) }
            }
            guard request.switches, let source = target.source,
                  await git.resolveCommit(executable, path, source) == approved.commit,
                  await eligible(), conflictingState(target.layout) == nil else { return failure(changed) }
            let finalTree = Porcelain.parse(try await reader.status(path))
            guard finalTree.isClean, finalTree.branch == approved.tree.branch, finalTree.head == approved.tree.head else { return failure(changed) }
            let result = await run(["switch", "--no-guess", "--no-overwrite-ignore", "--no-recurse-submodules", "--", request.name])
            let switched = await checkedOut() == source
            guard result.code == 0, switched, await git.resolveCommit(executable, path, "HEAD") == approved.commit else {
                if switched { return .init(state: .partial, message: "HEAD switched, but the commit or post-checkout hook needs review. Check the repository and any saved stash.") }
                let error = String(decoding: result.error, as: UTF8.self)
                let reason = error.contains("worktree") ? "The branch is in use in another worktree." :
                    error.contains("overwritten") ? "Local files would be overwritten." : "Git refused the switch. Check the index, local files and hooks."
                return failure(reason, state: result.code < 0 ? .uncertain : .failed)
            }
            return .init(state: .succeeded, message: (approved.request.saveFirst ? "Stash saved and retained. " : "")
                         + (created ? "Created the local branch. " : "") + "Switched to the confirmed commit.")
        } catch {
            if savedBeforeSwitch || created { return failure(error.localizedDescription, state: .partial) }
            return failure(error.localizedDescription, state: writing ? .uncertain : .skipped)
        }
    }
}
