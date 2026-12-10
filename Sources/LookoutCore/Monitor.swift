import Foundation
import Observation

@MainActor @Observable
public final class Monitor {
    public private(set) var folders: [MonitoredFolder]
    public private(set) var repositories: [Repository] = []
    public private(set) var isRefreshing = false
    public private(set) var gitAvailable = true
    public private(set) var checkedCount = 0

    private let preferences: Preferences
    private let checker: any RepositoryChecking
    private var items: [String: Repository] = [:]
    private var revision = 0
    private var active: Scope = []
    private var queued: Scope = []
    private var explicitlyQueued = false
    private var schedule: Task<Void, Never>?
    private var localDue = Date.distantPast
    private var remoteDue = Date.distantPast
    private var discoveryDue = Date.distantPast
    private var started = false

    private struct Scope: OptionSet {
        let rawValue: Int
        static let local = Scope(rawValue: 1)
        static let remote = Scope(rawValue: 2)
        static let discovery = Scope(rawValue: 4)
        static let all: Scope = [.local, .remote, .discovery]
    }

    public init(preferences: Preferences, checker: any RepositoryChecking = GitClient()) {
        self.preferences = preferences
        self.checker = checker
        folders = preferences.savedFolders()
        gitAvailable = checker.isGitAvailable
        reconcileMembership()
    }

    public var summary: RepositorySummary { RepositorySummary(repositories) }
    public var lastChecked: Date? {
        repositories.lazy.compactMap { status in
            [status.localCheckedAt, status.remote.checkedAt].compactMap { $0 }.max()
        }.max()
    }

    public func start() {
        guard !started else { return }
        started = true
        enqueue(.all)
    }

    public func refresh() { enqueue(.all, force: true) }
    public func scan() { enqueue([.discovery, .local]) }
    public func didWake() { enqueue(.all) }

    public func intervalsChanged() {
        let now = Date()
        setDeadlines(for: .all, from: now)
        armSchedule()
    }

    public func foldersChanged() {
        revision += 1
        let old = Dictionary(uniqueKeysWithValues: folders.map { ($0.path, $0) })
        folders = preferences.paths.map { old[$0] ?? MonitoredFolder(path: $0) }
        reconcileMembership()
        preferences.saveMembership(folders)
        enqueue(.all, configChanged: true)
    }

    private func enqueue(_ requested: Scope, force: Bool = false, configChanged: Bool = false) {
        guard !folders.isEmpty else {
            schedule?.cancel()
            return
        }
        if isRefreshing {
            let remaining = configChanged ? requested : requested.subtracting(active)
            queued.formUnion(remaining)
            explicitlyQueued = explicitlyQueued || (force && remaining.contains(.remote))
            return
        }

        schedule?.cancel()
        active = requested
        isRefreshing = true
        checkedCount = 0
        let version = revision
        Task { await cycle(requested, force: force, version: version) }
    }

    private func cycle(_ scope: Scope, force: Bool, version: Int) async {
        if scope.contains(.discovery) {
            let snapshot = folders
            let discovered = await Task.detached(priority: .utility) {
                snapshot.map(RepositoryDiscovery.scan)
            }.value
            if revision == version {
                folders = discovered
                reconcileMembership()
                preferences.saveMembership(folders)
            }
        }

        // Avoid continuing a superseded refresh after folders are removed.
        if revision == version {
            await checkRepositories(fetch: scope.contains(.remote), force: force, version: version)
        }
        setDeadlines(for: scope, from: Date())
        let next = queued
        let manual = explicitlyQueued
        queued = []
        explicitlyQueued = false
        active = []
        isRefreshing = false

        if next.isEmpty {
            armSchedule()
        } else {
            enqueue(next, force: manual)
        }
    }

    private func reconcileMembership() {
        let paths = folders.reduce(into: Set<String>()) { $0.formUnion($1.repositories) }
        items = Dictionary(uniqueKeysWithValues: paths.map { ($0, items[$0] ?? Repository(path: $0)) })
        repositories = items.values.sorted {
            if $0.name.localizedStandardCompare($1.name) == .orderedSame { return $0.path < $1.path }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func checkRepositories(fetch: Bool, force: Bool, version: Int) async {
        gitAvailable = checker.isGitAvailable
        let checker = self.checker
        var remaining = repositories.makeIterator()
        var positions = Dictionary(uniqueKeysWithValues: repositories.enumerated().map { ($0.element.id, $0.offset) })
        await withTaskGroup(of: Repository.self) { group in
            for _ in 0..<3 {
                guard let repository = remaining.next() else { break }
                group.addTask { await checker.check(repository, fetch: fetch, force: force) }
            }
            while let result = await group.next() {
                guard revision == version else {
                    group.cancelAll()
                    break
                }
                if let index = positions.removeValue(forKey: result.id) {
                    items[result.id] = result
                    repositories[index] = result
                    checkedCount += 1
                }
                if let repository = remaining.next() {
                    group.addTask { await checker.check(repository, fetch: fetch, force: force) }
                }
            }
        }
    }

    private func setDeadlines(for scope: Scope, from date: Date) {
        let interval = preferences.intervals
        if scope.contains(.local) { localDue = date.addingTimeInterval(TimeInterval(interval.local)) }
        if scope.contains(.remote) { remoteDue = date.addingTimeInterval(TimeInterval(interval.remote)) }
        if scope.contains(.discovery) { discoveryDue = date.addingTimeInterval(TimeInterval(interval.discovery)) }
    }

    private func armSchedule() {
        schedule?.cancel()
        guard !folders.isEmpty, !isRefreshing else { return }
        let delay = max(0, min(localDue, remoteDue, discoveryDue).timeIntervalSinceNow)
        schedule = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), tolerance: .seconds(2)) } catch { return }
            guard let self else { return }
            let now = Date()
            var scope: Scope = .local
            if remoteDue <= now { scope.insert(.remote) }
            if discoveryDue <= now { scope.insert(.discovery) }
            enqueue(scope)
        }
    }
}
