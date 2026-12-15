import SwiftUI
import LookoutCore

// Use SwiftUI's property wrapper on toolchains that also expose the State macro.
typealias ViewState<Value> = State<Value>

struct PopoverView: View {
    let monitor: Monitor
    let updates: Updates
    let preferences: Preferences
    let applications: DeveloperApplications
    let keyboard: PopoverKeyboard
    let dismiss: () -> Void
    let addFolder: () -> Void
    let settings: () -> Void
    let about: () -> Void
    let editWebsites: (Repository) -> Void
    let inspect: (Repository) -> Void
    var commitChanges: ((Repository) -> Void)? = nil
    var gitOperations: GitOperationQueue? = nil
    var performGitAction: (GitAction, Repository?) -> Void = { _, _ in }
    var showGitOperations: (Bool) -> Void = { _ in }
    @Bindable var interaction = MainRepositoryState()
    var standalone = false
    var undock: (() -> Void)? = nil
    var notifications: NotificationService? = nil
    var showNotificationHistory: () -> Void = {}
    var showSummary: () -> Void = {}
    var branches: BranchWindows? = nil
    var personalise: ((Repository) -> Void)? = nil

    @Environment(GitHubStore.self) private var github: GitHubStore?
    @Environment(\.themePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState<Feedback?> private var feedback: Feedback?
    @FocusState private var searchFocused: Bool

    private struct Feedback: Identifiable {
        let id = UUID()
        let message: String
        var failure = false
    }

    private enum RepositoryAction {
        case editor, terminal, finder
    }

    private enum ListEntry: Identifiable {
        case group(RepositoryList.Group)
        case repository(Repository)

        enum ID: Hashable {
            case group(String)
            case repository(String)
        }

        var id: ID {
            switch self {
            case .group(let group): .group(group.id)
            case .repository(let repository): .repository(repository.id)
            }
        }
    }

    var body: some View {
        let list = RepositoryList(
            repositories: monitor.repositories, folders: monitor.folders, favourites: preferences.favourites,
            query: interaction.query, filter: interaction.filter, sort: preferences.repositorySort, grouping: preferences.repositoryGrouping,
            visibility: interaction.revealCurrent ? .show : preferences.currentVisibility, separateFavourites: preferences.separateFavourites,
            personalisations: preferences.personalisations, organisation: preferences.repositoryOrganisation,
            filters: preferences.repositoryFilters, display: preferences.repositoryDisplay
        )
        let visible = list.groups.flatMap(visibleRepositories)
        return VStack(spacing: 0) {
            header.padding(.horizontal, 17).padding(.vertical, 14)
            ThemeDivider()
            if let gitOperations { gitToolbar(gitOperations) }
            if monitor.repositories.isEmpty && (monitor.gitAvailable || monitor.folders.isEmpty) {
                placeholder
            } else {
                if !monitor.repositories.isEmpty {
                    controls(list).padding(.horizontal, 16).padding(.vertical, 9)
                }
                if !monitor.gitAvailable {
                    banner("Git is unavailable", "Install Git to check your repositories.", icon: "exclamationmark.circle")
                } else if !monitor.repositories.isEmpty && monitor.repositories.contains(where: { !$0.isPaused && $0.remote.issue?.isConfiguration != true })
                    && monitor.repositories.filter({ !$0.isPaused }).allSatisfy({ !$0.isSynchronized &&
                    ($0.remote.divergence == nil || $0.remote.needsRemoteCheck || $0.remote.isStale) }) {
                    banner("Remote status is unavailable", "See each repository for its upstream or check status.",
                           icon: "cloud.slash")
                }
                if !monitor.repositories.isEmpty { repositoryList(list) }
            }
            if standalone, monitor.repositories.isEmpty { Spacer(minLength: 0) }
            if let feedback {
                Text(feedback.message)
                    .font(.caption)
                    .foregroundStyle(feedback.failure ? palette.git(.conflict) : palette.secondaryText)
                    .accessibilityAddTraits(.updatesFrequently)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .task(id: feedback.id) {
                        do {
                            try await Task.sleep(for: .seconds(feedback.failure ? 7 : 2))
                            self.feedback = nil
                        } catch {}
                    }
            }
            ThemeDivider()
            footer.padding(.horizontal, 16).padding(.vertical, 9)
        }
        .frame(width: standalone ? nil : 460)
        .frame(maxWidth: standalone ? .infinity : nil, maxHeight: standalone ? .infinity : nil)
        .background {
            ThemeBackground(palette: palette, transparentNative: true)
                .clipShape(.rect(cornerRadius: standalone ? 0 : popoverCornerRadius))
        }
        .onReceive(keyboard.opened) {
            if standalone == interaction.isStandalone && preferences.focusSearch { searchFocused = true }
        }
        .onReceive(keyboard.presented) {
            guard !standalone else { return }
            interaction.revealCurrent = false
            interaction.expandedRepository = nil
        }
        .onReceive(keyboard.keys) {
            if standalone == interaction.isStandalone { handle($0, visible: visible) }
        }
        .onChange(of: visible.map(\.id), initial: true) {
            if !visible.contains(where: { $0.id == interaction.focusedRepository }) { interaction.focusedRepository = visible.first?.id }
            if !visible.contains(where: { $0.id == interaction.expandedRepository }) { interaction.expandedRepository = nil }
        }
        .onChange(of: interaction.filter) { preferences.repositoryFilters.status = interaction.filter }
        .onChange(of: preferences.repositoryFilters.status) { interaction.filter = preferences.repositoryFilters.status }
    }

    private var popoverCornerRadius: CGFloat {
        // Keep the tint inside the native popover's material and leave its arrow to AppKit.
        if #available(macOS 26, *) { return 22 }
        return 10
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().aspectRatio(contentMode: .fit).frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Lookout").font(.headline).foregroundStyle(palette.primaryText)
                Text("\(monitor.repositories.count) \(monitor.repositories.count == 1 ? "repository" : "repositories") · \(monitor.summary.attention) need attention")
                    .font(.caption).foregroundStyle(palette.secondaryText)
            }
            Spacer()
            if let github, github.settings.enabled && github.settings.button {
                Button { github.open() } label: { Image(systemName: "point.3.connected.trianglepath.dotted").frame(width: 20, height: 20) }
                    .help("GitHub Dashboard").accessibilityLabel("GitHub Dashboard")
            }
            Button(action: monitor.refresh) {
                Image(systemName: "arrow.clockwise").frame(width: 20, height: 20)
            }
            .help("Refresh repositories")
            .accessibilityLabel("Refresh repositories")
            .disabled(monitor.isRefreshing || monitor.folders.isEmpty)
            if !standalone, let undock {
                Button(action: undock) {
                    Image(systemName: "arrow.up.right.square").frame(width: 20, height: 20)
                }
                .help("Undock Lookout")
                .accessibilityLabel("Undock Lookout")
            }
            Button(action: settings) {
                Image(systemName: "gearshape").frame(width: 20, height: 20)
            }
            .help("Lookout Settings")
            .accessibilityLabel("Lookout Settings")
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private func gitToolbar(_ operations: GitOperationQueue) -> some View {
        HStack(spacing: 12) {
            if preferences.gitOperations.showsBulkActions && !monitor.repositories.isEmpty {
                ForEach(GitAction.quick) { action in
                    Button { performGitAction(action, nil) } label: {
                        Label(action.rawValue + " All", systemImage: action.symbol)
                            .foregroundStyle(action == .fetch ? palette.primaryText : action.tint(in: palette))
                    }.disabled(operations.isBusy || !monitor.gitAvailable)
                }
            }
            Spacer()
            if let batch = operations.batch, batch.isRunning {
                Button { showGitOperations(false) } label: {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small)
                        Text("\(batch.finishedCount)/\(batch.entries.count)")
                    }
                }
                .accessibilityLabel("\(batch.title), \(batch.finishedCount) of \(batch.entries.count) completed")
                .help("Show Git operation progress")
            } else if operations.preview != nil {
                Button("Review Operation") { showGitOperations(false) }
            }
            Menu {
                Button("Git Operation History") { showGitOperations(true) }
                if operations.batch != nil { Button("Latest Git Operation") { showGitOperations(false) } }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Git operation history").accessibilityLabel("Git operation history")
        }
        .buttonStyle(.borderless).font(.caption.weight(.medium))
        .padding(.horizontal, 16).padding(.vertical, 7)
        ThemeDivider()
    }

