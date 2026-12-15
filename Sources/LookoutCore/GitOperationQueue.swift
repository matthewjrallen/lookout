import Foundation
import Observation

public struct GitOperationPreferences: Codable, Equatable, Sendable {
    public var showsBulkActions = true
    public var showsContextualActions = true
    public var confirmsDefaultBranch = true
    public var maximumConcurrentFetches = 2
    public var historyDays = 30

    public init() {}
}

public struct GitOperationRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let batchID: UUID
    public let isBulk: Bool
    public let action: GitAction
    public let path: String
    public let name: String
    public let branch: String?
    public let destination: String?
    public let destinationBranch: String?
    public let before: Divergence?
    public var after: Divergence?
    public var state: GitOperationState
    public var message: String
    public var objectID: String?
    public var repositoryID: String?
    public var startedAt: Date?
    public var completedAt: Date?
    public var affectedFileCount: Int?
    public var relatedCommitOperation: UUID?

    public var duration: TimeInterval? {
        guard let startedAt, let completedAt else { return nil }
        return completedAt.timeIntervalSince(startedAt)
    }
}

public struct GitOperationCandidate: Identifiable, Sendable {
    public let repository: Repository
    public var eligibility: GitEligibility
    public var id: String { repository.path }
}

public struct GitOperationPreview: Sendable {
    public let id: UUID
    public let action: GitAction
    public let isBulk: Bool
    public let requestedCount: Int
    public var candidates: [GitOperationCandidate]
    public var isPreparing: Bool
    var approvedPush: GitOperationTarget?
    var expectedCommit: String?
    var relatedCommitOperation: UUID?

    public var title: String { action.rawValue + (isBulk ? " All" : "") }
    public var followsCommit: Bool { relatedCommitOperation != nil }
}

public struct GitOperationBatch: Sendable {
    public let id: UUID
    public let action: GitAction
    public let isBulk: Bool
    public let selectedCount: Int
    public internal(set) var entries: [GitOperationRecord]
    public internal(set) var cancellationRequested = false
    public internal(set) var isRunning = true

    public var title: String { action.rawValue + (isBulk ? " All" : "") }
    public var finishedCount: Int { entries.filter { $0.state.isFinished }.count }
    public func count(_ state: GitOperationState) -> Int { entries.filter { $0.state == state }.count }
}

@MainActor @Observable
public final class GitOperationQueue {
    public private(set) var preview: GitOperationPreview?
    public private(set) var batch: GitOperationBatch?
    public private(set) var history: [GitOperationRecord] = []
    public private(set) var workingTreeOutput: String?
    public private(set) var workingTreeOutputRecord: UUID?
    public var isBusy: Bool { preview != nil || batch?.isRunning == true }

    public var didPush: ((Repository) -> Void)?
    private let monitor: Monitor
    public let service: GitOperationService
    public let intelligence: BranchIntelligence
    public var inspector: RepositoryInspector { RepositoryInspector(git: service.git) }
    private let preferences: Preferences
    private let defaults: UserDefaults
    private var preparation: Task<Void, Never>?

    private struct Journal: Codable {
        let history: [GitOperationRecord]
        let unfinished: [GitOperationRecord]
    }

    public init(monitor: Monitor, service: GitOperationService, preferences: Preferences,
                defaults: UserDefaults = .standard) {
        self.monitor = monitor
        self.service = service
        intelligence = BranchIntelligence(git: service.git)
        self.preferences = preferences
        self.defaults = defaults
        let journal = defaults.data(forKey: "gitOperationJournal")
            .flatMap { try? PropertyListDecoder().decode(Journal.self, from: $0) }
        let now = Date()
        history = (journal?.unfinished ?? []).map { record in
            var record = record
            record.completedAt = now
            if record.state == .running {
                record.state = .uncertain
                record.message = "Lookout closed before Git reported an outcome. Check the repository status."
            } else {
                record.state = .cancelled
                record.message = "Lookout closed before this repository started."
            }
            return record
        } + (journal?.history ?? [])
        pruneHistory()
    }

    public func request(_ action: GitAction, repository: Repository? = nil, remote: String? = nil) {
        guard GitAction.quick.contains(action), !isBusy else { return }
        let repositories = repository.map { [$0] } ?? monitor.repositories
        let request = GitOperationPreview(id: UUID(), action: action, isBulk: repository == nil,
                                          requestedCount: repositories.count, candidates: [], isPreparing: true)
        prepare(request, repositories: repositories, remote: remote)
    }

    public func selectRemote(_ remote: String) {
        guard let preview, !preview.isPreparing, !preview.isBulk, preview.action == .fetch,
              let candidate = preview.candidates.first,
              case .chooseRemote(let options) = candidate.eligibility, options.contains(remote) else { return }
        prepare(preview, repositories: [candidate.repository], remote: remote)
    }

