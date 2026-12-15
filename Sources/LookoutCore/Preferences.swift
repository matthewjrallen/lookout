import Foundation
import Observation

public struct RefreshIntervals: Codable, Equatable, Sendable {
    public var local: Int
    public var remote: Int
    public var discovery: Int
    public static let defaults = RefreshIntervals(local: 30, remote: 300, discovery: 300)
}

public enum MainInterfaceStartup: String, CaseIterable, Identifiable, Sendable {
    case menuBar, standalone, remember
    public var id: Self { self }
    public var title: String {
        switch self {
        case .menuBar: "Always launch in menu bar mode"
        case .standalone: "Always launch as a standalone window"
        case .remember: "Remember last presentation mode"
        }
    }

    public func opensWindow(lastWasStandalone: Bool, launchedAtLogin: Bool) -> Bool {
        self == .standalone || (self == .remember && lastWasStandalone && !launchedAtLogin)
    }
}

@MainActor @Observable
public final class Preferences {
    private let defaults: UserDefaults
    private var previousSessionDrafts: [String: CommitDraft] = [:]
    private var sessionDrafts: [String: CommitDraft] = [:]
    public var commitSettings: CommitSettings {
        didSet {
            defaults.set(try? PropertyListEncoder().encode(commitSettings), forKey: "commitSettings")
            if !commitSettings.remembersDrafts, oldValue.remembersDrafts {
                for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("commitDraft.") {
                    defaults.removeObject(forKey: key)
                }
            }
        }
    }

    private func draftKey(_ repository: Repository, branch: String) -> String {
        "commitDraft." + notificationFingerprint(repository.notificationID + "/" + branch)
    }

    public func commitDraft(for repository: Repository, branch: String) -> CommitDraft {
        let key = draftKey(repository, branch: branch)
        if let draft = sessionDrafts[key] { return draft }
        guard commitSettings.remembersDrafts, let data = defaults.data(forKey: key) else { return CommitDraft() }
        return (try? PropertyListDecoder().decode(CommitDraft.self, from: data)) ?? CommitDraft()
    }

    public func saveCommitDraft(_ draft: CommitDraft, for repository: Repository, branch: String) {
        let key = draftKey(repository, branch: branch)
        sessionDrafts[key] = draft
        let data = draft == CommitDraft() ? nil : try? PropertyListEncoder().encode(draft)
        defaults.set(commitSettings.remembersDrafts ? data : nil, forKey: key)
    }

    public func clearCommitDraft(for repository: Repository, branch: String) {
        let key = draftKey(repository, branch: branch) + ".previous"
        let draft = commitDraft(for: repository, branch: branch)
        previousSessionDrafts[key] = draft
        defaults.set(commitSettings.remembersDrafts ? try? PropertyListEncoder().encode(draft) : nil, forKey: key)
        saveCommitDraft(CommitDraft(), for: repository, branch: branch)
    }

    public func previousCommitDraft(for repository: Repository, branch: String) -> CommitDraft? {
        let key = draftKey(repository, branch: branch) + ".previous"
        if let draft = previousSessionDrafts[key] { return draft }
        guard commitSettings.remembersDrafts, let data = defaults.data(forKey: key) else { return nil }
        return try? PropertyListDecoder().decode(CommitDraft.self, from: data)
    }

    public var branches: BranchPreferences {
        didSet { defaults.set(try? PropertyListEncoder().encode(branches), forKey: "branches") }
    }
    public var issueBranchNaming: IssueBranchNaming {
        didSet { defaults.set(try? PropertyListEncoder().encode(issueBranchNaming), forKey: "issueBranchNaming") }
    }
    public private(set) var personalisations: [String: RepositoryPersonalisation] {
        didSet { defaults.set(try? PropertyListEncoder().encode(personalisations), forKey: "repositoryPersonalisation") }
    }
    public var repositoryOrganisation: RepositoryOrganisation {
        didSet { defaults.set(try? PropertyListEncoder().encode(repositoryOrganisation), forKey: "repositoryOrganisation") }
    }
    public var repositoryDisplay: RepositoryDisplayPreferences {
        didSet { defaults.set(try? PropertyListEncoder().encode(repositoryDisplay), forKey: "repositoryDisplay") }
    }
    public var repositoryFilters: RepositoriesFilter {
        didSet { defaults.set(try? PropertyListEncoder().encode(repositoryFilters), forKey: "repositoryFilters") }
    }
    public private(set) var monitoringOverrides: [String: RepositoryMonitoring] {
        didSet { defaults.set(try? PropertyListEncoder().encode(monitoringOverrides), forKey: "monitoringOverrides") }
    }

