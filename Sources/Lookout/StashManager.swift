import SwiftUI
import LookoutCore

struct StashManager: View {
    let initial: Repository
    let windows: BranchWindows
    @ViewState<[StashInfo]?> private var entries = nil
    @ViewState<String?> private var selected = nil
    @ViewState<String?> private var error = nil
    @ViewState<String> private var query = ""
    @Environment(\.themePalette) private var palette
    private var repository: Repository { windows.current(initial) }
    private var blocked: Bool {
        windows.queue.isBusy || repository.isUnavailable || repository.isPaused || repository.localIssue != nil ||
            repository.tree?.operationWarning != nil || repository.tree?.conflicts != 0 || repository.tree?.head == nil
    }
    private var matches: [StashInfo] {
        (entries ?? []).filter { query.isEmpty || $0.message.localizedStandardContains(query) ||
            $0.hash.hasPrefix(query) || $0.reference.localizedStandardContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search stashes", text: $query).textFieldStyle(.roundedBorder)
                Button("Create Stash…", systemImage: "archivebox") { windows.show(.review(.init(.stash)), repository) }
                    .disabled(blocked)
                Button("Manage Branches…") { windows.show(.branches, repository) }
                RecoveryMenu(windows: windows, repository: repository)
            }.padding(12)
            ThemeDivider()
            if let entries {
                HSplitView {
                    List(matches, selection: $selected) { stash in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(stash.message).font(.headline).lineLimit(2).help(stash.message)
                            Text(stash.date, format: .dateTime.day().month().year().hour().minute())
                            Text(stash.reference + " · " + stash.hash.prefix(10)).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }.padding(.vertical, 5)
                        .contextMenu {
                            Button("Inspect Stash") { selected = stash.id }
                            actions(stash)
                        }
                    }.frame(minWidth: 230, idealWidth: 310, maxWidth: 420)
                    if let stash = matches.first(where: { $0.id == selected }) {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Text(stash.message).font(.title3.bold()).lineLimit(2).help(stash.message)
                                Spacer()
                                Menu("Actions") { actions(stash) }.fixedSize()
                            }
                            Text("From \(stash.origin ?? "unknown branch") · \(stash.date.formatted())")
                            Text(stash.hash).font(.caption.monospaced()).textSelection(.enabled)
                            StashDetails(stash: stash, path: repository.path, windows: windows).id(stash.hash)
                            HStack {
                                Button("Apply Stash…") { review(.apply, stash) }
                                    .disabled(blocked || repository.tree?.isClean != true)
                                if repository.tree?.isClean == false { Text("Requires a clean working tree.").font(.caption) }
                                Spacer()
                                Button("Delete Stash…", role: .destructive) { review(.drop, stash) }.disabled(blocked)
                            }
                        }.padding().frame(minWidth: 390, maxWidth: .infinity)
                    } else {
                        ContentUnavailableView(entries.isEmpty ? "No Stashes" : "Select a Stash", systemImage: "archivebox")
                    }
                }
            } else if let error { InspectorProblem(title: "Stashes Unavailable", message: error) }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            ThemeDivider()
            HStack {
                Label("Shared across worktrees · " + repository.branchTitle, systemImage: "archivebox")
                Spacer()
                if let warning = repository.tree?.operationWarning { Text(warning) }
                if let entries { Text("\(entries.count) saved") }
            }.font(.callout).foregroundStyle(.secondary).padding(12)
        }
        .background { ThemeBackground(palette: palette) }
        .task(id: repository.localCheckedAt) {
            do {
                let list = try await windows.queue.intelligence.stashes(repository.path)
                guard !Task.isCancelled else { return }
                let hash = entries?.first(where: { $0.id == selected })?.hash
                entries = list
                selected = (list.first { $0.hash == hash } ?? list.first)?.id
            } catch { if !Task.isCancelled { self.error = error.localizedDescription; entries = nil } }
        }
    }

    @ViewBuilder private func actions(_ stash: StashInfo) -> some View {
        Button("Copy Stash Reference") { LookoutClipboard.copy(stash.reference) }
        Button("Copy Stash Message") { LookoutClipboard.copy(stash.message) }
        Divider()
        Button("Apply Stash…") { review(.apply, stash) }.disabled(blocked || repository.tree?.isClean != true)
        Button("Delete Stash…", role: .destructive) { review(.drop, stash) }.disabled(blocked)
    }
    private func review(_ action: GitAction, _ stash: StashInfo) {
        var request = BranchRequest(action)
        request.stash = stash
        windows.show(.review(request), repository)
    }
}

private struct StashDetails: View {
    let stash: StashInfo
    let path: String
    let windows: BranchWindows
    @ViewState<StashFiles?> private var files = nil
    @ViewState<String?> private var problem = nil

    var body: some View {
        if let files {
            DisclosureGroup(files.summary) {
                ScrollView {
                    VStack(alignment: .leading) {
                        paths("Staged", files.staged)
                        paths("Unstaged", files.unstaged)
                        paths("Untracked", files.untracked)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 100)
            }
        } else if let problem { Text(problem) }
        let options = windows.preferences.diffOptions
        InspectorPatchView(source: .commit(stash.hash, firstParent: stash.parents.first),
                           options: options, reload: 0, heading: "Stashed Changes", load: {
            try await windows.inspector.diff(for: stash, in: path, options: options)
        }, copy: { value, _ in LookoutClipboard.copy(value) })
        .task {
            do { files = try await windows.queue.intelligence.files(stash, in: path) }
            catch { problem = error.localizedDescription }
        }
    }

    @ViewBuilder private func paths(_ title: String, _ values: [String]) -> some View {
        if !values.isEmpty {
            Text(title).font(.headline)
            Text(values.joined(separator: "\n")).textSelection(.enabled)
        }
    }
}
