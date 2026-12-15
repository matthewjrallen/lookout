import SwiftUI
import LookoutCore

struct BranchConfirmation: View {
    let repository: Repository
    let windows: BranchWindows
    let initial: BranchRequest
    let close: () -> Void
    var issueSource: IssueBranchSource?
    @ViewState<BranchRequest> private var request = .init(.create)
    @ViewState<BranchSnapshot?> private var snapshot = nil
    @ViewState<BranchPlan?> private var plan = nil
    @ViewState<String?> private var problem = nil
    @ViewState<Bool> private var preparing = false

    @Environment(\.themePalette) private var palette

    private var destructive: Bool { [.deleteBranch, .drop].contains(request.action) }
    private var creates: Bool { [.createSwitch, .create].contains(request.action) }
    private var saves: Bool { request.saveFirst || request.action == .stash }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(issueSource == nil ? plan?.action.rawValue ?? initial.action.rawValue : "Create Branch from Issue",
                  systemImage: initial.action.symbol)
                .font(.title2.bold())
            if let snapshot {
                details(snapshot)
            } else if problem == nil {
                ProgressView("Checking repository…")
            }
            Spacer(minLength: 0)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(palette.git(.modified)).textSelection(.enabled)
            }
            Divider()
            controls
        }
        .padding(20)
        .task { await loadSnapshot() }
        .task(id: preparing) { await prepareReview() }
    }

    @ViewBuilder private func details(_ snapshot: BranchSnapshot) -> some View {
        let tree = plan?.tree ?? snapshot.tree
        let revision = tree.head.map { String($0.prefix(10)) } ?? "No commit"
        Text("\(repository.name)  ·  \(tree.branchLabel)  ·  \(revision)")
            .font(.headline).textSelection(.enabled)
        if let issueSource {
            Text("\(issueSource.issue.repository)#\(issueSource.issue.number) · \(issueSource.title)")
                .font(.subheadline).textSelection(.enabled)
            Text(repository.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let changes = "\(tree.staged) staged · \(tree.unstaged) unstaged · \(tree.untracked) untracked"
                Label(tree.isClean ? "Clean working tree and index" : changes,
                      systemImage: tree.isClean ? "checkmark.circle" : "pencil.line")
                Divider()
                if let plan {
                    summary(plan)
                } else {
                    inputs(snapshot)
                    if let warning = snapshot.warning {
                        Label(warning, systemImage: "exclamationmark.triangle")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 4)
        }
    }

    private var controls: some View {
        HStack {
            Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
            Button("Inspect Changes") { windows.inspect(repository) }
            Spacer()
            if preparing { ProgressView().controlSize(.small) }
            if let plan {
                Button("Back") {
                    self.plan = nil
                    problem = nil
                }
                Button(plan.action.rawValue, role: destructive ? .destructive : nil) {
                    if windows.queue.confirm(plan, issue: issueSource?.issue) {
                        close()
                        windows.activity()
                    } else {
                        problem = "The queue or preferences changed. Review again."
                    }
                }
                .themedProminentButton(destructive: destructive).disabled(windows.queue.isBusy)
            } else {
                Button("Review…") { preparing = true }
                    .keyboardShortcut(.defaultAction)
                    .disabled(snapshot == nil || snapshot?.warning != nil || preparing || windows.queue.isBusy
                              || (creates && (request.start.isEmpty || request.name.isEmpty)))
            }
        }
    }

    @MainActor
    private func loadSnapshot() async {
        do {
            let rules = windows.preferences.branches.rules(repository)
            let value = try await windows.queue.intelligence.snapshot(repository, rules: rules, includeMerged: false)
            var draft = initial
            if let issueSource {
                let name = windows.preferences.issueBranchNaming.name(number: issueSource.issue.number,
                    title: issueSource.title, labels: issueSource.labels)
                if let name, await windows.queue.intelligence.isValidName(name, in: repository.path) { draft.name = name }
                draft.start = issueSource.start(in: value, repository: repository) ?? ""
            }
            if initial.action == .publish {
                draft.name = value.tree.branch ?? ""
                draft.remote = value.remotes.count == 1 ? value.remotes[0] : ""
            }
            draft.saveFirst = draft.switches && !value.tree.isClean
            draft.includeUntracked = draft.saveFirst || windows.preferences.branches.includeUntracked
            draft.restoreIndex = windows.preferences.branches.restoreIndex
            if draft.saveFirst { draft.message = "\(value.tree.branchLabel) · \(Date().formatted())" }
            request = draft
            snapshot = value
            preparing = [.drop, .deleteBranch].contains(draft.action) || (draft.action == .switchBranch && !draft.saveFirst)
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    @MainActor
    private func prepareReview() async {
        guard preparing else { return }
        let draft = request
        defer { preparing = false }
        do {
            let rules = windows.preferences.branches.rules(repository)
            let approved = try await windows.queue.service.review(draft, in: repository, rules: rules)
            guard !Task.isCancelled, draft == request else { return }
            problem = nil
            plan = approved
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    @ViewBuilder private func inputs(_ data: BranchSnapshot) -> some View {
        Group {
            if creates {
                TextField("New branch name", text: $request.name)
                if let existing = data.branches.first(where: { $0.local && $0.name == request.name }) {
                    Text("This local branch already exists. Enter a new name or review switching to it.")
                        .foregroundStyle(.secondary)
                    Button("Switch to Existing…") { windows.show(.review(existing.switchRequest), repository); close() }
                        .disabled(existing.occupied)
                } else if issueSource == nil && windows.preferences.branches.suggestions {
                    HStack {
                        ForEach(["feature/", "fix/", "hotfix/", "release/", "refactor/", "docs/"], id: \.self) { prefix in
                            Button(prefix) { request.name = prefix }.buttonStyle(.link)
                        }
                    }
                }
                if issueSource != nil {
                    if request.start.isEmpty {
                        Text("The GitHub default branch is unavailable in this copy. Choose a starting ref or enter a commit.")
                            .foregroundStyle(.secondary)
                    } else if request.start.hasPrefix("refs/remotes/") {
                        Text("Starting from a remote-tracking branch. " + repository.trackingFreshness)
                            .foregroundStyle(.secondary)
                    } else if request.start.hasPrefix("refs/heads/") || request.start == "HEAD" {
                        Text("Starting from a local branch. Review its commit before continuing.").foregroundStyle(.secondary)
                    }
                }
                HStack {
                    TextField("Starting branch or commit hash", text: $request.start)
                    Menu("Start from") {
                        Button("HEAD") { request.start = "HEAD" }
                        ForEach(data.branches) { branch in Button(branch.label) { request.start = branch.id } }
                    }.fixedSize()
                }
                Toggle("Switch immediately", isOn: Binding(get: { request.switches }, set: {
                    request.action = $0 ? .createSwitch : .create
                    request.saveFirst = $0 && !data.tree.isClean
                }))
                Text("The new branch stays local.").foregroundStyle(.secondary)
            } else if request.action == .track {
                Text("Track " + request.start).textSelection(.enabled)
                Text(repository.trackingFreshness).foregroundStyle(.secondary)
                TextField("Proposed local name", text: $request.name)
                if let existing = data.branches.first(where: { $0.local && $0.name == request.name }) {
                    Text("Local branch exists. Upstream · " + (existing.upstream.isEmpty ? "None" : existing.upstream))
                    HStack {
                        Button("Switch to Existing…") { windows.show(.review(existing.switchRequest), repository); close() }
                            .disabled(existing.occupied)
                        Button("Use Alternative Name") { request.name += "-local" }
                    }
                }
            } else if request.action == .publish {
                Picker("Publish to", selection: $request.remote) {
                    Text("Choose a remote").tag("")
                    ForEach(data.remotes, id: \.self) { Text($0).tag($0) }
                }
                TextField("Remote branch name", text: $request.name)
                Text("Review checks the destination online. Only committed changes will be published.")
            } else if let stash = request.stash {
                stashLabel(stash, branch: data.tree.branch)
                if request.action == .apply {
                    Toggle("Restore staged state", isOn: $request.restoreIndex)
                    Text("Git may report conflicts. The stash will be kept.")
                }
            } else if request.action != .stash {
                Text("Target · " + request.name).textSelection(.enabled)
            }
            if saves {
                if request.saveFirst {
                    Label("You have uncommitted changes on this branch. Save them to a stash before switching branches.",
                          systemImage: "archivebox")
                }
                TextField("Optional stash message", text: $request.message)
                Toggle("Include untracked files", isOn: $request.includeUntracked)
                Text("Stashing saves the selected changes and removes them from the active working tree. Ignored files stay in place.")
            }
        }.disabled(preparing)
    }

    @ViewBuilder private func summary(_ plan: BranchPlan) -> some View {
        Group {
            if !request.name.isEmpty {
                Text((request.action == .publish ? "Remote branch · " : "Local branch · ") + request.name).font(.headline)
            }
            Text(plan.commit).font(.callout.monospaced())
            if request.action == .publish {
                Text(plan.target.remote + " · " + plan.target.destination)
                Text("Create this remote branch and set it as the upstream. The commit and its history will be shared.")
            }
            if request.action == .track {
                Text("Remote · \(plan.target.remote)   Upstream · \(plan.upstream ?? "Unknown")")
                Text(repository.trackingFreshness)
            }
            if let base = plan.integration {
                Label("The tip is an ancestor of \(base.label) at \(base.commit.shortHash).", systemImage: "checkmark.circle")
                Text("Upstream · " + (plan.upstream.flatMap { $0.isEmpty ? nil : $0 } ?? "None"))
                if !base.local { Text(repository.trackingFreshness) }
                Text("Only the local branch will be deleted. This cannot be undone in Lookout.")
            }
            if creates {
                Text("Start at " + request.start + (request.switches ? " and switch immediately." : " without switching."))
                if request.start.hasPrefix("refs/remotes/") { Text(repository.trackingFreshness) }
            }
            if saves {
                Label(request.message.isEmpty ? "Default Git stash message" : request.message, systemImage: "archivebox")
                Text(request.includeUntracked ? "Save and remove tracked and untracked changes." : "Save and remove tracked changes only.")
                ForEach(plan.files.filter { request.includeUntracked || $0.section != .untracked }) { file in
                    Text(file.section.rawValue + " · " + file.path.text).font(.callout.monospaced())
                }
                if request.saveFirst { Text("Switch only after verifying the saved stash and clean working tree. Restore separately.") }
            }
            if let stash = request.stash, let files = plan.stashFiles {
                stashLabel(stash, branch: plan.tree.branch)
                Text(files.summary)
                Text((files.staged + files.unstaged + files.untracked).joined(separator: "\n")).font(.caption.monospaced())
                if request.action == .drop {
                    Label("Deletes this shared stash for all worktrees. Saved work may no longer be recoverable.", systemImage: "exclamationmark.triangle")
                } else {
                    Text(request.restoreIndex ? "Restore the staged state and keep the stash." : "Apply without restoring the index and keep the stash.")
                }
            }
            Text("Keep other Git clients idle until this operation finishes.").font(.caption).foregroundStyle(.secondary)
        }.textSelection(.enabled)
    }

    @ViewBuilder private func stashLabel(_ stash: StashInfo, branch: String?) -> some View {
        Text(stash.message).font(.headline)
        Text("\(stash.reference) · \(stash.date.formatted()) · \(stash.origin ?? "Unknown branch")")
        if request.action == .apply, let origin = stash.origin, branch != origin {
            Label("Applying to a different branch may cause conflicts.", systemImage: "exclamationmark.triangle")
        }
    }
}
