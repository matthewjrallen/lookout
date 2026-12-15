import Darwin
import Foundation
import KeyboardShortcuts
import LookoutCore

enum PreferenceCategory: String, CaseIterable, Identifiable, Sendable {
    case appearance = "Appearance and Accessibility"
    case display = "Repository Display"
    case organisation = "Groups and Tags"
    case repositories = "Repository Personalisation and Intervals"
    case monitoring = "Global Monitoring"
    case notifications = "Notifications"
    case github = "GitHub Preferences"
    case commits = "Commit and Branch Preferences"
    case tools = "Developer Applications"
    case shortcuts = "Keyboard Shortcut"
    case paths = "Local Paths and Monitored Folders"
    var id: Self { self }
}

struct PreferenceArchive: Codable, Sendable {
    static let schema = 1
    var schemaVersion = schema
    var lookoutVersion: String
    var appearance: Appearance?
    var display: Display?
    var organisation: RepositoryOrganisation?
    var collapsedGroups: Set<UUID>?
    var repositories: [RepositoryRecord]?
    var icons: [String: Data]?
    var monitoring: GlobalMonitoring?
    var notifications: NotificationPreferences?
    var github: GitHubChoices?
    var commits: Commits?
    var developerApps: [String: String]?
    var keyboardShortcut: Shortcut?
    var monitoredFolders: [String]?

    struct Appearance: Codable, Sendable {
        var theme: AppearancePreferences
        var accessibility: StatusAccessibility
        var menuBarIcon: MenuBarIcon
        var showsAttentionCount: Bool
    }

    struct Display: Codable, Sendable {
        var preferences: RepositoryDisplayPreferences
        var filters: RepositoriesFilter
        var grouping: RepositoryGrouping
        var sort: RepositorySort
        var visibility: CurrentRepositoryVisibility
        var separateFavourites: Bool
    }

    struct GlobalMonitoring: Codable, Sendable {
        var intervals: RefreshIntervals
        var filesystemEvents: Bool
    }

    struct RepositoryRecord: Codable, Identifiable, Sendable {
        let id: String
        var path: String?
        var remoteIdentities: Set<String>
        var appearance: RepositoryPersonalisation
        var monitoring: RepositoryMonitoring
        var manualPosition: Int?
        var favourite: Bool?
    }

    struct Commits: Codable, Sendable {
        var settings: CommitSettings
        var issueNaming: IssueBranchNaming
    }

    struct Shortcut: Codable, Sendable {
        var key: Int?
        var modifiers: Int?
    }

    struct GitHubChoices: Codable, Sendable {
        var automatic: Bool
        var minutes: Int
        var showIssues: Bool
        var showPulls: Bool
        var showRuns: Bool
        var collapsed: Bool
        var button: Bool
        var assignPulls: Bool
        var assignIssues: Bool
        var draft: Bool

        @MainActor init(_ settings: GitHubSettings) {
            automatic = settings.automatic
            minutes = settings.minutes
            showIssues = settings.showIssues
            showPulls = settings.showPulls
            showRuns = settings.showRuns
            collapsed = settings.collapsed
            button = settings.button
            assignPulls = settings.assignPulls
            assignIssues = settings.assignIssues
            draft = settings.draft
        }

        @MainActor func apply(to settings: inout GitHubSettings) {
            settings.automatic = automatic
            settings.minutes = [5, 10, 15, 30, 60].contains(minutes) ? minutes : 5
            settings.showIssues = showIssues
            settings.showPulls = showPulls
            settings.showRuns = showRuns
            settings.collapsed = collapsed
            settings.button = button
            settings.assignPulls = assignPulls
            settings.assignIssues = assignIssues
            settings.draft = draft
        }
    }