    public func monitoring(for repository: Repository) -> RepositoryMonitoring {
        monitoringOverrides[repository.notificationID] ?? .init()
    }

    public func setMonitoring(_ override: RepositoryMonitoring, for repository: Repository) {
        let value = override.validated
        monitoringOverrides[repository.notificationID] = value == .init() ? nil : value
    }

    public func applyImportedPersonalisation(_ values: [String: RepositoryPersonalisation], replace: Bool) {
        if replace {
            personalisations.merge(values) { _, imported in imported }
        } else {
            personalisations.merge(values) { local, imported in
                var merged = local
                if merged.name.isEmpty { merged.name = imported.name }
                if merged.icon == .automatic { merged.icon = imported.icon }
                merged.colour = local.colour ?? imported.colour
                merged.group = local.group ?? imported.group
                merged.tags = (local.tags ?? []).union(imported.tags ?? [])
                if merged.tags?.isEmpty == true { merged.tags = nil }
                return merged
            }
        }
        personalisations = personalisations.filter { $0.value != .init() }
    }

    public func restoreRepositoryPreferences(personalisations: [String: RepositoryPersonalisation],
                                             monitoring: [String: RepositoryMonitoring]) {
        self.personalisations = personalisations.filter { $0.value != .init() }
        monitoringOverrides = monitoring.filter { $0.value != .init() }.mapValues(\.validated)
    }
    private var temporaryGroupExpansion = [String: Bool]()

    @discardableResult public func saveGroup(_ definition: RepositoryGroupDefinition) -> Bool {
        var value = definition
        value.name = RepositoryOrganisation.normalisedName(value.name)
        guard !value.name.isEmpty, !repositoryOrganisation.groups.contains(where: {
            $0.id != value.id && RepositoryOrganisation.equivalentNames($0.name, value.name)
        }) else { return false }
        if let position = repositoryOrganisation.groups.firstIndex(where: { $0.id == value.id }) {
            repositoryOrganisation.groups[position] = value
        } else { repositoryOrganisation.groups.append(value) }
        return true
    }

    public func deleteGroup(_ id: UUID) {
        repositoryOrganisation.groups.removeAll { $0.id == id }
        if repositoryFilters.group == id { repositoryFilters.group = nil }
        personalisations = personalisations.compactMapValues {
            var value = $0
            if value.group == id { value.group = nil }
            return value == .init() ? nil : value
        }
    }

    public func removeObsoleteAssignments() {
        let groups = Set(repositoryOrganisation.groups.map(\.id))
        let tags = Set(repositoryOrganisation.tags.map(\.id))
        personalisations = personalisations.compactMapValues { custom in
            var value = custom
            if let group = value.group, !groups.contains(group) { value.group = nil }
            let surviving = (value.tags ?? []).intersection(tags)
            value.tags = surviving.isEmpty ? nil : surviving
            return value == .init() ? nil : value
        }
        if let group = repositoryFilters.group, !groups.contains(group) { repositoryFilters.group = nil }
        repositoryFilters.tags.formIntersection(tags)
    }

    @discardableResult public func saveTag(_ definition: RepositoryTag) -> Bool {
        var value = definition
        value.name = RepositoryOrganisation.normalisedName(value.name)
        guard !value.name.isEmpty, !repositoryOrganisation.tags.contains(where: {
            $0.id != value.id && RepositoryOrganisation.equivalentNames($0.name, value.name)
        }) else { return false }
        if let position = repositoryOrganisation.tags.firstIndex(where: { $0.id == value.id }) {
            repositoryOrganisation.tags[position] = value
        } else { repositoryOrganisation.tags.append(value) }
        return true
    }

