import Foundation
import Observation

@MainActor @Observable
public final class Monitor {
    public private(set) var folders: [MonitoredFolder]
    public private(set) var repositories: [Repository] = []
    public private(set) var excludedAvailability: [String: Bool] = [:]
    public var isRefreshing: Bool { localRefreshing || remoteRefreshing }
    public private(set) var localRefreshing = false
    private var remoteRefreshing = false
    public private(set) var gitAvailable = true
    public private(set) var checkedCount = 0

    private let preferences: Preferences
    private let checker: any RepositoryChecking
    private let watcher: any FilesystemWatching
    private var items: [String: Repository] = [:]
    private var metadataOwners: [String: Set<String>] = [:]
    private var revision = 0
    private var active: Scope = []
    private var queued: Scope = []
    private var explicitlyQueued = false
    private var schedule: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var remoteWork: Task<Void, Never>?
    private var queuedRemoteForce = false
    private var queuedRemotePaths: Set<String> = []
    private var scheduledRemoteChecks: Set<String> = []
    private var localAttempts: [String: Date] = [:]
    private var remoteAttempts: [String: Date] = [:]
    private var remoteAfterWake = Date.distantPast
    private var resumed: Set<String> = []
    private var revisions: [String: Int] = [:]
    private var operationDirectories: Set<String> = []
    private var operationPaths: Set<String> = []
    private var operationRevisions: [String: Int] = [:]
    private var batch: RemoteFetchBatch?
    private var eventTimer: Task<Void, Never>?
    private var bufferedEvents: [FilesystemEvent] = []
    private var readyChecks: Set<String> = []
    private var modificationTimes: [String: Date] = [:]
    private var readyScans: Set<String> = []
    private var firstEvent: ContinuousClock.Instant?
    private var localDue = Date.distantPast
    private var remoteDue = Date.distantPast
    private var discoveryDue = Date.distantPast
    private var started = false
    private var sleeping = false

    private struct Scope: OptionSet {
        let rawValue: Int
        static let local = Scope(rawValue: 1)
        static let remote = Scope(rawValue: 2)
        static let discovery = Scope(rawValue: 4)
        static let all: Scope = [.local, .remote, .discovery]
    }

    public init(preferences: Preferences, checker: any RepositoryChecking = GitClient(),
                watcher: (any FilesystemWatching)? = nil) {
        self.preferences = preferences
        self.checker = checker
        self.watcher = watcher ?? FilesystemEvents()
        folders = preferences.savedFolders()
        gitAvailable = checker.isGitAvailable
        reconcileMembership()
    }

    public func repositoryCount(in folder: MonitoredFolder) -> Int {
        folder.repositories.reduce(into: 0) { if items[$1] != nil { $0 += 1 } }
    }

    public var summary: RepositorySummary { RepositorySummary(repositories) }
    public var lastChecked: Date? {
        repositories.lazy.compactMap { status in
            [status.localCheckedAt, status.remote.checkedAt, status.lastExplicitFetch].compactMap { $0 }.max()
        }.max()
    }

    public func start() {
        guard !started else { return }
        started = true
        updateWatches()
        enqueue(.all)
    }

    public func refresh() { enqueue(.all, force: true) }
    public func refresh(_ repository: Repository) {
        guard let current = items[repository.path], !current.isPaused, !current.isUnavailable else { return }
        readyChecks.insert(current.path)
        resumed.insert(current.path)
        enqueue([])
    }

    func operationRepository(_ target: GitOperationTarget) -> Repository? {
        guard let repository = items[target.path], !repository.isPaused, !repository.isUnavailable,
              repository.identity == nil || repository.identity == target.identity else { return nil }
        return repository
    }

    public func operationIsActive(_ repository: Repository) -> Bool {
        operationPaths.contains(repository.path) ||
            repository.layout.map { operationDirectories.contains($0.commonDirectory) } == true
    }

    func beginOperation(_ target: GitOperationTarget) {
        operationDirectories.insert(target.layout.commonDirectory)
        operationPaths.insert(target.path)
        for repository in repositories where operationIsActive(repository) {
            operationRevisions[repository.path, default: 0] += 1
        }
    }

