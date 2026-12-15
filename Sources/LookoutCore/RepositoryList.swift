import Foundation

public enum RepositoryFilter: String, CaseIterable, Identifiable {
    case all = "All Repositories"
    case attention = "Needs Attention"
    case unpublished = "Unpublished Branches"
    case uncommitted = "Uncommitted Changes"
    case outgoing = "Commits to Push"
    case incoming = "Commits to Pull"
    case diverged = "Diverged"
    case current = "Up to Date"
    case favourites = "Favourites"
    case paused = "Paused"
    case unknown = "Unavailable or Unknown"

    public var id: Self { self }

    func includes(_ repository: Repository, favourite: Bool) -> Bool {
        switch self {
        case .all: true
        case .attention: repository.needsAttention
        case .unpublished: !repository.isPaused && !repository.isUnavailable && repository.hasUnpublishedBranch
        case .uncommitted: repository.tree?.isClean == false
        case .outgoing: (repository.remote.divergence?.ahead ?? 0) > 0
        case .incoming: (repository.remote.divergence?.behind ?? 0) > 0
        case .diverged: repository.remote.divergence?.isDiverged == true
        case .current: repository.isSynchronized
        case .favourites: favourite
        case .paused: repository.isPaused
        case .unknown: RepositoryList.statusGroup(repository).0 == "unknown"
            || (!repository.isPaused && repository.remote.issue?.isConfiguration != true && !repository.isSynchronized
                && (repository.localIssue != nil || repository.remote.issue != nil
                    || repository.remote.needsRemoteCheck || repository.remote.divergence == nil))
        }
    }
}

public enum RepositorySort: String, CaseIterable, Identifiable {
    case priority = "Status Priority"
    case nameAscending = "Name, A–Z"
    case nameDescending = "Name, Z–A"
    case activity = "Recent Activity"
    case commit = "Recent Local Commit"
    public var id: Self { self }
}

public enum RepositoryGrouping: String, CaseIterable, Identifiable {
    case status = "By Status"
    case folder = "By Monitored Folder"
    public var id: Self { self }
}

public enum CurrentRepositoryVisibility: String, CaseIterable, Identifiable {
    case show = "Show All"
    case collapse = "Collapse Up to Date"
    case hide = "Hide Up to Date"
    public var id: Self { self }
}

public struct RepositoryList {
    public struct Group: Identifiable {
        public let id: String
        public let name: String
        public var repositories: [Repository] = []
        public var attention: Int { repositories.filter(\.needsAttention).count }
    }

    public let groups: [Group]
    public let counts: [RepositoryFilter: Int]
    public let favourites: Set<String>
    public let hiddenCount: Int
    public let matchingCount: Int

