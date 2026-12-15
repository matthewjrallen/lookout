import AppKit
import LookoutCore
import SwiftUI

@MainActor
@Observable
final class GitOperationsWindow {
    enum Page: String, CaseIterable { case activity = "Activity", history = "History", github = "GitHub History" }
    weak var github: GitHubStore?
    var page = Page.activity
    private var window: NSWindow?

    @discardableResult
    func present(_ page: Page, operations: GitOperationQueue, preferences: Preferences,
                 monitor: Monitor, inspect: @escaping (Repository, GitAction?, GitOperationTarget?) -> Void) -> NSWindow {
        let window = window ?? makeWindow(operations: operations, preferences: preferences, monitor: monitor, inspect: inspect)
        self.page = page
        operations.pruneHistory()
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return window
    }

    private func makeWindow(operations: GitOperationQueue, preferences: Preferences, monitor: Monitor,
                            inspect: @escaping (Repository, GitAction?, GitOperationTarget?) -> Void) -> NSWindow {
        let view = GitOperationsView(window: self, operations: operations, preferences: preferences,
                                     monitor: monitor, inspect: inspect)
        let host = NSHostingController(rootView: ThemedScene(preferences: preferences) { view })
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.title = "Git Operations"
        window.setAccessibilityIdentifier("gitOperations")
        window.contentMinSize = NSSize(width: 540, height: 460)
        window.setContentSize(NSSize(width: 660, height: 570))
        window.center()
        self.window = window
        return window
    }

}

extension GitAction {
    func tint(in palette: ThemePalette) -> Color {
        switch self {
        case .fetch: .secondary
        case .pull: palette.git(.incoming)
        case .push, .publish: palette.git(.outgoing)
        default: .accentColor
        }
    }
}

struct GitRepositoryActions: View {
    @Environment(\.themePalette) private var palette
    let repository: Repository
    let isBusy: Bool
    var iconOnly = false
    let run: (GitAction, Repository) -> Void

    var body: some View {
        ForEach(GitAction.quick) { action in
            Button { run(action, repository) } label: {
                if iconOnly { Image(systemName: action.symbol).foregroundStyle(action.tint(in: palette)) }
                else { Label(action.rawValue, systemImage: action.symbol) }
            }
                .help(action.rawValue)
                .accessibilityLabel(action.rawValue + " " + repository.name)
                .disabled(isBusy || repository.isPaused || repository.isUnavailable ||
                          (action != .fetch && repository.remote.divergence?.isDiverged == true))
        }
    }
}

private struct GitOperationsView: View {
    @Bindable var window: GitOperationsWindow
    let operations: GitOperationQueue
    let preferences: Preferences
    let monitor: Monitor
    let inspect: (Repository, GitAction?, GitOperationTarget?) -> Void

    @Environment(\.themePalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            Picker("Git Operations", selection: $window.page) {
                ForEach(GitOperationsWindow.Page.allCases, id: \.self) { page in
                    if page != .github || window.github?.user != nil { Text(page.rawValue).tag(page) }
                }
            }
            .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 350)
            .padding(12)
            ThemeDivider()
            if window.page == .github, let github = window.github {
                GitHubHistory(store: github)
            } else if window.page == .history {
                GitHistoryView(operations: operations, inspect: inspectRecord)
            } else if let preview = operations.preview {
                GitPreviewView(preview: preview, operations: operations, preferences: preferences, inspect: inspect)
                    .id(preview.id)
            } else if let batch = operations.batch {
                GitBatchView(batch: batch, cancel: operations.cancelRemaining, inspect: inspectRecord)
            } else {
                ContentUnavailableView("No Recent Operation", systemImage: "arrow.left.arrow.right",
                    description: Text("Choose a Git action from Lookout or the Repository Inspector."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ThemeBackground(palette: palette, transparentNative: true) }
    }

    private func inspectRecord(_ record: GitOperationRecord) {
        guard let repository = monitor.repositories.first(where: { $0.path == record.path }) else { return }
        inspect(repository, nil, nil)
    }
}

private struct GitPreviewView: View {
    let preview: GitOperationPreview
    let operations: GitOperationQueue
    let preferences: Preferences
    let inspect: (Repository, GitAction?, GitOperationTarget?) -> Void

    @Environment(\.themePalette) private var palette
    @ViewState<Set<String>> private var selected = []
    @ViewState<Bool> private var confirmDefault = false
    @ViewState<Bool> private var outgoingReady = false