    func finishOperation(_ target: GitOperationTarget, result: GitOperationResult,
                         service: GitOperationService) async -> Repository? {
        let affected = repositories.filter {
            !$0.isUnavailable && !$0.isPaused &&
                ($0.path == target.path || $0.layout?.commonDirectory == target.layout.commonDirectory)
        }
        for repository in affected {
            let updated = await service.reconcile(repository, observation: result.observation)
            guard let item = items[updated.path], !item.isPaused, !item.isUnavailable, item.identity == updated.identity,
                  let index = repositories.firstIndex(where: { $0.path == updated.path }) else { continue }
            items[updated.path] = updated
            repositories[index] = updated
            revisions[updated.path, default: 0] += 1
        }
        operationDirectories.remove(target.layout.commonDirectory)
        operationPaths.remove(target.path)
        updateWatches()
        armSchedule()
        return operationRepository(target)
    }

    func refreshAfterOperation(_ target: GitOperationTarget) {
        guard let current = operationRepository(target) else { return }
        readyChecks.insert(current.path)
        resumed.insert(current.path)
        enqueue([], retainIfBusy: true)
    }

    public func scan() { enqueue(.discovery, retainIfBusy: true) }

    public func willSleep() {
        sleeping = true
        invalidateWork()
        schedule?.cancel()
        eventTimer?.cancel()
        firstEvent = nil
        bufferedEvents = []
        readyChecks = []
        readyScans = []
        queued = []
        explicitlyQueued = false
        queuedRemoteForce = false
        queuedRemotePaths = []
        scheduledRemoteChecks = []
        resumed = []
        watcher.stop()
    }

    public func didWake() {
        guard started else { return }
        sleeping = false
        remoteDue = Date().addingTimeInterval(8)
        remoteAfterWake = remoteDue
        updateWatches()
        enqueue([.discovery, .local], retainIfBusy: true)
    }

    public func volumesChanged() {
        guard started, !sleeping else { return }
        updateWatches()
        enqueue([.discovery, .local], retainIfBusy: true)
    }

    public func intervalsChanged() {
        setDeadlines(for: .all, from: Date())
        armSchedule()
    }

    public func monitoringOverridesChanged() { armSchedule() }

    public func filesystemMonitoringChanged() {
        updateWatches()
        if preferences.filesystemMonitoring { enqueue([.discovery, .local]) }
    }

    public func foldersChanged() {
        invalidateWork()
        let old = Dictionary(uniqueKeysWithValues: folders.map { ($0.path, $0) })
        folders = preferences.paths.map { old[$0] ?? MonitoredFolder(path: $0) }
        reconcileMembership()
        preferences.saveMembership(folders)
        updateWatches()
        enqueue(.all, retainIfBusy: true)
    }

    public func exclusionsChanged() {
        invalidateWork()
        reconcileMembership()
        updateWatches()
        enqueue([.discovery, .local], retainIfBusy: true)
    }

    public func setPaused(_ path: String, _ paused: Bool) {
        guard let repository = items[path] else { return }
        preferences.setPaused(repository, paused)
        invalidateWork()
        reconcileMembership()
        updateWatches()
        if paused {
            if localRefreshing { enqueue(active, retainIfBusy: true) }
        } else {
            readyChecks.insert(path)
            resumed.insert(path)
            enqueue(active, retainIfBusy: true)
        }
    }

    public func exclude(_ path: String) {
        guard let repository = items[path] else { return }
        preferences.exclude(repository)
        excludedAvailability[repository.identity ?? path] = !repository.isUnavailable
        exclusionsChanged()
    }

    public func restore(_ record: RepositoryPreference) {
        preferences.restore(record)
        excludedAvailability.removeValue(forKey: record.id)
        invalidateWork()
        reconcileMembership()
        updateWatches()
        resumed.insert(record.path)
        readyChecks.insert(record.path)
        enqueue(.discovery, retainIfBusy: true)
    }

    private func invalidateWork() {
        revision += 1
        work?.cancel()
        remoteWork?.cancel()
        if let batch { Task { await batch.cancel() } }
    }

