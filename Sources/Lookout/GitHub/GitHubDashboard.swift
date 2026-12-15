import SwiftUI
import LookoutCore

struct GHFilter: Equatable {
    var sort = "Recently updated"
    var assignee = ""
    var label = ""
    var milestone = ""
    var workflow = ""
    var branch = ""
    var status = ""
    var conclusion = ""
    var order = ["Recently updated", "Recently created", "Oldest", "Number", "Comments"]
    func apply(_ items: [GHItem], query: String, filter: String, login: String, mine: Bool) -> [GHItem] {
        items.filter { item in
            if mine && item.creator != login && !item.people.contains(login) &&
                !item.matches("Awaiting my review", login: login) { return false }
            guard item.matches(filter, login: login),
                  assignee.isEmpty || item.people.contains(assignee),
                  label.isEmpty || item.tags.contains(label),
                  milestone.isEmpty || item.milestone?.title == milestone,
                  workflow.isEmpty || item.name == workflow, branch.isEmpty || item.head_branch == branch,
                  status.isEmpty || item.status == status, conclusion.isEmpty || item.conclusion == conclusion else { return false }
            return query.isEmpty || [item.heading, item.text, item.badge, item.repo, item.head?.ref ?? ""]
                .contains { $0.localizedStandardContains(query) }
        }.sorted {
            switch sort {
            case "Recently created": ($0.created_at ?? "") > ($1.created_at ?? "")
            case "Oldest": ($0.created_at ?? "") < ($1.created_at ?? "")
            case "Number": ($0.number ?? $0.id) > ($1.number ?? $1.id)
            case "Comments": ($0.comments ?? 0) > ($1.comments ?? 0)
            default: $0.date > $1.date
            }
        }
    }
}

