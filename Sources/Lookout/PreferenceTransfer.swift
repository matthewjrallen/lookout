import Foundation
import KeyboardShortcuts
import LookoutCore

@MainActor
struct PreferenceTransfer {
    let preferences: Preferences
    let monitor: Monitor
    let applications: DeveloperApplications
    let github: GitHubStore?
    var io = PreferenceArchiveIO.shared
    var iconLibrary = RepositoryIconLibrary.shared

    func capture(_ categories: Set<PreferenceCategory>, recovery: Bool = false) -> PreferenceArchive {
        var archive = PreferenceArchive(lookoutVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "0.7.0")
        if categories.contains(.appearance) {
            archive.appearance = .init(theme: preferences.appearance, accessibility: preferences.statusAccessibility,
                                       menuBarIcon: preferences.menuBarIcon, showsAttentionCount: preferences.showCount)
        }
        if categories.contains(.display) {
            archive.display = .init(preferences: preferences.repositoryDisplay, filters: preferences.repositoryFilters,
                                    grouping: preferences.repositoryGrouping, sort: preferences.repositorySort,
                                    visibility: preferences.currentVisibility, separateFavourites: preferences.separateFavourites)
        }
        if categories.contains(.organisation) {
            var definitions = preferences.repositoryOrganisation
            if !recovery { definitions.manualOrder = [] }
            archive.organisation = definitions
            archive.collapsedGroups = Set(definitions.groups.lazy.filter {
                !preferences.isGroupExpanded("custom:" + $0.id.uuidString)
            }.map(\.id))
        }
        if categories.contains(.repositories) {
            let records = Dictionary(monitor.repositories.map { ($0.notificationID, $0) }, uniquingKeysWith: { first, _ in first })
            let favouritePaths = Set(preferences.favourites.map(\.path))
            let order = Dictionary(preferences.repositoryOrganisation.manualOrder.enumerated().map { ($0.element, $0.offset) },
                                   uniquingKeysWith: { first, _ in first })
            let identifiers = Set(preferences.personalisations.keys).union(preferences.monitoringOverrides.keys)
                .union(order.keys).union(records.values.filter { favouritePaths.contains($0.path) }.map(\.notificationID))
            archive.repositories = (recovery ? identifiers.union(records.keys) : identifiers).sorted().map { id in
                let repository = records[id]
                return .init(id: id, path: categories.contains(.paths) ? repository?.path : nil,
                             remoteIdentities: repository.map(PreferenceArchive.remoteIdentities) ?? [],
                             appearance: preferences.personalisations[id] ?? .init(),
                             monitoring: preferences.monitoringOverrides[id] ?? .init(), manualPosition: order[id],
                             favourite: repository.map { favouritePaths.contains($0.path) })
            }
        }
        if categories.contains(.monitoring) {
            archive.monitoring = .init(intervals: preferences.intervals, filesystemEvents: preferences.filesystemMonitoring)
        }
        if categories.contains(.notifications) {
            var choices = preferences.notifications
            choices.overrides = [:]
            choices.snoozedUntil = [:]
            archive.notifications = choices
        }
        if categories.contains(.github), let github { archive.github = .init(github.settings) }
        if categories.contains(.commits) {
            archive.commits = .init(settings: preferences.commitSettings, issueNaming: preferences.issueBranchNaming)
        }
        if categories.contains(.tools) {
            archive.developerApps = Dictionary(uniqueKeysWithValues: DeveloperApplicationKind.allCases.compactMap { kind in
                applications.configuredBundleIdentifier(kind).map { (kind.rawValue, $0) }
            })
        }
        if categories.contains(.shortcuts) {
            let shortcut = KeyboardShortcuts.getShortcut(for: .toggleLookout)
            archive.keyboardShortcut = .init(key: shortcut?.carbonKeyCode, modifiers: shortcut?.carbonModifiers)
        }
        if categories.contains(.paths) { archive.monitoredFolders = preferences.paths }
        return archive
    }