    private var eligible: [GitOperationCandidate] { preview.candidates.filter { $0.eligibility.target != nil } }
    private var skipped: [GitOperationCandidate] { preview.candidates.filter { $0.eligibility.target == nil } }
    private var selectedTargets: [GitOperationTarget] {
        eligible.filter { selected.contains($0.id) }.compactMap(\.eligibility.target)
    }
    private var commits: Int {
        selectedTargets.reduce(0) { $0 + (preview.action == .pull ? $1.divergence?.behind ?? 0 : $1.divergence?.ahead ?? 0) }
    }
    private var confirmLabel: String {
        if !preview.isBulk { return preview.action.rawValue }
        return "\(preview.action.rawValue) \(selected.count) \(selected.count == 1 ? "Repository" : "Repositories")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Label(preview.title, systemImage: preview.action.symbol)
                    .font(.title2.weight(.semibold)).foregroundStyle(preview.action == .fetch ? palette.primaryText : preview.action.tint(in: palette))
                    .accessibilityAddTraits(.isHeader)
                if preview.action == .pull {
                    Text("Pull fast-forwards the checked-out branch and updates its files only when the confirmed commits still match.")
                } else if preview.followsCommit {
                    Text("The local commit was created. Review all outgoing commits for the confirmed destination before pushing.")
                } else if preview.action == .push {
                    Text("Push sends existing commits. Staged, unstaged and untracked files stay local.")
                } else if preview.isBulk {
                    Text("Fetch updates remote-tracking refs for eligible repositories.")
                }
                if !preview.isPreparing, preview.isBulk {
                    Text("\(eligible.count) eligible · \(skipped.count) skipped · \(selected.count) selected · \(commits) \(preview.action == .pull ? "incoming" : "outgoing") \(commits == 1 ? "commit" : "commits")")
                        .font(.callout.weight(.medium))
                    if selectedTargets.contains(where: { target in
                        selectedTargets.contains(where: { target.path.hasPrefix($0.path + "/") })
                    }) {
                        Label("A parent and a nested repository are selected. A parent may need to be checked again after an operation changes the child’s Git pointer.",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
            }
            .padding(16)
            ThemeDivider()
            if preview.isPreparing {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Checking \(preview.requestedCount) \(preview.requestedCount == 1 ? "repository" : "repositories")…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let first = preview.candidates.first, case .chooseRemote(let names) = first.eligibility, !preview.isBulk {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Choose a remote for \(first.repository.name).").font(.headline)
                    ForEach(names, id: \.self) { name in Button(name) { operations.selectRemote(name) } }
                    Spacer()
                }
                .padding(16)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(eligible) { candidate in
                            if let target = candidate.eligibility.target { targetRow(candidate, target: target) }
                        }
                        ForEach(skipped) { candidate in
                            VStack(alignment: .leading, spacing: 4) {
                                Label(candidate.repository.name, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                                Text(candidate.eligibility.explanation ?? "Unavailable").font(.callout).foregroundStyle(.secondary)
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            ThemeDivider()
                        }
                    }.padding(.horizontal, 4)
                }
            }
            ThemeDivider()
            HStack {
                Button("Cancel", role: .cancel) { operations.dismissPreview() }.keyboardShortcut(.cancelAction)
                Spacer()
                if preview.action != .fetch, !preview.isPreparing, !eligible.isEmpty {
                    Button(confirmLabel, action: confirm)
                        .keyboardShortcut(.defaultAction).disabled(selected.isEmpty || (preview.followsCommit && !outgoingReady))
                }
            }
            .padding(12)
        }
        .onChange(of: eligible.map(\.id), initial: true) { selected = Set(eligible.map(\.id)) }
        .alert("Confirm Push to Default Branch", isPresented: $confirmDefault) {
            Button("Review", role: .cancel) {}
            Button(confirmLabel) { operations.confirm(selected: selected, acceptsDefaultBranch: true) }
        } message: {
            let destinations = selectedTargets.filter(\.warnsAboutDefaultBranch).compactMap(\.destinationBranch)
            Text("The selection includes \(Array(Set(destinations)).sorted().joined(separator: ", ")), a default or commonly used default branch. Confirm the destinations before sending commits.")
        }
    }

    private func confirm() {
        if preview.action == .push, preferences.gitOperations.confirmsDefaultBranch,
           selectedTargets.contains(where: \.warnsAboutDefaultBranch) {
            confirmDefault = true
        } else {
            operations.confirm(selected: selected)
        }
    }

    private func targetRow(_ candidate: GitOperationCandidate, target: GitOperationTarget) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if preview.isBulk {
                Toggle("Include \(candidate.repository.name)", isOn: Binding(
                    get: { selected.contains(candidate.id) },
                    set: { if $0 { selected.insert(candidate.id) } else { selected.remove(candidate.id) } }
                )).toggleStyle(.checkbox).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(candidate.repository.name).font(.headline)
                Text("\(target.branch ?? "Detached HEAD") → \(target.remote)/\(target.destinationBranch ?? "—")")
                    .font(.callout).textSelection(.enabled)
                if preview.action == .push { Text(target.destination).font(.callout).textSelection(.enabled) }
                let count = preview.action == .pull ? target.divergence?.behind : target.divergence?.ahead
                let direction = preview.action == .pull ? "incoming" : "outgoing"
                Text("\(count ?? 0) \(direction) \(count == 1 ? "commit" : "commits") · \(target.freshness)")
                    .font(.caption).foregroundStyle(.secondary)
                if target.hasLocalChanges {
                    Label("Uncommitted changes will stay local.", systemImage: "doc.badge.ellipsis")
                        .font(.caption).foregroundStyle(.orange)
                }
                if preview.followsCommit {
                    OutgoingCommitReview(repository: candidate.repository, target: target, inspector: operations.inspector,
                                         ready: $outgoingReady)
                }
                if target.warnsAboutDefaultBranch {
                    Label("Default or commonly used default branch", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            Button("Review Commits") { inspect(candidate.repository, preview.action, target) }
                .accessibilityLabel("Review commits in \(candidate.repository.name)")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { ThemeDivider() }
    }
}

private struct GitBatchView: View {
    let batch: GitOperationBatch
    let cancel: () -> Void
    let inspect: (GitOperationRecord) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Label(batch.isRunning ? batch.title : "\(batch.title) Results", systemImage: batch.action.symbol)
                    .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if batch.isRunning {
                    ProgressView(value: Double(batch.finishedCount), total: Double(max(1, batch.entries.count)))
                        .accessibilityLabel("Repositories completed")
                    Text("\(batch.count(.queued)) queued · \(batch.count(.running)) running · \(batch.finishedCount) completed")
                    let running = batch.entries.filter { $0.state == .running }.map(\.name)
                    if !running.isEmpty {
                        Text(running.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                if batch.isBulk { Text("\(batch.selectedCount) selected") }
                Text("\(batch.count(.succeeded)) succeeded · \(batch.count(.partial)) partial · \(batch.count(.failed)) failed · \(batch.count(.skipped)) skipped · \(batch.count(.cancelled)) cancelled · \(batch.count(.uncertain)) uncertain")
                    .font(.callout).foregroundStyle(.secondary)
                if batch.cancellationRequested, batch.isRunning {
                    Text("Cancellation requested. Active operations will finish and refresh their status.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.padding(16)
            ThemeDivider()
            GitRecordList(entries: batch.entries, inspect: inspect)
            if batch.isRunning {
                ThemeDivider()
                HStack {
                    Spacer()
                    Button("Cancel Queued Repositories", action: cancel)
                        .disabled(batch.count(.queued) == 0 || batch.cancellationRequested)
                }.padding(12)
            }
        }
    }
}

private struct GitHistoryView: View {
    let operations: GitOperationQueue
    let inspect: (GitOperationRecord) -> Void
    @ViewState<String> private var repository = ""
    @ViewState<GitAction?> private var action: GitAction?
    @ViewState<GitOperationState?> private var result: GitOperationState?
    @ViewState<Bool> private var clearing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Find a repository", text: $repository).textFieldStyle(.roundedBorder)
                Picker("Operation", selection: $action) {
                    Text("All Operations").tag(nil as GitAction?)
                    ForEach(GitAction.allCases) { Text($0.rawValue).tag(Optional($0)) }
                }.labelsHidden()
                Picker("Result", selection: $result) {
                    Text("All Results").tag(nil as GitOperationState?)
                    ForEach(GitOperationState.allCases.filter(\.isFinished)) { Text($0.rawValue).tag(Optional($0)) }
                }.labelsHidden()
                Button("Clear History…") { clearing = true }.disabled(operations.history.isEmpty)
            }.padding(12)
            ThemeDivider()
            let matches = operations.history(repository: repository, action: action, state: result)
            if matches.isEmpty {
                ContentUnavailableView("No Matching Operations", systemImage: "clock")
            } else {
                GitRecordList(entries: matches, inspect: inspect)
            }
        }
        .alert("Clear Git Operation History?", isPresented: $clearing) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive, action: operations.clearHistory)
        }
    }
}

private struct GitRecordList: View {
    @Environment(\.themePalette) private var palette
    let entries: [GitOperationRecord]
    let inspect: (GitOperationRecord) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.name).font(.headline)
                            Text([entry.action.rawValue + (entry.isBulk ? " All" : ""), entry.branch,
                                  entry.destinationBranch, entry.destination].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            if let count = entry.affectedFileCount {
                                Text("\(count) affected \(count == 1 ? "file" : "files")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if let hash = entry.objectID {
                                Text(hash).font(.caption.monospaced()).textSelection(.enabled)
                            }
                            Text(entry.message).font(.callout)
                            if let after = entry.after {
                                Text("Updated status · \(after.behind) incoming · \(after.ahead) outgoing")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if let completed = entry.completedAt {
                                Text(completed, format: .dateTime.month().day().hour().minute().second())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if entry.state == .running {
                            ProgressView().controlSize(.small).accessibilityLabel("Running Git")
                        } else {
                            Label(entry.state.rawValue, systemImage: symbol(for: entry.state))
                                .font(.caption).foregroundStyle(colour(for: entry.state))
                        }
                        if entry.state.isFinished {
                            Menu {
                                Button("Inspect Repository") { inspect(entry) }
                                Button("Copy Result") { LookoutClipboard.copy(resultText(entry)) }
                                Button("Copy Sanitised Diagnostics") { LookoutClipboard.copy(diagnostics(entry)) }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel("Actions for \(entry.name)")
                        }
                    }
                    .padding(12)
                    ThemeDivider()
                }
            }.padding(.horizontal, 4)
        }
    }