struct GitHubDashboard: View {
    @Bindable var store: GitHubStore
    @Environment(\.themePalette) private var palette
    @ViewState<GHFilter> private var options = GHFilter()
    @FocusState private var searching: Bool
    @ViewState<Bool> private var configuringPrompt = false
    private var section: GHSection { store.section }
    private var categories: [GHSection] { section == .overview ? Array(GHSection.allCases.dropFirst()) : [section] }
    private var feeds: [GHFeed] {
        store.scopeNames.flatMap { name in categories.compactMap { store.feeds[name]?[$0] } }
    }
    private var items: [GHItem] { feeds.flatMap(\.items) }
    private var filter: String {
        store.settings.filters[section.rawValue] ?? (section == .issues ? store.settings.issues :
            section == .pulls ? store.settings.pulls : "All")
    }
    private var filtered: [GHItem] {
        options.apply(items, query: store.query, filter: filter, login: store.login, mine: store.settings.scope == "Mine")
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 170)
            Divider()
            if store.user == nil {
                ContentUnavailableView {
                    Label("Connect to GitHub", systemImage: "point.3.connected.trianglepath.dotted")
                } description: { Text(store.status) } actions: { Button("Open GitHub Settings", action: store.openSettings) }
            } else {
                VStack(spacing: 0) {
                    controls
                    notices
                    ThemeDivider()
                    if store.names.isEmpty {
                        ContentUnavailableView("No GitHub Repositories", systemImage: "folder",
                            description: Text("Monitor a working tree with a github.com remote."))
                    } else if section == .overview && store.query.isEmpty {
                        overview
                    } else {
                        HSplitView {
                            results
                                .frame(minWidth: 266, idealWidth: 332, maxWidth: 450,
                                       maxHeight: .infinity, alignment: .topLeading)
                            detailPane
                                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                        .layoutPriority(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .buttonStyle(.borderless)
        .menuStyle(.borderlessButton)
        .foregroundStyle(.primary, .secondary)
        .background { ThemeBackground(palette: palette) }
        .sheet(item: $store.editor) { change in
            GitHubEditor(store: store, change: change).id(change.id).interactiveDismissDisabled()
        }
        .sheet(item: $store.prompt) { prompt in GitHubPromptEditor(store: store, context: prompt) }
        .sheet(item: $store.issueBranchItem) { item in IssueBranchChooser(store: store, item: item) }
        .sheet(isPresented: $configuringPrompt) {
            IssuePromptSheet(store: store, repositories: Set(store.scopeNames), currentFilter: options,
                             currentStatus: filter, currentSearch: store.query, currentSelection: store.checked,
                             currentMine: store.settings.scope == "Mine") { configuringPrompt = false }
        }
        .onChange(of: store.session) { options = GHFilter(); configuringPrompt = false }
        .onChange(of: section) { store.cancelPages(); options = GHFilter(); store.checked.removeAll() }
        .onChange(of: store.settings.scope) { store.cancelPages(); options = GHFilter(); store.checked.removeAll() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.frameAutosaveName == "LookoutGitHub" {
                store.closeDashboard()
            }
        }
    }

    @ViewBuilder private var detailPane: some View {
        if let item = store.selected {
            GitHubDetail(store: store, item: item).id(item.key)
        } else {
            Label("Select an item to see its details.", systemImage: "sidebar.right")
                .foregroundStyle(.secondary)
                .padding(20)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("GitHub", systemImage: "point.3.connected.trianglepath.dotted")
                .font(.title2.bold()).padding(.horizontal, 16).padding(.top, 20)
            List(GHSection.allCases, id: \.self, selection: Binding<GHSection?>(get: { section }, set: { value in
                if let value { store.selected = nil; store.query = ""; store.settings.section = value }
            })) { page in
                Label(page.rawValue, systemImage: page.icon)
                    .fontWeight(section == page ? .semibold : .regular)
                    .padding(.vertical, 4).tag(page)
                    .modifier(InspectorRowBackground(selected: section == page))
            }.listStyle(.inset).scrollContentBackground(.hidden)
            if let user = store.user {
                Text("@" + user.login).font(.headline).lineLimit(1).padding(.horizontal)
            }
            Button("GitHub Settings", systemImage: "gearshape", action: store.openSettings)
                .buttonStyle(.plain).padding(.horizontal).padding(.bottom, 18)
        }.background(palette.secondaryBackground)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(section.rawValue).font(.title.bold())
                Spacer()
                if store.busy { ProgressView().controlSize(.small) }
                if store.loadingPages { Button("Stop") { store.cancelPages() } }
                if section == .issues {
                    Button("Generate Codex Prompt…", systemImage: "text.badge.plus") { configuringPrompt = true }
                        .themedProminentButton().fixedSize().disabled(store.scopeNames.isEmpty)
                }
                Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .keyboardShortcut("r").disabled(store.busy || store.writing).help("Refresh GitHub").accessibilityLabel("Refresh GitHub")
                Menu("New", systemImage: "plus") {
                    ForEach([GHAction.issue, .pull, .milestone], id: \.self) { action in
                        Button(action.rawValue + "…") {
                            if let repo = store.scopeNames.first { store.compose(action, repo: repo) }
                        }
                    }
                }.fixedSize().disabled(store.scopeNames.isEmpty || store.writing)
            }
            HStack {
                Picker("Repository", selection: Binding(get: { store.settings.scope }, set: {
                    store.settings.scope = $0
                    store.selected = nil
                })) {
                    Text("All monitored repositories").tag("All")
                    Text("Favourites").tag("Favourites")
                    Text("My activity").tag("Mine")
                    Divider()
                    ForEach(store.names, id: \.self) { Text(store.displayLabel(for: $0)).tag(GitHubID.digest($0)) }
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth: 240)
                if section != .overview {
                    Picker("Filter", selection: Binding(get: { filter }, set: { store.settings.filters[section.rawValue] = $0 })) {
                        ForEach(section.filters, id: \.self) { Text($0) }
                    }.labelsHidden().pickerStyle(.menu).fixedSize()
                }
                Menu {
                    Picker("Sort by", selection: $options.sort) { ForEach(options.order, id: \.self) { Text($0) } }
                    if [.issues, .pulls].contains(section) {
                        choices("Assignee", items.flatMap(\.people), $options.assignee)
                        choices("Label", items.flatMap(\.tags), $options.label)
                        choices("Milestone", items.compactMap(\.milestone?.title), $options.milestone)
                    }
                    if section == .runs {
                        choices("Workflow", items.compactMap(\.name), $options.workflow)
                        choices("Branch", items.compactMap(\.head_branch), $options.branch)
                        choices("Status", items.compactMap(\.status), $options.status)
                        choices("Conclusion", items.compactMap(\.conclusion), $options.conclusion)
                    }
                    Button("Clear Filters") { options = GHFilter(); store.settings.filters[section.rawValue] = "All" }
                } label: { Image(systemName: options == GHFilter() ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
                    .fixedSize().accessibilityLabel("Sort and filter")
                TextField("Search titles and descriptions", text: $store.query).textFieldStyle(.roundedBorder).focused($searching)
                    .background { Button("Find") { searching = true }.keyboardShortcut("f").hidden() }
            }
        }.padding(16)
    }

    private func choices(_ title: String, _ values: [String], _ binding: Binding<String>) -> some View {
        Picker(title, selection: binding) {
            Text("Any").tag("")
            ForEach(Set(values).sorted(), id: \.self) { Text($0) }
        }.pickerStyle(.menu)
    }

    @ViewBuilder private var notices: some View {
        let errors = store.scopeNames.compactMap { store.errors[$0] } + feeds.compactMap(\.error)
        VStack(alignment: .leading, spacing: 6) {
            if !store.message.isEmpty {
                HStack {
                    Text(store.message).textSelection(.enabled)
                    Spacer()
                    Button("Dismiss") { store.message = "" }
                }
            }
            if let problem = errors.first {
                Label("Stale or incomplete · " + problem.rawValue, systemImage: "exclamationmark.triangle")
                if let last = feeds.compactMap(\.updated).min() {
                    Text("Oldest visible data refreshed " + last.formatted())
                }
            }
            if feeds.contains(where: \.incompleteReviews) { Text("Some review decisions or checks are unavailable.") }
            HStack {
                Text(store.lastRefresh.map { "Last successful refresh " + $0.formatted() } ?? "Waiting for complete data")
                Spacer(minLength: 4)
                Text(store.quota)
            }
            if feeds.contains(where: { $0.next != nil }) {
                HStack {
                    Text("Search and filters cover loaded pages only.")
                    Button("Load More") { store.refresh(more: categories) }.disabled(store.busy)
                    Button("Load All Pages") { store.refresh(more: categories, allPages: true) }.disabled(store.busy)
                }
            }
        }
        .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.bottom, 10)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var overview: some View {
        let all = filtered
        return ScrollView {
            LazyVGrid(columns: [.init(.adaptive(minimum: 288), spacing: 16)], spacing: 16) {
                group("Open issues", .issues, "Open", all)
                group("Assigned to me", .issues, "Assigned to me", all)
                group("Open pull requests", .pulls, "Open", all)
                group("Awaiting my review", .pulls, "Awaiting my review", all)
                group("Failing checks", .pulls, "Failing checks", all)
                group("Potentially ready", .pulls, "Potentially ready", all)
                group("Failed workflows", .runs, "Failed", all)
                group("Active workflows", .runs, "Active", all)
                group("Upcoming milestones", .milestones, "Open", all.sorted { ($0.due_on ?? "~") < ($1.due_on ?? "~") })
                group("Recent releases", .releases, "All", all.filter { $0.draft != true })
            }.padding(18)
        }
    }

    private func group(_ title: String, _ page: GHSection, _ condition: String, _ all: [GHItem]) -> some View {
        let matches = all.filter { $0.section == page && $0.matches(condition, login: store.login) }
        let unknown = store.scopeNames.contains { store.feeds[$0]?[page]?.updated == nil || store.feeds[$0]?[page]?.error != nil }
        let partial = store.scopeNames.contains { store.feeds[$0]?[page]?.next != nil }
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                store.settings.section = page
                store.settings.filters[page.rawValue] = condition
                store.selected = nil
            } label: {
                HStack {
                    Label(title, systemImage: page.icon).font(.headline)
                    Spacer()
                    Text(unknown ? "—" : "\(matches.count)" + (partial ? "+" : "")).font(.title2.bold())
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
            }.buttonStyle(CompactActionStyle())
                .help("Browse " + title.lowercased())
            ThemeDivider()
            ForEach(matches.prefix(2), id: \.key) { item in
                Button {
                    store.settings.filters[page.rawValue] = condition
                    store.open(item.repo, page, item: item)
                } label: {
                    HStack {
                        Text(item.heading).underline().lineLimit(1)
                        Spacer()
                        Text(item.repo).font(.caption).lineLimit(1)
                    }.contentShape(Rectangle())
                }.buttonStyle(.link)
            }
            Spacer(minLength: 0)
        }.padding(16).frame(height: 128).background(palette.card, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border) }
    }

    private var results: some View {
        let visible = filtered
        return VStack(spacing: 0) {
            if section == .issues {
                HStack {
                    Text(visible.count == 1 ? "1 result" : "\(visible.count) results").foregroundStyle(.secondary)
                    Spacer()
                    if !store.checked.isEmpty { Text("\(store.checked.count) selected for prompt").font(.caption) }
                }.padding(10)
            }
            List(visible, id: \.key, selection: Binding<String?>(get: { store.selected?.key }, set: { key in
                store.selected = visible.first { $0.key == key }
            })) { item in
                HStack(alignment: .top, spacing: 8) {
                    if item.section == .issues {
                        Toggle("Select for prompt", isOn: Binding(get: { store.checked.contains(item.key) }, set: { value in
                            if value { store.checked.insert(item.key) } else { store.checked.remove(item.key) }
                        })).labelsHidden().toggleStyle(.checkbox)
                    }
                    GitHubRow(item: item)
                    Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary)
                        .padding(.top, 3).accessibilityHidden(true)
                }
                .padding(.vertical, 7).contentShape(Rectangle()).tag(item.key)
                .modifier(InspectorRowBackground(selected: store.selected?.key == item.key))
                .accessibilityHint("Select to open details")
                .contextMenu {
                    if item.section == .issues, item.number != nil {
                        Button("Create Branch from Issue…") { store.issueBranchItem = item }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .overlay(alignment: .topLeading) {
                if visible.isEmpty {
                    HStack {
                        if store.busy && feeds.isEmpty { ProgressView().controlSize(.small) }
                        Text(store.busy && feeds.isEmpty ? "Loading…" : "No matching items").foregroundStyle(.secondary)
                    }
                    .padding(16).allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(palette.secondaryBackground.opacity(0.48))
    }
}

struct GitHubRow: View {
    let item: GHItem
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(item.repo).lineLimit(1)
                Spacer()
                Text(item.badge + " · " + item.phase).bold()
            }.font(.caption)
            Text(item.heading).font(.headline).lineLimit(3)
            if let head = item.head {
                Text(head.ref + " → " + (item.base?.ref ?? "—")).lineLimit(1)
                Text(item.branchStatus + " · Checks " + item.checks.lowercased())
            }
            if let branch = item.head_branch { Text(branch + " · " + (item.event ?? "")).lineLimit(1) }
            if item.section == .milestones {
                ProgressView(value: item.progress)
                Text("\(item.closed_issues ?? 0) closed · \(item.open_issues ?? 0) open")
            } else {
                Text("@\(item.creator) · \(item.date.prefix(10))" + (item.comments.map { $0 == 1 ? " · 1 comment" : " · \($0) comments" } ?? ""))
            }
            let tags = item.tags + item.people.map { "@" + $0 } + [item.milestone?.title].compactMap { $0 }
            if !tags.isEmpty { Text(tags.joined(separator: " · ")).lineLimit(2) }
        }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
    }
}