    public func dismissPreview() {
        preparation?.cancel()
        preparation = nil
        preview = nil
    }

    public func confirm(selected paths: Set<String>, acceptsDefaultBranch: Bool = false) {
        guard let request = preview, !request.isPreparing else { return }
        let selected = request.candidates.compactMap(\.eligibility.target).filter { paths.contains($0.path) }
        guard !selected.isEmpty || request.action == .fetch else { return }
        if request.action == .push, preferences.gitOperations.confirmsDefaultBranch,
           selected.contains(where: \.warnsAboutDefaultBranch), !acceptsDefaultBranch { return }
        preview = nil
        start(request, selected: selected)
    }

    public func cancelRemaining() {
        guard batch?.isRunning == true else { return }
        batch?.cancellationRequested = true
        guard var entries = batch?.entries else { return }
        let now = Date()
        for index in entries.indices where entries[index].state == .queued {
            entries[index].state = .cancelled
            entries[index].message = "Cancelled before starting."
            entries[index].completedAt = now
            history.append(entries[index])
        }
        batch?.entries = entries
        pruneHistory()
    }

    public func clearHistory() {
        history = []
        saveJournal()
    }

    public func pruneHistory() {
        let days = max(1, min(90, preferences.gitOperations.historyDays))
        let oldest = Date().addingTimeInterval(-Double(days) * 86_400)
        history = Array(history.filter { ($0.completedAt ?? .distantPast) >= oldest }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }.prefix(200))
        saveJournal()
    }

    public func history(repository: String = "", action: GitAction? = nil,
                        state: GitOperationState? = nil) -> [GitOperationRecord] {
        history.filter {
            (repository.isEmpty || $0.name.localizedStandardContains(repository) || $0.path.localizedStandardContains(repository)) &&
                (action == nil || $0.action == action) && (state == nil || $0.state == state)
        }
    }

    private func prepare(_ request: GitOperationPreview, repositories: [Repository], remote: String?) {
        preview = request
        preview?.isPreparing = true
        let service = self.service
        let limit = min(2, max(1, preferences.gitOperations.maximumConcurrentFetches))
        preparation = Task {
            let candidates = await withTaskGroup(of: (Int, GitOperationCandidate).self) { group in
                var remaining = repositories.enumerated().makeIterator()
                func scheduleNext() {
                    guard !Task.isCancelled, let (index, repository) = remaining.next() else { return }
                    group.addTask {
                        let report = await service.preflight(repository, action: request.action, bulk: request.isBulk, remote: remote)
                        if let approved = request.approvedPush, let commit = request.expectedCommit, let fresh = report.target,
                           !service.commitPushMatches(fresh, approved: approved, commit: commit) {
                            return (index, GitOperationCandidate(repository: repository, eligibility: .skipped(
                                "The destination, remote commit or local branch changed. Review a new Push action for the local commit.")))
                        }
                        return (index, GitOperationCandidate(repository: repository, eligibility: report))
                    }
                }
                var results: [(Int, GitOperationCandidate)] = []
                for _ in 0..<limit { scheduleNext() }
                while let result = await group.next() {
                    results.append(result)
                    scheduleNext()
                }
                return results.sorted { $0.0 < $1.0 }.map(\.1)
            }
            guard !Task.isCancelled, preview?.id == request.id else { return }
            preparation = nil
            var fetchedWorktrees: Set<[String]> = []
            preview?.candidates = candidates.map { candidate in
                var candidate = candidate
                if request.action == .fetch, let target = candidate.eligibility.target,
                   !fetchedWorktrees.insert(target.fetchKey).inserted {
                    candidate.eligibility = .skipped("Shares tracking refs with another repository in this fetch.")
                }
                return candidate
            }
            preview?.isPreparing = false
            if request.action == .fetch, let candidates = preview?.candidates,
               request.isBulk || !candidates.contains(where: {
                   if case .chooseRemote = $0.eligibility { return true }
                   return false
               }) {
                confirm(selected: Set(candidates.compactMap(\.eligibility.target).map(\.path)))
            }
        }
    }

    private func start(_ request: GitOperationPreview, selected: [GitOperationTarget]) {
        let targets = Dictionary(uniqueKeysWithValues: selected.map { ($0.path, $0) })
        let now = Date()
        let entries = request.candidates.map { candidate in
            let target = candidate.eligibility.target
            let isSelected = targets[candidate.id] != nil
            return GitOperationRecord(
                id: UUID(), batchID: request.id, isBulk: request.isBulk, action: request.action, path: candidate.id,
                name: candidate.repository.name, branch: target?.branch ?? candidate.repository.tree?.branch,
                destination: target?.destination, destinationBranch: target?.destinationBranch, before: target?.divergence,
                state: isSelected ? .queued : .skipped,
                message: isSelected ? "Waiting to start." : candidate.eligibility.explanation ?? "Deselected before confirmation.",
                completedAt: isSelected ? nil : now, relatedCommitOperation: request.relatedCommitOperation
            )
        }
        batch = GitOperationBatch(id: request.id, action: request.action, isBulk: request.isBulk,
                                  selectedCount: selected.count, entries: entries)
        history.append(contentsOf: entries.filter { $0.state.isFinished })
        pruneHistory()
        let limit = request.action == .fetch ? min(2, max(1, preferences.gitOperations.maximumConcurrentFetches)) : 1
        Task {
            await withTaskGroup(of: Void.self) { group in
                var remaining = entries.filter { targets[$0.path] != nil }.makeIterator()
                @MainActor func scheduleNext() {
                    guard batch?.cancellationRequested == false, let entry = remaining.next(),
                          let target = targets[entry.path] else { return }
                    group.addTask { await self.run(entry, target: target) }
                }
                for _ in 0..<limit { scheduleNext() }
                while await group.next() != nil { scheduleNext() }
            }
            batch?.isRunning = false
        }
    }

    private func run(_ entry: GitOperationRecord, target: GitOperationTarget) async {
        guard batch?.cancellationRequested == false else { return }
        let directory = target.layout.commonDirectory
        await service.git.operationLocks.acquire(directory)
        if batch?.cancellationRequested == false {
            if let current = monitor.operationRepository(target) {
                if let index = batch?.entries.firstIndex(where: { $0.id == entry.id }) {
                    batch?.entries[index].state = .running
                    batch?.entries[index].message = "Checking repository and running Git."
                    batch?.entries[index].startedAt = Date()
                    saveJournal()
                }
                monitor.beginOperation(target)
                let result = await service.execute(entry.action, target: target, repository: current, bulk: entry.isBulk) {
                    await self.monitor.operationRepository(target) != nil
                }
                let updated = await monitor.finishOperation(target, result: result, service: service)
                finish(entry.id, result: result, after: updated?.remote.divergence)
                await service.git.operationLocks.release(directory)
                if result.needsRemoteRefresh { monitor.refreshAfterOperation(target) }
                if entry.action == .push, result.state == .succeeded, let updated { didPush?(updated) }
                return
            } else {
                finish(entry.id, result: .init(state: .skipped, message: "The repository is paused, excluded or unavailable."))
            }
        }
        await service.git.operationLocks.release(directory)
    }

    private func finish(_ id: UUID, result: GitOperationResult, after: Divergence? = nil) {
        guard let index = batch?.entries.firstIndex(where: { $0.id == id }),
              var record = batch?.entries[index] else { return }
        record.state = result.state
        record.message = result.message
        if let objectID = result.objectID { record.objectID = objectID }
        record.after = after
        record.completedAt = Date()
        batch?.entries[index] = record
        history.append(record)
        if let related = record.relatedCommitOperation, let index = history.firstIndex(where: { $0.id == related }) {
            history[index].state = result.state == .succeeded ? .succeeded : .partial
            history[index].message = result.state == .succeeded
                ? "Created and pushed the reviewed commit."
                : "The local commit remains available. The push did not complete. Review the push result before retrying."
        }
        pruneHistory()
    }

    private func saveJournal() {
        let entries = batch?.entries ?? []
        let pending = entries.filter { $0.state == .running } + entries.filter { $0.state == .queued }
        let journal = Journal(history: history, unfinished: Array(pending.prefix(200)))
        defaults.set(try? PropertyListEncoder().encode(journal), forKey: "gitOperationJournal")
    }
}

