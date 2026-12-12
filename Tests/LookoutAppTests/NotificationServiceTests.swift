import Foundation
@testable import Lookout
import LookoutCore
import Testing
import UserNotifications

@MainActor
struct NotificationServiceTests {
    @Test func permissionsAreRequestedOnlyOnExplicitEnable() async throws {
        let suite = "LookoutNotificationService." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        let transport = Delivery()
        let service = NotificationService(monitor: Monitor(preferences: preferences), preferences: preferences,
                                          delivery: transport, defaults: defaults)
        await service.refreshPermission()
        await service.evaluate()
        #expect(!preferences.notifications.enabled)
        #expect(service.permission == .notRequested)
        #expect(transport.permissionRequests == 0)
        await service.enablePermission()
        #expect(transport.permissionRequests == 1)
        #expect(service.permission == .denied)
        await service.enablePermission()
        #expect(transport.permissionRequests == 1)
        transport.status = .allowed
        await service.sendTest()
        #expect(service.permission == .allowed)
        #expect(transport.notifications.map(\.target) == [.settings])
        #expect(service.history.first?.submitted == true)
        transport.reject = true
        await service.sendTest()
        #expect(service.history.first?.submitted == false)
    }

    @Test func clearingHistoryPreservesTheRulesAndSnoozes() throws {
        let suite = "LookoutNotificationStorage." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let date = Date(timeIntervalSince1970: 1_795_000_000)
        let old = NotificationHistoryEntry(date: date.addingTimeInterval(-31 * 86_400), kind: .test,
                                           title: "Expired", detail: "", submitted: true)
        let recent = (0..<225).map { minutes in
            NotificationHistoryEntry(date: date.addingTimeInterval(TimeInterval(-60 * minutes)), kind: .test,
                                     title: "Test", detail: "", submitted: minutes != 0)
        }
        defaults.set(try PropertyListEncoder().encode([old] + recent), forKey: "notificationHistory")
        var rules = NotificationRules()
        rules.beginBatch(at: date)
        let data = try PropertyListEncoder().encode(rules)
        defaults.set(data, forKey: "notificationRules")
        let preferences = Preferences(defaults: defaults)
        let service = NotificationService(monitor: Monitor(preferences: preferences), preferences: preferences,
                                          delivery: Delivery(), defaults: defaults, clock: { date })
        #expect(service.history.count == 200)
        #expect(service.history.first?.submitted == false)
        service.snooze("repository-id", minutes: 60)
        service.clearHistory()
        let relaunched = Preferences(defaults: defaults)
        #expect(relaunched.notifications.snoozedUntil["repository-id"] == date.addingTimeInterval(3600))
        #expect(defaults.data(forKey: "notificationRules") == data)
        #expect(service.history.isEmpty)
        #expect(NotificationService(monitor: Monitor(preferences: relaunched), preferences: relaunched,
                                    delivery: Delivery(), defaults: defaults, clock: { date }).history.isEmpty)
    }

    @Test func scheduleControlsRoundTripLocalWallTimes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let summary = NotificationScheduleTime.date(for: 1015, calendar: calendar)
        #expect(calendar.component(.hour, from: summary) == 16)
        #expect(calendar.component(.minute, from: summary) == 55)
        #expect(NotificationScheduleTime.minute(of: summary, calendar: calendar) == 1015)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let morning = NotificationScheduleTime.date(for: 540, calendar: calendar)
        #expect(calendar.component(.hour, from: morning) == 9)
        #expect(calendar.component(.minute, from: morning) == 0)
        #expect(NotificationScheduleTime.minute(of: morning, calendar: calendar) == 540)
    }

    @Test func actionsRouteOnlyToTheTypedDestination() {
        let defaultAction = UNNotificationDefaultActionIdentifier
        #expect(MacNotificationDelivery.destination(action: defaultAction, category: "repository", repositoryID: "worktree") == .inspect("worktree"))
        #expect(MacNotificationDelivery.destination(action: "snooze", category: "repository", repositoryID: "worktree") == .snooze("worktree"))
        #expect(MacNotificationDelivery.destination(action: "editor", category: "repository", repositoryID: "worktree") == .editor("worktree"))
        #expect(MacNotificationDelivery.destination(action: defaultAction, category: "summary", repositoryID: nil) == .summary)
        #expect(MacNotificationDelivery.destination(action: defaultAction, category: "history", repositoryID: nil) == .history)
        #expect(MacNotificationDelivery.destination(action: "editor", category: "repository", repositoryID: nil) == nil)
        #expect(MacNotificationDelivery.destination(action: "push", category: "repository", repositoryID: "worktree") == nil)
    }

    private final class Delivery: NotificationDelivery {
        var status = NotificationPermission.notRequested
        var permissionRequests = 0
        var notifications: [LocalNotification] = []
        var reject = false
        func permission() async -> NotificationPermission { status }
        func requestPermission() async { permissionRequests += 1; status = .denied }
        func submit(_ notification: LocalNotification) async throws {
            if reject { throw CocoaError(.fileWriteNoPermission) }
            notifications.append(notification)
        }
    }
}
