import LookoutCore
import SwiftUI

struct RepositoryNotificationMenu: View {
    let repository: Repository
    let preferences: Preferences
    let service: NotificationService

    private var id: String { repository.notificationID }
    private var value: RepositoryNotificationPreferences {
        preferences.notifications.overrides[id] ?? RepositoryNotificationPreferences()
    }

    var body: some View {
        Menu("Notifications", systemImage: "bell") {
            override("Incoming Commits", \.incoming)
            override("Unpushed Commit Reminders", \.unpushed)
            override("Uncommitted Change Reminders", \.uncommitted)
            override("Include in Daily Summary", \.summary)
            Divider()
            Button(value.muted ? "Unmute Repository" : "Mute Repository") { update(\.muted, !value.muted) }
            if let expiry = preferences.notifications.snoozedUntil[id], expiry > Date() {
                Text("Snoozed until \(expiry.formatted(date: .abbreviated, time: .shortened))")
                Button("End Snooze") { preferences.notifications.snoozedUntil.removeValue(forKey: id) }
            }
            Menu("Snooze", systemImage: "moon.zzz") {
                ForEach([15, 30, 60, 120], id: \.self) { minutes in
                    Button(notificationDelayLabel(minutes)) { service.snooze(id, minutes: minutes) }
                }
                Button("Until Tomorrow Morning") { service.snoozeUntilMorning(id, workingDay: false) }
                Button("Until Next Working Day") { service.snoozeUntilMorning(id, workingDay: true) }
                    .disabled(!service.canSnoozeUntilWorkingDay())
            }
            Divider()
            Button("Restore Global Settings") { preferences.notifications.overrides.removeValue(forKey: id) }
                .disabled(preferences.notifications.overrides[id] == nil)
        }
    }

    private func override(_ title: String, _ key: WritableKeyPath<RepositoryNotificationPreferences, Bool?>) -> some View {
        Picker(title, selection: Binding(get: { value[keyPath: key] }, set: { update(key, $0) })) {
            Text("Use Global Settings").tag(Bool?.none)
            Text("On").tag(Bool?.some(true))
            Text("Off").tag(Bool?.some(false))
        }
    }

    private func update<Value>(_ key: WritableKeyPath<RepositoryNotificationPreferences, Value>, _ newValue: Value) {
        var settings = value
        settings[keyPath: key] = newValue
        preferences.notifications.overrides[id] = settings == RepositoryNotificationPreferences() ? nil : settings
    }
}

struct RepositorySilenceIndicator: View {
    let repository: Repository
    let preferences: Preferences

    var body: some View {
        if preferences.notifications.overrides[repository.notificationID]?.muted == true {
            indicator("bell.slash", "Notifications muted")
        } else if let expiry = preferences.notifications.snoozedUntil[repository.notificationID], expiry > Date() {
            indicator("moon.zzz", "Notifications snoozed until \(expiry.formatted(date: .abbreviated, time: .shortened))")
        }
    }

    private func indicator(_ name: String, _ label: String) -> some View {
        Image(systemName: name).font(.caption).foregroundStyle(.secondary)
            .help(label).accessibilityLabel(label)
    }
}

struct NotificationSettingsView: View {
    @Bindable var preferences: Preferences
    let monitor: Monitor
    let service: NotificationService
    let showHistory: () -> Void
    let previewSummary: () -> Void
    @ViewState<Bool> private var clearingHistory = false
    @ViewState<Bool> private var restoringDefaults = false