    private func enqueue(_ requested: Scope, force: Bool = false, retainIfBusy: Bool = false) {
        guard !sleeping, !folders.isEmpty || !preferences.excluded.isEmpty else {
            schedule?.cancel()
            return
        }
        if localRefreshing {
            let remaining = retainIfBusy ? requested : requested.subtracting(active)
            queued.formUnion(remaining)
            explicitlyQueued = explicitlyQueued || (force && remaining.contains(.remote))
            return
        }

        schedule?.cancel()
        active = requested
        localRefreshing = true
        checkedCount = 0
        let version = revision
        let checks = readyChecks
        let scans = readyScans
        readyChecks = []
        readyScans = []
        let resumed = self.resumed
        self.resumed = []
        let scheduledRemotes = scheduledRemoteChecks
        scheduledRemoteChecks = []
        let batch = RemoteFetchBatch()
        if !(checker is any IndependentRemoteChecking) { self.batch = batch }
        work = Task {
            await cycle(requested, force: force, version: version, checks: checks, scans: scans, resumed: resumed,
                        scheduledRemotes: scheduledRemotes, batch: batch)
        }
    }

    private func cycle(_ scope: Scope, force: Bool, version: Int, checks: Set<String>, scans: Set<String>,
                       resumed: Set<String>, scheduledRemotes: Set<String>, batch: RemoteFetchBatch) async {
        var selected = checks
        if scope.contains(.discovery) || !scans.isEmpty {
            let snapshot = folders
            let rules = preferences.exclusions
            let excluded = preferences.excluded
            let all = scope.contains(.discovery)
            let discovery = Task.detached(priority: .utility) {
                let folders = snapshot.map { folder in
                    all || scans.contains(folder.path)
                        ? RepositoryDiscovery.scan(folder, exclusions: rules, cancelled: { Task.isCancelled }) : folder
                }
                let existence = excluded.map { record in
                    let marker = URL(fileURLWithPath: record.path).appendingPathComponent(".git")
                    return RepositoryDiscovery.markerState(marker) == .available
                        && record.matches(path: record.path, identity: RepositoryDiscovery.identity(at: record.path))
                }
                return (folders, existence)
            }
            let (discovered, existence) = await withTaskCancellationHandler {
                await discovery.value
            } onCancel: { discovery.cancel() }
            if revision == version {
                let previous = items
                folders = discovered
                let identities = folders.flatMap { $0.identities }.sorted { $0.key > $1.key }
                preferences.updatePaths(Dictionary(identities.map { ($0.value, $0.key) }, uniquingKeysWith: { _, path in path }))
                excludedAvailability = Dictionary(zip(excluded.map(\.id), existence), uniquingKeysWith: { _, exists in exists })
                for record in preferences.excluded where folders.contains(where: {
                    $0.repositories.contains(record.path) && !$0.unavailableRepositories.contains(record.path)
                        && record.matches(path: record.path, identity: $0.identities[record.path])
                }) {
                    excludedAvailability[record.id] = true
                }
                reconcileMembership()
                updateWatches()
                preferences.saveMembership(folders)
                for repository in repositories where previous[repository.path]?.isUnavailable != false
                    || previous[repository.path]?.identity != repository.identity {
                    selected.insert(repository.path)
                }
            }
        }

        let independent = checker as? any IndependentRemoteChecking
        if revision == version {
            await checkRepositories(
                fetch: independent == nil && (scope.contains(.remote) || !resumed.isEmpty), force: force || !resumed.isEmpty,
                selected: scope.contains(.local) || scope.contains(.remote) ? nil : selected,
                version: version, batch: batch, scheduledFetch: independent == nil ? scheduledRemotes : []
            )
        }
        if revision == version {
            setDeadlines(for: independent == nil ? scope : scope.subtracting(.remote), from: Date())
            if let independent {
                if scope.contains(.remote) {
                    startRemote(independent, force: force)
                } else if !resumed.isEmpty {
                    startRemote(independent, force: true, paths: resumed)
                }
                if !scope.contains(.remote), !scheduledRemotes.isEmpty {
                    startRemote(independent, force: false, paths: scheduledRemotes.subtracting(resumed))
                }
            }
        }
        let next = queued
        let manual = explicitlyQueued
        queued = []
        explicitlyQueued = false
        active = []
        localRefreshing = false
        work = nil
        if independent == nil { self.batch = nil }

        if next.isEmpty && readyChecks.isEmpty && readyScans.isEmpty && scheduledRemoteChecks.isEmpty {
            armSchedule()
        } else {
            enqueue(next, force: manual)
        }
    }

