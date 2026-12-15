import AppKit
import LookoutCore
import UserNotifications

enum NotificationPermission: String {
    case notRequested = "Not requested"
    case allowed = "Allowed"
    case denied = "Denied"
    case disabled = "Disabled or restricted"
}

enum NotificationDestination: Equatable {
    case inspect(String)
    case editor(String)
    case snooze(String)
    case summary
    case history
    case settings
    case github(String)
}

struct NotificationHistoryEntry: Codable, Equatable, Identifiable {
    var id = UUID()
    let date: Date
    let kind: NotificationKind
    let title: String
    let detail: String
    var repositoryID: String?
    var repositoryName: String?
    let submitted: Bool

    static func retained(_ entries: [Self], at date: Date) -> [Self] {
        Array(entries.filter { $0.date >= date.addingTimeInterval(-30 * 86_400) }.prefix(200))
    }
}

struct LocalNotification {
    let id: String
    let title: String
    let body: String
    var repositoryID: String?
    let target: Target

    enum Target: String {
        case repository, summary, history, settings, github
    }
}

@MainActor
protocol NotificationDelivery: AnyObject {
    func permission() async -> NotificationPermission
    func requestPermission() async throws
    func submit(_ notification: LocalNotification) async throws
}

@MainActor
final class MacNotificationDelivery: NSObject, NotificationDelivery, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    var onResponse: ((NotificationDestination) -> Void)?

    func install() {
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: LocalNotification.Target.repository.rawValue, actions: [
                action("inspect", "Inspect Repository", foreground: true),
                action("editor", "Open in Preferred Editor", foreground: true),
                action("snooze", "Snooze for 1 Hour", foreground: false)
            ], intentIdentifiers: []),
            UNNotificationCategory(identifier: LocalNotification.Target.summary.rawValue,
                                   actions: [action("summary", "Open Summary", foreground: true)], intentIdentifiers: []),
            UNNotificationCategory(identifier: LocalNotification.Target.history.rawValue,
                                   actions: [action("history", "Open Notification History", foreground: true)], intentIdentifiers: [])
        ])
    }

    private func action(_ id: String, _ title: String, foreground: Bool) -> UNNotificationAction {
        UNNotificationAction(identifier: id, title: title, options: foreground ? [.foreground] : [])
    }

    func permission() async -> NotificationPermission {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notRequested
        case .denied: return .denied
        case .authorized, .provisional:
            return settings.alertSetting == .enabled || settings.notificationCenterSetting == .enabled ? .allowed : .disabled
        default: return .disabled
        }
    }

    func requestPermission() async throws {
        _ = try await center.requestAuthorization(options: [.alert, .sound])
    }

    func submit(_ notification: LocalNotification) async throws {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        content.categoryIdentifier = notification.target.rawValue
        if let id = notification.repositoryID { content.userInfo = ["repository": id] }
        try await center.add(UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        let destination = Self.destination(action: response.actionIdentifier, category: content.categoryIdentifier,
                                           repositoryID: content.userInfo["repository"] as? String)
        Task { @MainActor in
            if let destination { onResponse?(destination) }
            completionHandler()
        }
    }

    nonisolated static func destination(action: String, category: String, repositoryID: String?) -> NotificationDestination? {
        guard let category = LocalNotification.Target(rawValue: category) else { return nil }
        switch (category, action) {
        case (.repository, "editor"): return repositoryID.map(NotificationDestination.editor)
        case (.repository, "snooze"): return repositoryID.map(NotificationDestination.snooze)
        case (.repository, "inspect"), (.repository, UNNotificationDefaultActionIdentifier):
            return repositoryID.map(NotificationDestination.inspect)
        case (.summary, "summary"), (.summary, UNNotificationDefaultActionIdentifier): return .summary
        case (.history, "history"), (.history, UNNotificationDefaultActionIdentifier): return .history
        case (.github, UNNotificationDefaultActionIdentifier): return repositoryID.map(NotificationDestination.github)
        case (.settings, UNNotificationDefaultActionIdentifier): return .settings
        default: return nil
        }
    }
}