    @discardableResult public func deleteUnusedTag(_ id: UUID) -> Bool {
        guard !personalisations.values.contains(where: { $0.tags?.contains(id) == true }) else { return false }
        repositoryOrganisation.tags.removeAll { $0.id == id }
        repositoryFilters.tags.remove(id)
        return true
    }

    public func updateOrganisation(for repositories: [Repository],
                                   change: (inout RepositoryPersonalisation) -> Void) {
        var values = personalisations
        for repository in repositories {
            let id = repository.notificationID
            var value = values[id] ?? .init()
            change(&value)
            if value.tags?.isEmpty == true { value.tags = nil }
            values[id] = value == .init() ? nil : value
        }
        personalisations = values
    }

    public func personalisation(for repository: Repository) -> RepositoryPersonalisation {
        personalisations[repository.notificationID] ?? .init()
    }

    public func displayName(for repository: Repository) -> String {
        personalisation(for: repository).customName ?? repository.name
    }

    public func setPersonalisation(_ value: RepositoryPersonalisation, for repository: Repository) {
        var value = value
        value.name = value.customName ?? ""
        if value.tags?.isEmpty == true { value.tags = nil }
        personalisations[repository.notificationID] = value == .init() ? nil : value
    }
    public private(set) var branchIssues: [String: [String: BranchIssue]] {
        didSet { defaults.set(try? PropertyListEncoder().encode(branchIssues), forKey: "branchIssues") }
    }

    public func issue(for repository: Repository, branch: String) -> BranchIssue? {
        branchIssues[repository.notificationID]?[branch]
    }

    public func associate(_ issue: BranchIssue?, with repository: Repository, branch: String) {
        var associations = branchIssues[repository.notificationID] ?? [:]
        associations[branch] = issue
        branchIssues[repository.notificationID] = associations.isEmpty ? nil : associations
    }
    public var notifications: NotificationPreferences {
        didSet { defaults.set(try? PropertyListEncoder().encode(notifications), forKey: "notifications") }
    }
    public var mainInterface: MainInterfaceStartup {
        didSet { defaults.set(mainInterface.rawValue, forKey: "mainInterface") }
    }
    public var lastInterfaceWasStandalone: Bool {
        didSet { defaults.set(lastInterfaceWasStandalone, forKey: "lastInterfaceWasStandalone") }
    }
    public var gitOperations: GitOperationPreferences {
        didSet { defaults.set(try? PropertyListEncoder().encode(gitOperations), forKey: "gitOperations") }
    }
    public var appearance: AppearancePreferences {
        didSet { appearance.save(to: defaults) }
    }
    public var statusAccessibility: StatusAccessibility {
        didSet { defaults.set(try? PropertyListEncoder().encode(statusAccessibility), forKey: "statusAccessibility") }
    }
    public var diffOptions: DiffOptions {
        didSet { defaults.set(try? PropertyListEncoder().encode(diffOptions), forKey: "inspectorDiffOptions") }
    }
    public var showCount: Bool { didSet { defaults.set(showCount, forKey: "showCount") } }
    public var menuBarIcon: MenuBarIcon { didSet { defaults.set(menuBarIcon.rawValue, forKey: "menuBarIcon") } }
    public var includesPreReleases: Bool { didSet { defaults.set(includesPreReleases, forKey: "includesPreReleases") } }
    public var intervals: RefreshIntervals {
        didSet {
            defaults.set(intervals.local, forKey: "localInterval")
            defaults.set(intervals.remote, forKey: "remoteInterval")
            defaults.set(intervals.discovery, forKey: "discoveryInterval")
        }
    }
    public private(set) var paths: [String] {
        didSet { defaults.set(paths, forKey: "monitoredFolders") }
    }