    var categories: Set<PreferenceCategory> {
        var result = Set<PreferenceCategory>()
        if appearance != nil { result.insert(.appearance) }
        if display != nil { result.insert(.display) }
        if organisation != nil { result.insert(.organisation) }
        if repositories != nil { result.insert(.repositories) }
        if monitoring != nil { result.insert(.monitoring) }
        if notifications != nil { result.insert(.notifications) }
        if github != nil { result.insert(.github) }
        if commits != nil { result.insert(.commits) }
        if developerApps != nil { result.insert(.tools) }
        if keyboardShortcut != nil { result.insert(.shortcuts) }
        if monitoredFolders != nil { result.insert(.paths) }
        return result
    }

    static func remoteIdentities(_ repository: Repository) -> Set<String> {
        Set(repository.remoteLinks.compactMap { link in
            guard let url = link.webURL, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
                return nil
            }
            let endpoint = url.host?.lowercased() == "github.com" ? url.absoluteString.lowercased() : url.absoluteString
            return GitHubID.digest(endpoint)
        })
    }

    func matches(_ available: [Repository]) -> [String: [String]] {
        let byIdentity = Dictionary(available.map { ($0.notificationID, $0.path) }, uniquingKeysWith: { first, _ in first })
        let byPath = Dictionary(available.map { ($0.path, $0.notificationID) }, uniquingKeysWith: { first, _ in first })
        var byRemote = [String: Set<String>]()
        for repository in available {
            for remote in Self.remoteIdentities(repository) { byRemote[remote, default: []].insert(repository.notificationID) }
        }
        var candidates: [String: [String]] = [:]
        for record in repositories ?? [] {
            if byIdentity[record.id] != nil { candidates[record.id] = [record.id] }
            else if let path = record.path, let local = byPath[path],
                    record.remoteIdentities.isEmpty || record.remoteIdentities.contains(where: { byRemote[$0]?.contains(local) == true }) {
                candidates[record.id] = [local]
            } else {
                let local = record.remoteIdentities.reduce(into: Set<String>()) { $0.formUnion(byRemote[$1] ?? []) }
                candidates[record.id] = local.sorted()
            }
        }
        return candidates
    }

    func validate() throws {
        guard schemaVersion == Self.schema else { throw PreferenceArchiveError.version(schemaVersion) }
        let records = repositories ?? []
        let groups = organisation?.groups ?? []
        let tags = organisation?.tags ?? []
        guard lookoutVersion.utf8.count <= 60, !categories.isEmpty, records.count <= 5000,
              groups.count <= 500, tags.count <= 1000, (icons?.count ?? 0) <= 1000,
              Set(records.map(\.id)).count == records.count,
              Set(groups.map(\.id)).count == groups.count, Set(tags.map(\.id)).count == tags.count,
              records.allSatisfy({ record in
                  Self.digest(record.id) && record.remoteIdentities.count <= 24 && record.remoteIdentities.allSatisfy(Self.digest)
                      && record.appearance.name.utf8.count <= 600 && Self.validColour(record.appearance.colour)
                      && Self.validIcon(record.appearance.icon, images: icons ?? [:])
                      && (record.appearance.tags?.count ?? 0) <= 1000
                      && (record.path == nil || Self.validPath(record.path ?? "")) && record.monitoring == record.monitoring.validated
                      && (record.manualPosition.map { (0...100_000).contains($0) } ?? true)
              }),
              groups.allSatisfy({ Self.validName($0.name) && Self.validSymbol($0.symbol) && Self.validColour($0.colour) }),
              tags.allSatisfy({ Self.validName($0.name) && Self.validColour($0.colour) }),
              Set(groups.map { Self.comparable($0.name) }).count == groups.count,
              Set(tags.map { Self.comparable($0.name) }).count == tags.count,
              (monitoredFolders ?? []).count <= 1000, (monitoredFolders ?? []).allSatisfy(Self.validPath),
              (organisation?.manualOrder.count ?? 0) <= 5000,
              (organisation?.manualOrder ?? []).allSatisfy(Self.digest),
              (developerApps ?? [:]).count <= 3,
              (developerApps ?? [:]).values.allSatisfy({ $0.range(of: #"^[A-Za-z0-9._-]{1,150}\z"#, options: .regularExpression) != nil }),
              (notifications?.overrides.isEmpty ?? true), (notifications?.snoozedUntil.isEmpty ?? true)
        else { throw PreferenceArchiveError.invalid }
        if let shortcut = keyboardShortcut, let key = shortcut.key {
            guard (0...127).contains(key), let modifiers = shortcut.modifiers, (0...65_535).contains(modifiers) else {
                throw PreferenceArchiveError.invalid
            }
        }
        for (id, bytes) in icons ?? [:] {
            guard Self.digest(id), bytes.count <= 150_000, id == RepositoryIconLibrary.identifier(bytes),
                  (try? RepositoryIconLibrary.canonicalImage(bytes)) != nil else { throw PreferenceArchiveError.invalidImage }
        }
    }

    private static func comparable(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func digest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) }
    }

    private static func validPath(_ path: String) -> Bool { path.hasPrefix("/") && path.utf8.count < 4096 && !path.contains("\0") }
    private static func validName(_ name: String) -> Bool { !name.isEmpty && RepositoryOrganisation.normalisedName(name) == name }
    private static func validColour(_ value: String?) -> Bool {
        value.map { $0.utf8.count == 6 && UInt32($0, radix: 16) != nil } ?? true
    }
    private static func validSymbol(_ value: String) -> Bool {
        value.range(of: #"^[a-z0-9.]{1,100}\z"#, options: .regularExpression) != nil
    }
    private static func validIcon(_ icon: RepositoryIcon, images: [String: Data]) -> Bool {
        switch icon {
        case .automatic: true
        case .symbol(let symbol): validSymbol(symbol)
        case .image(let id): digest(id) && images[id] != nil
        }
    }
}

enum PreferenceArchiveError: LocalizedError {
    case version(Int), invalid, tooLarge, invalidImage
    var errorDescription: String? {
        switch self {
        case .version(let version): "Lookout cannot read preference format version \(version)."
        case .invalid: "This file contains invalid or duplicate preference data."
        case .tooLarge: "A preference file must be a regular JSON file under 20 MB."
        case .invalidImage: "The file contains an invalid repository icon."
        }
    }
}

actor PreferenceArchiveIO {
    static let shared = PreferenceArchiveIO()
    private let maxBytes = 20 * 1024 * 1024
    let recoveryURL: URL

    init(recoveryURL: URL = URL.applicationSupportDirectory
        .appending(path: (Bundle.main.bundleIdentifier ?? "com.matthewjrallen.lookout") + "/Preferences Recovery.json")) {
        self.recoveryURL = recoveryURL
    }

    func read(_ url: URL) throws -> PreferenceArchive {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw PreferenceArchiveError.tooLarge }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...Int64(maxBytes)).contains(info.st_size),
              let bytes = try handle.read(upToCount: maxBytes + 1), bytes.count <= maxBytes else {
            throw PreferenceArchiveError.tooLarge
        }
        let archive: PreferenceArchive
        do { archive = try JSONDecoder().decode(PreferenceArchive.self, from: bytes) }
        catch { throw PreferenceArchiveError.invalid }
        try archive.validate()
        return archive
    }

    func encode(_ input: PreferenceArchive, library: RepositoryIconLibrary = .shared) async throws -> Data {
        var archive = input
        var items = archive.repositories ?? []
        if archive.repositories != nil {
            var icons = [String: Data]()
            for index in items.indices {
                guard case .image(let id) = items[index].appearance.icon, icons[id] == nil else { continue }
                if let data = await library.imageData(id) { icons[id] = data }
                else { items[index].appearance.icon = .automatic }
            }
            archive.repositories = items
            archive.icons = icons
        }
        try archive.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bytes = try encoder.encode(archive)
        guard bytes.count <= maxBytes else { throw PreferenceArchiveError.tooLarge }
        return bytes
    }

    func saveRecovery(_ archive: PreferenceArchive, library: RepositoryIconLibrary = .shared) async throws {
        let data = try await encode(archive, library: library)
        try FileManager.default.createDirectory(at: recoveryURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: recoveryURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recoveryURL.path)
    }

    func recover() throws -> PreferenceArchive { try read(recoveryURL) }
}