    func apply(_ archive: PreferenceArchive, categories: Set<PreferenceCategory>, mapping: [String: String],
               folders: Set<String>, replace: Bool, recovery: Bool = false) async throws {
        let mappingIDs = Array(mapping.values)
        guard Set(mappingIDs).count == mappingIDs.count else { throw PreferenceArchiveError.invalid }
        let current = Dictionary(monitor.repositories.map { ($0.notificationID, $0) }, uniquingKeysWith: { first, _ in first })
        var icons = [String: String]()
        if categories.contains(.repositories) {
            for (id, bytes) in archive.icons ?? [:] { icons[id] = try await iconLibrary.store(bytes) }
        }
        if categories.contains(.commits), let commits = archive.commits {
            guard let example = commits.issueNaming.name(number: 42, title: "Review preferences", labels: []),
                  await BranchIntelligence(git: GitClient()).isValidName(example) else { throw PreferenceArchiveError.invalid }
        }
        let approvedFolders = folders.intersection(Set(archive.monitoredFolders ?? []))
        let readable = await Task.detached(priority: .utility) {
            approvedFolders.sorted().filter { path in
                var directory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
                    && directory.boolValue && FileManager.default.isReadableFile(atPath: path)
            }
        }.value
        if !recovery {
            try await io.saveRecovery(capture(Set(PreferenceCategory.allCases), recovery: true), library: iconLibrary)
        }
        if categories.contains(.appearance), let appearance = archive.appearance {
            preferences.appearance = appearance.theme
            preferences.statusAccessibility = appearance.accessibility
            preferences.menuBarIcon = appearance.menuBarIcon
            preferences.showCount = appearance.showsAttentionCount
        }
        if categories.contains(.display), let display = archive.display {
            preferences.repositoryDisplay = display.preferences
            preferences.repositoryFilters = display.filters
            preferences.repositoryGrouping = display.grouping
            preferences.repositorySort = display.sort
            preferences.currentVisibility = display.visibility
            preferences.separateFavourites = display.separateFavourites
        }
        let groupMap: [UUID: UUID]
        let tagMap: [UUID: UUID]
        if categories.contains(.organisation), let organisation = archive.organisation {
            (groupMap, tagMap) = applyOrganisation(organisation, replace: replace)
            for group in organisation.groups {
                if let id = groupMap[group.id], replace || archive.collapsedGroups?.contains(group.id) == true {
                    preferences.setGroupExpanded("custom:" + id.uuidString, archive.collapsedGroups?.contains(group.id) != true)
                }
            }
        } else {
            groupMap = [:]
            tagMap = [:]
        }
        if categories.contains(.display), let filter = preferences.repositoryFilters.group {
            preferences.repositoryFilters.group = groupMap[filter] ?? filter
        }
        if categories.contains(.display) {
            preferences.repositoryFilters.tags = Set(preferences.repositoryFilters.tags.map { tagMap[$0] ?? $0 })
        }
        if categories.contains(.repositories), let records = archive.repositories {
            var personalisations = [String: RepositoryPersonalisation]()
            var monitoring = [String: RepositoryMonitoring]()
            var order: [(id: String, position: Int)] = []
            for record in records {
                let target = recovery ? record.id : mapping[record.id]
                guard let target, recovery || current[target] != nil else { continue }
                var value = record.appearance
                if let group = value.group { value.group = groupMap[group] ?? group }
                value.tags = value.tags.map { Set($0.map { tagMap[$0] ?? $0 }) }
                if case .image(let id) = value.icon { value.icon = icons[id].map(RepositoryIcon.image) ?? .automatic }
                personalisations[target] = value
                monitoring[target] = record.monitoring
                if let position = record.manualPosition { order.append((target, position)) }
                if let repository = current[target], let favourite = record.favourite, favourite || replace {
                    preferences.setFavourite(repository, favourite)
                }
            }
            if recovery {
                preferences.restoreRepositoryPreferences(personalisations: personalisations, monitoring: monitoring)
            } else {
                preferences.applyImportedPersonalisation(personalisations, replace: replace)
                for (id, value) in monitoring {
                    guard let repository = current[id] else { continue }
                    let local = preferences.monitoring(for: repository)
                    preferences.setMonitoring(replace ? value : .init(local: local.local ?? value.local,
                                                                     remote: local.remote ?? value.remote), for: repository)
                }
                let incoming = order.sorted { ($0.position, $0.id) < ($1.position, $1.id) }.map(\.id)
                let existing = preferences.repositoryOrganisation.manualOrder
                let existingIDs = Set(existing)
                let targets = Set(personalisations.keys)
                preferences.repositoryOrganisation.manualOrder = replace
                    ? existing.filter { !targets.contains($0) } + incoming
                    : existing + incoming.filter { !existingIDs.contains($0) }
            }
        }
        if !categories.isDisjoint(with: [.display, .organisation, .repositories]) {
            preferences.removeObsoleteAssignments()
        }
        if categories.contains(.monitoring), let monitoring = archive.monitoring {
            var schedule = monitoring.intervals
            schedule.local = min(300, max(15, schedule.local))
            schedule.remote = min(1800, max(60, schedule.remote))
            schedule.discovery = min(1800, max(60, schedule.discovery))
            preferences.intervals = schedule
            preferences.filesystemMonitoring = monitoring.filesystemEvents
        }
        if categories.contains(.notifications), var notification = archive.notifications {
            notification.enabled = preferences.notifications.enabled
            notification.overrides = preferences.notifications.overrides
            notification.snoozedUntil = preferences.notifications.snoozedUntil
            notification.validate()
            preferences.notifications = notification
        }
        if categories.contains(.github), let choices = archive.github, let github { choices.apply(to: &github.settings) }
        if categories.contains(.commits), let commits = archive.commits {
            var settings = commits.settings
            settings.remembersDrafts = preferences.commitSettings.remembersDrafts
            preferences.commitSettings = settings
            preferences.issueBranchNaming = commits.issueNaming
        }
        if categories.contains(.tools), let bundleIDs = archive.developerApps {
            for kind in DeveloperApplicationKind.allCases {
                if let id = bundleIDs[kind.rawValue] {
                    if replace || applications.configuredBundleIdentifier(kind) == nil {
                        applications.select(bundleIdentifier: id, as: kind)
                    }
                } else if replace { applications.clearChoice(kind) }
            }
        }
        if categories.contains(.shortcuts), let shortcut = archive.keyboardShortcut {
            if let key = shortcut.key, let modifiers = shortcut.modifiers {
                KeyboardShortcuts.setShortcut(.init(carbonKeyCode: key, carbonModifiers: modifiers), for: .toggleLookout)
            } else if replace { KeyboardShortcuts.setShortcut(nil, for: .toggleLookout) }
        }
        if categories.contains(.paths) {
            let prior = preferences.paths
            if recovery {
                for path in prior where !approvedFolders.contains(path) { preferences.remove(path) }
            }
            preferences.add(readable.map { URL(filePath: $0, directoryHint: .isDirectory) })
            if preferences.paths != prior { monitor.foldersChanged() }
        }
        monitor.monitoringOverridesChanged()
    }