    var body: some View {
        Form {
            Section("General") {
                Toggle("Enable Lookout notifications", isOn: Binding(
                    get: { preferences.notifications.enabled }, set: service.setEnabled
                ))
                .disabled(service.requestingPermission)
                LabeledContent("macOS notification permission", value: service.permission.rawValue)
                HStack {
                    if service.permission == .notRequested && preferences.notifications.enabled {
                        Button("Enable Notifications") { Task { await service.enablePermission() } }
                            .disabled(service.requestingPermission)
                    }
                    Button("Open Notification Settings", action: service.openSystemSettings)
                    Button("Send Test Notification") { Task { await service.sendTest() } }
                        .disabled(service.permission != .allowed)
                }
                if let message = service.permissionMessage ?? service.testMessage { Text(message).foregroundStyle(.secondary) }
                Toggle("Hide repository and branch names in macOS alerts", isOn: $preferences.notifications.hideRepositoryNames)
            }
            Section("Repository Notifications") {
                Toggle("Notify about incoming commits", isOn: $preferences.notifications.incoming)
                Toggle("Remind about unpushed commits", isOn: $preferences.notifications.unpushed)
                interval("Unpushed reminder delay", value: $preferences.notifications.unpushedMinutes)
                Toggle("Remind about uncommitted changes", isOn: $preferences.notifications.uncommitted)
                interval("Uncommitted reminder delay", value: $preferences.notifications.uncommittedMinutes)
                Toggle("Repeat unresolved reminders", isOn: $preferences.notifications.repeatReminders)
                if preferences.notifications.repeatReminders {
                    interval("Repeat after", value: $preferences.notifications.repeatMinutes)
                }
            }
            Section("Daily Summary") {
                Toggle("Enable end-of-day summary", isOn: $preferences.notifications.summary.enabled)
                time("Summary time", minute: $preferences.notifications.summary.minute)
                days("Summary days", selection: $preferences.notifications.summary.days)
                ForEach(SummaryCondition.allCases) { condition in
                    Toggle(condition.title, isOn: Binding(
                        get: { preferences.notifications.summary.includes.contains(condition) },
                        set: { included in
                            if included { preferences.notifications.summary.includes.insert(condition) }
                            else { preferences.notifications.summary.includes.remove(condition) }
                        }
                    ))
                }
                Toggle("Send an all-clear when every included repository is synchronised",
                       isOn: $preferences.notifications.summary.allClear)
                if let conflict = summaryConflict { Label(conflict, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
                Button("Preview Summary", action: previewSummary)
            }
            Section("Working Hours") {
                Toggle("Restrict notifications to working hours", isOn: $preferences.notifications.hours.restricted)
                days("Working days", selection: $preferences.notifications.hours.days)
                time("Working-day start", minute: $preferences.notifications.hours.start)
                time("Working-day end", minute: $preferences.notifications.hours.end)
                Toggle("Enable quiet period", isOn: $preferences.notifications.hours.quiet)
                if preferences.notifications.hours.quiet {
                    time("Quiet period starts", minute: $preferences.notifications.hours.quietStart)
                    time("Quiet period ends", minute: $preferences.notifications.hours.quietEnd)
                }
                if preferences.notifications.hours.hasInvalidTimes {
                    Label("Choose different start and end times to resume scheduled notifications.",
                          systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else if preferences.notifications.hours.restricted && preferences.notifications.hours.days.isEmpty {
                    Text("Select at least one working day or turn off the working-hours restriction.").foregroundStyle(.secondary)
                } else {
                    Text("An overnight working period belongs to the day it starts.").foregroundStyle(.secondary)
                }
            }
            Section("Repository Overrides") { repositoryOverrides }
            Section("Notification History") {
                Text("Lookout keeps up to 200 local entries for 30 days.").foregroundStyle(.secondary)
                HStack {
                    Button("View Notification History", action: showHistory)
                    Button("Clear History…") { clearingHistory = true }.disabled(service.history.isEmpty)
                }
            }
            Button("Restore Notification Defaults…") { restoringDefaults = true }
        }
        .formStyle(.grouped)
        .task { await service.refreshPermission() }
        .alert("Clear Notification History?", isPresented: $clearingHistory) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive, action: service.clearHistory)
        }
        .alert("Restore Notification Defaults?", isPresented: $restoringDefaults) {
            Button("Cancel", role: .cancel) {}
            Button("Restore Defaults", action: service.resetDefaults)
        } message: {
            Text("This clears repository overrides and snoozes and turns off Lookout notifications.")
        }
    }

    private var summaryConflict: String? {
        let settings = preferences.notifications
        guard settings.summary.enabled else { return nil }
        if settings.summary.days.isEmpty { return "Select at least one summary day." }
        let calendar = NotificationService.localCalendar()
        let today = calendar.startOfDay(for: Date())
        let minute = settings.summary.minute
        let blocked = (0..<7).compactMap { offset -> String? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today),
                  settings.summary.days.contains(calendar.component(.weekday, from: date)),
                  let time = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date),
                  !settings.hours.allows(time, calendar: calendar) else { return nil }
            return date.formatted(.dateTime.weekday(.wide))
        }
        guard !blocked.isEmpty else { return nil }
        return "Working hours or the quiet period block the summary on \(blocked.formatted(.list(type: .and)))."
    }

