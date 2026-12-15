import SwiftUI

struct GHIssuePromptFilter {
    var status = "Open"
    var assignment = "Any"
    var assignees = Set<String>()
    var labels = Set<String>()
    var milestones = Set<String>()
    var reuseFilters = false
    var reuseSearch = false
    var selectedOnly = false

    func matches(_ issues: [GHItem], filter: GHFilter, pageStatus: String, query: String,
                 selected: Set<String>, login: String, mine: Bool) -> [GHItem] {
        let candidates = issues.filter { item in
            guard item.section == .issues, item.matches(status, login: login),
                  assignment == "Any" || (assignment == "Assigned to me" ? item.people.contains(login) : item.people.isEmpty),
                  !selectedOnly || selected.contains(item.key),
                  assignees.isEmpty || !assignees.isDisjoint(with: item.people),
                  labels.isEmpty || !labels.isDisjoint(with: item.tags),
                  milestones.isEmpty || milestones.contains(item.milestone?.title ?? "") else { return false }
            return true
        }
        return (reuseFilters ? filter : GHFilter()).apply(
            candidates, query: reuseSearch ? query : "", filter: reuseFilters ? pageStatus : "All",
            login: login, mine: reuseFilters && mine
        )
    }
}

struct IssuePromptSheet: View {
    let store: GitHubStore
    @ViewState<Set<String>> var repositories: Set<String>
    let currentFilter: GHFilter
    let currentStatus: String
    let currentSearch: String
    let currentSelection: Set<String>
    let currentMine: Bool
    let close: () -> Void

    @ViewState<GHIssuePromptFilter> private var filter = GHIssuePromptFilter()
    @ViewState<[GHItem]> private var items = [GHItem]()
    @ViewState<Set<String>?> private var loaded: Set<String>?
    @ViewState<Bool> private var loading = false
    @ViewState<String> private var problem = ""
    @ViewState<Int> private var retry = 0
    @ViewState<GHPromptContent> private var options = GHPromptContent()
    @ViewState<Bool?> private var comments: Bool?
    @ViewState<Bool?> private var criteria: Bool?
    @ViewState<String?> private var custom: String?
    @ViewState<GitHubPrompt?> private var preview: GitHubPrompt?
    @ViewState<GitHubSettings> private var previewSettings = GitHubSettings()

    private var matches: [GHItem] {
        guard loaded == repositories else { return [] }
        return filter.matches(items, filter: currentFilter, pageStatus: currentStatus, query: currentSearch,
                              selected: currentSelection, login: store.login, mine: currentMine)
    }

    private var hasInaccessibleRepository: Bool {
        let denied: [GitHubError?] = [.forbidden, .missing, .moved]
        return repositories.contains { repo in
            denied.contains(store.errors[repo]) || denied.contains(store.feeds[repo]?[.issues]?.error)
        }
    }

    private var count: String {
        if repositories.isEmpty { return "Choose at least one repository." }
        if loading || loaded != repositories && problem.isEmpty { return "Loading all issue pages…" }
        if !problem.isEmpty { return problem }
        return matches.count == 1 ? "1 matching issue" : "\(matches.count) matching issues"
    }

