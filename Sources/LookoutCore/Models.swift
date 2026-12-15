import Foundation

public struct WorkingTree: Codable, Equatable, Sendable {
    public var branch: String?
    public var head: String?
    public var upstream: String?
    public var staged = 0
    public var unstaged = 0
    public var untracked = 0
    public var changed = 0
    public var conflicts = 0
    public var stashCount: Int?
    public var operationWarning: String?

    public init() {}
    public var isClean: Bool { changed == 0 }
    public var branchLabel: String { branch ?? "Detached HEAD" }
}

public struct Divergence: Codable, Equatable, Sendable {
    public let ahead: Int
    public let behind: Int
    public var isDiverged: Bool { ahead > 0 && behind > 0 }
}

public struct Upstream: Codable, Equatable, Sendable {
    public let branch: String
    public let remote: String
    public let source: String
    public let label: String
    let urlFingerprint: String?
    let isFileRemote: Bool
}

public enum CheckIssue: String, Error, Codable, Sendable {
    case gitUnavailable, folderUnavailable, localFailure, timedOut, authentication
    case remoteUnavailable, noRemote, noUpstream, detached, unborn, upstreamUnavailable, upstreamMissing, dns, ssh, network

    public var label: String {
        switch self {
        case .gitUnavailable: "Git is unavailable"
        case .folderUnavailable: "Folder is unavailable"
        case .localFailure: "Local check failed"
        case .timedOut: "Check timed out"
        case .authentication: "Remote authentication failed"
        case .remoteUnavailable: "Remote check failed"
        case .noRemote: "No remote configured"
        case .noUpstream: "No upstream configured"
        case .detached: "Detached HEAD"
        case .unborn: "Waiting for the first commit"
        case .upstreamUnavailable: "Upstream branch unavailable"
        case .upstreamMissing: "Configured upstream is missing on the remote"
        case .dns: "Remote hostname could not be resolved"
        case .ssh: "SSH connection failed"
        case .network: "Remote network connection failed"
        }
    }

    public var isConfiguration: Bool {
        switch self {
        case .noRemote, .noUpstream, .detached, .unborn: true
        default: false
        }
    }
}

public struct RemoteStatus: Codable, Equatable, Sendable {
    public var upstream: Upstream?
    public var divergence: Divergence?
    public var checkedAt: Date?
    public internal(set) var attemptedAt: Date?
    public var issue: CheckIssue?
    var comparisonCommit: String?
    var incomingCommitIDs: [String]?
    var trackingCommit: String?
    public internal(set) var retryAfter: Date?
    var failureCount = 0
    public internal(set) var comparisonIsLocal = false

    public var needsRemoteCheck: Bool { upstream?.remote != "." && checkedAt == nil }
    public var isStale: Bool { issue != nil && checkedAt != nil }
}

public struct GitLayout: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case repository, worktree, submodule }
    public let directory: String
    public let commonDirectory: String
    public let kind: Kind
}

public struct Repository: Codable, Identifiable, Equatable, Sendable {
    public let path: String
    public var tree: WorkingTree?
    public var layout: GitLayout?
    public var isPaused = false
    public var isUnavailable = false
    var identity: String?
    public var localCheckedAt: Date?
    public var localIssue: CheckIssue?
    public var remote = RemoteStatus()
    var developmentRemotes: [RemoteLink]?
    var hasMatchingRemoteBranch: Bool?
    var localStatusFingerprint: String?
    public internal(set) var lastActivity: Date?
    public internal(set) var lastModification: Date?
    public internal(set) var lastCommit: Date?
    public internal(set) var lastExplicitFetch: Date?

    public init(path: String) { self.path = path }

    public var id: String { path }
    public var notificationID: String {
        notificationFingerprint(identity.map { "identity:" + $0 } ?? "path:" + path)
    }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
    public var hasUnpublishedBranch: Bool {
        remote.issue == .noUpstream && hasMatchingRemoteBranch == false
    }

    public var remoteStatusLabel: String? {
        hasUnpublishedBranch ? "Unpublished branch" : remote.issue?.label
    }

    public var needsAttention: Bool {
        !isPaused && !isUnavailable && localIssue != .folderUnavailable && (tree?.isClean == false
            || tree?.operationWarning != nil || (remote.divergence?.ahead ?? 0) > 0
            || (remote.divergence?.behind ?? 0) > 0)
    }
    public var isSynchronized: Bool {
        !isPaused && !isUnavailable && tree?.operationWarning == nil && tree?.isClean == true && localIssue == nil && remote.issue == nil && !remote.needsRemoteCheck
            && remote.divergence == Divergence(ahead: 0, behind: 0)
    }
}

public struct MonitoredFolder: Identifiable, Equatable, Sendable {
    public let path: String
    public var repositories: Set<String> = []
    public var availability: Availability = .unchecked
    var identities: [String: String] = [:]
    var unavailableRepositories: Set<String> = []

    public enum Availability: Sendable {
        case unchecked, available, partial, unavailable

        public var label: String {
            switch self {
            case .unchecked: "Waiting to scan"
            case .available: "Available"
            case .partial: "Some folders could not be scanned"
            case .unavailable: "Unavailable"
            }
        }
    }

    public var id: String { path }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

public struct RepositorySummary {
    public let attention: Int
    public let uncommitted: Int
    public let outgoing: Int
    public let incoming: Int

    public init(_ repositories: some Collection<Repository>) {
        attention = repositories.count(where: \.needsAttention)
        uncommitted = repositories.count { !$0.isPaused && !$0.isUnavailable && $0.localIssue != .folderUnavailable && $0.tree?.isClean == false }
        outgoing = repositories.count { !$0.isPaused && !$0.isUnavailable && $0.localIssue != .folderUnavailable && ($0.remote.divergence?.ahead ?? 0) > 0 }
        incoming = repositories.count { !$0.isPaused && !$0.isUnavailable && $0.localIssue != .folderUnavailable && ($0.remote.divergence?.behind ?? 0) > 0 }
    }
}

private extension Collection {
    func count(where includes: (Element) -> Bool) -> Int {
        reduce(into: 0) { count, element in
            if includes(element) { count += 1 }
        }
    }
}