    public var filesystemMonitoring: Bool {
        didSet { defaults.set(filesystemMonitoring, forKey: "filesystemMonitoring") }
    }
    public var exclusions: DirectoryExclusions {
        didSet {
            defaults.set(exclusions.disabledDefaults.sorted(), forKey: "disabledDefaultExclusions")
            defaults.set(exclusions.names.sorted(), forKey: "excludedDirectoryNames")
            defaults.set(exclusions.paths.sorted(), forKey: "excludedDirectoryPaths")
        }
    }
    public private(set) var excluded: [RepositoryPreference] {
        didSet { defaults.set(try? PropertyListEncoder().encode(excluded), forKey: "excludedRepositories") }
    }
    private(set) var paused: [PausedRepository] {
        didSet { defaults.set(try? PropertyListEncoder().encode(paused), forKey: "pausedRepositories") }
    }

    public private(set) var favourites: [RepositoryPreference] {
        didSet { defaults.set(try? PropertyListEncoder().encode(favourites), forKey: "favouriteRepositories") }
    }
    public var repositorySort: RepositorySort { didSet { defaults.set(repositorySort.rawValue, forKey: "repositorySort") } }
    public var repositoryGrouping: RepositoryGrouping {
        didSet { defaults.set(repositoryGrouping.rawValue, forKey: "repositoryGrouping") }
    }
    public var currentVisibility: CurrentRepositoryVisibility {
        didSet { defaults.set(currentVisibility.rawValue, forKey: "currentRepositoryVisibility") }
    }
    public var separateFavourites: Bool { didSet { defaults.set(separateFavourites, forKey: "separateFavourites") } }
    public var focusSearch: Bool { didSet { defaults.set(focusSearch, forKey: "focusSearch") } }
    private var groupExpansion: [String: Bool] {
        didSet { defaults.set(groupExpansion, forKey: "repositoryGroupExpansion") }
    }
    private var repositoryWebsites: [SavedRepositoryWebsites] {
        didSet { defaults.set(try? PropertyListEncoder().encode(repositoryWebsites), forKey: "repositoryWebsites") }
    }

    public func websites(for repository: Repository) -> RepositoryWebsites {
        repositoryWebsites.first { $0.repository.matches(path: repository.path, identity: repository.identity) }?.websites
            ?? RepositoryWebsites()
    }

    public func setWebsites(_ websites: RepositoryWebsites, for repository: Repository) {
        repositoryWebsites.removeAll { $0.repository.matches(path: repository.path, identity: repository.identity) }
        if websites.development != nil || websites.live != nil {
            repositoryWebsites.append(SavedRepositoryWebsites(
                repository: RepositoryPreference(path: repository.path, identity: repository.identity), websites: websites
            ))
        }
    }

    public func setFavourite(_ repository: Repository, _ value: Bool) {
        favourites.removeAll { $0.matches(path: repository.path, identity: repository.identity) }
        if value { favourites.append(RepositoryPreference(path: repository.path, identity: repository.identity)) }
    }

    public func isGroupExpanded(_ id: String) -> Bool {
        let saved = repositoryDisplay.remembersGroups ? groupExpansion : temporaryGroupExpansion
        return saved[id] ?? (id != "collapsed-current")
    }

    public func setGroupExpanded(_ id: String, _ expanded: Bool) {
        if repositoryDisplay.remembersGroups { groupExpansion[id] = expanded }
        else { temporaryGroupExpansion[id] = expanded }
    }