extension GitOperationQueue {
    @discardableResult
    public func confirm(_ plan: BranchPlan, issue: BranchIssue? = nil) -> Bool {
        guard !isBusy, let repository = monitor.operationRepository(plan.target),
              preferences.branches.rules(repository) == plan.rules else { return false }
        let id = UUID()
        let target = plan.target
        let record = GitOperationRecord(id: UUID(), batchID: id, isBulk: false, action: plan.action, path: target.path,
            name: target.name, branch: target.branch ?? "Detached HEAD", destination: target.remote.isEmpty ? nil : target.remote,
            destinationBranch: target.destinationBranch, before: target.divergence, state: .queued, message: "Waiting to start.",
            objectID: plan.commit, repositoryID: repository.notificationID)
        batch = GitOperationBatch(id: id, action: plan.action, isBulk: false, selectedCount: 1, entries: [record])
        saveJournal()
        Task {
            let directory = target.layout.commonDirectory
            await service.git.operationLocks.acquire(directory)
            if batch?.cancellationRequested == false {
                batch?.entries[0].state = .running
                batch?.entries[0].startedAt = Date()
                batch?.entries[0].message = "Rechecking the confirmed operation."
                saveJournal()
                monitor.beginOperation(target)
                let result = await service.execute(plan, in: repository, eligible: {
                    await self.stillEligible(plan, repository: repository)
                }, saved: { hash in
                    await self.recordSavedStash(hash)
                }, createdBranch: { branch in
                    await self.preferences.associate(issue, with: repository, branch: branch)
                })
                let updated = await monitor.finishOperation(target, result: result, service: service)
                if plan.action == .deleteBranch, result.state == .succeeded {
                    preferences.associate(nil, with: repository, branch: plan.request.name)
                }
                finish(record.id, result: result, after: updated?.remote.divergence)
            }
            await service.git.operationLocks.release(directory)
            batch?.isRunning = false
        }
        return true
    }

