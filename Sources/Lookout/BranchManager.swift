import SwiftUI
import LookoutCore

struct BranchManager: View {
    let initial: Repository
    let windows: BranchWindows
    var embedded = false
    @ViewState<BranchSnapshot?> private var snapshot = nil
    @ViewState<String?> private var error = nil
    @ViewState<String?> private var selection = nil
    @ViewState<String> private var query = ""
    @ViewState<Filter> private var filter = .all
    @ViewState<Bool> private var settings = false
    @Environment(\.themePalette) private var palette

    private enum Filter: String, CaseIterable {
        case all = "All Branches", local = "Local", remote = "Remote", unpublished = "Unpublished"
        case missing = "Missing Upstream", merged = "Merged", stale = "Potentially Stale"
    }
    private var repository: Repository { windows.current(initial) }
    private var preferences: BranchPreferences { windows.preferences.branches }
    private var rules: BranchRules { preferences.rules(repository) }
    private var days: Int { rules.days > 0 ? rules.days : preferences.staleDays }
    private var blocked: Bool { windows.queue.isBusy || snapshot?.warning != nil || repository.isUnavailable }
    private var visible: [BranchInfo] {
        (snapshot?.branches ?? []).filter { branch in
            guard query.isEmpty || branch.name.localizedStandardContains(query) || branch.upstream.localizedStandardContains(query)
                    || branch.commit.subject.localizedStandardContains(query) else { return false }
            switch filter {
            case .all: return true
            case .local: return branch.local
            case .remote: return !branch.local
            case .missing: return branch.missing
            case .unpublished: return branch.unpublished
            case .merged: return snapshot?.merged.contains(branch.id) == true
            case .stale: return branch.stale(days: days)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search branches and commits", text: $query).textFieldStyle(.roundedBorder)
                Picker("Filter", selection: $filter) {
                    ForEach(Filter.allCases.filter { $0 != .stale || preferences.showStale }, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().frame(width: 155)
                Button("New Branch…", systemImage: "plus") { windows.show(.review(.init(.createSwitch)), repository) }.disabled(blocked)
                Button(stashTitle, systemImage: "archivebox") { windows.show(.stashes, repository) }
                Button("Branch preferences", systemImage: "slider.horizontal.3") { settings = true }
                    .labelStyle(.iconOnly).help("Comparison, protection and age")
                    .popover(isPresented: $settings) { branchSettings }
            }.padding(12)
            ThemeDivider()
            if repository.isUnavailable {
                InspectorProblem(title: "Repository Unavailable", message: "Check the monitored folder.")
            } else if let data = snapshot, data.tree.head == repository.tree?.head, data.tree.branch == repository.tree?.branch {
                HSplitView {
                    List(selection: $selection) {
                        ForEach(visible) { branch in
                            row(branch, data: data).tag(branch.id)
                                .contextMenu { actions(branch, data: data) }
                        }
                    }.frame(minWidth: 240, idealWidth: 335, maxWidth: 440)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(repository.branchTitle).font(.title2.bold())
                            Text("Upstream · " + (repository.upstreamLabel ?? "None"))
                            if let divergence = repository.remote.divergence {
                                Text("\(divergence.ahead) outgoing · \(divergence.behind) incoming · \(repository.inspectorFreshness)")
                                    .foregroundStyle(.secondary)
                            } else if let issue = repository.remote.issue { Text(issue.label).foregroundStyle(.secondary) }
                            if let warning = data.warning { Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                            if let head = data.tree.head {
                                ComparisonView(tip: head, name: data.tree.branchLabel, base: data.comparison, windows: windows, repository: repository)
                            }
                            if data.tree.branch == nil, let hash = data.tree.head {
                                Button("Inspect Detached Commit") {
                                    var detached = repository
                                    detached.tree = data.tree
                                    Task {
                                        do {
                                            let range = InspectionRange(.history, repository: detached)
                                            if let tip = try await windows.inspector.commits(in: repository.path, range: range, offset: 0).commits.first,
                                               tip.id == hash { windows.show(.commit(tip), repository) }
                                        } catch { self.error = error.localizedDescription }
                                    }
                                }
                            }
                            GitHubRepositoryActions(repository: repository)
                            if embedded { Button("Manage Branches…") { windows.show(.branches, repository) } }
                            if repository.offersPublish {
                                Button("Publish Branch…") { windows.show(.review(.init(.publish)), repository) }.disabled(blocked)
                            }
                            Divider()
                            if let branch = data.branches.first(where: { $0.id == selection }) ?? data.current {
                                details(branch, data: data)
                            }
                            if let error { Text(error).foregroundStyle(.orange) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16).textSelection(.enabled)
                    }.frame(minWidth: 330, maxWidth: .infinity)
                }
            } else if let error { InspectorProblem(title: "Branches Unavailable", message: error) }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            ThemeDivider()
            HStack {
                RemoteRefresh(windows: windows, repository: repository)
                Text(repository.trackingFreshness).font(.caption).foregroundStyle(.secondary)
                Spacer()
                RecoveryMenu(windows: windows, repository: repository)
            }.padding(12)
        }
        .background { ThemeBackground(palette: palette) }
        .task(id: [repository.localCheckedAt?.description, rules.comparison, repository.path, repository.tree?.head]) {
            do {
                let value = try await windows.queue.intelligence.snapshot(repository, rules: rules)
                guard !Task.isCancelled else { return }
                snapshot = value
                error = nil
                if !value.branches.contains(where: { $0.id == selection }) { selection = value.current?.id }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription; snapshot = nil } }
        }
    }

    private var stashTitle: String {
        preferences.showCounts ? "Stashes (\(repository.tree?.stashCount ?? 0))" : "Stashes"
    }

    private func row(_ branch: BranchInfo, data: BranchSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: branch.local ? "arrow.triangle.branch" : "cloud").accessibilityLabel(branch.local ? "Local" : "Remote")
                Text(branch.name).font(.headline).lineLimit(1).truncationMode(.middle).help(branch.label)
                Spacer()
                if branch == data.current { Image(systemName: "checkmark").accessibilityLabel("Current") }
                if branch == data.comparison { Image(systemName: "star.fill").accessibilityLabel("Comparison branch") }
            }
            Text(branch.commit.subject).lineLimit(1).foregroundStyle(.secondary)
            if branch != data.comparison && data.merged.contains(branch.id) {
                Label("Merged into " + (data.comparison?.name ?? ""), systemImage: "arrow.triangle.merge")
                    .font(.caption).lineLimit(1)
            }
            HStack {
                Text(branch.commit.date, style: .date)
                if branch.missing { Label("Missing", systemImage: "cloud.slash") }
                else if branch.unpublished { Text("Unpublished") }
                if preferences.showStale && branch.stale(days: days) { Label("Stale?", systemImage: "clock") }
                if branch.occupied && branch != data.current { Image(systemName: "lock").accessibilityLabel("In use") }
            }.font(.caption)
        }.padding(.vertical, 5)
    }

    @ViewBuilder private func details(_ branch: BranchInfo, data: BranchSnapshot) -> some View {
        if branch.local, let issue = windows.preferences.issue(for: repository, branch: branch.name) {
            LocalIssueLink(issue: issue)
        }
        Text(branch.label).font(.title3.bold())
        Text(branch.commit.subject)
        Text("\(branch.commit.shortHash) · \(branch.commit.author) · \(branch.commit.date.formatted())").font(.callout).foregroundStyle(.secondary)
        if branch.occupied && branch != data.current {
            Label("Checked out in another worktree", systemImage: "lock")
        }
        if preferences.showStale && branch.stale(days: days) {
            Label("Potentially stale. The tip is over \(days) days old. This does not show the last activity or prove deletion is safe.",
                  systemImage: "clock").font(.callout)
        }
        if branch.local {
            Text(branch.unpublished ? "Unpublished · No upstream configured" : "Tracking · " + branch.upstream)
            if let counts = branch.counts { Text("Tracking ref · \(counts.ahead) ahead · \(counts.behind) behind") }
            if !branch.unpublished {
                UpstreamCheck(branch: branch, windows: windows, repository: repository).id(branch.id)
            }
        }
        if branch != data.current {
            ComparisonView(tip: branch.commit.id, name: branch.name, base: data.comparison, windows: windows, repository: repository)
        }
        HStack {
            if branch != data.current { switchButton(branch) }
            Menu("Actions") { actions(branch, data: data) }.fixedSize()
        }
        if data.canDelete(branch, rules: rules) {
            Button("Delete Merged Local Branch…", role: .destructive) {
                windows.show(.review(.init(.deleteBranch, name: branch.name)), repository)
            }.disabled(blocked)
        }
    }

    private func switchButton(_ branch: BranchInfo) -> some View {
        Button(branch.local ? "Switch to Branch…" : "Track and Switch…") {
            windows.show(.review(branch.switchRequest), repository)
        }.disabled(blocked || branch.occupied || (!branch.local && branch.remote == nil))
    }

    @ViewBuilder private func actions(_ branch: BranchInfo, data: BranchSnapshot) -> some View {
        if branch != data.current { switchButton(branch) }
        Button("Create New Branch…") {
            var request = BranchRequest(.createSwitch)
            request.start = branch.id
            windows.show(.review(request), repository)
        }.disabled(blocked)
        if branch == data.current && repository.offersPublish {
            Button("Publish Branch…") { windows.show(.review(.init(.publish)), repository) }.disabled(blocked)
        }
        Button("Compare with Default Branch") { selection = branch.id }
        Button("Use as Comparison Branch") { setComparison(branch.id) }
        Divider()
        Button("Copy Branch Name") { LookoutClipboard.copy(branch.name) }
        Button("Copy Commit Hash") { LookoutClipboard.copy(branch.commit.id) }
        Button("Inspect Commit") { windows.show(.commit(branch.commit), repository) }
        if data.canDelete(branch, rules: rules) {
            Button("Delete Merged Local Branch…", role: .destructive) {
                windows.show(.review(.init(.deleteBranch, name: branch.name)), repository)
            }.disabled(blocked)
        }
    }

    private func setComparison(_ ref: String) {
        windows.preferences.branches.repositories[repository.notificationID, default: BranchRules()].comparison = ref
    }

    private var branchSettings: some View {
        let binding = Binding(get: { rules }, set: { windows.preferences.branches.repositories[repository.notificationID] = $0 })
        return Form {
            Picker("Comparison", selection: binding.comparison) {
                Text("Automatic · remote HEAD").tag("")
                ForEach(snapshot?.branches ?? []) { branch in Text(branch.label).tag(branch.id) }
            }
            TextField("Protected branches", text: binding.protectedNames, prompt: Text("Names separated by commas"))
            TextField("Stale after (days)", value: binding.days, format: .number)
            Text("Use 0 for the global threshold. Age uses the tip commit timestamp.").font(.caption)
        }.padding().frame(width: 390)
    }
}

