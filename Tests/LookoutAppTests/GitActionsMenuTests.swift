import Testing
@testable import Lookout
@testable import LookoutCore

struct GitActionsMenuTests {
    @Test func actionsFollowOverlappingWorkingTreeAndRemoteState() {
        var repo = Repository(path: "/fixture")
        var tree = WorkingTree()
        tree.branch = "topic"
        tree.head = String(repeating: "a", count: 40)
        repo.layout = .init(directory: "/worktrees/topic", commonDirectory: "/bare", kind: .worktree)
        repo.developmentRemotes = [.init(name: "server", location: "/remote.git"), .init(name: "backup", location: "/backup.git")]
        repo.remote.upstream = .init(branch: "topic", remote: "server", source: "refs/heads/topic", label: "server/topic",
                                     urlFingerprint: nil, isFileRemote: true)
        func enabled(_ busy: Bool = false) -> Set<RepositoryMenuAction> {
            repo.tree = tree
            return Set(RepositoryMenuAction.allCases.filter { $0.disabledReason(in: repo, busy: busy) == nil })
        }
        let inspect: Set<RepositoryMenuAction> = [.branches, .stashes]
        let basic = inspect.union([.fetch])
        repo.remote.divergence = .init(ahead: 0, behind: 0)
        #expect(enabled() == basic)
        repo.remote.divergence = .init(ahead: 0, behind: 2)
        #expect(enabled() == basic.union([.pull]))
        for path in [\WorkingTree.staged, \.untracked, \.unstaged] {
            tree[keyPath: path] = 1
            tree.changed = 1
            #expect(enabled() == basic.union([.commit, .stash]))
            tree[keyPath: path] = 0
        }
        tree.unstaged = 1
        repo.remote.divergence = .init(ahead: 1, behind: 0)
        #expect(enabled() == basic.union([.commit, .stash, .push]))
        repo.remote.divergence = .init(ahead: 1, behind: 2)
        #expect(enabled() == basic.union([.commit, .stash]))
        tree.conflicts = 1
        #expect(enabled() == basic)
        tree.conflicts = 0
        for warning in ["Merge in progress", "Rebase in progress"] {
            tree.operationWarning = warning
            #expect(enabled() == basic)
        }
        tree.operationWarning = nil
        repo.remote.checkedAt = .now
        repo.remote.issue = .network
        repo.remote.divergence = .init(ahead: 1, behind: 0)
        #expect(enabled() == basic.union([.commit, .stash]))
        repo.remote.issue = .upstreamMissing
        #expect(enabled() == basic.union([.commit, .stash]))
        repo.remote.upstream = nil
        repo.remote.issue = .noUpstream
        #expect(enabled() == basic.union([.commit, .stash, .publish]))
        tree.branch = nil
        #expect(enabled() == basic.union([.stash]))
        tree.branch = "main"
        tree.head = nil
        #expect(enabled() == basic.union([.commit]))
        repo.developmentRemotes = []
        #expect(enabled() == inspect.union([.commit]))
        #expect(enabled(true) == inspect)
        repo.isPaused = true
        #expect(enabled() == inspect)
        repo.isPaused = false
        repo.localIssue = .localFailure
        #expect(enabled() == inspect)
        repo.isUnavailable = true
        #expect(enabled().isEmpty)
    }
}
