import KeyboardShortcuts
import LookoutCore
import SwiftUI

@Observable
final class SettingsNavigation {
    enum Page { case general, appearance, folders, exclusions, tools, git, repositories, shortcuts, notifications, updates }
    var page = Page.general
}

struct SettingsView: View {
    @Bindable var preferences: Preferences
    @Environment(\.themePalette) private var palette
    let monitor: Monitor
    let updates: Updates
    let login: LoginRegistration
    let applications: DeveloperApplications
    let addFolder: () -> Void
    var gitOperations: GitOperationQueue? = nil
    var showGitHistory: () -> Void = {}
    @Bindable var navigation = SettingsNavigation()
    var notifications: NotificationService? = nil
    var showNotificationHistory: () -> Void = {}
    var previewSummary: () -> Void = {}
    @ViewState<Bool> private var clearGitHistory = false
    private typealias FolderSelection = State<String?>
    @FolderSelection private var selectedFolder = nil

    var body: some View {
        TabView(selection: $navigation.page) {
            general.tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsNavigation.Page.general)
            AppearanceSettings(preferences: preferences)
                .tabItem { Label("Appearance", systemImage: "paintpalette") }.tag(SettingsNavigation.Page.appearance)
            folders.tabItem { Label("Monitored Folders", systemImage: "folder") }.tag(SettingsNavigation.Page.folders)
            ExclusionsSettings(preferences: preferences, monitor: monitor)
                .tabItem { Label("Exclusions", systemImage: "line.3.horizontal.decrease.circle") }.tag(SettingsNavigation.Page.exclusions)
            DeveloperToolsSettings(applications: applications)
                .tabItem { Label("Developer Tools", systemImage: "hammer") }.tag(SettingsNavigation.Page.tools)
            if let gitOperations {
                gitSettings(gitOperations).tabItem { Label("Git Operations", systemImage: "arrow.left.arrow.right") }
                    .tag(SettingsNavigation.Page.git)
            }
            repositorySettings.tabItem { Label("Repository List", systemImage: "list.bullet") }.tag(SettingsNavigation.Page.repositories)
            shortcutSettings.tabItem { Label("Keyboard Shortcuts", systemImage: "keyboard") }.tag(SettingsNavigation.Page.shortcuts)
            if let notifications {
                NotificationSettingsView(preferences: preferences, monitor: monitor, service: notifications,
                                         showHistory: showNotificationHistory, previewSummary: previewSummary)
                    .tabItem { Label("Notifications", systemImage: "bell") }.tag(SettingsNavigation.Page.notifications)
            }
            updateSettings.tabItem { Label("Updates", systemImage: "arrow.down.circle") }.tag(SettingsNavigation.Page.updates)
        }
        .padding(16)
        .frame(width: 860, height: 470)
        .scrollContentBackground(palette.usesNativeSurface ? .automatic : .hidden)
        .background { ThemeBackground(palette: palette, transparentNative: true) }
        .onChange(of: preferences.filesystemMonitoring) { monitor.filesystemMonitoringChanged() }
        .onChange(of: preferences.intervals) { monitor.intervalsChanged() }
    }

    private var general: some View {
        Form {
            Section("Menu bar") {
                MenuBarIconPicker(selection: $preferences.menuBarIcon, showsCount: preferences.showCount)
                Toggle("Show repository attention count", isOn: $preferences.showCount)
                Toggle("Focus search when opening Lookout", isOn: $preferences.focusSearch)
            }
            Section("Startup") {
                Picker("Main Interface", selection: $preferences.mainInterface) {
                    ForEach(MainInterfaceStartup.allCases) { option in Text(option.title).tag(option) }
                }
                Toggle("Launch at Login", isOn: Binding(get: { login.isRegistered }, set: login.setEnabled))
                if login.needsApproval {
                    Text("Registered. Allow Lookout in Login Items to finish setup.").foregroundStyle(.secondary)
                } else if let message = login.message {
                    Text(message).foregroundStyle(.secondary)
                }
                if login.needsApproval || login.message != nil {
                    Button("Open Login Items in System Settings", action: login.openSystemSettings)
                }
            }
            Section("Refresh intervals") {
                Toggle("Use filesystem events for local checks", isOn: $preferences.filesystemMonitoring)
                    .help("Scheduled checks continue when filesystem events are turned off.")
                interval("Local Git status", value: $preferences.intervals.local, options: [15, 30, 60, 120, 300])
                interval("Remote fetch", value: $preferences.intervals.remote, options: [60, 120, 300, 600, 900, 1800])
                interval("Repository discovery", value: $preferences.intervals.discovery, options: [60, 120, 300, 600, 900, 1800])
            }
            Button("Restore Default Preferences", action: preferences.restoreGeneralDefaults)
        }
        .formStyle(.grouped)
    }

    private func gitSettings(_ operations: GitOperationQueue) -> some View {
        Form {
            Section("Quick Actions") {
                Toggle("Show bulk Git actions in the popover", isOn: $preferences.gitOperations.showsBulkActions)
                Toggle("Show pull, push and publish shortcuts on repository rows", isOn: $preferences.gitOperations.showsContextualActions)
                Toggle("Confirm again before pushing to a default branch", isOn: $preferences.gitOperations.confirmsDefaultBranch)
                    .help("Also applies to branches named main and master.")
                Picker("Concurrent fetches", selection: $preferences.gitOperations.maximumConcurrentFetches) {
                    Text("One").tag(1)
                    Text("Two").tag(2)
                }
                Text("Lookout runs pulls and pushes one at a time. Every pull and push requires approval.")
                    .foregroundStyle(.secondary)
            }
            Section("Branches and Stashes") {
                Toggle("Show interactive branch selectors", isOn: $preferences.branches.selectors)
                Toggle("Suggest branch name prefixes", isOn: $preferences.branches.suggestions)
                Toggle("Show potentially stale branches", isOn: $preferences.branches.showStale)
                TextField("Days since the tip commit", value: $preferences.branches.staleDays, format: .number)
                    .onChange(of: preferences.branches.staleDays) { preferences.branches.staleDays = max(1, preferences.branches.staleDays) }
                Toggle("Show stash counts", isOn: $preferences.branches.showCounts)
                Toggle("Include untracked files in new stashes", isOn: $preferences.branches.includeUntracked)
                Toggle("Restore the staged state when applying", isOn: $preferences.branches.restoreIndex)
                Text("Set comparison, protection and age overrides in each Branch Manager.").foregroundStyle(.secondary)
            }
            Section("Local Operation History") {
                Picker("Keep history for", selection: $preferences.gitOperations.historyDays) {
                    ForEach([7, 30, 90], id: \.self) { days in Text("\(days) days").tag(days) }
                }
                .onChange(of: preferences.gitOperations.historyDays) { operations.pruneHistory() }
                HStack {
                    Button("Open Operation History", action: showGitHistory)
                    Button("Clear History…") { clearGitHistory = true }.disabled(operations.history.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .alert("Clear Git Operation History?", isPresented: $clearGitHistory) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive, action: operations.clearHistory)
        }
    }

    private var repositorySettings: some View {
        Form {
            Section("Repository List") {
                Picker("Sort", selection: $preferences.repositorySort) {
                    ForEach(RepositorySort.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Group", selection: $preferences.repositoryGrouping) {
                    ForEach(RepositoryGrouping.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Synchronised repositories", selection: $preferences.currentVisibility) {
                    ForEach(CurrentRepositoryVisibility.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Show favourites in a separate section", isOn: $preferences.separateFavourites)
            }
        }
        .formStyle(.grouped)
    }

    private var shortcutSettings: some View {
        Form {
            Section("Global Shortcut") {
                KeyboardShortcuts.Recorder("Toggle Lookout", name: .toggleLookout)
                Text("Open or close Lookout from any app. You can use Hyperkey combinations such as ⌃⌥⇧⌘L.")
                    .foregroundStyle(.secondary)
                Button("Clear Shortcut") { KeyboardShortcuts.reset(.toggleLookout) }
            }
            Section("In the Popover") {
                LabeledContent("Select a repository", value: "↑ or ↓")
                LabeledContent("Open in editor", value: "↩")
                LabeledContent("Open in Finder", value: "⌘↩")
                LabeledContent("Open in terminal", value: "⌥↩")
                LabeledContent("Focus search", value: "⌘L")
                LabeledContent("Clear search or close Lookout", value: "Esc")
            }
        }
        .formStyle(.grouped)
    }

    private func interval(_ title: String, value: Binding<Int>, options: [Int]) -> some View {
        Picker(title, selection: value) {
            ForEach(Array(Set(options + [value.wrappedValue])).sorted(), id: \.self) { seconds in
                let duration = Duration.seconds(seconds)
                Text(duration.formatted(.units(allowed: [.minutes, .seconds], width: .wide))).tag(seconds)
            }
        }
    }

    private var folders: some View {
        VStack(alignment: .leading, spacing: 10) {
            List(selection: $selectedFolder) {
                ForEach(monitor.folders) { folder in
                    HStack(spacing: 10) {
                        Image(systemName: folder.availability == .unavailable ? "folder.badge.questionmark" : "folder")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(folder.name).fontWeight(.medium)
                            Text(folder.path).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            let count = monitor.repositoryCount(in: folder)
                            Text("\(count) \(count == 1 ? "repository" : "repositories")")
                                .font(.caption.monospacedDigit())
                            Text(folder.availability.label).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(folder.path)
                    .help(folder.path)
                }
            }
            .overlay {
                if monitor.folders.isEmpty {
                    ContentUnavailableView("No Monitored Folders", systemImage: "folder",
                                           description: Text("Add folders to discover the Git repositories inside them."))
                }
            }
            .border(.quaternary)
            HStack {
                Button(action: addFolder) { Label("Add Folders…", systemImage: "plus") }
                Button(role: .destructive, action: removeSelected) { Label("Remove", systemImage: "minus") }
                    .disabled(selectedFolder == nil)
                Spacer()
                if monitor.isRefreshing { ProgressView().controlSize(.small) }
                Button("Scan for Repositories", action: monitor.scan)
                    .disabled(monitor.folders.isEmpty || monitor.isRefreshing)
            }
        }
        .padding(.vertical, 10)
    }

    private func removeSelected() {
        guard let selectedFolder else { return }
        preferences.remove(selectedFolder)
        self.selectedFolder = nil
        monitor.foldersChanged()
    }

    private var updateSettings: some View {
        Form {
            Section("Lookout") {
                LabeledContent("Installed Version", value: "\(AppInfo.version) (\(AppInfo.build))")
                LabeledContent("Update Channel", value: preferences.includesPreReleases ? "Pre-release" : "Stable")
            }
            Section("Software Updates") {
                Toggle("Automatically check for updates", isOn: Binding(
                    get: { updates.automatic }, set: updates.setAutomatic
                ))
                Toggle("Include pre-release updates", isOn: $preferences.includesPreReleases)
                    .onChange(of: preferences.includesPreReleases) { updates.channelChanged() }
                Button("Check for Updates…", action: updates.check).disabled(!updates.canCheck)
                Link("GitHub Releases", destination: AppInfo.releases)
            }
        }
        .formStyle(.grouped)
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().aspectRatio(contentMode: .fit).frame(width: 92, height: 92)
                .accessibilityHidden(true)
            Text("Lookout").font(.largeTitle.weight(.semibold))
            Text("Version \(AppInfo.version) (\(AppInfo.build))").foregroundStyle(.secondary)
            Text("Keep watch over your Git repositories.").font(.callout).padding(.top, 3)
            Text("Created by Matthew Allen").font(.callout)
            HStack(spacing: 15) {
                Link("GitHub Repository", destination: AppInfo.repository)
                Link("Report an Issue", destination: AppInfo.issues)
            }
            .padding(.vertical, 5)
            Divider()
            Text("Updates powered by Sparkle. Repository status provided by Git.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Global shortcuts use KeyboardShortcuts by Sindre Sorhus (MIT).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if let license = Bundle.main.url(forResource: "Sparkle-LICENSE", withExtension: "txt") {
                    Link("Sparkle Acknowledgements", destination: license)
                }
                Link("KeyboardShortcuts", destination: URL(string: "https://github.com/sindresorhus/KeyboardShortcuts")!)
                if let license = Bundle.main.url(forResource: "KeyboardShortcuts-LICENSE", withExtension: "txt") {
                    Link("MIT Licence", destination: license)
                }
            }
            .font(.caption)
        }
        .padding(24)
        .frame(width: 390)
    }
}