    public init(defaults: UserDefaults = .standard, previewDefault: Bool = true) {
        statusAccessibility = defaults.data(forKey: "statusAccessibility")
            .flatMap { try? PropertyListDecoder().decode(StatusAccessibility.self, from: $0) } ?? .init()
        monitoringOverrides = defaults.data(forKey: "monitoringOverrides")
            .flatMap { try? PropertyListDecoder().decode([String: RepositoryMonitoring].self, from: $0) } ?? [:]
        repositoryOrganisation = defaults.data(forKey: "repositoryOrganisation")
            .flatMap { try? PropertyListDecoder().decode(RepositoryOrganisation.self, from: $0) } ?? .init()
        repositoryDisplay = defaults.data(forKey: "repositoryDisplay")
            .flatMap { try? PropertyListDecoder().decode(RepositoryDisplayPreferences.self, from: $0) } ?? .init()
        repositoryFilters = defaults.data(forKey: "repositoryFilters")
            .flatMap { try? PropertyListDecoder().decode(RepositoriesFilter.self, from: $0) } ?? .init()
        personalisations = defaults.data(forKey: "repositoryPersonalisation")
            .flatMap { try? PropertyListDecoder().decode([String: RepositoryPersonalisation].self, from: $0) } ?? [:]
        issueBranchNaming = defaults.data(forKey: "issueBranchNaming")
            .flatMap { try? PropertyListDecoder().decode(IssueBranchNaming.self, from: $0) } ?? IssueBranchNaming()
        branchIssues = defaults.data(forKey: "branchIssues")
            .flatMap { try? PropertyListDecoder().decode([String: [String: BranchIssue]].self, from: $0) } ?? [:]
        self.defaults = defaults
        commitSettings = defaults.data(forKey: "commitSettings")
            .flatMap { try? PropertyListDecoder().decode(CommitSettings.self, from: $0) } ?? CommitSettings()
        var notificationPreferences = defaults.data(forKey: "notifications").flatMap {
            try? PropertyListDecoder().decode(NotificationPreferences.self, from: $0)
        } ?? NotificationPreferences()
        notificationPreferences.validate()
        notifications = notificationPreferences
        mainInterface = defaults.string(forKey: "mainInterface").flatMap(MainInterfaceStartup.init(rawValue:)) ?? .menuBar
        lastInterfaceWasStandalone = defaults.bool(forKey: "lastInterfaceWasStandalone")
        branches = defaults.data(forKey: "branches").flatMap {
            try? PropertyListDecoder().decode(BranchPreferences.self, from: $0)
        } ?? BranchPreferences()
        gitOperations = defaults.data(forKey: "gitOperations").flatMap {
            try? PropertyListDecoder().decode(GitOperationPreferences.self, from: $0)
        } ?? GitOperationPreferences()
        appearance = AppearancePreferences(defaults: defaults)
        menuBarIcon = defaults.string(forKey: "menuBarIcon").flatMap(MenuBarIcon.init(rawValue:)) ?? .binoculars
        repositoryWebsites = defaults.data(forKey: "repositoryWebsites").flatMap {
            try? PropertyListDecoder().decode([SavedRepositoryWebsites].self, from: $0)
        } ?? []
        diffOptions = defaults.data(forKey: "inspectorDiffOptions").flatMap {
            try? PropertyListDecoder().decode(DiffOptions.self, from: $0)
        } ?? DiffOptions()
        defaults.register(defaults: [
            "showCount": true, "includesPreReleases": previewDefault,
            "separateFavourites": true, "focusSearch": true,
            "filesystemMonitoring": true, "localInterval": 30, "remoteInterval": 300, "discoveryInterval": 300
        ])
        filesystemMonitoring = defaults.bool(forKey: "filesystemMonitoring")
        var rules = DirectoryExclusions()
        rules.disabledDefaults = Set(defaults.stringArray(forKey: "disabledDefaultExclusions") ?? [])
        rules.names = Set(defaults.stringArray(forKey: "excludedDirectoryNames") ?? [])
        rules.paths = Set(defaults.stringArray(forKey: "excludedDirectoryPaths") ?? [])
        exclusions = rules
        func records(_ key: String) -> [RepositoryPreference] {
            guard let data = defaults.data(forKey: key) else { return [] }
            return (try? PropertyListDecoder().decode([RepositoryPreference].self, from: data)) ?? []
        }
        excluded = records("excludedRepositories")
        favourites = records("favouriteRepositories")
        repositorySort = RepositorySort(rawValue: defaults.string(forKey: "repositorySort") ?? "") ?? .priority
        repositoryGrouping = RepositoryGrouping(rawValue: defaults.string(forKey: "repositoryGrouping") ?? "") ?? .status
        currentVisibility = CurrentRepositoryVisibility(rawValue: defaults.string(forKey: "currentRepositoryVisibility") ?? "") ?? .show
        separateFavourites = defaults.bool(forKey: "separateFavourites")
        focusSearch = defaults.bool(forKey: "focusSearch")
        groupExpansion = defaults.dictionary(forKey: "repositoryGroupExpansion") as? [String: Bool] ?? [:]
        if let data = defaults.data(forKey: "pausedRepositories") {
            paused = (try? PropertyListDecoder().decode([PausedRepository].self, from: data)) ?? []
        } else {
            paused = []
        }
        showCount = defaults.bool(forKey: "showCount")
        includesPreReleases = defaults.bool(forKey: "includesPreReleases")
        paths = Array(Set((defaults.stringArray(forKey: "monitoredFolders") ?? []).map {
            RepositoryDiscovery.canonicalPath(URL(fileURLWithPath: $0))
        })).sorted()
        intervals = RefreshIntervals(
            local: max(15, defaults.integer(forKey: "localInterval")),
            remote: max(60, defaults.integer(forKey: "remoteInterval")),
            discovery: max(60, defaults.integer(forKey: "discoveryInterval"))
        )
    }