    private func stillEligible(_ plan: BranchPlan, repository: Repository) -> Bool {
        monitor.operationRepository(plan.target) != nil && preferences.branches.rules(repository) == plan.rules
    }

    private func recordSavedStash(_ hash: String) {
        guard let active = batch?.entries.first else { return }
        let saved = GitOperationRecord(id: UUID(), batchID: active.batchID, isBulk: false, action: .stash, path: active.path,
            name: active.name, branch: active.branch, destination: nil, destinationBranch: nil, before: active.before,
            state: .succeeded, message: "Saved and verified the stash before switching.", objectID: hash,
            repositoryID: active.repositoryID, startedAt: active.startedAt, completedAt: Date())
        batch?.entries.append(saved)
        batch?.entries[0].message = "Stash saved. Rechecking the switch."
        history.append(saved)
        pruneHistory()
    }
}

extension GitOperationQueue {
    @discardableResult
    public func confirm(_ plan: WorkingTreePlan, including approved: Set<InspectedFile.ID>,
                        showPushReview: @escaping @MainActor () -> Void = {}) -> Bool {
        let target = plan.target
        guard !isBusy, let repository = monitor.operationRepository(target) else { return false }
        let files = plan.files.filter { approved.contains($0.id) }
        guard !files.isEmpty, plan.draft == nil || files == plan.files else { return false }
        let id = UUID()
        let record = GitOperationRecord(id: UUID(), batchID: id, isBulk: false, action: plan.action, path: target.path,
            name: target.name, branch: target.branch, destination: plan.pushTarget?.destination,
            destinationBranch: plan.pushTarget?.destinationBranch, before: target.divergence, state: .queued,
            message: "Waiting to start.", repositoryID: repository.notificationID, affectedFileCount: files.count)
        batch = GitOperationBatch(id: id, action: plan.action, isBulk: false, selectedCount: 1, entries: [record])
        workingTreeOutput = nil
        workingTreeOutputRecord = nil
        saveJournal()
        Task {
            let directory = target.layout.commonDirectory
            await service.git.operationLocks.acquire(directory)
            if batch?.cancellationRequested != false {
                await service.git.operationLocks.release(directory)
                batch?.isRunning = false
                return
            }
            batch?.entries[0].state = .running
            batch?.entries[0].startedAt = Date()
            batch?.entries[0].message = "Rechecking the confirmed changes."
            saveJournal()
            monitor.beginOperation(target)
            var result = await service.execute(plan, files: files, in: repository) {
                await self.monitor.operationRepository(target) != nil
            }
            if let draft = plan.draft, let branch = target.branch, result.objectID != nil,
               [.succeeded, .partial].contains(result.state),
               preferences.commitDraft(for: repository, branch: branch) == draft {
                preferences.saveCommitDraft(CommitDraft(), for: repository, branch: branch)
            }
            let updated = await monitor.finishOperation(target, result: result, service: service)
            await service.git.operationLocks.release(directory)
            let canReviewPush = result.reviewedCommitVerified && plan.pushTarget != nil && updated != nil
            if plan.pushes, result.reviewedCommitVerified {
                result = .init(state: .partial, message: result.message + (plan.needsPublication
                    ? " Use Publish Branch to choose a destination." : " Push requires a separate review."),
                    objectID: result.objectID, terminalOutput: result.terminalOutput, reviewedCommitVerified: true)
            }
            workingTreeOutput = result.state == .succeeded ? nil : result.terminalOutput
            workingTreeOutputRecord = workingTreeOutput == nil ? nil : record.id
            finish(record.id, result: result, after: updated?.remote.divergence)
            batch?.isRunning = false
            if canReviewPush, let updated, let approvedPush = plan.pushTarget, let commit = result.objectID {
                let request = GitOperationPreview(id: UUID(), action: .push, isBulk: false, requestedCount: 1,
                    candidates: [], isPreparing: true, approvedPush: approvedPush, expectedCommit: commit,
                    relatedCommitOperation: record.id)
                prepare(request, repositories: [updated], remote: nil)
                showPushReview()
            }
        }
        return true
    }
}
