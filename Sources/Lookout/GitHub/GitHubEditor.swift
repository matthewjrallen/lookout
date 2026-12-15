import SwiftUI
import LookoutCore

struct GitHubEditor: View {
    let store: GitHubStore
    @ViewState<GHMutation> var change: GHMutation
    @ViewState<[String]> private var labels = []
    @ViewState<[String]> private var users = []
    @ViewState<[GHItem]> private var milestones = []
    @ViewState<[String: String]> private var templates = [:]
    @ViewState<Bool> private var preview = false
    @ViewState<Bool> private var loading = true
    @ViewState<String> private var error = ""
    @ViewState<Bool> private var submitted = false
    private var action: GHAction { change.action }
    private var item: GHItem? { change.original }
    private var local: Repository? { store.repositories.first { $0.notificationID == change.localID } }
    private var section: GHSection { item?.section ?? (action == .pull ? .pulls : action.isMilestone ? .milestones : .issues) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(action.rawValue).font(.title2.bold())
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Text("@" + store.login).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if let item {
                        Text("\(item.repo) \(item.badge) · \(item.heading)").font(.headline)
                        if let url = GitHubID.website(item.address) { Link("Open on GitHub", destination: url) }
                    } else {
                        Picker(action == .pull ? "Destination" : "Repository", selection: $change.repo) {
                            ForEach(store.names, id: \.self) { Text($0) }
                        }.onChange(of: change.repo) {
                            change.milestone = nil
                            change.labels = []
                            change.reviewers = []
                            change.assignees = change.assignees.intersection([store.login])
                            change.base = store.information[change.repo]?.default_branch ?? ""
                        }
                    }
                    if action == .pull { pullFields }
                    if action == .merge { mergeFields }
                    if action == .review { reviewFields }
                    if action == .close {
                        Picker("Close as", selection: $change.reason) {
                            Text("Completed").tag("completed")
                            Text("Not planned").tag("not_planned")
                        }
                    }
                    if action.editsText { content }
                    if [.milestone, .editMilestone].contains(action) {
                        Toggle("Due date", isOn: Binding(get: { change.due != nil }, set: { change.due = $0 ? Date() : nil }))
                        if change.due != nil {
                            DatePicker("Due", selection: Binding(get: { change.due ?? Date() }, set: { change.due = $0 }),
                                       displayedComponents: .date)
                        }
                    }
                    if action.editsMetadata { metadata }
                    if action == .pull || action == .request {
                        multi("Reviewers", excludingAuthor(users), $change.reviewers)
                    }
                    if !action.editsText && action != .merge {
                        Text("Confirm this change on GitHub.").foregroundStyle(.secondary)
                    }
                    if !store.canWrite(change.repo, section) && !submitted {
                        Text("Unavailable offline, for archived repositories or without access. Refresh or open on GitHub.")
                    }
                }.padding(3)
            }.disabled(submitted)
            if !error.isEmpty { Text(error).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Cancel") {
                    if action == .issue { store.drafts[change.repo] = change }
                    store.editor = nil
                }.keyboardShortcut(.cancelAction).disabled(submitted)
                if action == .issue {
                    Button("Discard Draft") { store.drafts[change.repo] = nil; store.editor = nil }.disabled(submitted)
                }
                Spacer()
                if submitted { ProgressView().controlSize(.small) }
                Button(action.rawValue) {
                    submitted = true
                    Task {
                        if let failure = await store.submit(change) { error = failure }
                        submitted = false
                    }
                }.themedProminentButton()
                    .disabled(!change.valid || submitted || loading || store.busy || !store.canWrite(change.repo, section))
            }
        }
        .buttonStyle(.borderless)
        .menuStyle(.borderlessButton)
        .foregroundStyle(.primary, .secondary)
        .padding(22).frame(width: 600, height: action.editsText || action == .merge ? 620 : 340)
        .task(id: change.repo) { await load() }
    }

    private func excludingAuthor(_ names: [String]) -> [String] { names.filter { $0 != (item?.creator ?? store.login) } }

    @ViewBuilder private var pullFields: some View {
        Picker("Published source", selection: Binding(get: { change.localID ?? "" }, set: { id in
            change.localID = id
            change.source = local?.githubTracking?.repo ?? ""
            change.branch = local?.githubTracking?.branch ?? ""
            change.title = change.branch.split(separator: "/").last.map(String.init) ?? ""
        })) {
            ForEach(store.repositories.filter { store.name($0) != nil }) { repo in
                Text((repo.githubTracking?.repo ?? repo.name) + " · " + (repo.githubTracking?.branch ?? "Unpublished"))
                    .tag(repo.notificationID)
            }
        }
        if change.branch.isEmpty {
            Text("Publish this branch and configure its upstream before creating a pull request.")
            if let local, local.offersPublish {
                Button("Review Publish Branch…") { store.editor = nil; store.branchAction?(.review(.init(.publish)), local) }
            }
        }
        TextField("Base branch", text: $change.base)
        Toggle("Draft pull request", isOn: $change.draft)
    }

    @ViewBuilder private var mergeFields: some View {
        if let plan = change.plan {
            Text(plan.head + " → " + plan.base).bold()
            Text(plan.decision.headRefOid).font(.body.monospaced()).textSelection(.enabled)
            Text("Review · " + (plan.decision.reviewDecision ?? "No decision"))
            Text("Checks · " + (plan.decision.checks ?? "No reported checks") + " · " + plan.decision.mergeStateStatus)
            Text("Required approvals · \(plan.approvals)")
            Text("Required checks · " + (plan.requiredChecks.isEmpty ? "None listed" : plan.requiredChecks.joined(separator: ", ")))
            Text(plan.protected ? "Protected branch" : "No branch protection reported")
            Text("Rules · " + (plan.rules.isEmpty ? "No active rulesets reported" : plan.rules.joined(separator: ", ")))
            Picker("Merge method", selection: $change.method) {
                ForEach(plan.methods, id: \.self) { method in
                    Text(method == "merge" ? "Merge commit" : method == "squash" ? "Squash and merge" : "Rebase and merge").tag(method)
                }
            }
            if change.method != "rebase" {
                TextField("Commit title", text: $change.title)
                TextEditor(text: $change.body).frame(height: 100).border(.quaternary)
            }
            Text("GitHub will recheck this head commit. Your local branch will stay unchanged.")
        } else if !loading {
            Text("Cannot confirm a clean, permitted merge. Review requirements and queues on GitHub.")
        }
    }

    @ViewBuilder private var reviewFields: some View {
        Text("Reviewed head · " + (item?.head?.sha ?? "Unknown")).textSelection(.enabled)
        Picker("Decision", selection: $change.review) {
            Text("Comment").tag("COMMENT")
            if item?.creator != store.login {
                Text("Approve").tag("APPROVE")
                Text("Request changes").tag("REQUEST_CHANGES")
            }
        }.pickerStyle(.segmented)
    }

    @ViewBuilder private var content: some View {
        if action.editsMetadata || action.isMilestone { TextField("Title (required)", text: $change.title) }
        HStack {
            Picker("Description", selection: $preview) {
                Text("Markdown").tag(false)
                Text("Preview").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 185)
            Spacer()
            if !templates.isEmpty {
                Menu("Use Template") {
                    ForEach(templates.keys.sorted(), id: \.self) { key in
                        Button(key) { change.body += (change.body.isEmpty ? "" : "\n\n") + (templates[key] ?? "") }
                    }
                }.fixedSize()
            }
            if action == .issue, let url = GitHubID.website("https://github.com/" + change.repo + "/issues/new/choose") {
                Link("Issue forms on GitHub", destination: url)
            }
        }
        if preview {
            GitHubMarkdown(change.body).frame(minHeight: 150, alignment: .topLeading)
        } else {
            TextEditor(text: $change.body).font(.system(.body, design: .monospaced))
                .frame(height: 164).border(.quaternary).accessibilityLabel("Markdown text")
        }
    }

    @ViewBuilder private var metadata: some View {
        multi("Labels", labels, $change.labels)
        HStack {
            multi("Assignees", users, $change.assignees)
            Button("Assign to Me") { change.assignees.insert(store.login) }
                .disabled(!users.contains(store.login))
        }
        Picker("Milestone", selection: $change.milestone) {
            Text("None").tag(nil as Int?)
            ForEach(milestones) { Text($0.heading).tag($0.number) }
        }
    }

    private func multi(_ title: String, _ options: [String], _ selected: Binding<Set<String>>) -> some View {
        HStack {
            Menu(title) {
                ForEach(Set(options).union(selected.wrappedValue).sorted(), id: \.self) { value in
                    Toggle(value, isOn: Binding(get: { selected.wrappedValue.contains(value) }, set: {
                        if $0 { selected.wrappedValue.insert(value) } else { selected.wrappedValue.remove(value) }
                    }))
                }
            }.frame(width: 130)
            Text(selected.wrappedValue.isEmpty ? "None" : selected.wrappedValue.sorted().joined(separator: ", "))
        }
    }

    private func load() async {
        guard let api = store.api else { return }
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        error = ""
        labels = []
        users = []
        milestones = []
        templates = [:]
        let repo = change.repo
        let path = "/repos/" + repo
        if action == .merge, let item {
            do {
                let plan = try await api.mergePlan(repo, number: item.number ?? 0)
                guard plan.decision.headRefOid == item.head?.sha, plan.title == item.heading else { throw GitHubError.stale }
                change.plan = plan
                change.method = plan.methods.first ?? ""
                change.title = "\(plan.title) (#\(plan.number))"
            } catch { self.error = GitHubError.safe(error).rawValue }
        } else if action.editsMetadata || action == .request {
            async let people: [GHUser]? = try? api.pages(path + "/assignees")
            if action.editsMetadata {
                async let tags: [GHLabel]? = try? api.pages(path + "/labels")
                let values: [GHItem]? = try? await api.pages(path + "/milestones?state=all")
                let names = await tags
                guard !Task.isCancelled else { return }
                milestones = values ?? []
                labels = names?.map(\.name) ?? []
                if names == nil || values == nil { error = "Some metadata is unavailable. Check permissions." }
            }
            let available = await people
            guard !Task.isCancelled else { return }
            users = available?.map(\.login) ?? []
            if available == nil { error = "Could not load assignable users. Check permissions." }
            if action == .issue || action == .pull {
                if available != nil && !users.contains(store.login) && change.assignees.contains(store.login) {
                    change.assignees.remove(store.login)
                    error = "Your account is not assignable here."
                }
                loading = false
                let values = await api.templates(repo: repo, pull: action == .pull)
                if !Task.isCancelled { templates = values }
            }
        }
    }
}

