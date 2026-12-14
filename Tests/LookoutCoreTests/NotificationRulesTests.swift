import Foundation
@testable import LookoutCore
import Testing

struct NotificationRulesTests {
    private let calendar: Calendar
    private let monday: Date

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        self.calendar = calendar
        monday = DateComponents(calendar: calendar, year: 2026, month: 12, day: 7, hour: 9).date!
    }

    @Test func incomingBaselinesAndDetectsNewIDsDespiteAnUnchangedCount() throws {
        var rules = NotificationRules()
        let settings = enabled()
        var repository = sample(behind: ["old"])
        #expect(evaluate(&rules, [repository], settings).alerts.isEmpty)
        repository.remote.comparisonCommit = "replacement"
        repository.remote.incomingCommitIDs = ["replacement"]
        repository.remote.issue = .network
        #expect(evaluate(&rules, [repository], settings, minutes: 1).alerts.isEmpty)
        repository.remote.issue = nil
        let alerts = evaluate(&rules, [repository], settings, minutes: 2).alerts
        #expect(alerts.map(\.kind) == [.incoming])
        #expect(alerts.first?.incoming == ["replacement"])
        rules.submitted(alerts, at: monday.addingTimeInterval(120))

        var relaunched = try roundTrip(rules)
        #expect(evaluate(&relaunched, [repository], settings, minutes: 3).alerts.isEmpty)
        repository.remote.comparisonCommit = "old"
        repository.remote.incomingCommitIDs = ["old"]
        #expect(evaluate(&relaunched, [repository], settings, minutes: 4).alerts.isEmpty)
        repository.remote.comparisonCommit = "additional"
        repository.remote.incomingCommitIDs = ["additional", "old"]
        repository.remote.divergence = Divergence(ahead: 0, behind: 2)
        #expect(evaluate(&relaunched, [repository], settings, minutes: 5).alerts.first?.incoming == ["additional"])
    }

    @Test func pendingIncomingClearsOnPullAndHonoursFreshnessAndSnooze() {
        var rules = NotificationRules()
        var settings = enabled()
        var repository = sample()
        #expect(evaluate(&rules, [repository], settings).alerts.isEmpty)
        settings.snoozedUntil[repository.notificationID] = monday.addingTimeInterval(600)
        repository.remote.comparisonCommit = "new"
        repository.remote.incomingCommitIDs = ["new"]
        repository.remote.divergence = Divergence(ahead: 0, behind: 1)
        #expect(evaluate(&rules, [repository], settings, minutes: 1).alerts.isEmpty)
        let expired = rules.evaluate([repository], preferences: settings, at: monday.addingTimeInterval(660),
                                     calendar: calendar, remoteValidity: 600)
        #expect(expired.alerts.isEmpty)
        repository.remote.checkedAt = monday.addingTimeInterval(660)
        #expect(evaluate(&rules, [repository], settings, minutes: 11).alerts.map(\.kind) == [.incoming])
        repository.remote.incomingCommitIDs = []
        repository.remote.divergence = Divergence(ahead: 0, behind: 0)
        #expect(evaluate(&rules, [repository], settings, minutes: 12).alerts.isEmpty)
    }

    @Test func outstandingAgePersistsAndOnlyResolutionStartsAnotherReminder() throws {
        var rules = NotificationRules()
        var settings = enabled()
        settings.repeatMinutes = 10
        var repository = sample(ahead: 1, changed: 1)
        #expect(evaluate(&rules, [repository], settings).alerts.isEmpty)
        repository.tree?.changed = 6
        repository.remote.divergence = Divergence(ahead: 2, behind: 0)
        #expect(evaluate(&rules, [repository], settings, minutes: 59).alerts.isEmpty)

        var resumed = try roundTrip(rules)
        let outgoing = evaluate(&resumed, [repository], settings, minutes: 60).alerts
        #expect(outgoing.map(\.kind) == [.unpushed])
        #expect(outgoing.first?.count == 2)
        resumed.submitted(outgoing, at: monday.addingTimeInterval(3600))
        #expect(evaluate(&resumed, [repository], settings, minutes: 61).alerts.isEmpty)
        settings.repeatReminders = true
        #expect(evaluate(&resumed, [repository], settings, minutes: 70).alerts.map(\.kind) == [.unpushed])
        settings.repeatReminders = false
        repository.remote.comparisonIsLocal = true
        repository.remote.issue = .network
        repository.remote.divergence = Divergence(ahead: 0, behind: 0)
        let uncommitted = evaluate(&resumed, [repository], settings, minutes: 120).alerts
        #expect(uncommitted.map(\.kind) == [.uncommitted])
        #expect(uncommitted.first?.count == 6)
        resumed.submitted(uncommitted, at: monday.addingTimeInterval(7200))

        repository.localIssue = .localFailure
        repository.tree?.changed = 0
        #expect(evaluate(&resumed, [repository], settings, minutes: 121).alerts.isEmpty)
        repository.tree?.changed = 3
        repository.localIssue = nil
        #expect(evaluate(&resumed, [repository], settings, minutes: 122).alerts.isEmpty)
        repository.tree?.changed = 0
        #expect(evaluate(&resumed, [repository], settings, minutes: 123).alerts.isEmpty)
        repository.tree?.changed = 3
        #expect(evaluate(&resumed, [repository], settings, minutes: 124).alerts.isEmpty)
        #expect(evaluate(&resumed, [repository], settings, minutes: 244).alerts.map(\.kind) == [.uncommitted])
    }

    @Test func resumesOnlyCurrentConditionsAndKeepsRateLimitedWork() {
        var rules = NotificationRules()
        var settings = enabled()
        settings.uncommittedMinutes = 1
        settings.unpushedMinutes = 1
        var repository = sample(ahead: 1, changed: 1)
        #expect(evaluate(&rules, [repository], settings).alerts.isEmpty)
        settings.snoozedUntil[repository.notificationID] = monday.addingTimeInterval(180)
        #expect(evaluate(&rules, [repository], settings, minutes: 1).alerts.isEmpty)
        repository.remote.divergence = Divergence(ahead: 0, behind: 0)
        #expect(evaluate(&rules, [repository], settings, minutes: 2).alerts.isEmpty)
        rules.beginBatch(at: monday.addingTimeInterval(180))
        let throttled = evaluate(&rules, [repository], settings, minutes: 3)
        #expect(throttled.alerts.isEmpty)
        #expect(throttled.next == monday.addingTimeInterval(240))
        let awakened = rules.evaluate([repository], preferences: settings, at: monday.addingTimeInterval(240),
                                     calendar: calendar, observedSince: monday.addingTimeInterval(210))
        #expect(awakened.alerts.isEmpty)
        repository.localCheckedAt = monday.addingTimeInterval(240)
        #expect(evaluate(&rules, [repository], settings, minutes: 4).alerts.map(\.kind) == [.uncommitted])
    }

    @Test func overridesAreStableAcrossMovesAndSeparateForWorktrees() throws {
        var rules = NotificationRules()
        var settings = enabled()
        settings.uncommitted = false
        settings.uncommittedMinutes = 1
        var primary = sample(changed: 1)
        primary.identity = "primary"
        var moved = sample(path: "/moved/project", changed: 1)
        moved.identity = primary.identity
        var worktree = sample(path: "/worktree", changed: 1)
        worktree.identity = "worktree"
        var value = RepositoryNotificationPreferences()
        value.uncommitted = true
        settings.overrides[primary.notificationID] = value
        #expect(evaluate(&rules, [primary, worktree], settings).alerts.isEmpty)
        #expect(evaluate(&rules, [moved, worktree], settings, minutes: 1).alerts.map(\.repositoryID) == [primary.notificationID])
        value.muted = true
        settings.overrides[moved.notificationID] = value
        #expect(evaluate(&rules, [moved, worktree], settings, minutes: 2).alerts.isEmpty)
        value.muted = false
        settings.overrides[moved.notificationID] = value
        moved.isPaused = true
        #expect(evaluate(&rules, [moved, worktree], settings, minutes: 3).alerts.isEmpty)
        #expect(evaluate(&rules, [worktree], settings, minutes: 4).alerts.isEmpty)
        moved.isPaused = false
        settings.snoozedUntil[moved.notificationID] = monday.addingTimeInterval(360)
        let persisted = try roundTrip(settings)
        #expect(evaluate(&rules, [moved, worktree], persisted, minutes: 5).alerts.isEmpty)
        #expect(evaluate(&rules, [moved, worktree], persisted, minutes: 6).alerts.map(\.repositoryID) == [moved.notificationID])
        worktree.isUnavailable = true
        #expect(NotificationSummaryReport(repositories: [moved, worktree], preferences: persisted, at: monday).attention == 0)
    }

    @Test func branchAndUpstreamChangesResetTheComparisonEpisode() {
        var rules = NotificationRules()
        var settings = enabled()
        settings.unpushedMinutes = 15
        var repository = sample(ahead: 1)
        #expect(evaluate(&rules, [repository], settings).alerts.isEmpty)
        repository.tree?.branch = "feature"
        repository.remote.upstream = upstream(branch: "feature", source: "refs/heads/topic")
        #expect(evaluate(&rules, [repository], settings, minutes: 14).alerts.isEmpty)
        #expect(evaluate(&rules, [repository], settings, minutes: 15).alerts.isEmpty)
        #expect(evaluate(&rules, [repository], settings, minutes: 29).alerts.map(\.kind) == [.unpushed])
        repository.remote.upstream = upstream(branch: "feature", source: "refs/heads/other")
        #expect(evaluate(&rules, [repository], settings, minutes: 30).alerts.isEmpty)
        #expect(evaluate(&rules, [repository], settings, minutes: 44).alerts.isEmpty)
    }

    @Test func returningToBranchKeepsOutgoingAgeAndSeenIncomingCommits() throws {
        var rules = NotificationRules()
        var prefs = enabled()
        prefs.unpushedMinutes = 15
        let first = sample(ahead: 1, behind: ["old"])
        _ = evaluate(&rules, [first], prefs)
        var other = sample()
        other.tree?.branch = "feature"
        other.remote.upstream = upstream(branch: "feature")
        _ = evaluate(&rules, [other], prefs, minutes: 7)
        var restarted = try roundTrip(rules)
        let alerts = evaluate(&restarted, [first], prefs, minutes: 16).alerts
        #expect(alerts.map(\.kind) == [.unpushed])
        restarted.submitted(alerts, at: monday.addingTimeInterval(960))
        _ = evaluate(&restarted, [other], prefs, minutes: 17)
        #expect(evaluate(&restarted, [first], prefs, minutes: 33).alerts.isEmpty)
    }

    @Test func workingHoursQuietPeriodWeekendAndOvernight() {
        var hours = NotificationHours()
        #expect(hours.allows(monday, calendar: calendar))
        #expect(!hours.allows(monday.addingTimeInterval(-60), calendar: calendar))
        #expect(!hours.allows(monday.addingTimeInterval(8 * 3600), calendar: calendar))
        #expect(!hours.allows(monday.addingTimeInterval(-86_400), calendar: calendar))
        hours.days = [2]
        hours.start = 22 * 60
        hours.end = 6 * 60
        let tuesdayAtTwo = monday.addingTimeInterval(17 * 3600)
        #expect(hours.allows(tuesdayAtTwo, calendar: calendar))
        #expect(!hours.allows(tuesdayAtTwo.addingTimeInterval(-86_400), calendar: calendar))
        hours.quiet = true
        hours.quietStart = 23 * 60
        hours.quietEnd = 3 * 60
        #expect(!hours.allows(tuesdayAtTwo, calendar: calendar))
        #expect(hours.allows(tuesdayAtTwo.addingTimeInterval(3600), calendar: calendar))
        #expect(hours.nextBoundary(after: tuesdayAtTwo, calendar: calendar) == tuesdayAtTwo.addingTimeInterval(3600))
        hours.restricted = false
        #expect(!hours.allows(tuesdayAtTwo, calendar: calendar))
        hours.quietEnd = hours.quietStart
        #expect(hours.hasInvalidTimes)
        #expect(!hours.allows(monday, calendar: calendar))
        #expect(hours.nextMorning(after: monday, workingDay: true, calendar: calendar) == monday.addingTimeInterval(181 * 3600))
    }

    @Test func summaryIsLocalDeduplicatedAfterRestartAndNeverBackfills() throws {
        var settings = enabled()
        settings.hours.restricted = false
        let planned = monday.addingTimeInterval(475 * 60)
        var rules = NotificationRules()
        #expect(rules.nextSummary(settings, after: monday, calendar: calendar) == planned)
        #expect(!rules.summaryDue(settings, at: planned.addingTimeInterval(-1), calendar: calendar))
        #expect(rules.summaryDue(settings, at: planned.addingTimeInterval(9 * 60), calendar: calendar))
        #expect(!rules.summaryDue(settings, at: planned.addingTimeInterval(10 * 60), calendar: calendar))
        rules.completeSummary(at: planned, calendar: calendar)
        let resumed = try roundTrip(rules)
        #expect(!resumed.summaryDue(settings, at: planned, calendar: calendar))

        let friday = planned.addingTimeInterval(4 * 86_400)
        #expect(resumed.nextSummary(settings, after: friday.addingTimeInterval(1), calendar: calendar) ==
                planned.addingTimeInterval(7 * 86_400))
        #expect(!resumed.summaryDue(settings, at: monday.addingTimeInterval(7 * 86_400), calendar: calendar))
        settings.hours.restricted = true
        settings.hours.end = 16 * 60
        #expect(!resumed.summaryDue(settings, at: friday, calendar: calendar))
    }

    @Test func summaryAcrossDaylightSavingAndTimeZoneChanges() throws {
        var newYork = calendar
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        var settings = enabled()
        settings.hours.restricted = false
        settings.summary.days = [1]
        settings.summary.minute = 150
        var rules = NotificationRules()
        let spring = try #require(DateComponents(calendar: newYork, year: 2026, month: 3, day: 8).date)
        let due = try #require(rules.nextSummary(settings, after: spring, calendar: newYork))
        #expect(newYork.component(.hour, from: due) == 3)
        #expect(rules.summaryDue(settings, at: due, calendar: newYork))
        #expect(!rules.summaryDue(settings, at: due, calendar: calendar))
        settings.summary.minute = 90
        let fall = try #require(DateComponents(calendar: newYork, year: 2026, month: 11, day: 1).date)
        let first = try #require(rules.nextSummary(settings, after: fall, calendar: newYork))
        rules.completeSummary(at: first, calendar: newYork)
        let repeated = first.addingTimeInterval(3600)
        #expect(newYork.component(.hour, from: repeated) == 1)
        #expect(!rules.summaryDue(settings, at: repeated, calendar: newYork))
    }

    @Test func summaryCountsUniqueAttentionAndNeverCallsUnknownSynchronised() {
        let settings = enabled()
        let diverged = sample(ahead: 3, behind: ["remote"], changed: 5)
        var unknown = sample(path: "/unavailable")
        unknown.isUnavailable = true
        var excludedFromSummary = sample(path: "/muted", changed: 1)
        excludedFromSummary.identity = "muted"
        var muted = RepositoryNotificationPreferences()
        muted.muted = true
        var configured = settings
        configured.overrides[excludedFromSummary.notificationID] = muted
        let report = NotificationSummaryReport(repositories: [diverged, unknown, excludedFromSummary], preferences: configured, at: monday)
        #expect(report.monitored == 3)
        #expect(report.attention == 1)
        #expect(report.count(.uncommitted) == 1)
        #expect(report.count(.incoming) == 1)
        #expect(report.count(.outgoing) == 1)
        #expect(report.count(.diverged) == 1)
        #expect(report.count(.unavailable) == 1)
        #expect(!report.allClear)
        configured.summary.includes.remove(.unavailable)
        let unavailable = NotificationSummaryReport(repositories: [unknown], preferences: configured, at: monday)
        #expect(unavailable.entries.isEmpty)
        #expect(!unavailable.allClear)
        #expect(NotificationSummaryReport(repositories: [sample()], preferences: configured, at: monday).allClear)
    }

    @Test @MainActor func existingPreferencesSurviveInvalidNewSettingsAndPersist() throws {
        let suite = "LookoutNotificationsTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "showCount")
        defaults.set(false, forKey: "includesPreReleases")
        defaults.set(60, forKey: "localInterval")
        defaults.set(Data([1, 2, 3]), forKey: "notifications")
        let preferences = Preferences(defaults: defaults)
        #expect(!preferences.showCount)
        #expect(!preferences.includesPreReleases)
        #expect(preferences.intervals.local == 60)
        #expect(preferences.mainInterface == .menuBar)
        #expect(preferences.notifications == NotificationPreferences())
        preferences.notifications.enabled = true
        preferences.notifications.summary.minute = 721
        preferences.notifications.unpushedMinutes = -20
        preferences.notifications.snoozedUntil["test"] = monday
        preferences.mainInterface = .remember
        preferences.lastInterfaceWasStandalone = true

        let relaunched = Preferences(defaults: defaults)
        #expect(relaunched.notifications.enabled)
        #expect(relaunched.notifications.summary.minute == 721)
        #expect(relaunched.notifications.unpushedMinutes == 60)
        #expect(relaunched.notifications.snoozedUntil["test"] == monday)
        #expect(relaunched.mainInterface.opensWindow(lastWasStandalone: relaunched.lastInterfaceWasStandalone, launchedAtLogin: false))
        #expect(!relaunched.mainInterface.opensWindow(lastWasStandalone: true, launchedAtLogin: true))
        #expect(MainInterfaceStartup.standalone.opensWindow(lastWasStandalone: false, launchedAtLogin: true))
    }

    @Test func gitComparisonUsesObjectIDsAndLocalPushClearsOutgoingWithoutFetching() async throws {
        let fixture = try Fixture()
        let local = try fixture.repository("local")
        let bare = fixture.root.appendingPathComponent("bare.git")
        try fixture.run(fixture.root, "init", "--bare", "--initial-branch=trunk", bare.path)
        try fixture.run(local, "remote", "add", "custom", bare.path)
        try fixture.run(local, "push", "-u", "custom", "HEAD:trunk")
        let peer = fixture.root.appendingPathComponent("peer")
        try fixture.run(fixture.root, "clone", bare.path, peer.path)
        let git = GitClient(executable: fixture.git)
        var repository = await git.check(Repository(path: local.path), fetch: true, force: true)
        #expect(repository.remote.incomingCommitIDs == [])
        try fixture.commit("one", in: peer)
        try fixture.commit("two", in: peer)
        try fixture.run(peer, "push")
        let ids = try fixture.run(peer, "rev-list", "--max-count=2", "HEAD").split(whereSeparator: \.isNewline).map(String.init)
        repository = await git.check(repository, fetch: true, force: true)
        #expect(repository.remote.upstream?.remote == "custom")
        #expect(repository.remote.incomingCommitIDs == ids)
        #expect(repository.remote.divergence == Divergence(ahead: 0, behind: 2))
        try fixture.run(local, "fetch", "custom")
        try fixture.run(local, "merge", "--ff-only", "custom/trunk")
        try fixture.commit("outgoing", in: local)
        repository = await git.check(repository, fetch: false, force: false)
        #expect(repository.remote.divergence == Divergence(ahead: 1, behind: 0))
        #expect(repository.remote.incomingCommitIDs == [])
        let lastFetch = repository.remote.checkedAt
        try fixture.run(local, "push")
        repository = await git.check(repository, fetch: false, force: false)
        #expect(repository.remote.divergence == Divergence(ahead: 0, behind: 0))
        #expect(repository.remote.checkedAt == lastFetch)
    }

    private func roundTrip<Value: Codable>(_ value: Value) throws -> Value {
        try PropertyListDecoder().decode(Value.self, from: PropertyListEncoder().encode(value))
    }

    private func evaluate(_ rules: inout NotificationRules, _ repositories: [Repository], _ preferences: NotificationPreferences,
                          minutes: Int = 0) -> NotificationRules.Evaluation {
        rules.evaluate(repositories, preferences: preferences, at: monday.addingTimeInterval(TimeInterval(minutes * 60)),
                       calendar: calendar)
    }

    private func enabled() -> NotificationPreferences {
        var preferences = NotificationPreferences()
        preferences.enabled = true
        return preferences
    }

    private func upstream(branch: String = "trunk", source: String = "refs/heads/topic") -> Upstream {
        Upstream(branch: branch, remote: "custom", source: source, label: "custom/topic", urlFingerprint: "remote", isFileRemote: true)
    }

    private func sample(path: String = "/project", ahead: Int = 0, behind: [String] = [], changed: Int = 0) -> Repository {
        var repository = Repository(path: path)
        var tree = WorkingTree()
        tree.branch = "trunk"
        tree.head = "local"
        tree.changed = changed
        repository.tree = tree
        repository.localCheckedAt = monday
        repository.remote.upstream = upstream()
        repository.remote.checkedAt = monday
        repository.remote.comparisonCommit = behind.first ?? "base"
        repository.remote.incomingCommitIDs = behind
        repository.remote.divergence = Divergence(ahead: ahead, behind: behind.count)
        return repository
    }
}