    @ViewBuilder private var repositoryOverrides: some View {
        let settings = preferences.notifications
        let ids = Set(settings.overrides.keys).union(settings.snoozedUntil.keys)
        let rows = monitor.repositories.filter { ids.contains($0.notificationID) }
        if ids.isEmpty {
            Text("Set preferences or snooze a repository from its More menu or Inspector.").foregroundStyle(.secondary)
        }
        ForEach(rows) { repository in
            HStack {
                Text(repository.name)
                RepositorySilenceIndicator(repository: repository, preferences: preferences)
                if let expiry = settings.snoozedUntil[repository.notificationID] {
                    Text("Until \(expiry.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                RepositoryNotificationMenu(repository: repository, preferences: preferences, service: service)
                    .fixedSize()
            }
        }
        let absent = ids.subtracting(rows.map(\.notificationID))
        if !absent.isEmpty {
            LabeledContent("Preferences for unlisted repositories", value: String(absent.count))
        }
    }

    private func interval(_ label: String, value: Binding<Int>) -> some View {
        NotificationDelayPicker(label: label, minutes: value)
    }

    private func time(_ label: String, minute: Binding<Int>) -> some View {
        let calendar = NotificationService.localCalendar()
        let binding = Binding<Date>(
            get: { NotificationScheduleTime.date(for: minute.wrappedValue, calendar: calendar) },
            set: { minute.wrappedValue = NotificationScheduleTime.minute(of: $0, calendar: calendar) }
        )
        return DatePicker(label, selection: binding, displayedComponents: .hourAndMinute)
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
    }

    private func days(_ label: String, selection: Binding<Set<Int>>) -> some View {
        let calendar = NotificationService.localCalendar()
        return LabeledContent(label) {
            HStack(spacing: 5) {
                ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                    Toggle(calendar.shortWeekdaySymbols[day - 1], isOn: Binding(
                        get: { selection.wrappedValue.contains(day) },
                        set: { selected in
                            if selected { selection.wrappedValue.insert(day) }
                            else { selection.wrappedValue.remove(day) }
                        }
                    ))
                    .toggleStyle(.button)
                    .accessibilityLabel(calendar.weekdaySymbols[day - 1])
                }
            }
        }
    }
}

enum NotificationScheduleTime {
    static func date(for minute: Int, calendar: Calendar) -> Date {
        let wallTime = DateComponents(year: 2001, month: 1, day: 15, hour: minute / 60, minute: minute % 60)
        return calendar.date(from: wallTime) ?? .now
    }

    static func minute(of date: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }
}

private struct NotificationDelayPicker: View {
    let label: String
    @Binding var minutes: Int
    @ViewState<Bool> private var usesCustom = false
    private let presets = [15, 30, 60, 120, 240, 480]

