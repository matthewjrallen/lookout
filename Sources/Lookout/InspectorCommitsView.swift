import LookoutCore
import SwiftUI

struct InspectorCommitsView: View {
    let repository: Repository
    let kind: InspectionRange.Kind
    let inspector: RepositoryInspector
    let options: DiffOptions
    let reload: Int
    let copy: (String, String) -> Void
    var confirmedRange: InspectionRange? = nil
    var reuse: ((String) -> Void)? = nil
    var action: (() -> Void)? = nil
    var actionDisabled = false

    @Environment(\.themePalette) private var palette
    @ViewState<[InspectedCommit]> private var commits = []
    @ViewState<String?> private var selection: String?
    @ViewState<ListKey?> private var loaded: ListKey?
    @ViewState<Int> private var offset = 0
    @ViewState<Bool> private var hasMore = false
    @ViewState<String?> private var error: String?
    @ViewState<Bool> private var isShallow = false

    private struct ListKey: Equatable {
        let range: InspectionRange
        let reload: Int
    }

    var body: some View {
        let key = ListKey(range: confirmedRange ?? InspectionRange(kind, repository: repository), reload: reload)
        VStack(spacing: 0) {
            if kind != .history {
                HStack {
                    comparisonStatus(key.range)
                    if let action {
                        let gitAction: GitAction = kind == .incoming ? .pull : .push
                        Button(action: action) {
                            Label(kind == .incoming ? "Pull Incoming Commits" : "Push Outgoing Commits",
                                  systemImage: gitAction.symbol)
                        }
                        .tint(gitAction.tint(in: palette)).disabled(actionDisabled).padding(.trailing, 10)
                    }
                }
                ThemeDivider()
            }
            if isShallow {
                Label("Shallow history. Commits beyond the available history may be missing.", systemImage: "clock")
                    .font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            HSplitView {
                list(key)
                    .frame(minWidth: 255, idealWidth: 330, maxWidth: 495)
                details(key)
                    .frame(minWidth: 330, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: key) {
            offset = 0
            let result = await load(key, offset: 0)
            guard !Task.isCancelled else { return }
            apply(result, key: key, append: false)
        }
        .task(id: PageKey(list: key, offset: offset)) {
            let pageOffset = offset
            guard loaded == key, pageOffset > 0 else { return }
            let result = await load(key, offset: pageOffset)
            guard !Task.isCancelled else { return }
            apply(result, key: key, append: true)
        }
        .task(id: key) {
            let shallow = (try? await inspector.isShallow(in: repository.path)) ?? false
            if !Task.isCancelled { isShallow = shallow }
        }
    }

    private struct PageKey: Equatable {
        let list: ListKey
        let offset: Int
    }

    private func load(_ key: ListKey, offset: Int) async -> Result<CommitPage, Error> {
        do { return .success(try await inspector.commits(in: repository.path, range: key.range, offset: offset)) }
        catch { return .failure(error) }
    }

    private func apply(_ result: Result<CommitPage, Error>, key: ListKey, append: Bool) {
        switch result {
        case .success(let page):
            if append { commits.append(contentsOf: page.commits) } else { commits = page.commits }
            hasMore = page.hasMore
            error = nil
        case .failure(let failure):
            if !append { commits = [] }
            hasMore = false
            error = failure.localizedDescription
        }
        loaded = key
    }

    private func comparisonStatus(_ range: InspectionRange) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(range.count.map {
                    confirmedRange == nil && repository.inspectorFreshness == "Local refs only"
                        ? "\($0) \(kind.rawValue.lowercased()) in local refs" : "\($0) \(kind.rawValue.lowercased())"
                } ?? "\(kind.rawValue) count unavailable")
                    .font(.headline)
                Text(repository.upstreamLabel ?? "No upstream branch").foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text(confirmedRange == nil ? repository.inspectorFreshness : "Operation preview")
                    .font(.callout.weight(.medium))
            }
            if confirmedRange == nil {
                HStack {
                    if let checked = repository.remote.checkedAt {
                        Text("Last successful remote check").foregroundStyle(.secondary)
                        Text(checked.formatted(date: .abbreviated, time: .standard))
                    } else if repository.remote.upstream?.remote == "." {
                        Text("This comparison uses a local branch.").foregroundStyle(.secondary)
                    } else {
                        Text("No successful remote check recorded.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if repository.inspectorFreshness == "Stale" { Text("Showing previously available data.") }
                    if repository.inspectorFreshness == "Local refs only" { Text("Using the locally available tracking ref.") }
                }.font(.caption)
            }
        }
        .padding(10)
        .background(palette.usesNativeSurface ? .clear : palette.card)
    }

    @ViewBuilder private func list(_ key: ListKey) -> some View {
        if loaded != key {
            ProgressView("Loading commits…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error, commits.isEmpty {
            InspectorProblem(title: "Commits Unavailable", message: error)
        } else if commits.isEmpty {
            ContentUnavailableView(kind == .history ? "No Commits Yet" : "No \(kind.rawValue) Commits",
                                   systemImage: "clock.arrow.circlepath")
        } else {
            VStack(spacing: 0) {
                List(commits, selection: $selection) { commit in
                    commitRow(commit).tag(commit.id).contextMenu {
                        Button("Copy Full Commit Hash") { copy(commit.id, "Full commit hash copied") }
                        Button("Copy Abbreviated Hash") { copy(commit.shortHash, "Abbreviated hash copied") }
                    }
                    .modifier(InspectorRowBackground(selected: selection == commit.id))
                }
                .listStyle(.sidebar)
                .scrollContentBackground(palette.usesNativeSurface ? .automatic : .hidden)
                .accessibilityLabel(kind.rawValue + " Commits")
                if let error {
                    Text(error).font(.caption).padding(8)
                } else if hasMore {
                    if offset >= commits.count {
                        ProgressView().controlSize(.small).padding(8).accessibilityLabel("Loading more commits")
                    } else {
                        Button("Load More") { offset = commits.count }.padding(8)
                    }
                }
                if !hasMore, error == nil, let count = key.range.count, count != commits.count {
                    Text("The available history differs from the saved comparison. Refresh the repository.")
                        .font(.caption).padding(8)
                }
            }
        }
    }

    private func commitRow(_ commit: InspectedCommit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(commit.subject.isEmpty ? "(No subject)" : commit.subject)
                .font(.callout.weight(.medium)).lineLimit(2)
            Text(commit.author).font(.caption).lineLimit(1)
            HStack {
                Text(commit.shortHash).monospaced()
                Text(commit.date.formatted(date: .abbreviated, time: .shortened))
            }
            .font(.caption2).foregroundStyle(.secondary)
            if !commit.decorations.isEmpty {
                Label(commit.decorations, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).help(commit.decorations)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func details(_ key: ListKey) -> some View {
        if let commit = commits.first(where: { $0.id == selection }) {
            VStack(spacing: 0) {
                if loaded != key {
                    Label("Updating the commit list. The selected commit is still visible.", systemImage: "clock")
                        .font(.caption).padding(8)
                }
                InspectorCommitView(repository: repository.path, commit: commit, inspector: inspector,
                                    options: options, reload: reload, copy: copy, reuse: reuse,
                                    remote: repository.preferredRemoteLink?.webURL)
                    .id(commit.id)
            }
        } else if selection != nil && loaded == key {
            ContentUnavailableView("Commit Outside This List", systemImage: "clock",
                                   description: Text("The selected commit isn’t in the loaded results. Select another commit or load more."))
        } else {
            ContentUnavailableView("Select a Commit", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
        }
    }
}

struct InspectorCommitView: View {
    let repository: String
    let commit: InspectedCommit
    let inspector: RepositoryInspector
    let options: DiffOptions
    let reload: Int
    let copy: (String, String) -> Void
    var reuse: ((String) -> Void)? = nil
    var remote: URL? = nil

    @ViewState<CommitInspection?> private var detail: CommitInspection?
    @ViewState<String?> private var error: String?
    @ViewState<Bool> private var showsDiff = false
    @ViewState<Bool> private var showsFiles = false
    @ViewState<String?> private var signature = nil

    var body: some View {
        VStack(spacing: 0) {
            if let detail {
                HStack {
                    Picker("Commit View", selection: $showsDiff) {
                        Text("Overview").tag(false)
                        Text("Diff").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                    .disabled(detail.missingParent)
                    Spacer()
                    Menu("Copy") {
                        Button("Full Commit Hash") { copy(commit.id, "Full commit hash copied") }
                        Button("Abbreviated Hash") { copy(commit.shortHash, "Abbreviated hash copied") }
                        Button("Commit Message") { copy(detail.message, "Commit message copied") }
                        if let reuse { Button("Reuse Commit Message") { reuse(detail.message) } }
                        if let remote, remote.host?.lowercased() == "github.com" {
                            Link("Open Commit on GitHub", destination: remote.appendingPathComponent("commit").appendingPathComponent(commit.id))
                        }
                    }
                    .fixedSize()
                }
                .padding(9)
                Divider()
                if showsDiff && !detail.missingParent {
                    InspectorPatchView(source: .commit(commit.id, firstParent: detail.parents.first),
                                       options: options, reload: reload, heading: "Commit \(commit.shortHash)",
                                       notice: detail.parents.count > 1 ? "Merge diff against its first parent." : nil,
                                       load: {
                                           try await inspector.diff(forCommit: commit.id, firstParent: detail.parents.first,
                                                                    in: repository, options: options)
                                       }, copy: copy)
                } else {
                    overview(detail)
                }
            } else if let error {
                InspectorProblem(title: "Commit Unavailable", message: error)
            } else {
                ProgressView("Loading commit…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: reload) {
            do {
                let latest = try await inspector.commit(commit.id, in: repository)
                guard !Task.isCancelled else { return }
                detail = latest
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                detail = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func overview(_ detail: CommitInspection) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(commit.subject.isEmpty ? "(No subject)" : commit.subject).font(.title3.weight(.semibold))
                Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 5) {
                    InspectorValue("Commit", commit.id, monospaced: true, copy: copy)
                    InspectorValue("Author", detail.author, copy: copy)
                    InspectorValue("Authored", detail.authored.formatted(date: .abbreviated, time: .standard), copy: copy)
                    InspectorValue("Committer", detail.committer, copy: copy)
                    InspectorValue("Committed", detail.committed.formatted(date: .abbreviated, time: .standard), copy: copy)
                    ForEach(detail.parents, id: \.self) { parent in
                        InspectorValue("Parent", parent, monospaced: true, copy: copy)
                    }
                    if !commit.decorations.isEmpty {
                        InspectorValue("References", commit.decorations, copy: copy)
                    }
                }
                if detail.containsSignature {
                    HStack {
                        Text(signature ?? "Signature present · verification available")
                        Button("Verify Signature") {
                            Task {
                                let valid = (try? await inspector.verifyCommitSignature(commit.id, in: repository)) == true
                                signature = valid ? "Signature verified by Git" : "Git could not verify the signature"
                            }
                        }
                    }.font(.caption)
                } else {
                    Text("No signature recorded").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Text("Commit Message").font(.headline)
                Text(detail.message.isEmpty ? "(Empty message)" : detail.message).textSelection(.enabled)
                Divider()
                if detail.missingParent {
                    Label("First parent is unavailable locally. A diff and changed-file summary require more history.",
                          systemImage: "exclamationmark.circle")
                } else if detail.filesOmitted {
                    Label("The changed-file summary exceeds the display limit.", systemImage: "scissors")
                } else {
                    DisclosureGroup("Changed Files (\(detail.files.count))", isExpanded: $showsFiles) {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            ForEach(detail.files) { file in
                                Label(file.original.map { "\($0.text) → \(file.path.text)" } ?? file.path.text,
                                      systemImage: file.symbol)
                                    .textSelection(.enabled)
                                    .accessibilityHint(file.change)
                                    .contextMenu { Button("Copy Relative Path") { copy(file.path.text, "Relative path copied") } }
                            }
                        }
                        .padding(.top, 8)
                    }
                    if detail.parents.count > 1 {
                        Text("Changed files are relative to the first parent.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
    }
}
