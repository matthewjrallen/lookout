import KeyboardShortcuts
import LookoutCore
import SwiftUI

struct SettingsView: View {
    @Bindable var preferences: Preferences
    @Environment(GitHubStore.self) private var github: GitHubStore?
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
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewState<SettingsNavigation.Page?> private var hoveredPage = nil
    @ViewState<Bool> private var clearGitHistory = false
    @ViewState<Bool> private var showOrganisation = false
    @ViewState<String?> private var monitoringRepository = nil
    private typealias FolderSelection = State<String?>
    @FolderSelection private var selectedFolder = nil

    private var pages: [SettingsNavigation.Page] {
        SettingsNavigation.Page.allCases.filter {
            ($0 != .git || gitOperations != nil) && ($0 != .notifications || notifications != nil)
        }
    }

    private var activePage: SettingsNavigation.Page {
        pages.contains(navigation.page) ? navigation.page : .general
    }

    private var results: [SettingsNavigation.Page] {
        pages.filter { $0.matches(navigation.query) }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 224)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(activePage.title)
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 24)
                    .padding(.top, 19)
                    .padding(.bottom, 6)
                pageContent(activePage)
                    .id(activePage)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .scrollContentBackground(palette.usesNativeSurface ? .automatic : .hidden)
            }
            .foregroundStyle(palette.primaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background { ThemeBackground(palette: palette, transparentNative: true) }
        .onChange(of: preferences.filesystemMonitoring) { monitor.filesystemMonitoringChanged() }
        .onChange(of: preferences.intervals) { monitor.intervalsChanged() }
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            searchField
                .padding(.horizontal, 12)
                .padding(.top, 12)
            if results.isEmpty {
                ContentUnavailableView("No Results", systemImage: "magnifyingglass",
                                       description: Text("Try another category or keyword."))
                    .frame(maxHeight: .infinity)
            } else {
                List(selection: Binding<SettingsNavigation.Page?>(
                    get: { results.contains(activePage) ? activePage : nil },
                    set: { if let page = $0 { navigation.select(page) } }
                )) {
                    ForEach(results) { page in
                        sidebarRow(page)
                            .tag(page)
                    }
                }
                .listStyle(.sidebar)
                .accessibilityLabel("Settings categories")
                .scrollContentBackground(.hidden)
            }
        }
        .background {
            if palette.usesNativeSurface {
                if reduceTransparency { Color(nsColor: .windowBackgroundColor) }
                else { Rectangle().fill(.regularMaterial) }
            } else {
                palette.secondaryBackground
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("Search Settings", text: $navigation.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if let page = results.first { navigation.select(page); searchFocused = false }
                }
                .onExitCommand { navigation.query = ""; searchFocused = false }
            if !navigation.query.isEmpty {
                Button { navigation.query = ""; searchFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Settings search")
            }
        }
        .foregroundStyle(palette.primaryText)
        .padding(7)
        .background(palette.input, in: .rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(searchFocused ? palette.focus : palette.border) }
        .background {
            Button("Search Settings") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
                .accessibilityHidden(true)
        }
    }

    private func sidebarRow(_ page: SettingsNavigation.Page) -> some View {
        let selected = page == activePage
        let background: Color? = if selected && !palette.usesNativeSurface {
            palette.selectedRow
        } else if !selected && hoveredPage == page {
            palette.hover
        } else {
            nil
        }
        return HStack(spacing: 9) {
            Image(systemName: page.icon.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 25, height: 25)
                .background(page.icon.colour.gradient, in: .rect(cornerRadius: 6))
                .accessibilityHidden(true)
            Text(page.title)
                .fontWeight(selected ? .semibold : .regular)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark").font(.caption.weight(.semibold)).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 31)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hoveredPage = page }
            else if hoveredPage == page { hoveredPage = nil }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .listRowBackground(background)
    }

    @ViewBuilder private func pageContent(_ page: SettingsNavigation.Page) -> some View {
        switch page {
        case .general: general
        case .appearance: AppearanceSettings(preferences: preferences)
        case .folders: monitoring
        case .exclusions: ExclusionsSettings(preferences: preferences, monitor: monitor)
        case .tools: DeveloperToolsSettings(applications: applications)
        case .github: if let github { GitHubSettingsView(store: github) }
        case .git: if let gitOperations { gitSettings(gitOperations) }
        case .branches: branches
        case .repositories: repositorySettings
        case .shortcuts: shortcutSettings
        case .notifications:
            if let notifications {
                NotificationSettingsView(preferences: preferences, monitor: monitor, service: notifications,
                                         showHistory: showNotificationHistory, previewSummary: previewSummary)
            }
        case .transfer:
            PreferenceTransferView(transfer: .init(preferences: preferences, monitor: monitor,
                                                  applications: applications, github: github))
        case .updates: updateSettings
        }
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
            Section("Repository Display") {
                Picker("Display Mode", selection: $preferences.repositoryDisplay.mode) {
                    ForEach(RepositoryDisplayMode.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Default Grouping", selection: $preferences.repositoryGrouping) {
                    ForEach(RepositoryGrouping.allCases) { Text($0.title).tag($0) }
                }
                Picker("Default Sort", selection: $preferences.repositorySort) {
                    ForEach(RepositorySort.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Button("Restore Default Preferences", action: preferences.restoreGeneralDefaults)
        }
        .formStyle(.grouped)
    }

    private var monitoring: some View {
        Form {
            Section("Refresh intervals") {
                Toggle("Use filesystem events for local checks", isOn: $preferences.filesystemMonitoring)
                    .help("Scheduled checks continue when filesystem events are turned off.")
                interval("Local Git status", value: $preferences.intervals.local, options: [15, 30, 60, 120, 300])
                interval("Remote fetch", value: $preferences.intervals.remote, options: [60, 120, 300, 600, 900, 1800])
                interval("Repository discovery", value: $preferences.intervals.discovery, options: [60, 120, 300, 600, 900, 1800])
            }
            Section("Monitored Folders") {
                folders
            }
            if !monitor.repositories.isEmpty {
                Section("Per-repository Monitoring") {
                    Picker("Repository", selection: $monitoringRepository) {
                        Text("Choose Repository").tag(String?.none)
                        ForEach(monitor.repositories) { repository in
                            Text(preferences.displayName(for: repository) + " · " + repository.path).tag(Optional(repository.id))
                        }
                    }
                    if let repository = monitor.repositories.first(where: { $0.id == monitoringRepository }) {
                        RepositoryMonitoringView(monitor: monitor, preferences: preferences, repository: repository)
                    }
                }
            }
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
            Section("Commits & Working Tree") {
                Picker("Default message format", selection: $preferences.commitSettings.conventional) {
                    Text("Standard").tag(false)
                    Text("Conventional Commits").tag(true)
                }
                Picker("Command–Return action", selection: $preferences.commitSettings.prefersCommitAndPush) {
                    Text("Review Commit").tag(false)
                    Text("Review Commit & Push").tag(true)
                }
                Toggle("Show summary character count", isOn: $preferences.commitSettings.showsCharacterCount)
                Toggle("Remember unfinished drafts after restart", isOn: $preferences.commitSettings.remembersDrafts)
                Toggle("Offer the configured Git repository template", isOn: $preferences.commitSettings.usesRepositoryTemplate)
                Toggle("Show untracked files in Changes", isOn: $preferences.commitSettings.showsUntracked)
                Toggle("Confirm bulk staging and unstaging", isOn: $preferences.commitSettings.confirmsBulkStaging)
                    .help("Stage All always shows its file list for approval.")
                Toggle("Show filename-based sensitive-file warnings", isOn: $preferences.commitSettings.warnsAboutSensitivePaths)
                Toggle("Show effective author in commit review", isOn: $preferences.commitSettings.showsAuthor)
                Toggle("Show configured signing in commit review", isOn: $preferences.commitSettings.showsSigning)
                Toggle("Wrap diff lines", isOn: $preferences.diffOptions.wraps)
                Text("Every commit requires review. Commit & Push also asks you to confirm the outgoing commits.")
                    .foregroundStyle(.secondary)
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

    private var branches: some View {
        Form {
            Section("Branches") {
                Toggle("Show interactive branch selectors", isOn: $preferences.branches.selectors)
                Toggle("Suggest branch name prefixes", isOn: $preferences.branches.suggestions)
                Toggle("Show potentially stale branches", isOn: $preferences.branches.showStale)
                TextField("Days since the tip commit", value: $preferences.branches.staleDays, format: .number)
                    .onChange(of: preferences.branches.staleDays) { preferences.branches.staleDays = max(1, preferences.branches.staleDays) }
                Text("Set comparison, protection and age overrides in each Branch Manager.").foregroundStyle(.secondary)
            }
            Section("Stashes") {
                Toggle("Show stash counts", isOn: $preferences.branches.showCounts)
                Toggle("Include untracked files in new stashes", isOn: $preferences.branches.includeUntracked)
                Toggle("Restore the staged state when applying", isOn: $preferences.branches.restoreIndex)
            }
        }
        .formStyle(.grouped)
    }

    private var repositorySettings: some View {
        Form {
            Section("Organisation") {
                Button("Manage Repositories…", systemImage: "folder") { showOrganisation = true }
            }
            Section("Repository List") {
                Picker("Display Mode", selection: $preferences.repositoryDisplay.mode) {
                    ForEach(RepositoryDisplayMode.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Sort", selection: $preferences.repositorySort) {
                    ForEach(RepositorySort.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Group", selection: $preferences.repositoryGrouping) {
                    ForEach(RepositoryGrouping.allCases) { Text($0.title).tag($0) }
                }
                Picker("Synchronised repositories", selection: $preferences.currentVisibility) {
                    ForEach(CurrentRepositoryVisibility.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Show favourites in a separate section", isOn: $preferences.separateFavourites)
                Toggle("Keep favourites at the top", isOn: $preferences.repositoryDisplay.favouritesFirst)
                Toggle("Show branch names", isOn: $preferences.repositoryDisplay.showsBranches)
                Toggle("Show Lookout tags in detailed rows", isOn: $preferences.repositoryDisplay.showsTags)
                Toggle("Show GitHub activity", isOn: $preferences.repositoryDisplay.showsGitHub)
                Toggle("Keep actions visible in Expanded mode", isOn: $preferences.repositoryDisplay.keepsExpandedActions)
                Toggle("Show group counts", isOn: $preferences.repositoryDisplay.showsGroupCounts)
                Toggle("Show group attention counts", isOn: $preferences.repositoryDisplay.showsGroupAttention)
                Toggle("Remember expanded groups", isOn: $preferences.repositoryDisplay.remembersGroups)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showOrganisation) { RepositoryOrganisationView(monitor: monitor, preferences: preferences) }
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
            .frame(minHeight: 160, idealHeight: 190, maxHeight: 240)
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