    var body: some View {
        let selection = Binding<Int>(
            get: { usesCustom || !presets.contains(minutes) ? -1 : minutes },
            set: { value in
                usesCustom = value == -1
                if value != -1 { minutes = value }
            }
        )
        VStack(alignment: .trailing, spacing: 6) {
            Picker(label, selection: selection) {
                ForEach(presets, id: \.self) { Text(notificationDelayLabel($0)).tag($0) }
                Text("Custom").tag(-1)
            }
            if selection.wrappedValue == -1 {
                HStack {
                    TextField("Minutes", value: Binding(
                        get: { minutes }, set: { minutes = min(10080, max(1, $0)) }
                    ), format: .number)
                    .frame(width: 80)
                    .accessibilityLabel(label + " in minutes")
                    Text("minutes").foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct NotificationHistoryView: View {
    let service: NotificationService
    let monitor: Monitor
    let inspect: (String) -> Void
    @ViewState<String?> private var repositoryID = nil
    @ViewState<NotificationKind?> private var kind = nil
    @ViewState<Bool> private var clearing = false

    var body: some View {
        let names = service.history.reduce(into: [String: String]()) { names, item in
            if let id = item.repositoryID, names[id] == nil { names[id] = item.repositoryName }
        }
        let filtered = service.history.filter {
            (repositoryID == nil || $0.repositoryID == repositoryID) && (kind == nil || $0.kind == kind)
        }
        VStack(spacing: 0) {
            HStack {
                Picker("Repository", selection: $repositoryID) {
                    Text("All").tag(String?.none)
                    ForEach(names.keys.sorted { (names[$0] ?? "") < (names[$1] ?? "") }, id: \.self) { id in
                        Text(names[id] ?? "").tag(Optional(id))
                    }
                }
                Picker("Type", selection: $kind) {
                    Text("All").tag(NotificationKind?.none)
                    ForEach(NotificationKind.allCases) { kind in Text(kind.title).tag(Optional(kind)) }
                }
                Spacer()
                Button("Clear History…") { clearing = true }.disabled(service.history.isEmpty)
            }
            .padding()
            ThemeDivider()
            if filtered.isEmpty {
                ContentUnavailableView("No Notifications", systemImage: "bell", description: Text("Submitted and failed requests appear here."))
            } else {
                List(filtered) { item in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline)
                            if let name = item.repositoryName { Text(name) }
                            Text(item.detail).foregroundStyle(.secondary)
                            Text(item.submitted ? "Submitted to macOS" : "Submission failed").font(.caption)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(item.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                            if let id = item.repositoryID,
                               monitor.repositories.contains(where: { $0.notificationID == id && !$0.isPaused && !$0.isUnavailable }) {
                                Button("Inspect Repository") { inspect(id) }
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .frame(minWidth: 630, idealWidth: 700, minHeight: 360, idealHeight: 510)
        .alert("Clear Notification History?", isPresented: $clearing) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive) { service.clearHistory(); repositoryID = nil; kind = nil }
        }
    }
}

@Observable
final class NotificationSummarySelection {
    var showsSubmitted = false
}

struct NotificationSummaryView: View {
    let service: NotificationService
    let selection: NotificationSummarySelection
    let monitor: Monitor
    let inspect: (String) -> Void

    var body: some View {
        let report = (selection.showsSubmitted ? service.lastSummary : nil) ?? service.summaryPreview()
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(report.date.formatted(date: .complete, time: .shortened)).font(.headline)
                Text("\(report.monitored) monitored · \(report.attention) need attention")
                Text(report.body).foregroundStyle(.secondary)
            }
            .padding()
            ThemeDivider()
            if report.entries.isEmpty {
                ContentUnavailableView(report.allClear ? "All Included Repositories Are Synchronised" : "No Included Conditions",
                                       systemImage: report.allClear ? "checkmark.circle" : "tray")
            } else {
                List(report.entries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.name).font(.headline)
                            Text(entry.conditions.map(\.title).joined(separator: " · ")).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if monitor.repositories.contains(where: { $0.notificationID == entry.id && !$0.isPaused && !$0.isUnavailable }) {
                            Button("Inspect Repository") { inspect(entry.id) }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .frame(minWidth: 520, idealWidth: 610, minHeight: 340, idealHeight: 480)
    }
}

private func notificationDelayLabel(_ minutes: Int) -> String {
    Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
}