@MainActor @Observable
final class NotificationService {
    private let monitor: Monitor
    private let preferences: Preferences
    private let defaults: UserDefaults
    private let delivery: any NotificationDelivery
    private let clock: () -> Date
    private let calendar: () -> Calendar
    private var rules: NotificationRules
    private var observedSince = Date.distantPast
    private var timer: Task<Void, Never>?
    private var deadline: Date?
    private var running = false
    private var rerun = false
    private var sleeping = false
    private var started = false
    private var previouslyEnabled: Bool
    private var summaryRetry: Date?

    private(set) var permission = NotificationPermission.notRequested
    private(set) var history: [NotificationHistoryEntry]
    private(set) var lastSummary: NotificationSummaryReport?
    private(set) var requestingPermission = false
    private(set) var testMessage: String?
    private(set) var permissionMessage: String?

    init(monitor: Monitor, preferences: Preferences, delivery: any NotificationDelivery, defaults: UserDefaults = .standard,
         clock: @escaping () -> Date = Date.init, calendar: @escaping () -> Calendar = NotificationService.localCalendar) {
        self.monitor = monitor
        self.preferences = preferences
        self.defaults = defaults
        self.delivery = delivery
        self.clock = clock
        self.calendar = calendar
        rules = Self.load(NotificationRules.self, key: "notificationRules", from: defaults) ?? NotificationRules()
        history = NotificationHistoryEntry.retained(
            Self.load([NotificationHistoryEntry].self, key: "notificationHistory", from: defaults) ?? [], at: clock()
        )
        lastSummary = Self.load(NotificationSummaryReport.self, key: "lastNotificationSummary", from: defaults)
        previouslyEnabled = preferences.notifications.enabled
    }

    func start() {
        guard !started else { return }
        started = true
        observe()
        Task { await refreshPermission() }
    }

    func willSleep() {
        sleeping = true
        cancelTimer()
    }

    func didWake() {
        observedSince = clock()
        sleeping = false
        Task { await refreshPermission() }
        scheduleSoon()
    }

    func clockChanged() {
        cancelTimer()
        summaryRetry = nil
        scheduleSoon()
    }

    func setEnabled(_ enabled: Bool) {
        preferences.notifications.enabled = enabled
        if enabled { Task { await enablePermission() } }
    }

    func enablePermission() async {
        guard !requestingPermission else { return }
        requestingPermission = true
        defer { requestingPermission = false }
        permissionMessage = nil
        if await delivery.permission() == .notRequested {
            do { try await delivery.requestPermission() }
            catch { permissionMessage = "macOS could not request permission. Check Notification Settings and try again." }
        }
        await refreshPermission()
    }