    private func controls(_ list: RepositoryList) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.secondaryText).accessibilityHidden(true)
                TextField("Search repositories", text: $interaction.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                if !interaction.query.isEmpty {
                    Button { interaction.query = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.borderless)
                    .help("Clear search")
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(7)
            .background {
                RoundedRectangle(cornerRadius: 6).fill(palette.isNative ? Color.secondary.opacity(0.075) : palette.card)
            }
            .overlay {
                if !palette.isNative || palette.increasedContrast {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(searchFocused ? palette.focus : palette.border, lineWidth: searchFocused ? 2 : 1)
                        .allowsHitTesting(false)
                }
            }
            HStack {
                Picker("Filter repositories", selection: $interaction.filter) {
                    ForEach(RepositoryFilter.allCases) { option in
                        Text("\(option.rawValue) (\(list.counts[option, default: 0]))").tag(option)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: standalone ? 260 : nil)
                .background(palette.isNative || interaction.filter == .all ? .clear : palette.selectedRow,
                            in: RoundedRectangle(cornerRadius: 5))
                if preferences.repositoryFilters.isActive || interaction.filter != .all {
                    Button("Reset Filter", systemImage: "xmark.circle") { clearFilters() }
                        .labelStyle(.iconOnly).help("Reset Filters")
                }
                Spacer()
                organisationFilters
                Menu {
                    Picker("Sort", selection: Binding(get: { preferences.repositorySort }, set: { preferences.repositorySort = $0 })) {
                        ForEach(RepositorySort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Reverse Sort Order", isOn: Binding(get: { preferences.repositoryDisplay.reversesSort },
                                                               set: { preferences.repositoryDisplay.reversesSort = $0 }))
                    Divider()
                    Picker("Group", selection: Binding(get: { preferences.repositoryGrouping },
                                                       set: { preferences.repositoryGrouping = $0 })) {
                        ForEach(RepositoryGrouping.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Display", selection: Binding(get: { preferences.repositoryDisplay.mode },
                                                         set: { preferences.repositoryDisplay.mode = $0 })) {
                        ForEach(RepositoryDisplayMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Label("Sort and Group", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort and group repositories")
            }
            .controlSize(.small)
        }
    }

    private var organisationFilters: some View {
        Menu {
            Picker("Custom Group", selection: Binding(get: { preferences.repositoryFilters.group },
                                                     set: { preferences.repositoryFilters.group = $0 })) {
                Text("All Groups").tag(UUID?.none)
                ForEach(preferences.repositoryOrganisation.groups) { Text($0.name).tag(Optional($0.id)) }
            }
            Menu("Additional Git Status") {
                ForEach(RepositoryFilter.allCases.filter { $0 != .all }) { option in
                    Toggle(option.rawValue, isOn: Binding(
                        get: { preferences.repositoryFilters.additionalStatuses.contains(option) },
                        set: { active in
                            if active { preferences.repositoryFilters.additionalStatuses.insert(option) }
                            else { preferences.repositoryFilters.additionalStatuses.remove(option) }
                        }))
                }
            }
            if !preferences.repositoryOrganisation.tags.isEmpty {
                Toggle("Match All Selected Tags", isOn: Binding(get: { preferences.repositoryFilters.matchesAllTags },
                                                               set: { preferences.repositoryFilters.matchesAllTags = $0 }))
                ForEach(preferences.repositoryOrganisation.tags) { tag in
                    Toggle(tag.name, isOn: Binding(get: { preferences.repositoryFilters.tags.contains(tag.id) },
                                                   set: { active in
                        if active { preferences.repositoryFilters.tags.insert(tag.id) }
                        else { preferences.repositoryFilters.tags.remove(tag.id) }
                    }))
                }
            }
        } label: {
            Label("Group, Status and Tag Filters", systemImage: "line.3.horizontal.decrease.circle").labelStyle(.iconOnly)
        }.menuStyle(.borderlessButton).fixedSize().help("Group, Status and Tag Filters")
    }

    private func clearFilters() {
        interaction.filter = .all
        preferences.repositoryFilters = .init()
    }

    private func visibleRepositories(_ group: RepositoryList.Group) -> [Repository] {
        if group.id == "all" || preferences.isGroupExpanded(group.id) { return group.repositories }
        if group.id.hasPrefix("custom:") || group.id == "ungrouped" {
            return group.repositories.filter {
                $0.needsAttention || $0.isUnavailable || $0.localIssue != nil || $0.remote.issue?.isConfiguration == false
            }
        }
        return []
    }

    private func repositoryList(_ list: RepositoryList) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if list.groups.isEmpty {
                Text(list.hiddenCount > 0 ? "All matching repositories are up to date." : "No repositories match.")
                    .foregroundStyle(palette.secondaryText).padding(.vertical, 8)
                if list.matchingCount == 0 && (!interaction.query.isEmpty || interaction.filter != .all || preferences.repositoryFilters.isActive) {
                    Button("Clear Search and Filters") { interaction.query = ""; clearFilters() }.buttonStyle(.link)
                }
            } else {
                // Keep each row in the same ForEach when its status moves it to another group.
                let entries = list.groups.flatMap { group in
                    (group.id == "all" ? [] : [.group(group)]) + visibleRepositories(group).map(ListEntry.repository)
                }
                let headers = preferences.repositoryGrouping == .none ? 0 : list.groups.count
                let rows = entries.count - headers
                let toolbarHeight = interaction.expandedRepository == nil ? 0 : 50
                let mode = preferences.repositoryDisplay.mode
                let rowHeight = mode == .compact ? 53 : mode == .standard ? 75 : 145
                let height = min(CGFloat(370), CGFloat(rows * rowHeight + headers * 31 + 8 + toolbarHeight))
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8, pinnedViews: []) {
                            ForEach(entries) { entry in
                                switch entry {
                                case .group(let group): groupHeader(group)
                                case .repository(let repository):
                                    row(repository, favourite: list.favourites.contains(repository.id))
                                }
                            }
                        }
                        .padding(.bottom, 8)
                    }
                    .onChange(of: interaction.focusedRepository) {
                        if let id = interaction.focusedRepository { scroll.scrollTo(ListEntry.ID.repository(id)) }
                    }
                    .onChange(of: interaction.expandedRepository) {
                        if let id = interaction.expandedRepository, standalone || height == 370 {
                            scroll.scrollTo(ListEntry.ID.repository(id), anchor: .bottom)
                        }
                    }
                    .frame(height: standalone ? nil : height)
                    .frame(maxHeight: standalone ? .infinity : nil)
                }
            }
            if standalone && list.groups.isEmpty { Spacer(minLength: 0) }
            if list.hiddenCount > 0 {
                HStack {
                    Text("\(list.hiddenCount) up to date and hidden").foregroundStyle(palette.secondaryText)
                    Button("Show", action: { interaction.revealCurrent = true }).buttonStyle(.link)
                }
                .font(.caption)
                .padding(.bottom, 6)
            } else if interaction.revealCurrent && preferences.currentVisibility != .show {
                Button("Restore Saved Visibility") { interaction.revealCurrent = false }
                    .buttonStyle(.link).font(.caption).padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 16)
    }

    private func groupHeader(_ group: RepositoryList.Group) -> some View {
        let expanded = preferences.isGroupExpanded(group.id)
        return Button {
            preferences.setGroupExpanded(group.id, !expanded)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .frame(width: 12).accessibilityHidden(true)
                if let definition = group.definition {
                    Image(systemName: definition.symbol)
                        .foregroundStyle(Color(repositoryHex: definition.colour) ?? palette.secondaryAccent)
                        .accessibilityHidden(true)
                }
                Text(group.name).foregroundStyle(palette.isNative ? palette.secondaryText : palette.secondaryAccent)
                Spacer()
                if preferences.repositoryDisplay.showsGroupCounts {
                    Text("\(group.count)").accessibilityLabel("\(group.count) repositories")
                }
                if group.attention > 0 && preferences.repositoryDisplay.showsGroupAttention {
                    Text("· \(group.attention) need attention")
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.secondaryText)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
    }

    private func row(_ repository: Repository, favourite: Bool) -> some View {
        let expanded = interaction.expandedRepository == repository.id
        let display = preferences.repositoryDisplay
        let appearance = preferences.personalisation(for: repository)
        let showsDetails = expanded || display.mode == .expanded
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                RepositoryRow(repository: repository, favourite: favourite, expanded: expanded,
                              branches: preferences.branches.selectors ? branches : nil,
                              counts: preferences.branches.showCounts, appearance: appearance, display: display) {
                    interaction.focusedRepository = repository.id
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        interaction.expandedRepository = expanded ? nil : repository.id
                    }
                }
                if notifications != nil {
                    RepositorySilenceIndicator(repository: repository, preferences: preferences)
                }
                Button { inspect(repository) } label: {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .help("Inspect Repository (⌘I)")
                .accessibilityLabel("Inspect \(preferences.displayName(for: repository))")
                if let branches, repository.offersPublish, preferences.gitOperations.showsContextualActions {
                    Button { branches.show(.review(.init(.publish)), repository) } label: {
                        Image(systemName: "arrow.up.circle").foregroundStyle(palette.git(.outgoing))
                    }.buttonStyle(.borderless).disabled(branches.queue.isBusy)
                    .help("Publish Branch…").accessibilityLabel("Publish Branch")
                } else if let gitOperations, preferences.gitOperations.showsContextualActions,
                   let counts = repository.remote.divergence, !counts.isDiverged, !repository.isPaused, !repository.isUnavailable {
                    if counts.behind > 0, repository.tree?.isClean == true {
                        contextualAction(.pull, repository: repository, busy: gitOperations.isBusy)
                    } else if counts.ahead > 0 {
                        contextualAction(.push, repository: repository, busy: gitOperations.isBusy)
                    }
                }
            }
            .padding(.trailing, 6)
            if display.showsGitHub, let github, github.user != nil,
               showsDetails || (display.mode == .standard && github.settings.collapsed) {
                GitHubIndicators(store: github, repository: repository)
            }
            if display.showsTags, showsDetails, let tags = appearance.tags, !tags.isEmpty {
                repositoryTags(tags)
            }
            if expanded || (display.mode == .expanded && display.keepsExpandedActions) {
                ThemeDivider().padding(.horizontal, 10)
                repositoryToolbar(repository, favourite: favourite)
                    .transition(.opacity)
            }
        }
        .modifier(ThemeRowBackground(selected: interaction.focusedRepository == repository.id,
                                     base: palette.isNative ? Color.secondary.opacity(0.075) : palette.card))
        .contextMenu { repositoryActions(repository, favourite: favourite, contextMenu: true) }
    }

    private func repositoryTags(_ ids: Set<UUID>) -> some View {
        let tags = preferences.repositoryOrganisation.tags.filter { ids.contains($0.id) }
        return HStack(spacing: 4) {
            ForEach(tags.prefix(4)) { tag in
                Text(tag.name).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
                    .background((Color(repositoryHex: tag.colour) ?? palette.secondaryAccent).opacity(0.22), in: Capsule())
            }
            if tags.count > 4 { Text("+\(tags.count - 4)").accessibilityLabel("\(tags.count - 4) more tags") }
            Spacer(minLength: 0)
        }.font(.caption2).padding(.horizontal, 10).padding(.bottom, 6)
    }

    private func contextualAction(_ action: GitAction, repository: Repository, busy: Bool) -> some View {
        Button { performGitAction(action, repository) } label: {
            Image(systemName: action.symbol).foregroundStyle(action.tint(in: palette))
        }
        .buttonStyle(.borderless).fixedSize().disabled(busy)
        .help(action.rawValue + " commits")
        .accessibilityLabel(action.rawValue + " commits in " + repository.name)
    }

    private func applicationAction(_ kind: DeveloperApplicationKind, repository: Repository, iconOnly: Bool = false) -> some View {
        let app = applications.selected(kind)
        let label = "Open in " + (app?.name ?? applications.unavailableName(kind))
        return Button {
            open(kind == .editor ? .editor : .terminal, repository: repository)
        } label: {
            HStack(spacing: 5) {
                AppActionIcon(app: app, symbol: kind.symbol)
                if !iconOnly { Text(label) }
            }
        }
        .buttonStyle(.borderless)
        .disabled(!canOpen(repository) || app == nil)
        .help(app == nil ? "Choose an available application in Developer Tools" : label)
        .accessibilityLabel(label)
    }

    private func repositoryToolbar(_ repository: Repository, favourite: Bool) -> some View {
        HStack(spacing: 6) {
            toolbarItem("Editor") { applicationAction(.editor, repository: repository, iconOnly: true) }
            toolbarItem("Terminal") { applicationAction(.terminal, repository: repository, iconOnly: true) }
            toolbarItem("Finder") {
                Button { open(.finder, repository: repository) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless)
                    .help("Open in Finder")
                    .accessibilityLabel("Open in Finder")
                    .disabled(!canOpen(repository))
            }
            toolbarItem("Remote") { toolbarRemoteAction(repository) }
            if let github, let name = github.name(repository) {
                toolbarItem("GitHub") {
                    Menu {
                        GitHubRepositoryDestinations(store: github, name: name)
                    } label: {
                        Label("GitHub", systemImage: "point.3.connected.trianglepath.dotted").labelStyle(.iconOnly)
                    } primaryAction: {
                        github.open(name, .overview)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("Open GitHub Dashboard for " + repository.name + ". Use the arrow for destinations.")
                    .accessibilityIdentifier("repository-github-action")
                }
            }
            toolbarItem("Copy") {
                Menu {
                    clipboardActions(repository)
                } label: {
                    Label("Copy", systemImage: "document.on.document").labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Copy")
            }
            toolbarItem("More") {
                Menu {
                    repositoryActions(repository, favourite: favourite)
                } label: {
                    Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("More repository actions")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: standalone ? 480 : nil, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toolbarItem(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        VStack(spacing: 3) {
            control().font(.system(size: 14)).frame(height: 20)
                .padding(.horizontal, 4)
                .modifier(ThemeRowBackground(selected: false, base: palette.input, cornerRadius: 5))
            Text(title).font(.caption2).foregroundStyle(palette.secondaryText).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func toolbarRemoteAction(_ repository: Repository) -> some View {
        let title = "Open Remote Repository"
        let links = repository.remoteLinks.compactMap { remote in remote.webURL.map { (remote.name, $0) } }
        if let url = repository.preferredRemoteLink?.webURL {
            Button { openWebsite(url) } label: { Image(systemName: "globe") }
                .buttonStyle(.borderless).help(title).accessibilityLabel(title)
        } else if !links.isEmpty && repository.remoteLinks.count > 1 {
            Menu {
                ForEach(links, id: \.0) { name, url in Button(name) { openWebsite(url) } }
            } label: {
                Label(title, systemImage: "globe").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(title).accessibilityLabel(title)
        } else {
            Button {} label: { Image(systemName: "globe") }
                .buttonStyle(.borderless).disabled(true)
                .help("No supported remote web URL")
                .accessibilityLabel(title)
        }
    }

    @ViewBuilder private func repositoryActions(_ repository: Repository, favourite: Bool, contextMenu: Bool = false) -> some View {
        Button { inspect(repository) } label: { Label("Inspect Repository", systemImage: "info.circle") }
        if let commitChanges, repository.tree?.isClean == false {
            Button { commitChanges(repository) } label: {
                Label("Commit Changes…", systemImage: "checkmark.circle")
            }
            .help("Review and commit working tree changes")
        }
        if let gitOperations {
            Divider()
            if let branches {
                BranchCommands(windows: branches, repository: repository)
                Divider()
            }
            GitRepositoryActions(repository: repository, isBusy: gitOperations.isBusy) { performGitAction($0, $1) }
        }
        Divider()
        applicationAction(.editor, repository: repository)
        if !contextMenu { applicationAction(.terminal, repository: repository) }
        Button { open(.finder, repository: repository) } label: { Label("Open in Finder", systemImage: "folder") }
            .disabled(!canOpen(repository))
        if contextMenu { applicationAction(.terminal, repository: repository) }
        remoteAction("Open Remote Repository", repository: repository, symbol: "globe", url: { $0.webURL?.absoluteString }) {
            if let url = URL(string: $0) { openWebsite(url) }
        }
        Divider()
        GitHubRepositoryActions(repository: repository)
        websiteActions(repository).menuItems
        if let notifications {
            RepositoryNotificationMenu(repository: repository, preferences: preferences, service: notifications)
        }
        Divider()
        clipboardActions(repository)
        Divider()
        if let personalise {
            Button("Personalise Repository…", systemImage: "paintbrush") { personalise(repository) }
        }
        Button("Refresh Repository") { monitor.refresh(repository) }
            .disabled(repository.isPaused || !canOpen(repository))
        Button(favourite ? "Unpin Repository" : "Pin Repository") { preferences.setFavourite(repository, !favourite) }
        Button(repository.isPaused ? "Resume Monitoring" : "Pause Monitoring") {
            monitor.setPaused(repository.path, !repository.isPaused)
        }
        Button("Exclude Repository") { monitor.exclude(repository.path) }
    }

    @ViewBuilder private func clipboardActions(_ repository: Repository) -> some View {
        Button("Copy Repository Path") { copy(repository.path, feedback: "Repository path copied") }
        remoteAction("Copy Remote URL", repository: repository, symbol: "link", url: \.copyURL) {
            copy($0, feedback: "Remote URL copied")
        }
        remoteAction("Copy Repository Web URL", repository: repository, symbol: "link", url: { $0.webURL?.absoluteString }) {
            copy($0, feedback: "Repository web URL copied")
        }
    }

    private func websiteActions(_ repository: Repository) -> WebsiteActions {
        WebsiteActions(websites: preferences.websites(for: repository), open: openWebsite,
                       copy: { copy($0, feedback: $1) }, edit: { editWebsites(repository) })
    }

    private func openWebsite(_ url: URL) {
        Task {
            do { try await applications.openWebsite(url) }
            catch { feedback = Feedback(message: error.localizedDescription, failure: true) }
        }
    }

    @ViewBuilder private func remoteAction(_ title: String, repository: Repository, symbol: String,
                                           url: (RemoteLink) -> String?, action: @escaping (String) -> Void) -> some View {
        let available = repository.remoteLinks.compactMap { remote in url(remote).map { (remote.name, $0) } }
        if let preferred = repository.preferredRemoteLink.flatMap(url) {
            Button { action(preferred) } label: { Label(title, systemImage: symbol) }
            if available.count > 1 {
                Menu(title + "…") { remoteChoices(available, action: action) }
            }
        } else if !available.isEmpty && repository.remoteLinks.count > 1 {
            Menu(title) { remoteChoices(available, action: action) }
        } else {
            Button(title) {}.disabled(true)
        }
    }

    private func remoteChoices(_ choices: [(String, String)], action: @escaping (String) -> Void) -> some View {
        ForEach(choices, id: \.0) { name, address in
            Button(name) { action(address) }
        }
    }

    private func canOpen(_ repository: Repository) -> Bool {
        !repository.isUnavailable && repository.localIssue != .folderUnavailable
    }

    private func open(_ action: RepositoryAction, repository: Repository) {
        guard canOpen(repository) else {
            feedback = Feedback(message: "The repository folder is unavailable.", failure: true)
            return
        }
        Task {
            do {
                switch action {
                case .editor: try await applications.open(.editor, repositoryPath: repository.path)
                case .terminal: try await applications.open(.terminal, repositoryPath: repository.path)
                case .finder: try await applications.openInFinder(repositoryPath: repository.path)
                }
            } catch {
                feedback = Feedback(message: error.localizedDescription, failure: true)
            }
        }
    }

    private func copy(_ text: String, feedback message: String) {
        if LookoutClipboard.copy(text) { feedback = Feedback(message: message) }
    }

    private func handle(_ key: PopoverKey, visible: [Repository]) {
        let index = visible.firstIndex { $0.id == interaction.focusedRepository }
        switch key {
        case .previous, .next:
            guard !visible.isEmpty else { return }
            let next = min(visible.count - 1, max(0, (index ?? (key == .next ? -1 : 1)) + (key == .next ? 1 : -1)))
            interaction.focusedRepository = visible[next].id
        case .editor, .finder, .terminal:
            guard let index else { return }
            open(key == .editor ? .editor : key == .finder ? .finder : .terminal, repository: visible[index])
        case .search:
            searchFocused = true
        case .inspect:
            if let index { inspect(visible[index]) }
        case .escape:
            if interaction.query.isEmpty { dismiss() }
            else { interaction.query = ""; searchFocused = true }
        }
    }

    private var placeholder: some View {
        let fresh = monitor.folders.isEmpty
        let unavailable = monitor.folders.contains { $0.availability == .unavailable || $0.availability == .partial }
        let title = fresh ? "Add a folder to get started" : monitor.isRefreshing ? "Looking for repositories"
            : unavailable ? "Some folders are unavailable" : "No Git repositories found"
        let message = fresh ? "Choose a folder such as Developer. Lookout will find the Git repositories inside it."
            : monitor.isRefreshing ? "Scanning your monitored folders and their subfolders."
            : unavailable ? "Check the monitored folders in Settings and refresh when they’re available."
            : "Choose another folder or refresh after creating a repository."
        return VStack(spacing: 9) {
            Image(systemName: unavailable && !monitor.isRefreshing ? "folder.badge.questionmark" : "folder")
                .font(.system(size: 27, weight: .light)).foregroundStyle(palette.secondaryText)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(palette.secondaryText)
                .multilineTextAlignment(.center).frame(maxWidth: 280)
            if !monitor.isRefreshing || fresh {
                Button(action: unavailable && !fresh ? settings : addFolder) {
                    Label(unavailable && !fresh ? "Monitored Folders" : "Add Folder…",
                          systemImage: unavailable && !fresh ? "gearshape" : "plus")
                }
                .themedProminentButton()
                .controlSize(.regular)
                .padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }

    private func banner(_ title: String, _ message: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(message).foregroundStyle(palette.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .padding(9)
        .background(palette.isNative ? Color.secondary.opacity(0.075) : palette.card, in: RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, 16).padding(.bottom, 10)
        .padding(.top, monitor.repositories.isEmpty ? 10 : 0)
    }

    private var footer: some View {
        HStack(spacing: 7) {
            if monitor.isRefreshing {
                ProgressView().controlSize(.small).scaleEffect(0.72)
                    .accessibilityHidden(true)
                Text(monitor.checkedCount == 0 ? "Refreshing…" : "Refreshing · \(monitor.checkedCount)/\(monitor.repositories.count)")
                    .accessibilityLabel("Refreshing repositories")
            } else {
                Image(systemName: "clock").accessibilityHidden(true)
                if let checked = monitor.lastChecked {
                    Text("Last checked \(checked.formatted(date: .omitted, time: .shortened))")
                        .help(checked.formatted(date: .abbreviated, time: .standard))
                } else {
                    Text("No successful check yet")
                }
            }
            Spacer()
            Menu {
                Button("Check for Updates…", action: updates.check).disabled(!updates.canCheck)
                Button("Settings…", action: settings)
                if notifications != nil {
                    Button("Notification History", action: showNotificationHistory)
                    Button("End-of-day Summary", action: showSummary)
                }
                Button("About Lookout", action: about)
                Divider()
                Button("Quit Lookout") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Lookout actions")
        }
        .font(.caption)
        .foregroundStyle(palette.secondaryText)
    }
}

private struct RepositoryRow: View {
    let repository: Repository
    let favourite: Bool
    let expanded: Bool
    let branches: BranchWindows?
    let counts: Bool
    let appearance: RepositoryPersonalisation
    let display: RepositoryDisplayPreferences
    let toggle: () -> Void
    @ViewState<Bool> private var selecting = false
    @Environment(\.themePalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: display.mode == .compact ? 2 : 5) {
            titleLine
            Button(action: toggle) { status.contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .accessibilityHint("Toggle repository actions")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, display.mode == .compact ? 4 : 8)
        .background { Color.clear.contentShape(Rectangle()).onTapGesture(perform: toggle) }
        .help(tooltip)
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                if let tree = repository.tree, !tree.isClean {
                    mark("\(tree.changed) \(tree.changed == 1 ? "file" : "files") changed",
                         "pencil.line", palette.git(.modified),
                         detail: "\(tree.staged) staged · \(tree.unstaged) unstaged · \(tree.untracked) untracked")
                }
                if let counts = repository.remote.divergence {
                    if counts.ahead > 0 {
                        mark(palette.status.expandedLabels ? "\(counts.ahead) outgoing" : "\(counts.ahead) to push",
                             "arrow.up", palette.git(.outgoing))
                    }
                    if counts.behind > 0 {
                        mark(palette.status.expandedLabels ? "\(counts.behind) incoming" : "\(counts.behind) to pull",
                             "arrow.down", palette.git(.incoming))
                    }
                    if counts.isDiverged { mark("Diverged", "arrow.triangle.branch", .secondary) }
                }
                if repository.isSynchronized { mark("Clean and synchronised", "checkmark.circle.fill", palette.git(.clean)) }
            }
            if display.mode != .compact, let tree = repository.tree, !tree.isClean {
                Text("\(tree.staged) staged · \(tree.unstaged) unstaged · \(tree.untracked) untracked")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let conflicts = repository.tree?.conflicts, conflicts > 0 {
                mark("\(conflicts) \(conflicts == 1 ? "conflict" : "conflicts")", "exclamationmark.circle.fill", palette.git(.conflict))
            }
            if let warning = repository.tree?.operationWarning {
                mark(warning, "exclamationmark.triangle", palette.git(.modified))
            }
            if repository.isPaused {
                mark(repository.localCheckedAt == nil ? "Paused" : "Paused · cached status", "pause.circle", .secondary)
            }
            if repository.isUnavailable {
                mark("Repository unavailable", "folder.badge.questionmark", .secondary)
            } else if let issue = repository.localIssue {
                mark(issue.label, "exclamationmark.circle", issue == .folderUnavailable ? palette.git(.unknown) : palette.git(.conflict))
            }
            if let label = repository.remoteStatusLabel {
                let detail = repository.remote.isStale ? "\(label) · stale" : label
                mark(detail, repository.hasUnpublishedBranch ? "arrow.up.circle" : "cloud.slash", .secondary,
                     detail: repository.hasUnpublishedBranch
                        ? "No upstream or matching local remote-tracking branch. Publish Branch checks the destination."
                        : nil)
            } else if !repository.isPaused && !repository.isUnavailable
                        && (repository.remote.divergence == nil || repository.remote.needsRemoteCheck) && repository.localIssue == nil {
                mark("Remote status unknown", "cloud", .secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var titleLine: some View {
        HStack(spacing: 7) {
            if display.showsIcons {
                RepositoryIdentityIcon(path: repository.path, appearance: appearance,
                                       size: display.mode == .compact ? 17 : display.mode == .expanded ? 31 : 24,
                                       showsColour: display.showsColours)
            }
            if favourite {
                typeIndicator("Favourite", icon: "pin.fill", colour: palette.isNative ? palette.secondaryText : palette.accent)
            }
            if repository.layout?.kind == .worktree {
                typeIndicator("Linked worktree", icon: "arrow.triangle.branch")
            } else if repository.layout?.kind == .submodule {
                typeIndicator("Git submodule", icon: "square.stack")
            }
            Button(action: toggle) {
                HStack(spacing: 4) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.bold()).accessibilityHidden(true)
                    Text(appearance.customName ?? repository.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1).truncationMode(.tail)
                }
                .foregroundStyle(palette.primaryText)
            }
            .buttonStyle(.borderless)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Toggle repository actions")
            if display.showsBranches, repository.tree != nil {
                Button {
                    if branches != nil { selecting.toggle() } else { toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        Text(repository.branchTitle).lineLimit(1).truncationMode(.middle)
                        if branches != nil { Image(systemName: "chevron.down").imageScale(.small) }
                    }
                    .font(.caption).foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .modifier(ThemeRowBackground(selected: false, base: palette.input, cornerRadius: 5))
                }
                .buttonStyle(.borderless)
                .help(branches == nil ? repository.branchTitle : "Choose a branch · " + repository.branchTitle)
                .accessibilityLabel("Branch " + repository.branchTitle)
                .popover(isPresented: $selecting, arrowEdge: .bottom) {
                    if let branches {
                        BranchSelector(windows: branches, repository: repository, dismiss: { selecting = false })
                    }
                }
            }
            if counts, let count = repository.tree?.stashCount, count > 0 {
                Label(String(count), systemImage: "archivebox").font(.caption).fixedSize()
                    .accessibilityLabel("\(count) stashes").help("\(count) stashes")
            }
            Spacer(minLength: 0)
        }
    }

    private var tooltip: String {
        var lines = [repository.path]
        if let branch = repository.tree?.branchLabel { lines.append("Branch · \(branch)") }
        if let upstream = repository.remote.upstream?.label ?? repository.tree?.upstream {
            lines.append("Upstream · \(upstream)")
        }
        lines.append("Last successful local check · " + (repository.localCheckedAt?.formatted() ?? "Never"))
        lines.append("Last successful remote fetch · " + (repository.remote.checkedAt?.formatted() ?? "Never"))
        if repository.remote.divergence != nil {
            lines.append(repository.remote.comparisonIsLocal ? "Compared with locally observed upstream" : "Compared with fetched upstream")
        }
        if repository.isPaused || repository.isUnavailable { lines.append("Showing the last available status") }
        return lines.joined(separator: "\n")
    }

    private func typeIndicator(_ title: String, icon: String, colour: Color = .secondary) -> some View {
        Image(systemName: icon).font(.caption).foregroundStyle(colour)
            .accessibilityLabel(title).help(title)
    }

    private func mark(_ title: String, _ icon: String, _ color: Color, detail: String? = nil) -> some View {
        Label {
            Text(title).lineLimit(1).foregroundStyle(palette.primaryText)
        } icon: {
            Image(systemName: icon).symbolVariant(palette.status.prominentSymbols ? .fill : .none)
                .fontWeight(palette.status.prominentSymbols ? .heavy : .regular).foregroundStyle(color)
        }
        .font(.caption)
        .help(detail ?? title)
    }
}
