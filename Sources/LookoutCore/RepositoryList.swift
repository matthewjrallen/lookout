import Foundation

public enum RepositoryFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case all = "All Repositories"
    case attention = "Needs Attention"
    case unpublished = "Unpublished Branches"
    case uncommitted = "Uncommitted Changes"
    case outgoing = "Commits to Push"
    case incoming = "Commits to Pull"
    case diverged = "Diverged"
    case conflicts = "Conflicts"
    case current = "Up to Date"
    case favourites = "Favourites"
    case paused = "Paused"
    case unknown = "Unavailable or Unknown"

    public var id: Self { self }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        if value == "GitHub Repositories" { self = .all }
        else if let filter = Self(rawValue: value) { self = filter }
        else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown repository filter.") }
    }

    func includes(_ repository: Repository, favourite: Bool) -> Bool {
        switch self {
        case .all: true
        case .attention: repository.needsAttention
        case .unpublished: !repository.isPaused && !repository.isUnavailable && repository.hasUnpublishedBranch
        case .uncommitted: repository.tree?.isClean == false
        case .outgoing: (repository.remote.divergence?.ahead ?? 0) > 0
        case .incoming: (repository.remote.divergence?.behind ?? 0) > 0
        case .diverged: repository.remote.divergence?.isDiverged == true
        case .conflicts: (repository.tree?.conflicts ?? 0) > 0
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

public enum RepositorySort: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual = "Custom Order"
    case priority = "Status Priority"
    case nameAscending = "Name, A–Z"
    case nameDescending = "Name, Z–A"
    case activity = "Recent Activity"
    case commit = "Recent Local Commit"
    case originalName = "Original Repository Name"
    case modified = "Most Recently Modified"
    case changed = "Changed Files"
    case incoming = "Incoming Commits"
    case outgoing = "Outgoing Commits"
    public var id: Self { self }
}

public enum RepositoryGrouping: String, Codable, CaseIterable, Identifiable, Sendable {
    case status = "By Status"
    case folder = "By Monitored Folder"
    case custom = "Custom Groups"
    case parent = "Parent Folder"
    case none = "No Grouping"
    public var id: Self { self }
    public var title: String { self == .status ? "Git Status" : rawValue }
}

public enum CurrentRepositoryVisibility: String, Codable, CaseIterable, Identifiable, Sendable {
    case show = "Show All"
    case collapse = "Collapse Up to Date"
    case hide = "Hide Up to Date"
    public var id: Self { self }
}

public struct RepositoryList {
    public struct Group: Identifiable {
        public let id: String
        public let name: String
        public var definition: RepositoryGroupDefinition?
        public var repositories: [Repository] = []
        public var totals: (count: Int, attention: Int)?
        public var count: Int { totals?.count ?? repositories.count }
        public var attention: Int { totals?.attention ?? repositories.filter(\.needsAttention).count }
    }

    public let groups: [Group]
    public let counts: [RepositoryFilter: Int]
    public let favourites: Set<String>
    public let hiddenCount: Int
    public let matchingCount: Int

    public init(repositories: [Repository], folders: [MonitoredFolder], favourites saved: [RepositoryPreference],
                query: String, filter: RepositoryFilter, sort: RepositorySort, grouping: RepositoryGrouping,
                visibility: CurrentRepositoryVisibility, separateFavourites: Bool,
                personalisations: [String: RepositoryPersonalisation] = [:], organisation: RepositoryOrganisation = .init(),
                filters: RepositoriesFilter = .init(), display: RepositoryDisplayPreferences = .init()) {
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
        let groupsByID = Dictionary(organisation.groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tagsByID = Dictionary(organisation.tags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var totals: [String: (count: Int, attention: Int)] = [:]
        var names: [String: String] = [:]
        var assignments: [String: RepositoryGroupDefinition] = [:]
        var counts: [RepositoryFilter: Int] = [:]
        var selected: [Repository] = []
        for repository in repositories {
            let custom = personalisations.isEmpty ? nil : personalisations[repository.notificationID]
            let assigned = custom?.group.flatMap { groupsByID[$0] }
            assignments[repository.path] = assigned
            if grouping == .custom {
                let key = assigned.map { "custom:" + $0.id.uuidString } ?? "ungrouped"
                totals[key, default: (0, 0)].count += 1
                if repository.needsAttention { totals[key, default: (0, 0)].attention += 1 }
            }
            let tags = custom?.tags ?? []
            guard filters.group == nil || filters.group == assigned?.id else { continue }
            if !filters.tags.isEmpty {
                let matches = filters.matchesAllTags ? filters.tags.isSubset(of: tags) : !filters.tags.isDisjoint(with: tags)
                if !matches { continue }
            }
            let favourite = favourites.contains(repository.path)
            guard filters.additionalStatuses.allSatisfy({ $0.includes(repository, favourite: favourite) }) else { continue }
            if !search.isEmpty, !Self.matches(search, repository: repository, displayName: custom?.customName,
                                              group: assigned, tags: tags.compactMap { tagsByID[$0]?.name },
                                              roots: rootNames[repository.path] ?? []) { continue }
            for option in RepositoryFilter.allCases where option.includes(repository, favourite: favourite) {
                counts[option, default: 0] += 1
                if option == filter {
                    selected.append(repository)
                    if let name = custom?.customName { names[repository.path] = name }
                }
            }
        }
        self.counts = counts
        matchingCount = selected.count
        let order = Dictionary(organisation.manualOrder.enumerated().map { ($0.element, $0.offset) },
                               uniquingKeysWith: { first, _ in first })
        let ranks = sort == .manual ? Dictionary(selected.map {
            ($0.path, order[$0.notificationID] ?? Int.max)
        }, uniquingKeysWith: { first, _ in first }) : [:]
        let reveal = filter == .current || filter == .favourites
        let sorted = selected.sorted { left, right in
            if display.favouritesFirst, favourites.contains(left.path) != favourites.contains(right.path) {
                return favourites.contains(left.path)
            }
            return Self.precedes(left, right, sort: sort, names: names, ranks: ranks, reverse: display.reversesSort)
        }
        var byID: [String: Group] = [:]
        var hidden = 0
        for repository in sorted {
            let group: (String, String)
            let assigned = assignments[repository.path]
            if grouping == .custom {
                group = assigned.map { ("custom:" + $0.id.uuidString, $0.name) } ?? ("ungrouped", "Ungrouped")
            } else if grouping == .none {
                group = ("all", "Repositories")
            } else if separateFavourites && favourites.contains(repository.path) {
                group = ("favourites", "Favourites")
            } else if !reveal && repository.isSynchronized && visibility != .show && grouping != .parent {
                if visibility == .hide {
                    hidden += 1
                    continue
                }
                group = ("collapsed-current", "Up to Date")
            } else if grouping == .parent {
                let folder = URL(filePath: repository.path).deletingLastPathComponent()
                group = ("parent:" + folder.path, folder.lastPathComponent.isEmpty ? folder.path : folder.lastPathComponent)
            } else if grouping == .folder, let root = roots[repository.path] {
                group = ("folder:" + root.path, root.name)
            } else if grouping == .folder {
                group = ("unassigned-folder", "Outside Monitored Folders")
            } else {
                group = Self.statusGroup(repository)
            }
            byID[group.0, default: Group(id: group.0, name: group.1,
                                         definition: grouping == .custom ? assigned : nil, totals: totals[group.0])]
                .repositories.append(repository)
        }
        hiddenCount = hidden
        let sectionOrder = grouping == .custom
            ? organisation.groups.map { "custom:" + $0.id.uuidString } + ["ungrouped"]
            : ["favourites"] + Self.statusOrder + ["unassigned-folder", "collapsed-current"]
        let sectionRanks = Dictionary(sectionOrder.enumerated().map { ($0.element, $0.offset) },
                                      uniquingKeysWith: { first, _ in first })
        groups = byID.values.sorted {
            let left = sectionRanks[$0.id] ?? 2
            let right = sectionRanks[$1.id] ?? 2
            if left != right { return left < right }
            let nameOrder = $0.name.localizedStandardCompare($1.name)
            return nameOrder == .orderedSame ? $0.id < $1.id : nameOrder == .orderedAscending
        }
    }

    private static func matches(_ search: String, repository: Repository, displayName: String?,
                                group: RepositoryGroupDefinition?, tags: [String], roots: [String]) -> Bool {
            var fields = [repository.name, repository.path, repository.tree?.branchLabel ?? "",
                          Self.statusGroup(repository).1, repository.remoteStatusLabel ?? ""]
            if let displayName { fields.append(displayName) }
            if let group { fields.append(group.name) }
            fields += roots
            fields += tags
            fields += RepositoryFilter.allCases.dropFirst().filter {
                $0 != .favourites && $0.includes(repository, favourite: false)
            }.map(\.rawValue)
            for remote in repository.remoteLinks {
                fields.append(remote.name)
                if let address = remote.copyURL { fields.append(address) }
            }
            return fields.contains { $0.localizedCaseInsensitiveContains(search) }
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

    private static func precedes(_ left: Repository, _ right: Repository, sort: RepositorySort, names: [String: String],
                                 ranks: [String: Int], reverse: Bool) -> Bool {
        switch sort {
        case .priority:
            let order = statusOrder
            let leftIndex = order.firstIndex(of: statusGroup(left).0)
            let rightIndex = order.firstIndex(of: statusGroup(right).0)
            if leftIndex != rightIndex, let leftIndex, let rightIndex { return reverse ? leftIndex > rightIndex : leftIndex < rightIndex }
        case .activity, .commit, .modified:
            let lhs = date(left, sort: sort)
            let rhs = date(right, sort: sort)
            if lhs != rhs { return reverse ? lhs < rhs : lhs > rhs }
        case .manual, .changed, .incoming, .outgoing:
            let lhs = value(left, sort: sort, ranks: ranks)
            let rhs = value(right, sort: sort, ranks: ranks)
            if lhs != rhs { return (sort == .manual) != reverse ? lhs < rhs : lhs > rhs }
        case .originalName, .nameAscending, .nameDescending: break
        }
        let original = sort == .originalName
        let order = (original ? left.name : names[left.path] ?? left.name)
            .localizedStandardCompare(original ? right.name : names[right.path] ?? right.name)
        if order == .orderedSame { return left.path < right.path }
        return order == ((sort == .nameDescending) != reverse ? .orderedDescending : .orderedAscending)
    }

    private static func date(_ repository: Repository, sort: RepositorySort) -> Date {
        switch sort {
        case .activity: repository.lastActivity ?? repository.lastCommit ?? .distantPast
        case .modified: repository.lastModification ?? .distantPast
        default: repository.lastCommit ?? .distantPast
        }
    }

    private static func value(_ repository: Repository, sort: RepositorySort, ranks: [String: Int]) -> Int {
        switch sort {
        case .manual: ranks[repository.path] ?? Int.max
        case .changed: repository.tree?.changed ?? 0
        case .incoming: repository.remote.divergence?.behind ?? 0
        default: repository.remote.divergence?.ahead ?? 0
        }
    }
}