struct GitHubPromptEditor: View {
    let store: GitHubStore
    @ViewState<GitHubPrompt> private var context: GitHubPrompt
    @ViewState<GitHubSettings> private var options: GitHubSettings
    private let initialSettings: GitHubSettings
    private let close: () -> Void
    @ViewState<String> private var text = ""
    @ViewState<String> private var warning = ""
    @ViewState<Bool> private var loading = true
    @ViewState<Bool> private var changed = false

    init(store: GitHubStore, context: GitHubPrompt, initialSettings: GitHubSettings? = nil, close: (() -> Void)? = nil) {
        self.store = store
        let settings = initialSettings ?? store.settings
        self.initialSettings = settings
        self.close = close ?? { store.prompt = nil }
        _context = ViewState(initialValue: context)
        _options = ViewState(initialValue: settings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Codex prompt").font(.title2.bold())
            Text("Review untrusted text for sensitive information before sharing. Nothing is sent automatically.")
            DisclosureGroup("Included items (\(context.items.count))") {
                ScrollView { ForEach(context.items, id: \.key) { Text("\($0.repo) \($0.badge) · \($0.heading)") } }.frame(maxHeight: 90)
            }
            HStack {
                Toggle("Comments", isOn: $options.comments)
                Toggle("Acceptance criteria", isOn: $options.criteria)
                if !context.log.isEmpty { Toggle("Filtered log (up to 32,000 characters)", isOn: $options.logs) }
            }.disabled(changed || loading)
            TextField("Custom instructions", text: $options.custom, axis: .vertical).disabled(changed || loading)
            if loading { ProgressView() }
            if !warning.isEmpty { Text(warning).foregroundStyle(.secondary) }
            TextEditor(text: Binding(get: { text }, set: { text = $0; changed = true }))
                .font(.system(.body, design: .monospaced)).border(.quaternary).disabled(loading)
            HStack {
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Reset") { changed = false; options = initialSettings; render() }.disabled(loading)
                Spacer()
                Button("Save as Markdown…") {
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "Implementation.md"
                    if panel.runModal() == .OK, let url = panel.url {
                        do { try GitHubPrompt.redact(text).write(to: url, atomically: true, encoding: .utf8) }
                        catch { warning = "Could not save the Markdown file." }
                    }
                }.disabled(loading)
                Button("Copy Prompt") {
                    if LookoutClipboard.copy(GitHubPrompt.redact(text)) { close() }
                }.themedProminentButton().disabled(loading)
            }
        }.buttonStyle(.borderless).foregroundStyle(.primary, .secondary).padding(20).frame(width: 690, height: 600)
        .onChange(of: options.logs) { render() }
        .onChange(of: options.criteria) { render() }
        .onChange(of: options.custom) { render() }
        .task(id: options.comments) { await loadPreview() }
    }

