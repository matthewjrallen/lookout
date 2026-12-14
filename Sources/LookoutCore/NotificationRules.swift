import CryptoKit
import Foundation

public struct RepositoryNotification: Equatable, Identifiable, Sendable {
    public let kind: NotificationKind
    public let repositoryID: String
    public let repositoryName: String
    public let branch: String?
    public let count: Int
    let scope: String
    let incoming: Set<String>

    public var id: String { [repositoryID, kind.rawValue, scope].joined(separator: ".") }

    public func body(showBranch: Bool) -> String {
        let onBranch = showBranch ? branch.map { " on \($0)" } ?? "" : ""
        switch kind {
        case .incoming:
            return "\(count) \(count == 1 ? "commit is" : "commits are") available to pull\(onBranch)."
        case .unpushed:
            return "\(count) \(count == 1 ? "commit is" : "commits are") waiting to be pushed\(onBranch)."
        case .uncommitted:
            return "\(count) changed \(count == 1 ? "file has" : "files have") yet to be committed."
        default:
            return ""
        }
    }
}

public struct NotificationSummaryReport: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let conditions: [SummaryCondition]
    }

    public let date: Date
    public let monitored: Int
    public let entries: [Entry]
    public let allClear: Bool

    public var attention: Int { entries.filter { $0.conditions.contains { $0 != .unavailable } }.count }
    public func count(_ condition: SummaryCondition) -> Int { entries.filter { $0.conditions.contains(condition) }.count }

    public var body: String {
        if allClear { return "All included repositories are synchronised." }
        var lines = ["\(attention) \(attention == 1 ? "repository needs" : "repositories need") attention."]
        for condition in SummaryCondition.allCases {
            let count = count(condition)
            if count > 0 { lines.append("\(condition.title) · \(count)") }
        }
        return lines.joined(separator: "\n")
    }

    public init(repositories: [Repository], preferences: NotificationPreferences, at date: Date,
                observedSince: Date = .distantPast, remoteValidity: TimeInterval = .infinity) {
        self.date = date
        let active = repositories.filter { !$0.isPaused }
        monitored = active.count
        let eligible = active.filter {
            preferences.overrides[$0.notificationID]?.summary != false && !preferences.isSilenced($0.notificationID, at: date)
        }
        var entries: [Entry] = []
        var allClear = !eligible.isEmpty
        for repository in eligible {
            let sample = NotificationSample(repository, since: observedSince, at: date, remoteValidity: remoteValidity)
            var conditions: [SummaryCondition] = []
            if let tree = sample.tree, !tree.isClean { conditions.append(.uncommitted) }
            if let counts = sample.outgoingComparison, counts.ahead > 0 { conditions.append(.outgoing) }
            if let counts = sample.freshComparison {
                if counts.behind > 0 { conditions.append(.incoming) }
                if counts.isDiverged { conditions.append(.diverged) }
            }
            if sample.tree == nil || sample.freshComparison == nil { conditions.append(.unavailable) }
            if !conditions.isEmpty { allClear = false }
            let selected = conditions.filter { preferences.summary.includes.contains($0) }
            if !selected.isEmpty {
                entries.append(Entry(id: repository.notificationID, name: repository.name, conditions: selected))
            }
        }
        self.entries = entries.sorted {
            let left = SummaryCondition.allCases.firstIndex(of: $0.conditions[0]) ?? 0
            let right = SummaryCondition.allCases.firstIndex(of: $1.conditions[0]) ?? 0
            if left != right { return left < right }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        self.allClear = allClear
    }
}

public struct NotificationRules: Codable, Equatable, Sendable {
    private struct Episode: Codable, Equatable, Sendable {
        let firstObserved: Date
        var lastSubmitted: Date?

        func due(after minutes: Int, repeating: Int?) -> Date? {
            if let lastSubmitted { return repeating.map { lastSubmitted.addingTimeInterval(TimeInterval($0 * 60)) } }
            return firstObserved.addingTimeInterval(TimeInterval(minutes * 60))
        }
    }

    private struct Incoming: Codable, Equatable, Sendable {
        var tip: String?
        var known: [String] = []
        var pending: Set<String> = []

        mutating func observe(_ tip: String, commits: [String]) {
            guard self.tip != tip else {
                pending.formIntersection(commits)
                return
            }
            let latest = Set(commits)
            if self.tip != nil {
                pending.formIntersection(latest)
                pending.formUnion(latest.subtracting(known))
            }
            self.tip = tip
            // Retain old observations across a pull, a partial rewind and a restart.
            known = Array((commits + known.filter { !latest.contains($0) }).prefix(256))
        }
    }

