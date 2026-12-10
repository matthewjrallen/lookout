import Foundation
import Observation

public struct RefreshIntervals: Equatable, Sendable {
    public var local: Int
    public var remote: Int
    public var discovery: Int
    public static let defaults = RefreshIntervals(local: 30, remote: 300, discovery: 300)
}

@MainActor @Observable
public final class Preferences {
    private let defaults: UserDefaults
    public var showCount: Bool { didSet { defaults.set(showCount, forKey: "showCount") } }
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

    public init(defaults: UserDefaults = .standard, previewDefault: Bool = true) {
        self.defaults = defaults
        defaults.register(defaults: [
            "showCount": true, "includesPreReleases": previewDefault,
            "localInterval": 30, "remoteInterval": 300, "discoveryInterval": 300
        ])
        showCount = defaults.bool(forKey: "showCount")
        includesPreReleases = defaults.bool(forKey: "includesPreReleases")
        paths = defaults.stringArray(forKey: "monitoredFolders") ?? []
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
        intervals = .defaults
    }

    func savedFolders() -> [MonitoredFolder] {
        let members = defaults.dictionary(forKey: "discoveredRepositories") as? [String: [String]] ?? [:]
        return paths.map { MonitoredFolder(path: $0, repositories: Set(members[$0] ?? [])) }
    }

    func saveMembership(_ folders: [MonitoredFolder]) {
        defaults.set(Dictionary(uniqueKeysWithValues: folders.map { ($0.path, $0.repositories.sorted()) }),
                     forKey: "discoveredRepositories")
    }
}