    private func loadPreview() async {
        loading = true
        warning = ""
        if let api = store.api {
            for item in context.items where item.number != nil && (options.comments || context.content == nil) {
                do {
                    if options.comments && item.comments != 0 && context.comments[item.key] == nil {
                        let comments: [GHComment] = try await api.pages("/repos/\(item.repo)/issues/\(item.number ?? 0)/comments")
                        guard !Task.isCancelled else { return }
                        context.comments[item.key] = comments.map { "@\($0.user?.login ?? "unknown")\n\($0.body ?? "")" }
                    }
                    // The individual prompt preserves its related issue links.
                    if context.content == nil && context.links[item.key] == nil {
                        let activity = try await api.issueActivity(item)
                        guard !Task.isCancelled else { return }
                        context.links[item.key] = activity.compactMap { $0.source?.issue?.html_url }
                            .compactMap(GitHubID.website).map(\.absoluteString)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    let failure = GitHubError.safe(error)
                    if failure == .authentication {
                        store.handle(failure, repo: item.repo)
                        close()
                        return
                    }
                    if context.content != nil && [.forbidden, .missing, .moved].contains(failure) {
                        // A comments permission failure can be narrower than access to the issue.
                        warning = "Some requested comments could not be loaded. " + failure.rawValue
                    } else {
                        warning = "Some comments or links could not be loaded."
                    }
                }
            }
        }
        guard !Task.isCancelled else { return }
        render()
        loading = false
    }

    private func render() { if !changed { text = context.render(settings: options) } }
}