    public init(repositories: [Repository], folders: [MonitoredFolder], favourites saved: [RepositoryPreference],
                query: String, filter: RepositoryFilter, sort: RepositorySort, grouping: RepositoryGrouping,
                visibility: CurrentRepositoryVisibility, separateFavourites: Bool,
                personalisations: [String: RepositoryPersonalisation] = [:]) {
        let identifiers = Set(saved.compactMap(\.identity))
        let savedPaths = Set(saved.filter { $0.identity == nil }.map(\.path))
        let allSavedPaths = Set(saved.map(\.path))
        let favourites = Set(repositories.lazy.filter { repository in
            if let identity = repository.identity {
                return identifiers.contains(identity) || savedPaths.contains(repository.path)
            }
            return allSavedPaths.contains(repository.path)
        }.map(\.path))
        self.favourites = favourites

        var roots: [String: MonitoredFolder] = [:]
        var rootNames: [String: [String]] = [:]
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        for folder in folders.sorted(by: { ($0.path.count, $0.path) > ($1.path.count, $1.path) }) {
            for path in folder.repositories {
                if roots[path] == nil { roots[path] = folder }
                if !search.isEmpty { rootNames[path, default: []].append(folder.name) }
            }
        }
        let matches = repositories.filter { repository in
            guard !search.isEmpty else { return true }
            var fields = [repository.name, repository.path, repository.tree?.branchLabel ?? "",
                          Self.statusGroup(repository).1, repository.remoteStatusLabel ?? ""]
            if let name = personalisations[repository.notificationID]?.customName { fields.append(name) }
            fields += rootNames[repository.path] ?? []
            for remote in repository.remoteLinks {
                fields.append(remote.name)
                if let address = remote.copyURL { fields.append(address) }
            }
            return fields.contains { $0.localizedCaseInsensitiveContains(search) }
        }
        var counts: [RepositoryFilter: Int] = [:]
        var selected: [Repository] = []
        for repository in matches {
            let favourite = favourites.contains(repository.path)
            for option in RepositoryFilter.allCases where option.includes(repository, favourite: favourite) {
                counts[option, default: 0] += 1
                if option == filter { selected.append(repository) }
            }
        }
        self.counts = counts
        matchingCount = selected.count

        let reveal = filter == .current || filter == .favourites
        let names = Dictionary(uniqueKeysWithValues: selected.map {
            ($0.path, personalisations[$0.notificationID]?.customName ?? $0.name)
        })
        let sorted = selected.sorted { Self.precedes($0, $1, sort: sort, names: names) }
        var byID: [String: Group] = [:]
        var hidden = 0
        for repository in sorted {
            let group: (String, String)
            if separateFavourites && favourites.contains(repository.path) {
                group = ("favourites", "Favourites")
            } else if !reveal && repository.isSynchronized && visibility != .show {
                if visibility == .hide {
                    hidden += 1
                    continue
                }
                group = ("collapsed-current", "Up to Date")
            } else if grouping == .folder, let root = roots[repository.path] {
                group = ("folder:" + root.path, root.name)
            } else if grouping == .folder {
                group = ("unassigned-folder", "Outside Monitored Folders")
            } else {
                group = Self.statusGroup(repository)
            }
            byID[group.0, default: Group(id: group.0, name: group.1)].repositories.append(repository)
        }
        hiddenCount = hidden
        let order = ["favourites"] + Self.statusOrder + ["unassigned-folder", "collapsed-current"]
        groups = byID.values.sorted {
            let left = order.firstIndex(of: $0.id) ?? 2
            let right = order.firstIndex(of: $1.id) ?? 2
            if left != right { return left < right }
            let nameOrder = $0.name.localizedStandardCompare($1.name)
            return nameOrder == .orderedSame ? $0.id < $1.id : nameOrder == .orderedAscending
        }
    }

    private static let statusOrder = ["attention", "unpublished", "upstream-missing", "no-upstream", "no-remote",
                                      "local-state", "unknown", "current", "paused"]

    static func statusGroup(_ repository: Repository) -> (String, String) {
        if repository.isPaused { return ("paused", "Paused") }
        if repository.isUnavailable || repository.localIssue == .folderUnavailable {
            return ("unknown", "Unavailable or Unknown")
        }
        if repository.needsAttention { return ("attention", "Needs Attention") }
        if repository.isSynchronized { return ("current", "Up to Date") }
        if repository.localIssue == nil {
            switch repository.remote.issue {
            case .noUpstream where repository.hasUnpublishedBranch: return ("unpublished", "Unpublished Branches")
            case .noUpstream: return ("no-upstream", "No Upstream")
            case .noRemote: return ("no-remote", "No Remote")
            case .upstreamMissing: return ("upstream-missing", "Missing Upstream")
            case .detached, .unborn: return ("local-state", "Local Branch State")
            default: break
            }
        }
        return ("unknown", "Unavailable or Unknown")
    }

    private static func precedes(_ left: Repository, _ right: Repository, sort: RepositorySort, names: [String: String]) -> Bool {
        switch sort {
        case .priority:
            let order = statusOrder
            let leftIndex = order.firstIndex(of: statusGroup(left).0)
            let rightIndex = order.firstIndex(of: statusGroup(right).0)
            if leftIndex != rightIndex, let leftIndex, let rightIndex { return leftIndex < rightIndex }
        case .activity, .commit:
            let lhs = (sort == .activity ? left.lastActivity ?? left.lastCommit : left.lastCommit) ?? .distantPast
            let rhs = (sort == .activity ? right.lastActivity ?? right.lastCommit : right.lastCommit) ?? .distantPast
            if lhs != rhs { return lhs > rhs }
        case .nameAscending, .nameDescending: break
        }
        let order = (names[left.path] ?? left.name).localizedStandardCompare(names[right.path] ?? right.name)
        if order == .orderedSame { return left.path < right.path }
        return order == (sort == .nameDescending ? .orderedDescending : .orderedAscending)
    }
}