    func refreshPermission() async {
        let status = await delivery.permission()
        if status == .allowed { permissionMessage = nil }
        if permission != status { permission = status; scheduleSoon() }
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func sendGitHub(_ event: String, local: String, route: String) async {
        let date = clock()
        let options = preferences.notifications
        guard !sleeping, permission == .allowed, options.hours.allows(date, calendar: calendar()),
              !options.isSilenced(local, at: date) else { return }
        let alert = LocalNotification(id: UUID().uuidString, title: "Lookout · GitHub", body: event,
                                      repositoryID: route, target: .github)
        let submitted = await submit(alert)
        record([NotificationHistoryEntry(date: date, kind: .github, title: alert.title, detail: event,
                                         repositoryID: local, submitted: submitted)])
    }

    func sendTest() async {
        await refreshPermission()
        guard permission == .allowed else {
            testMessage = "Allow Lookout in System Settings to send a test."
            return
        }
        let alert = LocalNotification(id: "lookout.test", title: "Lookout — Test notification",
                                      body: "Lookout can submit notifications to macOS.", target: .settings)
        let submitted = await submit(alert)
        record([NotificationHistoryEntry(date: clock(), kind: .test, title: alert.title, detail: alert.body, submitted: submitted)])
        testMessage = submitted ? "Submitted to macOS." : "macOS could not accept the test notification."
    }

    func pruneHistory() {
        let retained = NotificationHistoryEntry.retained(history, at: clock())
        if retained != history { history = retained; save(history, key: "notificationHistory") }
    }

    func clearHistory() {
        history = []
        save(history, key: "notificationHistory")
    }

    func summaryPreview() -> NotificationSummaryReport { makeSummary(at: clock()) }

    func snooze(_ id: String, minutes: Int) {
        preferences.notifications.snoozedUntil[id] = clock().addingTimeInterval(TimeInterval(minutes * 60))
    }

    func snoozeUntilMorning(_ id: String, workingDay: Bool) {
        preferences.notifications.snoozedUntil[id] = preferences.notifications.hours.nextMorning(
            after: clock(), workingDay: workingDay, calendar: calendar()
        )
    }

    func canSnoozeUntilWorkingDay() -> Bool {
        !preferences.notifications.hours.days.isEmpty
    }

    func resetDefaults() { preferences.notifications = NotificationPreferences() }

    nonisolated static func localCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    private func observe() {
        withObservationTracking {
            _ = monitor.repositories
            _ = monitor.localRefreshing
            _ = monitor.repositories.contains(where: monitor.operationIsActive)
            _ = preferences.notifications
            _ = preferences.intervals.remote
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observe()
            }
        }
        scheduleSoon()
    }

