import LookoutCore
import SwiftUI

struct CommitComposer: View {
    let repository: Repository
    let files: [InspectedFile]
    let inspector: RepositoryInspector
    let preferences: Preferences
    let operations: GitOperationQueue
    let disabled: Bool
    let copy: (String, String) -> Void
    let report: (String) -> Void
    let review: (CommitDraft, Bool) -> Void

    @Environment(GitHubStore.self) private var github: GitHubStore?
    @ViewState<Bool> private var showsConventional = false
    @ViewState<[InspectedCommit]> private var previous = []
    @ViewState<CommitDraft?> private var replacement: CommitDraft?
    @ViewState<Bool> private var clears = false
    @ViewState<Bool> private var showsIssues = false
    @ViewState<DiffStatistics?> private var statistics: DiffStatistics?

    private var staged: [InspectedFile] { files.filter { $0.section == .staged } }

    private struct StatisticsRequest: Equatable {
        let checkedAt: Date?
        let staged: [InspectedFile.ID]
    }

    var body: some View {
        if let branch = repository.tree?.branch {
            composer(branch)
        } else {
            Label("Check out a branch to compose a commit.", systemImage: "arrow.triangle.branch")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func composer(_ branch: String) -> some View {
        let draft = Binding<CommitDraft>(get: { preferences.commitDraft(for: repository, branch: branch) },
            set: { preferences.saveCommitDraft($0, for: repository, branch: branch) })
        let settings = preferences.commitSettings
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Commit Message").font(.headline)
                Text("\(staged.count) staged").font(.callout).foregroundStyle(.secondary)
                if let statistics {
                    Text("+\(statistics.additions) −\(statistics.deletions)").font(.caption.monospacedDigit())
                        .accessibilityLabel("\(statistics.additions) additions, \(statistics.deletions) deletions")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let github, let name = github.name(repository) {
                    githubActions(github, name: name, branch: branch)
                }
                templates(draft, branch: branch)
            }
            HStack {
                TextField("Summary", text: draft.summary)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Commit Summary")
                if settings.showsCharacterCount {
                    let count = draft.wrappedValue.summary.count
                    Text("\(count) characters")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(count > 50 ? Color.orange : Color.secondary)
                        .help("Aim for a summary of about 50 characters.")
                }
            }
            if let issue = preferences.issue(for: repository, branch: branch) {
                HStack {
                    LocalIssueLink(issue: issue).lineLimit(1)
                    Button("Insert Issue Reference") {
                        let current = draft.wrappedValue.details
                        draft.details.wrappedValue = current.isEmpty ? issue.reference : current + "\n\n" + issue.reference
                    }.disabled(disabled || draft.wrappedValue.details.contains(issue.reference))
                }.font(.caption)
            }
            TextEditor(text: draft.details)
                .font(.body)
                .border(.quaternary)
                .overlay(alignment: .topLeading) {
                    if draft.wrappedValue.details.isEmpty {
                        Text("Optional description").foregroundStyle(.secondary)
                            .padding(.leading, 6).padding(.top, 2).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Optional Commit Description")
            HStack {
                if let reason = repository.tree?.operationWarning { Text(reason).font(.caption).lineLimit(1).help(reason) }
                Spacer()
                Button("Commit…") { review(draft.wrappedValue, false) }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.return, modifiers: settings.prefersCommitAndPush ? [.command, .shift] : .command)
                Button("Commit & Push…") { review(draft.wrappedValue, true) }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.return, modifiers: settings.prefersCommitAndPush ? .command : [.command, .shift])
            }
            .disabled(disabled || staged.isEmpty || !draft.wrappedValue.isValid)
            .tint(.accentColor)
            .onSubmit {
                if !disabled, !staged.isEmpty, draft.wrappedValue.isValid {
                    review(draft.wrappedValue, settings.prefersCommitAndPush)
                }
            }
        }
        .padding(9)
        .task(id: repository.tree?.head) {
            let range = InspectionRange(.history, repository: repository)
            previous = Array((try? await inspector.commits(in: repository.path, range: range).commits.prefix(8)) ?? [])
        }
        .task(id: StatisticsRequest(checkedAt: repository.localCheckedAt, staged: staged.map(\.id))) {
            let result = staged.isEmpty ? nil : await operations.service.stagedStatistics(in: repository.path)
            if !Task.isCancelled { statistics = result }
        }
        .sheet(isPresented: $showsConventional) {
            ConventionalCommitTemplate(current: draft.wrappedValue) { value in
                showsConventional = false
                draft.wrappedValue = value
            }
        }
        .sheet(isPresented: $showsIssues) {
            if let github, let name = github.name(repository) {
                CommitIssuePicker(github: github, name: name) { number in
                    let reference = "Refs #\(number)"
                    draft.wrappedValue.details += (draft.wrappedValue.details.isEmpty ? "" : "\n\n") + reference
                    showsIssues = false
                }
            }
        }
        .alert("Replace Commit Draft?", isPresented: Binding(get: { replacement != nil }, set: {
            if !$0 { replacement = nil }
        })) {
            Button("Cancel", role: .cancel) { replacement = nil }
            Button("Replace") {
                if let replacement { draft.wrappedValue = replacement }
                self.replacement = nil
            }
        } message: { Text("The selected message will replace the current summary and description.") }
        .confirmationDialog("Clear the draft for \(branch)?", isPresented: $clears) {
            Button("Clear Draft", role: .destructive) {
                preferences.clearCommitDraft(for: repository, branch: branch)
            }
        }
        .id(branch)
    }

    private func templates(_ draft: Binding<CommitDraft>, branch: String) -> some View {
        Menu {
            if preferences.commitSettings.conventional {
                Button("Conventional Commits…") { showsConventional = true }
            }
            Button("Standard") {
                if draft.wrappedValue != CommitDraft() { replacement = CommitDraft() }
            }
            if !preferences.commitSettings.conventional {
                Button("Conventional Commits…") { showsConventional = true }
            }
            if preferences.commitSettings.usesRepositoryTemplate {
                Button("Load Repository Template") {
                    load(draft) { try await operations.service.commitTemplate(in: repository.path) }
                }
            }
            if !previous.isEmpty {
                Menu("Recent Commit Messages") {
                    ForEach(previous) { item in
                        Button(item.subject.isEmpty ? item.shortHash : item.subject) {
                            load(draft) {
                                CommitDraft(message: try await inspector.commit(item.id, in: repository.path).message)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Copy Draft") { copy(draft.wrappedValue.message, "Commit draft copied") }
                .disabled(draft.wrappedValue == CommitDraft())
            Button("Clear Draft…") { clears = true }.disabled(draft.wrappedValue == CommitDraft())
            Button("Restore Previous Draft") {
                if let value = preferences.previousCommitDraft(for: repository, branch: branch) {
                    if draft.wrappedValue == CommitDraft() { draft.wrappedValue = value }
                    else { replacement = value }
                }
            }.disabled(preferences.previousCommitDraft(for: repository, branch: branch) == nil)
        } label: {
            Label("Templates", systemImage: "doc.on.doc")
        }
        .fixedSize()
    }

    private func githubActions(_ github: GitHubStore, name: String, branch: String) -> some View {
        let pulls = github.feeds[name]?[.pulls]?.items ?? []
        let pull = pulls.first { $0.state == "open" && $0.head?.ref == branch && $0.head?.repo?.full_name == name }
        let run = github.feeds[name]?[.runs]?.items.first { $0.head_branch == branch }
        return Menu {
            Button(name) { github.open(name, .overview) }
            if let pull {
                Button("Open Pull Request #\(pull.number ?? 0)") { github.open(name, .pulls, item: pull) }
            } else if repository.upstreamLabel != nil, repository.remote.divergence != nil, github.user != nil {
                Button("Create Pull Request…") {
                    github.open(name, .pulls)
                    github.compose(.pull, repo: name, local: repository)
                }.disabled(!github.canWrite(name, .pulls))
            }
            if let run { Button("Workflow · " + (run.conclusion ?? run.status ?? "Pending")) { github.open(name, .runs, item: run) } }
            Button("Reference an Issue…") { showsIssues = true }
        } label: {
            Label(pull.map { "PR #\($0.number ?? 0)" } ?? "GitHub", systemImage: "point.3.connected.trianglepath.dotted")
        }.fixedSize()
    }

    private func load(_ draft: Binding<CommitDraft>, message: @escaping () async throws -> CommitDraft) {
        Task {
            do {
                let value = try await message()
                if draft.wrappedValue == CommitDraft() { draft.wrappedValue = value }
                else { replacement = value }
            } catch { report(error.localizedDescription) }
        }
    }
}

private struct ConventionalCommitTemplate: View {
    let current: CommitDraft
    let apply: (CommitDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState<String> private var type = "feat"
    @ViewState<String> private var scope = ""
    @ViewState<Bool> private var breaking = false
    @ViewState<String> private var subject = ""
    @ViewState<String> private var preview = ""

    private var suggestion: String {
        type + (scope.isEmpty ? "" : "(\(scope))") + (breaking ? "!" : "") + ": " + subject
    }

    var body: some View {
        Form {
            Picker("Type", selection: $type) {
                ForEach(["feat", "fix", "docs", "style", "refactor", "perf", "test", "build", "ci", "chore", "revert"],
                        id: \.self) { Text($0).tag($0) }
            }
            TextField("Optional Scope", text: $scope)
            Toggle("Breaking change", isOn: $breaking)
            TextField("Summary", text: $subject)
            TextField("Editable Preview", text: $preview)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Use Template") {
                    var value = current
                    value.summary = preview
                    apply(value)
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 440)
        .onAppear { subject = current.summary }
        .onChange(of: suggestion, initial: true) { preview = suggestion }
    }
}

private struct CommitIssuePicker: View {
    let github: GitHubStore
    let name: String
    let insert: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState<String> private var search = ""

    var body: some View {
        let issues = github.feeds[name]?[.issues]?.items.filter {
            $0.state == "open" && (search.isEmpty || ($0.title ?? "").localizedStandardContains(search) ||
                String($0.number ?? 0).contains(search))
        } ?? []
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search Open Issues", text: $search)
            if issues.isEmpty {
                ContentUnavailableView("No Matching Issues", systemImage: "list.bullet",
                    description: Text("Browse or refresh open issues in the GitHub Dashboard."))
            } else {
                List(issues, id: \.key) { issue in
                    if let number = issue.number {
                        Button("#\(number)  \(issue.title ?? "Untitled")") { insert(number) }
                            .contextMenu {
                                Button("Copy Issue Title") { LookoutClipboard.copy(issue.title ?? "") }
                                if let url = issue.html_url {
                                    Button("Copy Issue URL") { LookoutClipboard.copy(url) }
                                }
                            }
                    }
                }
            }
            HStack {
                Button("Browse GitHub Issues") { dismiss(); github.open(name, .issues) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .frame(width: 540, height: 390)
    }
}
