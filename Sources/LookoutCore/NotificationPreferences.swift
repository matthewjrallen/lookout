import Foundation

public enum NotificationKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case incoming, unpushed, uncommitted, summary, test, github

    public var id: Self { self }
    public var title: String {
        switch self {
        case .incoming: "Incoming changes"
        case .unpushed: "Unpushed commits"
        case .uncommitted: "Uncommitted changes"
        case .summary: "End-of-day summary"
        case .test: "Test notification"
        case .github: "GitHub activity"
        }
    }
}

public enum SummaryCondition: String, CaseIterable, Codable, Identifiable, Sendable {
    case uncommitted, outgoing, incoming, diverged, unavailable

    public var id: Self { self }
    public var title: String {
        switch self {
        case .uncommitted: "Uncommitted changes"
        case .outgoing: "Commits to push"
        case .incoming: "Commits to pull"
        case .diverged: "Diverged branches"
        case .unavailable: "Stale or unavailable status"
        }
    }
}

public struct RepositoryNotificationPreferences: Codable, Equatable, Sendable {
    public var incoming: Bool?
    public var unpushed: Bool?
    public var uncommitted: Bool?
    public var summary: Bool?
    public var muted = false

    public init() {}
}

public struct DailyNotificationSummary: Codable, Equatable, Sendable {
    public var enabled = true
    public var minute = 16 * 60 + 55
    public var days = NotificationHours.weekdays
    public var includes = Set(SummaryCondition.allCases)
    public var allClear = false

    public init() {}
}

public struct NotificationHours: Codable, Equatable, Sendable {
    public static let weekdays: Set<Int> = [2, 3, 4, 5, 6]

    public var restricted = true
    public var days = weekdays
    public var start = 9 * 60
    public var end = 17 * 60
    public var quiet = false
    public var quietStart = 17 * 60
    public var quietEnd = 9 * 60

    public init() {}

    public func allows(_ date: Date, calendar: Calendar) -> Bool {
        guard !hasInvalidTimes else { return false }
        let time = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        let day = time.weekday ?? 1
        let startDay = start > end && minute < end ? (day + 5) % 7 + 1 : day
        let working = !restricted || (days.contains(startDay) && contains(minute, start: start, end: end))
        return working && (!quiet || !contains(minute, start: quietStart, end: quietEnd))
    }

    public var hasInvalidTimes: Bool { (restricted && start == end) || (quiet && quietStart == quietEnd) }

    public func nextBoundary(after date: Date, calendar: Calendar) -> Date? {
        let minutes = (restricted ? [start, end] : []) + (quiet ? [quietStart, quietEnd] : [])
        return Set(minutes).flatMap { minute in
            [Calendar.RepeatedTimePolicy.first, .last].compactMap {
                calendar.nextDate(after: date, matching: DateComponents(hour: minute / 60, minute: minute % 60, second: 0),
                                  matchingPolicy: .nextTime, repeatedTimePolicy: $0)
            }
        }.min()
    }

    public func nextMorning(after date: Date, workingDay: Bool, calendar: Calendar) -> Date? {
        for offset in 1...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: date)),
                  !workingDay || days.contains(calendar.component(.weekday, from: day)) else { continue }
            return calendar.date(bySettingHour: start / 60, minute: start % 60, second: 0, of: day,
                                 matchingPolicy: .nextTime, repeatedTimePolicy: .first)
        }
        return nil
    }

    private func contains(_ minute: Int, start: Int, end: Int) -> Bool {
        if start <= end { return (start..<end).contains(minute) }
        return minute >= start || minute < end
    }
}

public struct NotificationPreferences: Codable, Equatable, Sendable {
    public var enabled = false
    public var incoming = true
    public var unpushed = true
    public var uncommitted = true
    public var unpushedMinutes = 60
    public var uncommittedMinutes = 120
    public var repeatReminders = false
    public var repeatMinutes = 240
    public var hideRepositoryNames = false
    public var summary = DailyNotificationSummary()
    public var hours = NotificationHours()
    public var overrides: [String: RepositoryNotificationPreferences] = [:]
    public var snoozedUntil: [String: Date] = [:]

    public init() {}

    public mutating func validate() {
        unpushedMinutes = Self.validDelay(unpushedMinutes, default: 60)
        uncommittedMinutes = Self.validDelay(uncommittedMinutes, default: 120)
        repeatMinutes = Self.validDelay(repeatMinutes, default: 240)
        summary.minute = Self.validMinute(summary.minute, default: 1015)
        summary.days.formIntersection(1...7)
        hours.days.formIntersection(1...7)
        hours.start = Self.validMinute(hours.start, default: 540)
        hours.end = Self.validMinute(hours.end, default: 1020)
        hours.quietStart = Self.validMinute(hours.quietStart, default: 1020)
        hours.quietEnd = Self.validMinute(hours.quietEnd, default: 540)
    }

    public func includes(_ kind: NotificationKind, for repositoryID: String) -> Bool {
        let value = overrides[repositoryID]
        switch kind {
        case .incoming: return value?.incoming ?? incoming
        case .unpushed: return value?.unpushed ?? unpushed
        case .uncommitted: return value?.uncommitted ?? uncommitted
        case .summary: return summary.enabled && (value?.summary ?? true)
        case .test, .github: return true
        }
    }

    public func isSilenced(_ repositoryID: String, at date: Date) -> Bool {
        overrides[repositoryID]?.muted == true || (snoozedUntil[repositoryID] ?? .distantPast) > date
    }

    private static func validDelay(_ value: Int, default fallback: Int) -> Int {
        (1...10080).contains(value) ? value : fallback
    }

    private static func validMinute(_ value: Int, default fallback: Int) -> Int {
        (0..<1440).contains(value) ? value : fallback
    }
}