    private struct RepositoryState: Codable, Equatable, Sendable {
        var seen: Date
        var upstream: String?
        var branch: String?
        var incoming = Incoming()
        var unpushed: Episode?
        var uncommitted: Episode?
    }

    public struct Evaluation: Sendable {
        public var alerts: [RepositoryNotification] = []
        public var next: Date?

        mutating func checkAgain(at date: Date?) {
            if let date, next.map({ date < $0 }) ?? true { next = date }
        }
    }

    private var repositories: [String: RepositoryState] = [:]
    private var summaryDays: [String] = []
    public private(set) var nextBatchAllowed: Date?

    public init() {}

    public mutating func evaluate(_ observed: [Repository], preferences: NotificationPreferences,
                                  at date: Date, calendar: Calendar, observedSince: Date = .distantPast,
                                  remoteValidity: TimeInterval = .infinity) -> Evaluation {
        var result = Evaluation()
        guard preferences.enabled else { return result }
        let today = calendar.startOfDay(for: date)
        let allowed = preferences.hours.allows(date, calendar: calendar)
        let repeatMinutes = preferences.repeatReminders ? preferences.repeatMinutes : nil
        let rateLimited = nextBatchAllowed.map { $0 > date } ?? false
        for repository in observed where !repository.isPaused {
            let id = repository.notificationID
            let sample = NotificationSample(repository, since: observedSince, at: date, remoteValidity: remoteValidity)
            guard let tree = sample.tree else { continue }
            let key = Self.episodeKey(id, tree.branch)
            // Migrate the last observation from 0.4.0 without resetting its age.
            if let previous = repositories.removeValue(forKey: id) {
                repositories[Self.episodeKey(id, previous.branch)] = previous
            }
            var state = repositories[key] ?? RepositoryState(seen: today)
            state.seen = today
            if state.branch != tree.branch {
                state.branch = tree.branch
                state.uncommitted = nil
            }
            if let scope = sample.scope, scope != state.upstream {
                state.upstream = scope
                state.incoming = Incoming()
                state.unpushed = nil
            } else if repository.remote.issue?.isConfiguration == true {
                state.upstream = nil
                state.incoming = Incoming()
                state.unpushed = nil
            }

            if !preferences.includes(.incoming, for: id) {
                state.incoming = Incoming()
            } else if sample.freshComparison != nil, let tip = repository.remote.comparisonCommit,
                      let commits = repository.remote.incomingCommitIDs {
                state.incoming.observe(tip, commits: commits)
            }
            if !preferences.includes(.unpushed, for: id) {
                state.unpushed = nil
            } else if let counts = sample.outgoingComparison {
                state.unpushed = counts.ahead > 0 ? (state.unpushed ?? Episode(firstObserved: date)) : nil
            }
            if preferences.includes(.uncommitted, for: id), !tree.isClean {
                state.uncommitted = state.uncommitted ?? Episode(firstObserved: date)
            } else {
                state.uncommitted = nil
            }
            if repositories[key] != state { repositories[key] = state }

            if let expires = preferences.snoozedUntil[id], expires > date { result.checkAgain(at: expires) }
            guard allowed, !preferences.isSilenced(id, at: date) else { continue }

            func consider(_ kind: NotificationKind, count: Int, due: Date?, scope: String, incoming: Set<String> = []) {
                guard count > 0, let due else { return }
                if due > date {
                    result.checkAgain(at: due)
                } else if rateLimited {
                    result.checkAgain(at: nextBatchAllowed)
                } else {
                    result.alerts.append(RepositoryNotification(kind: kind, repositoryID: id, repositoryName: repository.name,
                                                                branch: tree.branch, count: count, scope: scope, incoming: incoming))
                }
            }

            if let comparison = sample.freshComparison, !state.incoming.pending.isEmpty {
                consider(.incoming, count: comparison.behind, due: date, scope: state.upstream ?? "",
                         incoming: state.incoming.pending)
            }
            if let comparison = sample.outgoingComparison {
                consider(.unpushed, count: comparison.ahead,
                         due: state.unpushed?.due(after: preferences.unpushedMinutes, repeating: repeatMinutes),
                         scope: state.upstream ?? "")
            }
            consider(.uncommitted, count: tree.changed,
                     due: state.uncommitted?.due(after: preferences.uncommittedMinutes, repeating: repeatMinutes),
                     scope: notificationFingerprint(tree.branch ?? "detached"))
        }

        let cutoff = date.addingTimeInterval(-30 * 86_400)
        if repositories.values.contains(where: { $0.seen < cutoff }) {
            let monitored = Set(observed.map { Self.episodeKey($0.notificationID, $0.tree?.branch) })
            repositories = repositories.filter { $0.value.seen >= cutoff || monitored.contains($0.key) }
        }
        if !allowed { result.checkAgain(at: preferences.hours.nextBoundary(after: date, calendar: calendar)) }
        return result
    }

