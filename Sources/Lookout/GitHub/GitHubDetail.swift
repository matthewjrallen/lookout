import SwiftUI
import LookoutCore

struct GitHubDetail: View {
    @Environment(\.themePalette) private var palette: ThemePalette
    let store: GitHubStore
    let item: GHItem
    @ViewState<String> private var tab = "Conversation"
    @ViewState<[GHComment]> private var comments = []
    @ViewState<[GHComment]> private var activity = []
    @ViewState<[GHComment]> private var reviews = []
    @ViewState<[GHComment]> private var inline = []
    @ViewState<[GHFile]> private var files = []
    @ViewState<[GHCommit]> private var commits = []
    @ViewState<[GHCheck]> private var checks = []
    @ViewState<[GHJob]> private var jobs = []
    @ViewState<[GHItem]> private var associated = []
    @ViewState<Set<String>> private var selection = []
    @ViewState<String> private var problem = ""
    @ViewState<Bool> private var loading = false
    @ViewState<String> private var log = ""
    @ViewState<String> private var search = ""
    @ViewState<String> private var logError = ""
    private var writable: Bool { store.canWrite(item.repo, item.section) }
    private var root: String { "/repos/" + item.repo }
    private var number: Int { item.number ?? 0 }
    private var issue: String { root + "/issues/\(number)" }
    private var pull: String { root + "/pulls/\(number)" }
    private var relevantLog: String {
        if search.isEmpty { return log }
        return log.components(separatedBy: .newlines).filter { $0.localizedStandardContains(search) }.joined(separator: "\n")
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 13) {
                header
                if item.section == .pulls {
                    pullSummary
                    Picker("Pull request details", selection: $tab) {
                        ForEach(["Conversation", "Reviews", "Commits", "Files", "Checks"], id: \.self) { Text($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
                if loading { ProgressView().controlSize(.small) }
                if !problem.isEmpty { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
                switch item.section {
                case .pulls, .issues: discussion
                case .runs: workflow
                case .milestones: milestone
                case .releases: release
                case .overview: EmptyView()
                }
            }.padding(20)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: tab + String(store.revision)) { await load() }
    }

    private var statusColour: Color {
        switch item.phase {
        case "Open", "Successful", "Stable": palette.git(.clean)
        case "Failed", "Timed out": palette.git(.conflict)
        default: palette.secondaryAccent
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(store.displayLabel(for: item.repo) + " " + item.badge).font(.subheadline.bold())
                Spacer()
                Text(item.phase).bold().padding(.horizontal, 10).padding(.vertical, 4)
                    .foregroundStyle(statusColour).background(statusColour.opacity(0.12), in: Capsule())
            }
            Text(item.heading).font(.title2.bold()).textSelection(.enabled)
            if item.section != .milestones {
                Text("@" + item.creator + " · " + item.date).foregroundStyle(.secondary).font(.caption)
            }
            if item.section == .issues || item.section == .pulls {
                Text("Created " + (item.created_at ?? "—") + " · Updated " + (item.updated_at ?? "—")).font(.caption)
                Text("Assignees · " + (item.people.isEmpty ? "None" : item.people.joined(separator: ", ")))
                Text("Labels · " + (item.tags.isEmpty ? "None" : item.tags.joined(separator: ", ")))
                Text("Milestone · " + (item.milestone?.title ?? "None"))
            }
            HStack {
                if let url = GitHubID.website(item.address) {
                    Link(destination: url) {
                        Label("Open on GitHub", systemImage: "arrow.up.right").underline()
                    }
                }
                Spacer()
                Menu("Copy", systemImage: "document.on.document") {
                    Button("URL") { LookoutClipboard.copy(item.address) }
                    Button("Number") { LookoutClipboard.copy(item.badge) }
                    Button("Title") { LookoutClipboard.copy(item.heading) }
                    Button("Description") { LookoutClipboard.copy(item.text) }
                    Button("Complete Context") {
                        LookoutClipboard.copy(GitHubPrompt.redact(([item.repo, item.badge, item.heading, item.address,
                            item.creator, item.text, item.tags.joined(separator: ", "), item.people.joined(separator: ", "),
                            item.milestone?.title ?? ""] + comments.compactMap(\.body)).joined(separator: "\n\n")))
                    }
                    if [.issues, .pulls].contains(item.section) {
                        Button("Copy Codex Prompt…") { store.prompt = GitHubPrompt(items: [item]) }
                    }
                }.menuStyle(.borderedButton).fixedSize()
                if [.issues, .pulls, .milestones].contains(item.section) {
                    Menu("Manage") { actions }.fixedSize().disabled(!writable)
                }
            }
            if item.section == .issues, let number = item.number {
                issueBranches(number)
            }
            ThemeDivider()
        }
    }

    private func issueBranches(_ number: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button("Create Branch from Issue…", systemImage: "arrow.triangle.branch") { store.issueBranchItem = item }
            ForEach(IssueBranchSource.matches(item.repo, in: store.monitor.repositories), id: \.notificationID) { repository in
                let associations = store.preferences.branchIssues[repository.notificationID] ?? [:]
                ForEach(associations.keys.sorted().filter {
                    associations[$0]?.repository == item.repo && associations[$0]?.number == number
                }, id: \.self) { branch in
                    Button("\(branch) · \(repository.name)", systemImage: "link") {
                        store.branchAction?(.branches, repository)
                    }.help("Local issue association in " + repository.path)
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if item.section == .milestones {
            action(.editMilestone)
            action(item.state == "open" ? .closeMilestone : .reopenMilestone)
        } else {
            action(.comment)
            if item.section == .issues {
                action(.edit)
                action(item.state == "open" ? .close : .reopen)
            } else if item.state == "open" {
                action(.request)
                action(.review)
                action(.merge)
            }
        }
    }

    private func action(_ kind: GHAction) -> some View {
        Button(kind.rawValue + "…") { store.compose(kind, repo: item.repo, item: item) }
    }

    private var matchingRuns: [GHItem] {
        guard let head = item.head, let repo = head.repo?.full_name.lowercased() else { return [] }
        let runs = store.feeds[item.repo]?[.runs]?.items ?? []
        return runs.filter { $0.isRun(for: repo, branch: head.ref, sha: head.sha) }
    }

    private var pullSummary: some View {
        VStack(alignment: .leading, spacing: 5) {
            let source = item.head?.repo?.full_name ?? "Deleted fork"
            let draft = item.draft == true ? "Draft · " : ""
            Text("\(source):\(item.head?.ref ?? "—") → \(item.base?.ref ?? "—")").bold()
            Text("\(draft)\(item.review) · Checks \(item.checks.lowercased())")
            if let run = matchingRuns.first { runButton(run) }
            mergeSummary
            if let head = item.head, let repo = head.repo?.full_name.lowercased(),
               let local = store.repositories.first(where: { $0.githubRemotes.values.contains(repo) }) {
                Button("Find Local Branch…") {
                    Task { await findBranch(local, repo: repo, head: head) }
                }
            }
        }
    }

    private func runButton(_ run: GHItem) -> some View {
        Button(run.heading + " · " + run.phase) { store.open(item.repo, .runs, item: run) }
    }

    @ViewBuilder private var mergeSummary: some View {
        if let requirements = item.decision?.baseRef?.branchProtectionRule {
            Text("Required approvals · \(requirements.requiredApprovingReviewCount ?? 0)")
            let required = requirements.requiredStatusCheckContexts ?? []
            Text("Required checks · " + required.joined(separator: ", "))
        }
        if item.decision?.mergeQueue != nil { Text("Merge queue required. Open on GitHub.") }
        let count = item.decision?.changedFiles ?? item.changed_files
        let changed = count.map { String($0) } ?? "Unknown"
        Text("Merge · \(item.decision?.mergeStateStatus ?? "Unknown") · Files \(changed)")
    }

    private func findBranch(_ local: Repository, repo: String, head: GHRef) async {
        do {
            let data = try await BranchIntelligence(git: GitClient()).snapshot(local,
                rules: store.preferences.branches.rules(local), includeMerged: false)
            let names = local.githubRemotes.filter { $0.value == repo }.keys
            let refs = names.map { "refs/remotes/" + $0 + "/" + head.ref }
            guard let branch = data.branches.first(where: { $0.local && refs.contains($0.upstream) }) ??
                data.branches.first(where: { refs.contains($0.id) && $0.commit.id == head.sha }) else {
                problem = "No matching tracking branch. Open on GitHub or use Terminal."
                return
            }
            if branch == data.current { problem = "Already on \(branch.name)." }
            else { store.branchAction?(.review(branch.switchRequest), local) }
        } catch { problem = "Cannot resolve the local branch. Open on GitHub." }
    }

    @ViewBuilder private var discussion: some View {
        switch tab {
        case "Reviews":
            thread(reviews)
            thread(inline)
            Text("Open on GitHub to reply inline or manage threads.").foregroundStyle(.secondary)
        case "Commits": commitList
        case "Files": fileList
        case "Checks": checkList
        default: conversation
        }
    }

    @ViewBuilder private var commitList: some View {
        ForEach(commits, id: \.sha) { commit in
            Text(commit.sha).font(.caption.monospaced()).textSelection(.enabled)
            Text(commit.commit.message).textSelection(.enabled)
            ThemeDivider()
        }
        if commits.count >= 250 { Text("GitHub limits this view to 250 commits. Open on GitHub for more.") }
    }

    @ViewBuilder private var fileList: some View {
        Text("Remote pull request changes").font(.headline)
        Text("Patches may be incomplete for large or binary files. GitHub returns at most 3,000 files.")
            .font(.caption).foregroundStyle(.secondary)
        ForEach(files, id: \.filename) { file in
            DisclosureGroup(file.status + " · " + file.filename) {
                if let patch = file.patch {
                    UnifiedDiffText(diff: InspectionDiff(Data(patch.utf8)), options: store.preferences.diffOptions)
                        .frame(height: 320)
                } else { Text("Patch unavailable. Open on GitHub.") }
            }
        }
    }

    @ViewBuilder private var checkList: some View {
        Text("Combined status · " + item.checks).font(.headline)
        ForEach(matchingRuns) { run in runButton(run) }
        ForEach(Array(checks.enumerated()), id: \.offset) { _, check in
            Text(check.name + " · " + (check.conclusion ?? check.status))
        }
        Text("Check branch-specific requirements and review threads on GitHub.")
    }

    @ViewBuilder private var conversation: some View {
        GitHubMarkdown(item.text)
        Text("Conversation · \(comments.count)").font(.headline)
        thread(comments, editable: true)
        ForEach(activity) { entry in
            if let linked = entry.source?.issue, let url = GitHubID.website(linked.html_url) {
                Link(linked.badge + " " + linked.heading, destination: url)
            } else {
                let actor = entry.user?.login ?? "GitHub"
                Text([actor, entry.event ?? "", entry.updated_at ?? ""].joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func thread(_ values: [GHComment], editable: Bool = false) -> some View {
        ForEach(values) { comment in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text([comment.user?.login, comment.state, comment.path, comment.updated_at].compactMap { $0 }.joined(separator: " · ")).bold()
                    Spacer()
                    if editable && comment.user?.login == store.login {
                        Button("Edit…") { store.compose(.revise, repo: item.repo, item: item, comment: comment) }
                            .disabled(!writable)
                    }
                }
                GitHubMarkdown(comment.body ?? "")
            }.padding(12).background(palette.card, in: .rect(cornerRadius: 9))
        }
    }

    private var milestone: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressView(value: item.progress)
            Text("\(Int(item.progress * 100))% complete · \(item.open_issues ?? 0) open · \(item.closed_issues ?? 0) closed")
            Text("Due · " + (item.due_on ?? "No date"))
            GitHubMarkdown(item.text)
            HStack {
                Button("Select Open Issues") {
                    selection = Set(associated.filter { $0.section == .issues && $0.state == "open" }.map(\.key))
                }
                Button("Codex Prompt (\(selection.count))…") {
                    store.prompt = GitHubPrompt(items: associated.filter { selection.contains($0.key) })
                }.disabled(selection.isEmpty)
            }
            ForEach(associated, id: \.key) { linked in
                HStack {
                    if linked.section == .issues && linked.state == "open" {
                        Toggle("Include issue", isOn: Binding(get: { selection.contains(linked.key) }, set: {
                            if $0 { selection.insert(linked.key) } else { selection.remove(linked.key) }
                        })).labelsHidden()
                    }
                    Button(linked.badge + " " + linked.heading + " · " + linked.phase) {
                        let complete = store.feeds[item.repo]?[linked.section]?.items.first { $0.number == linked.number }
                        store.open(item.repo, linked.section, item: complete ?? linked)
                    }.buttonStyle(.link)
                }
            }
        }
    }

    private func duration(_ start: String?, _ end: String?) -> String {
        guard let a = start?.ghDate, let b = end?.ghDate else { return "—" }
        return Duration.seconds(b.timeIntervalSince(a)).formatted()
    }

    @ViewBuilder private var workflow: some View {
        let identity: [String] = [item.head_branch ?? "", item.event ?? "", item.head_sha ?? ""]
        Text(identity.joined(separator: " · "))
            .textSelection(.enabled)
        Text("Started " + (item.run_started_at ?? "—"))
        if !item.active {
            let finish = jobs.compactMap(\.completed_at).max() ?? item.updated_at
            Text("Last job finished " + (finish ?? "—") + " · " + duration(item.run_started_at, finish))
        }
        jobList
        jobLog
        Button("Create Troubleshooting Prompt…") {
            store.prompt = GitHubPrompt(items: [item], jobs: jobs.filter { $0.conclusion == "failure" }.map(\.failure),
                                        log: String(relevantLog.prefix(32000)))
        }
    }

    @ViewBuilder private var jobList: some View {
        ForEach(jobs) { job in
            VStack(alignment: .leading, spacing: 6) {
                let elapsed = duration(job.started_at, job.completed_at)
                Text("\(job.name) · \(job.conclusion ?? job.status) · \(elapsed)").bold()
                ForEach(Array((job.steps ?? []).enumerated()), id: \.offset) { _, step in
                    Label(step.name + " · " + (step.conclusion ?? step.status),
                          systemImage: step.conclusion == "failure" ? "xmark.circle" : "circle")
                }
                Button("Load Job Log") { store.selectedJob = job.id }.accessibilityIdentifier("load-job-log")
            }
        }
    }

    @ViewBuilder private var jobLog: some View {
        if let jobID = store.selectedJob, jobs.contains(where: { $0.id == jobID }) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Search job log", text: $search)
                if !logError.isEmpty { Text(logError) }
                else if log.isEmpty { ProgressView() }
                else {
                    ScrollView([.horizontal, .vertical]) {
                        Text(verbatim: relevantLog).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }.frame(maxWidth: .infinity, minHeight: 200, maxHeight: 300).background(palette.input)
                    Button("Copy Filtered Output") { LookoutClipboard.copy(relevantLog) }
                }
            }.task(id: jobID) {
                log = ""
                logError = ""
                do {
                    if let api = store.api {
                        let value = try await api.jobLog(item.repo, job: jobID)
                        if !Task.isCancelled { log = value.isEmpty ? "Empty log" : value }
                    }
                } catch { if !Task.isCancelled { logError = GitHubError.log.rawValue } }
            }
        }
    }

    @ViewBuilder private var release: some View {
        Text(item.tag_name ?? "").font(.headline)
        GitHubMarkdown(item.text)
        ForEach(item.assets ?? []) { asset in
            if let url = GitHubID.website(asset.browser_download_url) {
                HStack {
                    Link(asset.name, destination: url)
                    Spacer()
                    Button("Copy Asset URL") { LookoutClipboard.copy(url.absoluteString) }
                }
                Text("\(ByteCountFormatter.string(fromByteCount: asset.size, countStyle: .file)) · \(asset.download_count) downloads")
            }
        }
    }

    private func load() async {
        guard let api = store.api else { return }
        loading = true
        problem = ""
        defer { if !Task.isCancelled { loading = false } }
        do {
            switch item.section {
            case .issues, .pulls:
                switch tab {
                case "Commits": commits = try await api.pages(pull + "/commits")
                case "Files": files = try await api.pages(pull + "/files")
                case "Reviews":
                    reviews = try await api.pages(pull + "/reviews")
                    inline = try await api.pages(pull + "/comments")
                case "Checks":
                    if let sha = item.head?.sha { checks = try await api.pages(root + "/commits/" + GitHubID.escape(sha) + "/check-runs", field: "check_runs") }
                default:
                    comments = try await api.pages(issue + "/comments")
                    activity = try await api.issueActivity(item)
                }
            case .runs: jobs = try await api.pages(root + "/actions/runs/\(item.id)/jobs", field: "jobs")
            case .milestones:
                let values: [GHItem] = try await api.pages(root + "/issues?state=all&milestone=\(number)")
                associated = values.map { value in
                    var copy = value
                    copy.repo = item.repo
                    copy.section = value.pull_request == nil ? .issues : .pulls
                    return copy
                }
            default: break
            }
        } catch {
            if !Task.isCancelled {
                problem = GitHubError.safe(error).rawValue
                if [.authentication, .offline, .limited].contains(GitHubError.safe(error)) && store.api === api {
                    store.handle(error, repo: item.repo)
                }
            }
        }
    }
}