    @discardableResult
    public func add(_ urls: [URL]) -> Bool {
        let added = urls.map(RepositoryDiscovery.canonicalPath).filter { !paths.contains($0) }
        guard !added.isEmpty else { return false }
        paths = Array(Set(paths + added)).sorted()
        return true
    }

    public func remove(_ path: String) { paths.removeAll { $0 == path } }

    public func restoreGeneralDefaults() {
        showCount = true
        menuBarIcon = .binoculars
        focusSearch = true
        intervals = .defaults
        mainInterface = .menuBar
    }

    func setPaused(_ repository: Repository, _ value: Bool) {
        paused.removeAll { $0.preference.matches(path: repository.path, identity: repository.identity) }
        if value {
            let preference = RepositoryPreference(path: repository.path, identity: repository.identity)
            paused.append(PausedRepository(preference: preference, snapshot: repository))
        }
    }

    func exclude(_ repository: Repository) {
        excluded.removeAll { $0.matches(path: repository.path, identity: repository.identity) }
        excluded.append(RepositoryPreference(path: repository.path, identity: repository.identity))
    }

    func restore(_ record: RepositoryPreference) {
        excluded.removeAll { $0 == record }
        paused.removeAll { $0.preference.matches(path: record.path, identity: record.identity) }
    }

    func updatePaths(_ identities: [String: String]) {
        func updated(_ item: RepositoryPreference) -> RepositoryPreference {
            guard let identity = item.identity, let moved = identities[identity], moved != item.path else { return item }
            return RepositoryPreference(path: moved, identity: identity)
        }
        let movedExclusions = excluded.map(updated)
        let movedPauses = paused.map { item in
            var item = item
            item.preference = updated(item.preference)
            return item
        }
        let movedFavourites = favourites.map(updated)
        let movedWebsites = repositoryWebsites.map { item in
            SavedRepositoryWebsites(repository: updated(item.repository), websites: item.websites)
        }
        if favourites != movedFavourites { favourites = movedFavourites }
        if excluded != movedExclusions { excluded = movedExclusions }
        if paused != movedPauses { paused = movedPauses }
        if repositoryWebsites != movedWebsites { repositoryWebsites = movedWebsites }
    }

    func savedFolders() -> [MonitoredFolder] {
        let members = defaults.dictionary(forKey: "discoveredRepositories") as? [String: [String]] ?? [:]
        let canonical = Dictionary(members.map { key, paths in
            (RepositoryDiscovery.canonicalPath(URL(fileURLWithPath: key)), Set(paths.map {
                RepositoryDiscovery.canonicalPath(URL(fileURLWithPath: $0))
            }))
        }, uniquingKeysWith: { $0.union($1) })
        return paths.map { MonitoredFolder(path: $0, repositories: canonical[$0] ?? []) }
    }

    func saveMembership(_ folders: [MonitoredFolder]) {
        defaults.set(Dictionary(uniqueKeysWithValues: folders.map { ($0.path, $0.repositories.sorted()) }),
                     forKey: "discoveredRepositories")
    }
}