    var body: some View {
        Group {
            if let preview {
                GitHubPromptEditor(store: store, context: preview, initialSettings: previewSettings, close: close)
            } else {
                configuration
            }
        }
        .task(id: LoadID(repositories: repositories, retry: retry)) { await load() }
        .onChange(of: hasInaccessibleRepository) {
            if hasInaccessibleRepository { close() }
        }
        .onChange(of: store.names) {
            if !repositories.isSubset(of: Set(store.names)) { close() }
        }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Generate Codex Prompt").font(.title2.bold())
            Text("Choose the issues and reference material to include.").foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    filters
                    ThemeDivider()
                    contents
                }.padding(.trailing, 10)
            }
            ThemeDivider()
            HStack {
                if loading { ProgressView().controlSize(.small) }
                Text(count).accessibilityIdentifier("bulk-issue-count")
                if !problem.isEmpty { Button("Retry") { retry += 1 } }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Preview Prompt") {
                    previewSettings = store.settings
                    previewSettings.comments = comments ?? store.settings.comments
                    previewSettings.criteria = criteria ?? store.settings.criteria
                    previewSettings.custom = custom ?? store.settings.custom
                    preview = GitHubPrompt(items: matches, content: options)
                }
                .themedProminentButton().disabled(matches.isEmpty || loading || !problem.isEmpty)
            }
        }.padding(20).frame(width: 690, height: 600)
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Match issues").font(.headline)
            IssuePromptChoices(title: "Repositories", choices: store.names, selection: $repositories,
                               emptyTitle: "None", expanded: true)
            HStack {
                Picker("Status", selection: $filter.status) {
                    ForEach(["Open", "Closed", "All"], id: \.self) { Text($0) }
                }
                Picker("Assignment", selection: $filter.assignment) {
                    ForEach(["Any", "Assigned to me", "Unassigned"], id: \.self) { Text($0) }
                }
            }
            IssuePromptChoices(title: "Assignees", choices: items.flatMap(\.people), selection: $filter.assignees)
            IssuePromptChoices(title: "Labels", choices: items.flatMap(\.tags), selection: $filter.labels)
            IssuePromptChoices(title: "Milestones", choices: items.compactMap(\.milestone?.title), selection: $filter.milestones)
            if currentFilter != GHFilter() || currentMine || currentStatus != "Open" {
                Toggle("Reuse Issues page filters", isOn: $filter.reuseFilters)
                    .onChange(of: filter.reuseFilters) {
                        if filter.reuseFilters && ["Open", "Closed", "All"].contains(currentStatus) {
                            filter.status = currentStatus
                        }
                    }
            }
            if !currentSearch.isEmpty { Toggle("Use the current issue search", isOn: $filter.reuseSearch) }
            if !currentSelection.isEmpty { Toggle("Only include issues ticked on the Issues page", isOn: $filter.selectedOnly) }
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Include in prompt").font(.headline)
            HStack {
                Toggle("Full descriptions", isOn: $options.descriptions)
                Toggle("Comments", isOn: Binding(get: { comments ?? store.settings.comments }, set: { comments = $0 }))
                Toggle("Labels", isOn: $options.labels)
                Toggle("Milestones", isOn: $options.milestones)
            }
            HStack {
                Toggle("Issue URLs", isOn: $options.urls)
                Toggle("Acceptance criteria", isOn: Binding(get: { criteria ?? store.settings.criteria }, set: { criteria = $0 }))
            }
            HStack {
                Toggle("Automated testing instructions", isOn: $options.testing)
                Toggle("Pull request instructions", isOn: $options.pullRequest)
            }
            TextField("Additional instructions", text: Binding(get: { custom ?? store.settings.custom },
                                                               set: { custom = $0 }), axis: .vertical)
                .lineLimit(3...6).textFieldStyle(.roundedBorder)
        }
    }

    private struct LoadID: Equatable {
        let repositories: Set<String>
        let retry: Int
    }

    private func load() async {
        let names = repositories
        let session = store.session
        loaded = nil
        items = []
        problem = ""
        guard let api = store.api, !names.isEmpty else { loading = false; return }
        loading = true
        do {
            let issues = try await api.allIssues(in: names.sorted())
            guard !Task.isCancelled, store.session == session, names == repositories else { return }
            items = issues
            loaded = names
        } catch {
            guard !Task.isCancelled, store.session == session, names == repositories else { return }
            let failure = GitHubError.safe(error)
            if failure == .authentication { store.handle(failure, repo: "") }
            problem = "Issue count unavailable. " + failure.rawValue
        }
        loading = false
    }
}

private struct IssuePromptChoices: View {
    let title: String
    let choices: [String]
    @Binding var selection: Set<String>
    var emptyTitle = "Any"
    @ViewState<String> private var search = ""
    @ViewState<Bool> var expanded = false

    var body: some View {
        DisclosureGroup(title + " · " + (selection.isEmpty ? emptyTitle : "\(selection.count) selected"), isExpanded: $expanded) {
            let names = Set(choices).union(selection).sorted()
            if names.count > 5 {
                TextField("Search " + title.lowercased(), text: $search).textFieldStyle(.roundedBorder)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(names.filter { search.isEmpty || $0.localizedStandardContains(search) }, id: \.self) { name in
                        Toggle(name, isOn: Binding(get: { selection.contains(name) }, set: {
                            if $0 { selection.insert(name) } else { selection.remove(name) }
                        })).toggleStyle(.checkbox)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
            }.frame(height: CGFloat(min(max(names.count, 1), 5)) * 24)
            if !selection.isEmpty { Button("Clear " + title.lowercased()) { selection.removeAll() } }
        }
    }
}