private struct ComparisonView: View {
    let tip: String
    let name: String
    let base: BranchInfo?
    let windows: BranchWindows
    let repository: Repository
    @ViewState<String?> private var result = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Comparison · " + (base?.label ?? "Unknown"), systemImage: "star")
                .font(.headline)
            if let result { Text(result) }
            else if base == nil { Text("Choose a comparison branch in branch preferences.").foregroundStyle(.secondary) }
            else { ProgressView().controlSize(.small) }
        }
        .task(id: [tip, base?.commit.id, name]) {
            result = nil
            guard let base else { return }
            do {
                let counts = try await windows.queue.intelligence.compare(repository, tip: tip, against: base)
                guard !Task.isCancelled else { return }
                let ancestry = counts.ahead == 0 ? "Tip included" : "Tip not included"
                result = "\(name) · \(counts.ahead) ahead · \(counts.behind) behind · " + (counts.isDiverged ? "Diverged · " : "") + ancestry
            } catch { if !Task.isCancelled { result = "Comparison unavailable." } }
        }
    }
}

private struct UpstreamCheck: View {
    let branch: BranchInfo
    let windows: BranchWindows
    let repository: Repository
    @ViewState<Bool> private var checking = false
    @ViewState<String?> private var result = nil
    var body: some View {
        if branch.missing && result == nil { Label("Missing locally. Remote deletion is unconfirmed.", systemImage: "cloud.slash") }
        Button(checking ? "Checking…" : "Check Upstream on Remote") { checking = true }
            .disabled(checking || windows.queue.isBusy)
            .task(id: checking) {
                guard checking else { return }
                defer { checking = false }
                do {
                    let exists = try await windows.queue.service.verifyUpstream(branch, in: repository.path)
                    result = (exists ? "Remote branch present" : "Branch absent on remote (deleted or hidden)") + " · " + Date().formatted()
                } catch { result = "Remote information unavailable." }
            }
        if let result { Text(result).font(.callout) }
    }
}

struct RecoveryMenu: View {
    let windows: BranchWindows
    let repository: Repository
    @ViewState<String?> private var error = nil
    var body: some View {
        Menu("Open") {
            Button("Inspect Changes") { windows.inspect(repository) }
            Button("Preferred Editor") { open(.editor) }
            Button("Terminal") { open(.terminal) }
        }.fixedSize()
        .alert("Couldn’t Open Repository", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
    private func open(_ kind: DeveloperApplicationKind) {
        Task {
            do { try await windows.applications.open(kind, repositoryPath: repository.path) }
            catch { self.error = error.localizedDescription }
        }
    }
}