    private func scheduleSoon() { arm(at: clock().addingTimeInterval(0.4)) }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
        deadline = nil
    }

    private func arm(at date: Date) {
        guard started, !sleeping, deadline.map({ $0 > date }) ?? true else { return }
        cancelTimer()
        deadline = date
        let delay = max(0, date.timeIntervalSince(clock()))
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(150)) } catch { return }
            self?.deadline = nil
            self?.timer = nil
            await self?.evaluate()
        }
    }

    func evaluate() async {
        guard !sleeping else { return }
        guard !running else { rerun = true; return }
        running = true
        defer {
            running = false
            if rerun { rerun = false; scheduleSoon() }
        }
        let date = clock()
        let calendar = calendar()
        let expiredSnoozes = preferences.notifications.snoozedUntil.filter { $0.value <= date }
        if !expiredSnoozes.isEmpty {
            for id in expiredSnoozes.keys { preferences.notifications.snoozedUntil.removeValue(forKey: id) }
        }
        if let expires = preferences.notifications.snoozedUntil.values.min() { arm(at: expires) }

        let settings = preferences.notifications
        let before = rules
        if settings.enabled != previouslyEnabled {
            previouslyEnabled = settings.enabled
            rules.discardPendingIncoming()
        }
        let observed = monitor.repositories.filter { !monitor.operationIsActive($0) }
        let evaluation = rules.evaluate(observed, preferences: settings, at: date, calendar: calendar,
                                        observedSince: observedSince, remoteValidity: remoteValidity)
        if rules != before { save(rules, key: "notificationRules") }

        guard settings.enabled else { return }
        if let next = evaluation.next { arm(at: next) }
        if let next = rules.nextSummary(settings, after: date, calendar: calendar) { arm(at: next) }
        guard permission == .allowed else { return }
        if !evaluation.alerts.isEmpty {
            await deliverBatch(evaluation.alerts, settings: settings, at: date)
        }
        let current = clock()
        guard preferences.notifications == settings, !sleeping, !monitor.localRefreshing,
              !monitor.repositories.contains(where: monitor.operationIsActive),
              rules.summaryDue(settings, at: current, calendar: calendar) else { return }
        if let retry = summaryRetry, retry > current {
            arm(at: retry)
        } else {
            await deliverSummary(makeSummary(at: current), settings: settings, calendar: calendar)
        }
    }

    private var remoteValidity: TimeInterval { TimeInterval(max(120, preferences.intervals.remote * 2)) }

    private func makeSummary(at date: Date) -> NotificationSummaryReport {
        NotificationSummaryReport(repositories: monitor.repositories, preferences: preferences.notifications,
                                  at: date, observedSince: observedSince, remoteValidity: remoteValidity)
    }

    private func deliverBatch(_ alerts: [RepositoryNotification], settings: NotificationPreferences, at date: Date) async {
        let showNames = !settings.hideRepositoryNames
        let ids = Set(alerts.map(\.repositoryID))
        let first = alerts[0]
        let names = Dictionary(uniqueKeysWithValues: monitor.repositories.map {
            ($0.notificationID, preferences.displayName(for: $0))
        })
        let firstName = names[first.repositoryID] ?? first.repositoryName
        let notification: LocalNotification
        if alerts.count == 1 {
            let title = showNames ? "\(first.kind.title) — \(firstName)" : first.kind.title
            notification = LocalNotification(id: first.id, title: title, body: first.body(showBranch: showNames),
                                             repositoryID: first.repositoryID, target: .repository)
        } else {
            let body = NotificationKind.allCases.compactMap { kind -> String? in
                let count = alerts.filter { $0.kind == kind }.count
                return count == 0 ? nil : "\(kind.title) · \(count)"
            }.joined(separator: "\n")
            let title = ids.count == 1 && showNames ? "Repository activity — \(firstName)"
                : "Lookout — Activity in \(ids.count) \(ids.count == 1 ? "repository" : "repositories")"
            notification = LocalNotification(id: ids.count == 1 ? first.repositoryID + ".activity" : "lookout.activity",
                                             title: title, body: body, repositoryID: ids.count == 1 ? first.repositoryID : nil,
                                             target: ids.count == 1 ? .repository : .history)
        }
        rules.beginBatch(at: date)
        save(rules, key: "notificationRules")
        let submitted = await submit(notification)
        if submitted {
            rules.submitted(alerts, at: date)
            save(rules, key: "notificationRules")
        }
        record(alerts.map { alert in
            NotificationHistoryEntry(date: date, kind: alert.kind, title: alert.kind.title, detail: alert.body(showBranch: false),
                                     repositoryID: alert.repositoryID,
                                     repositoryName: names[alert.repositoryID] ?? alert.repositoryName, submitted: submitted)
        })
        scheduleSoon()
    }

    private func deliverSummary(_ report: NotificationSummaryReport, settings: NotificationPreferences,
                                calendar: Calendar) async {
        guard !report.entries.isEmpty || (report.allClear && settings.summary.allClear) else {
            rules.completeSummary(at: report.date, calendar: calendar)
            save(rules, key: "notificationRules")
            return
        }
        let alert = LocalNotification(id: "lookout.summary", title: "Lookout — End-of-day summary", body: report.body, target: .summary)
        let submitted = await submit(alert)
        if submitted {
            lastSummary = report
            save(report, key: "lastNotificationSummary")
            rules.completeSummary(at: report.date, calendar: calendar)
            save(rules, key: "notificationRules")
            summaryRetry = nil
        } else {
            summaryRetry = report.date.addingTimeInterval(60)
            if let summaryRetry { arm(at: summaryRetry) }
        }
        record([NotificationHistoryEntry(date: report.date, kind: .summary, title: alert.title, detail: alert.body, submitted: submitted)])
    }

    private func submit(_ notification: LocalNotification) async -> Bool {
        do {
            try await delivery.submit(notification)
            return true
        } catch {
            await refreshPermission()
            return false
        }
    }

    private func record(_ entries: [NotificationHistoryEntry]) {
        history = NotificationHistoryEntry.retained(entries + history, at: clock())
        save(history, key: "notificationHistory")
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? PropertyListEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? PropertyListDecoder().decode(type, from: $0) }
    }
}