    public mutating func beginBatch(at date: Date) { nextBatchAllowed = date.addingTimeInterval(60) }

    private static func episodeKey(_ id: String, _ branch: String?) -> String {
        id + "." + notificationFingerprint(branch.map { "branch:" + $0 } ?? "detached")
    }

    public mutating func submitted(_ notifications: [RepositoryNotification], at date: Date) {
        for notification in notifications {
            let key = Self.episodeKey(notification.repositoryID, notification.branch)
            switch notification.kind {
            case .incoming: repositories[key]?.incoming.pending.subtract(notification.incoming)
            case .unpushed: repositories[key]?.unpushed?.lastSubmitted = date
            case .uncommitted: repositories[key]?.uncommitted?.lastSubmitted = date
            default: break
            }
        }
    }

    public mutating func discardPendingIncoming() {
        for id in Array(repositories.keys) {
            repositories[id]?.incoming.tip = nil
            repositories[id]?.incoming.pending.removeAll()
        }
    }

    public func summaryDue(_ preferences: NotificationPreferences, at date: Date, calendar: Calendar) -> Bool {
        guard preferences.enabled, preferences.summary.enabled, preferences.hours.allows(date, calendar: calendar),
              !summaryDays.contains(dayKey(date, calendar: calendar)),
              preferences.summary.days.contains(calendar.component(.weekday, from: date)),
              let scheduled = summaryDate(date, minute: preferences.summary.minute, calendar: calendar),
              preferences.hours.allows(scheduled, calendar: calendar) else { return false }
        return date >= scheduled && date < scheduled.addingTimeInterval(10 * 60)
    }

    public func nextSummary(_ preferences: NotificationPreferences, after date: Date, calendar: Calendar) -> Date? {
        guard preferences.enabled, preferences.summary.enabled else { return nil }
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: date)),
                  preferences.summary.days.contains(calendar.component(.weekday, from: day)),
                  !summaryDays.contains(dayKey(day, calendar: calendar)),
                  let scheduled = summaryDate(day, minute: preferences.summary.minute, calendar: calendar),
                  scheduled > date else { continue }
            return scheduled
        }
        return nil
    }

    public mutating func completeSummary(at date: Date, calendar: Calendar) {
        let key = dayKey(date, calendar: calendar)
        if !summaryDays.contains(key) { summaryDays = Array((summaryDays + [key]).suffix(40)) }
    }

    private func dayKey(_ date: Date, calendar: Calendar) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
    }

    private func summaryDate(_ day: Date, minute: Int, calendar: Calendar) -> Date? {
        guard let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day,
                                       matchingPolicy: .nextTime, repeatedTimePolicy: .first),
              calendar.isDate(date, inSameDayAs: day) else { return nil }
        return date
    }
}

private struct NotificationSample {
    var tree: WorkingTree?
    var scope: String?
    var freshComparison: Divergence?
    var outgoingComparison: Divergence?

    init(_ repository: Repository, since: Date, at date: Date, remoteValidity: TimeInterval) {
        guard !repository.isPaused, !repository.isUnavailable, repository.localIssue == nil,
              let checked = repository.localCheckedAt, checked >= since, let tree = repository.tree else { return }
        self.tree = tree
        let remote = repository.remote
        if let upstream = remote.upstream {
            scope = notificationFingerprint([upstream.branch, upstream.remote, upstream.source, upstream.urlFingerprint ?? ""]
                .joined(separator: "\0"))
            let withinInterval = remote.checkedAt.map { date.timeIntervalSince($0) <= remoteValidity } ?? false
            if remote.issue == nil, upstream.remote == "." || (withinInterval && !remote.needsRemoteCheck) {
                freshComparison = remote.divergence
            }
            if remote.comparisonIsLocal || freshComparison != nil {
                outgoingComparison = remote.divergence
            }
        }
    }
}

func notificationFingerprint(_ value: String) -> String {
    let digits = Array("0123456789abcdef".utf8)
    return String(decoding: SHA256.hash(data: Data(value.utf8)).flatMap {
        [digits[Int($0 >> 4)], digits[Int($0 & 0x0f)]]
    }, as: UTF8.self)
}