    private func reconcileMembership() {
        var paths = Set<String>()
        var available = Set<String>()
        var identities: [String: String] = [:]
        for folder in folders {
            paths.formUnion(folder.repositories)
            available.formUnion(folder.repositories.subtracting(folder.unavailableRepositories))
            identities.merge(folder.identities) { current, _ in current }
        }
        let rules = preferences.exclusions
        var next: [String: Repository] = [:]
        for path in paths where !rules.contains(path) {
            let identity = identities[path] ?? items[path]?.identity
            guard !preferences.excluded.contains(where: { $0.matches(path: path, identity: identity) }) else { continue }
            let pause = preferences.paused.first { $0.preference.matches(path: path, identity: identity) }
            var repository = items[path] ?? Repository(path: path)
            if let old = repository.identity, let identity, old != identity { repository = Repository(path: path) }
            if repository.tree == nil, let snapshot = pause?.snapshot {
                repository.tree = snapshot.tree
                repository.localCheckedAt = snapshot.localCheckedAt
                repository.localIssue = snapshot.localIssue
                repository.remote = snapshot.remote
                repository.developmentRemotes = snapshot.developmentRemotes
                repository.localStatusFingerprint = snapshot.localStatusFingerprint
                repository.lastActivity = snapshot.lastActivity
                repository.lastCommit = snapshot.lastCommit
                repository.lastExplicitFetch = snapshot.lastExplicitFetch
                if snapshot.path == path { repository.layout = snapshot.layout }
            }
            repository.identity = identity
            repository.isPaused = pause != nil
            repository.isUnavailable = !available.contains(path)
            next[path] = repository
        }
        modificationTimes = modificationTimes.filter { next[$0.key] != nil && next[$0.key]?.identity == items[$0.key]?.identity }
        localAttempts = localAttempts.filter { next[$0.key] != nil && next[$0.key]?.identity == items[$0.key]?.identity }
        remoteAttempts = remoteAttempts.filter { next[$0.key] != nil && next[$0.key]?.identity == items[$0.key]?.identity }
        items = next
        revisions = revisions.filter { next[$0.key] != nil }
        operationRevisions = operationRevisions.filter { next[$0.key] != nil || operationPaths.contains($0.key) }
        repositories = items.values.sorted {
            if $0.name.localizedStandardCompare($1.name) == .orderedSame { return $0.path < $1.path }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func checkRepositories(fetch: Bool, force: Bool, selected: Set<String>?, version: Int,
                                   batch: RemoteFetchBatch, scheduledFetch: Set<String>) async {
        gitAvailable = checker.isGitAvailable
        let checker = self.checker
        let snapshot = repositories
        let operationVersions = operationRevisions
        var remaining = snapshot.filter {
            !$0.isPaused && !$0.isUnavailable && !operationIsActive($0) && (selected?.contains($0.path) ?? true)
        }.makeIterator()
        let positions = Dictionary(uniqueKeysWithValues: repositories.enumerated().map { ($0.element.id, $0.offset) })
        await withTaskGroup(of: Repository.self) { group in
            for _ in 0..<3 {
                guard let repository = remaining.next() else { break }
                localAttempts[repository.path] = Date()
                let fetch = fetch || scheduledFetch.contains(repository.path)
                if fetch { remoteAttempts[repository.path] = Date() }
                group.addTask { await checker.check(repository, fetch: fetch, force: force, batch: batch) }
            }
            while let result = await group.next() {
                guard revision == version else {
                    group.cancelAll()
                    break
                }
                if let index = positions[result.id], operationVersions[result.path] == operationRevisions[result.path],
                   !operationIsActive(result) {
                    // A fetch may have completed while this local snapshot was being read.
                    var result = result
                    if let date = modificationTimes[result.path] {
                        result.lastModification = max(result.lastModification ?? .distantPast, date)
                        result.lastActivity = max(result.lastActivity ?? .distantPast, date)
                    }
                    if let current = items[result.path], current.remote.upstream == result.remote.upstream,
                       current.remote != snapshot[index].remote,
                       checker is any IndependentRemoteChecking {
                        result.remote = current.remote
                        readyChecks.insert(result.path)
                    }
                    items[result.id] = result
                    repositories[index] = result
                    revisions[result.id, default: 0] += 1
                    checkedCount += 1
                }
                if let repository = remaining.next() {
                    localAttempts[repository.path] = Date()
                    let fetch = fetch || scheduledFetch.contains(repository.path)
                    if fetch { remoteAttempts[repository.path] = Date() }
                    group.addTask { await checker.check(repository, fetch: fetch, force: force, batch: batch) }
                }
            }
        }
        if revision == version { updateWatches() }
    }

    private func startRemote(_ checker: any IndependentRemoteChecking, force: Bool, paths: Set<String>? = nil) {
        guard !sleeping else { return }
        if remoteRefreshing {
            if let paths { queuedRemotePaths.formUnion(paths) }
            else { queuedRemoteForce = queuedRemoteForce || force }
            return
        }
        let eligible = repositories.filter {
            !$0.isPaused && !$0.isUnavailable && !operationIsActive($0) && $0.remote.upstream?.remote != nil
                && $0.remote.upstream?.remote != "." && (paths?.contains($0.path) ?? true)
        }
        guard !eligible.isEmpty else {
            if paths == nil { setDeadlines(for: .remote, from: Date()) }
            return
        }
        remoteRefreshing = true
        let batch = RemoteFetchBatch()
        self.batch = batch
        let version = revision
        let operationVersions = operationRevisions
        remoteWork = Task {
            var remaining = eligible.makeIterator()
            await withTaskGroup(of: (String, RemoteObservation?).self) { group in
                for _ in 0..<2 {
                    guard let repository = remaining.next() else { break }
                    remoteAttempts[repository.path] = Date()
                    group.addTask { (repository.path, await checker.observeRemote(repository, force: force, batch: batch)) }
                }
                while let (path, observation) = await group.next() {
                    guard revision == version else {
                        group.cancelAll()
                        break
                    }
                    if let observation {
                        await apply(observation, path: path, version: version, operationVersion: operationVersions[path],
                                    checker: checker)
                    }
                    if let repository = remaining.next() {
                        remoteAttempts[repository.path] = Date()
                        group.addTask { (repository.path, await checker.observeRemote(repository, force: force, batch: batch)) }
                    }
                }
            }
            remoteRefreshing = false
            remoteWork = nil
            self.batch = nil
            if revision == version, paths == nil { setDeadlines(for: .remote, from: Date()) }
            if queuedRemoteForce || !queuedRemotePaths.isEmpty {
                let paths = queuedRemoteForce ? nil : queuedRemotePaths
                queuedRemoteForce = false
                queuedRemotePaths = []
                startRemote(checker, force: true, paths: paths)
            }
            armSchedule()
        }
    }

    private func apply(_ observation: RemoteObservation, path: String, version: Int, operationVersion: Int?,
                       checker: any IndependentRemoteChecking) async {
        // Retry the comparison against a newer local snapshot if an event arrived during the comparison.
        for _ in 0..<3 {
            guard version == revision, operationVersion == operationRevisions[path], let sample = items[path],
                  !sample.isPaused, !sample.isUnavailable, !operationIsActive(sample) else { return }
            let generation = revisions[path]
            guard let remote = await checker.applyRemote(observation, to: sample) else { return }
            guard version == revision, operationVersion == operationRevisions[path] else { return }
            guard generation == revisions[path], let index = repositories.firstIndex(where: { $0.path == path }) else { continue }
            var result = sample
            result.remote = remote
            items[path] = result
            repositories[index] = result
            return
        }
    }

    private func updateWatches() {
        guard started, !sleeping, preferences.filesystemMonitoring else {
            watcher.stop()
            return
        }
        var roots = Set(folders.filter { $0.availability != .unavailable }.map(\.path))
        metadataOwners = [:]
        for repository in repositories where !repository.isPaused && !repository.isUnavailable {
            let metadata = repository.layout.map { [$0.directory, $0.commonDirectory] } ?? [repository.path + "/.git"]
            for directory in Set(metadata) {
                metadataOwners[directory, default: []].insert(repository.path)
                roots.insert(directory)
            }
        }
        watcher.watch(roots) { [weak self] events in self?.receive(events) }
    }

    private func receive(_ events: [FilesystemEvent]) {
        guard !sleeping, preferences.filesystemMonitoring else { return }
        if bufferedEvents.count + events.count > 8192 {
            bufferedEvents = [FilesystemEvent(path: "/", requiresReconciliation: true)]
        } else {
            bufferedEvents.append(contentsOf: events)
        }
        let now = ContinuousClock.now
        let began = firstEvent ?? now
        firstEvent = began
        eventTimer?.cancel()
        eventTimer = Task { [weak self] in
            do { try await Task.sleep(until: min(now + .milliseconds(500), began + .seconds(1)), clock: .continuous) }
            catch { return }
            await self?.flushEvents()
        }
    }

    private func flushEvents() async {
        firstEvent = nil
        let version = revision
        let events = bufferedEvents
        bufferedEvents = []
        let rules = preferences.exclusions
        let roots = folders.map(\.path)
        let items = self.items
        let owners = metadataOwners
        let changes = await Task.detached(priority: .utility) {
            FilesystemInvalidation.route(events, roots: roots, rules: rules, items: items, metadataOwners: owners)
        }.value
        guard version == revision, !sleeping, preferences.filesystemMonitoring,
              !changes.checks.isEmpty || !changes.scans.isEmpty else { return }
        readyChecks.formUnion(changes.checks)
        readyScans.formUnion(changes.scans)
        let date = Date()
        for path in changes.modified { modificationTimes[path] = date }
        if !localRefreshing { enqueue([]) }
    }

    private func setDeadlines(for scope: Scope, from date: Date) {
        let interval = preferences.intervals
        if scope.contains(.local) { localDue = date.addingTimeInterval(TimeInterval(interval.local)) }
        if scope.contains(.remote) { remoteDue = date.addingTimeInterval(TimeInterval(interval.remote)) }
        if scope.contains(.discovery) { discoveryDue = date.addingTimeInterval(TimeInterval(interval.discovery)) }
    }

    private func armSchedule() {
        schedule?.cancel()
        guard !sleeping, !folders.isEmpty, !localRefreshing else { return }
        let dates = scheduledDates()
        let delay = max(0, min(dates.local.values.min() ?? .distantFuture,
                               dates.remote.values.min() ?? .distantFuture, discoveryDue).timeIntervalSinceNow)
        schedule = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(250)) } catch { return }
            guard let self else { return }
            let now = Date()
            var scope: Scope = []
            let dates = scheduledDates()
            let dueLocal = dates.local.filter { $0.value <= now }.keys
            let dueRemote = dates.remote.filter { $0.value <= now }.keys
            if !dueLocal.isEmpty, localDue <= now { setDeadlines(for: .local, from: now) }
            if !dueRemote.isEmpty, remoteDue <= now { setDeadlines(for: .remote, from: now) }
            readyChecks.formUnion(dueLocal)
            scheduledRemoteChecks.formUnion(dueRemote)
            if !(checker is any IndependentRemoteChecking) { readyChecks.formUnion(dueRemote) }
            if discoveryDue <= now { scope.insert(.discovery) }
            if scope.isEmpty && dueLocal.isEmpty && dueRemote.isEmpty { armSchedule() } else { enqueue(scope) }
        }
    }

    private func scheduledDates() -> (local: [String: Date], remote: [String: Date]) {
        var local: [String: Date] = [:]
        var remote: [String: Date] = [:]
        let hasOverrides = !preferences.monitoringOverrides.isEmpty
        let independent = checker is any IndependentRemoteChecking
        for repository in repositories where !repository.isPaused && !repository.isUnavailable && !operationIsActive(repository) {
            let path = repository.path
            let overrides = hasOverrides ? preferences.monitoring(for: repository).validated : .init()
            if let seconds = overrides.local {
                let previous = max(localAttempts[path] ?? .distantPast, repository.localCheckedAt ?? .distantPast)
                local[path] = previous.addingTimeInterval(Double(seconds))
            } else {
                local[path] = localDue
            }
            guard !remoteRefreshing, !independent || (repository.remote.upstream != nil && repository.remote.upstream?.remote != ".")
            else { continue }
            var next = remoteDue
            if let seconds = overrides.remote {
                let previous = max(remoteAttempts[path] ?? .distantPast, repository.remote.attemptedAt ?? .distantPast)
                next = previous.addingTimeInterval(Double(seconds))
            }
            remote[path] = max(next, remoteAfterWake, repository.remote.retryAfter ?? .distantPast)
        }
        return (local, remote)
    }
}