    private func applyOrganisation(_ incoming: RepositoryOrganisation, replace: Bool) -> ([UUID: UUID], [UUID: UUID]) {
        if replace {
            var copy = incoming
            if copy.manualOrder.isEmpty { copy.manualOrder = preferences.repositoryOrganisation.manualOrder }
            preferences.repositoryOrganisation = copy
            return (Dictionary(uniqueKeysWithValues: copy.groups.map { ($0.id, $0.id) }),
                    Dictionary(uniqueKeysWithValues: copy.tags.map { ($0.id, $0.id) }))
        }
        var groupMap = [UUID: UUID]()
        var tagMap = [UUID: UUID]()
        for group in incoming.groups {
            if let local = preferences.repositoryOrganisation.groups.first(where: {
                $0.id == group.id || RepositoryOrganisation.equivalentNames($0.name, group.name)
            }) {
                groupMap[group.id] = local.id
            } else {
                preferences.saveGroup(group)
                groupMap[group.id] = group.id
            }
        }
        for tag in incoming.tags {
            if let local = preferences.repositoryOrganisation.tags.first(where: {
                $0.id == tag.id || RepositoryOrganisation.equivalentNames($0.name, tag.name)
            }) {
                tagMap[tag.id] = local.id
            } else {
                preferences.saveTag(tag)
                tagMap[tag.id] = tag.id
            }
        }
        return (groupMap, tagMap)
    }
}