    private func symbol(for state: GitOperationState) -> String {
        switch state {
        case .succeeded: "checkmark.circle"
        case .skipped, .partial, .uncertain: "exclamationmark.circle"
        case .failed: "xmark.circle"
        case .cancelled: "stop.circle"
        case .queued, .running: "clock"
        }
    }

    private func colour(for state: GitOperationState) -> Color {
        switch state {
        case .succeeded: palette.git(.clean)
        case .failed: palette.git(.conflict)
        case .skipped, .partial, .uncertain: palette.git(.modified)
        default: .secondary
        }
    }

    private func resultText(_ entry: GitOperationRecord) -> String {
        "\(entry.action.rawValue) · \(entry.name) · \(entry.state.rawValue)\n\(entry.message)"
    }

    private func diagnostics(_ entry: GitOperationRecord) -> String {
        [resultText(entry), entry.branch.map { "Branch \($0)" }, entry.destination.map { "Destination \($0)" },
         entry.destinationBranch.map { "Destination branch \($0)" },
         entry.startedAt.map { "Started \($0.formatted(.iso8601))" },
         entry.completedAt.map { "Completed \($0.formatted(.iso8601))" },
         entry.duration.map { "Duration \($0.formatted(.number.precision(.fractionLength(2)))) seconds" },
         entry.before.map { "Before \($0.behind) incoming, \($0.ahead) outgoing" },
         entry.after.map { "After \($0.behind) incoming, \($0.ahead) outgoing" },
         entry.isBulk ? "Bulk operation \(entry.batchID.uuidString)" : nil].compactMap { $0 }.joined(separator: "\n")
    }
}


private struct OutgoingCommitReview: View {
    let repository: Repository
    let target: GitOperationTarget
    let inspector: RepositoryInspector
    @Binding var ready: Bool

    @ViewState<[InspectedCommit]> private var commits = []
    @ViewState<Bool> private var more = false
    @ViewState<Bool> private var loading = false
    @ViewState<String?> private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(commits) { commit in
                Text(commit.shortHash + "  " + commit.subject)
                    .font(.caption).textSelection(.enabled)
            }
            if loading { ProgressView().controlSize(.small) }
            if more {
                Button("Load More Commits") { Task { await load() } }.disabled(loading)
                Text("Show the remaining commits before confirming the push.").font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
        }
        .task { if commits.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let page = try await inspector.commits(in: repository.path, range: InspectionRange(.outgoing, target: target),
                                                   offset: commits.count)
            guard !Task.isCancelled else { return }
            commits += page.commits
            more = page.hasMore
            ready = !more && commits.count == target.divergence?.ahead
            if !more && !ready { error = "The available commits differ from the confirmed outgoing range." }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
