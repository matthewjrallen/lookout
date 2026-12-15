import LookoutCore
import SwiftUI

struct InspectorChangesView: View {
    let repository: Repository
    let inspector: RepositoryInspector
    let options: DiffOptions
    let reload: Int
    let copy: (String, String) -> Void
    let open: (InspectedFile, Bool) -> Void
    let preferences: Preferences
    let operations: GitOperationQueue?
    let showOperations: () -> Void
    let openTerminal: () -> Void
    let publish: (() -> Void)?
    let push: () -> Void

    @Environment(\.themePalette) private var palette
    @ViewState<[InspectedFile]> private var files = []
    @ViewState<Set<InspectedFile.ID>> private var selection = []
    @ViewState<InspectedFile.ID?> private var focused: InspectedFile.ID?
    @ViewState<WorkingTreePlan?> private var plan: WorkingTreePlan?
    @ViewState<String?> private var actionError: String?
    @ViewState<Bool> private var preparing = false
    @ViewState<Bool> private var showsGitOutput = false
    @ViewState<String> private var search = ""
    @ViewState<Set<InspectedFile.Section>> private var collapsed = []
    @ViewState<Bool> private var loaded = false
    @ViewState<String?> private var failure: String?
    @FocusState private var focusSearch: Bool

    private struct Request: Equatable {
        let checkedAt: Date?
        let reload: Int
    }

    var body: some View {
        Group {
            if let operations {
                VSplitView {
                    fileBrowser.frame(minHeight: 150)
                    CommitComposer(repository: repository, files: files, inspector: inspector,
                        preferences: preferences, operations: operations, disabled: writesDisabled,
                        copy: copy, report: { actionError = $0 },
                        review: { draft, pushing in
                            prepare { try await operations.service.prepareCommit(repository, draft: draft, pushing: pushing) }
                        })
                        .frame(minHeight: 154, idealHeight: 175, maxHeight: 230)
                }
                if let latest = operations.batch?.entries.first, latest.path == repository.path {
                    operationStatus(latest, operations: operations)
                }
            } else {
                fileBrowser
            }
        }
        .sheet(item: $plan) { review in
            WorkingTreeReview(repository: repository, plan: review, settings: preferences.commitSettings) { included in
                if operations?.confirm(review, including: included, showPushReview: showOperations) != true {
                    actionError = "A Git operation is already active or the repository is unavailable."
                }
                plan = nil
            } cancel: { plan = nil }
        }
        .sheet(isPresented: $showsGitOutput) {
            if let output = operations?.workingTreeOutput {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Git Output").font(.headline).accessibilityAddTraits(.isHeader)
                    ScrollView {
                        Text(output).font(.system(.body, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        Button("Copy Output") { copy(output, "Git output copied") }
                        Button("Open Terminal", action: openTerminal)
                        Spacer()
                        Button("Done") { showsGitOutput = false }.keyboardShortcut(.cancelAction)
                    }
                }
                .padding(14).frame(width: 560, height: 330)
                .background { ThemeBackground(palette: palette) }
            }
        }
        .alert("Working Tree Operation", isPresented: Binding(get: { actionError != nil }, set: {
            if !$0 { actionError = nil }
        })) {
            Button("Open Terminal", action: openTerminal)
            Button("OK", role: .cancel) { actionError = nil }
        } message: { Text(actionError ?? "") }
    }

    private var fileBrowser: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Button { focusSearch = true } label: {
                        Image(systemName: "magnifyingglass").foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.borderless).keyboardShortcut("f", modifiers: .command)
                    .help("Focus Search (⌘F)").accessibilityLabel("Focus Changed File Search")
                    TextField("Search Changed Files", text: $search)
                        .textFieldStyle(.roundedBorder).focused($focusSearch)
                        .accessibilityLabel("Search Changed Files")
                }
                .padding(9)
                ThemeDivider()
                browser
                if operations != nil {
                    ThemeDivider()
                    indexCommands.padding(6)
                }
            }
            .frame(minWidth: 220, idealWidth: 285, maxWidth: 345, maxHeight: .infinity)
            .background(palette.usesNativeSurface ? .clear : palette.secondaryBackground)
            diff.frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: selection) { old, new in
            let addedIDs = new.subtracting(old)
            if let added = files.first(where: { addedIDs.contains($0.id) }) { focused = added.id }
            else if focused.map(new.contains) != true { focused = files.first { new.contains($0.id) }?.id }
        }
        .task(id: Request(checkedAt: repository.localCheckedAt, reload: reload)) {
            do {
                let latest = try await inspector.changes(in: repository.path)
                guard !Task.isCancelled else { return }
                files = latest
                selection.formIntersection(latest.map(\.id))
                failure = nil
                loaded = true
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
                loaded = true
            }
        }
    }

    private var matches: [InspectedFile] {
        let visible = files.filter { preferences.commitSettings.showsUntracked || $0.section != .untracked }
        guard !search.isEmpty else { return visible }
        return visible.filter {
            $0.path.text.localizedStandardContains(search) || $0.original?.text.localizedStandardContains(search) == true
        }
    }

    @ViewBuilder private var browser: some View {
        let matched = matches
        if let failure {
            InspectorProblem(title: "Changes Unavailable", message: failure)
        } else if !loaded {
            ProgressView("Loading changed files…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if files.isEmpty {
            ContentUnavailableView("No Changed Files", systemImage: "checkmark.circle")
        } else if matched.isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            List(selection: $selection) {
                ForEach(InspectedFile.Section.allCases) { section in
                    let group = matched.filter { $0.section == section }
                    if !group.isEmpty {
                        Section {
                            if !collapsed.contains(section) {
                                ForEach(group) { file in
                                    HStack(spacing: 4) {
                                        fileRow(file)
                                        if operations != nil, file.section != .conflicted {
                                            let staged = file.section == .staged
                                            Button { change(staged ? .unstageFile : .stageFile, [file]) } label: {
                                                Image(systemName: staged ? "minus.circle" : "plus.circle")
                                            }
                                            .buttonStyle(.borderless).disabled(writesDisabled)
                                            .accessibilityLabel((staged ? "Unstage " : "Stage ") + file.path.text)
                                            .help(staged ? "Unstage File" : "Stage File")
                                        }
                                    }
                                    .tag(file.id).contextMenu { fileActions(file) }
                                        .modifier(InspectorRowBackground(selected: selection.contains(file.id)))
                                }
                            }
                        } header: {
                            Button {
                                if !collapsed.insert(section).inserted { collapsed.remove(section) }
                            } label: {
                                Label("\(section.rawValue) · \(group.count)", systemImage: collapsed.contains(section)
                                      ? "chevron.right" : "chevron.down")
                            }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("\(section.rawValue), \(group.count) files")
                                .accessibilityValue(collapsed.contains(section) ? "Collapsed" : "Expanded")
                        }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(palette.usesNativeSurface ? .automatic : .hidden)
            .accessibilityLabel("Changed Files")
        }
    }

    @ViewBuilder private var diff: some View {
        if let focused, let file = files.first(where: { $0.id == focused }), failure == nil {
            VStack(spacing: 0) {
                HStack {
                    Text(file.reviewPath).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                        .help(file.path.text).textSelection(.enabled)
                    Spacer()
                    Menu("File Actions") { fileActions(file) }
                        .fixedSize()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                ThemeDivider()
                InspectorPatchView(source: .file(file.id, code: file.code, original: file.original), options: options,
                                   reload: reload, checkedAt: repository.localCheckedAt, reloadsOnCheck: true,
                                   heading: "\(file.section.rawValue) · \(file.change)",
                                   notice: diffNotice(file),
                                   load: { try await inspector.diff(for: file, in: repository.path, options: options) },
                                   copy: copy)
            }
        } else if focused != nil && loaded {
            ContentUnavailableView("Change Unavailable", systemImage: "doc.questionmark",
                                   description: Text("The selected change is no longer listed. Select a file to view its current diff."))
        } else {
            ContentUnavailableView("Select a Changed File", systemImage: "doc.text.magnifyingglass")
        }
    }

    private func operationStatus(_ latest: GitOperationRecord, operations: GitOperationQueue) -> some View {
        HStack {
            if !latest.state.isFinished { ProgressView().controlSize(.small) }
            Text(latest.message).font(.caption).lineLimit(2).help(latest.message)
            Spacer(minLength: 4)
            if operations.workingTreeOutputRecord == latest.id {
                Button("Show Git Output…") { showsGitOutput = true }
                Button("Terminal", action: openTerminal)
            }
            if latest.relatedCommitOperation != nil, latest.state.isFinished, latest.state != .succeeded {
                Button("Review Push…", action: push).disabled(operations.isBusy)
            }
            if latest.state == .partial, latest.action == .commitPush, latest.objectID != nil {
                if repository.upstreamLabel == nil, let publish { Button("Publish Branch…", action: publish) }
                else { Button("Review Push…", action: push).disabled(operations.isBusy) }
            }
            Button("Operation Details", action: showOperations)
        }
        .controlSize(.small)
        .padding(8)
    }

    private var writesDisabled: Bool {
        !loaded || failure != nil || preparing || operations?.isBusy == true ||
        repository.isPaused || repository.isUnavailable || repository.localIssue != nil ||
        repository.tree?.operationWarning != nil || files.contains { $0.section == .conflicted }
    }

    private var indexCommands: some View {
        let staged = files.filter { $0.section == .staged }
        let unstaged = files.filter { $0.section == .unstaged || $0.section == .untracked }
        let stageSelection = unstaged.filter { selection.contains($0.id) }
        let unstageSelection = staged.filter { selection.contains($0.id) }
        return HStack {
            Button("Stage Selected") { change(.stageSelected, stageSelection) }
                .disabled(stageSelection.isEmpty)
            Button("Unstage Selected") { change(.unstageSelected, unstageSelection) }
                .disabled(unstageSelection.isEmpty)
            Menu {
                Button("Stage All…") { change(.stageAll, unstaged) }.disabled(unstaged.isEmpty)
                Button("Unstage All…") { change(.unstageAll, staged) }.disabled(staged.isEmpty)
            } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Bulk Staging Actions")
                .fixedSize()
        }
        .controlSize(.small)
        .disabled(writesDisabled)
    }

    private func change(_ action: GitAction, _ selected: [InspectedFile]) {
        guard let operations else { return }
        prepare {
            let review = try await operations.service.prepareIndexChange(repository, action: action, files: selected)
            let sensitive = review.files.contains(where: \.mayContainSecrets)
            let bulk = [GitAction.stageAll, .unstageAll, .stageSelected, .unstageSelected].contains(action)
            if action == .stageAll || sensitive || (bulk && preferences.commitSettings.confirmsBulkStaging) {
                return review
            }
            if !operations.confirm(review, including: Set(review.files.map(\.id))) {
                throw WorkingTreeUIError.busy
            }
            return nil
        }
    }

    private func prepare(_ work: @escaping @MainActor () async throws -> WorkingTreePlan?) {
        preparing = true
        Task {
            defer { preparing = false }
            do { plan = try await work() }
            catch { actionError = error.localizedDescription }
        }
    }

    private func diffNotice(_ file: InspectedFile) -> String? {
        if file.section == .conflicted { return "Comparison against our side of the conflict." }
        if file.submodule { return "This diff compares submodule commit pointers. Inspect the submodule to see its changed files." }
        return nil
    }

    private func fileRow(_ file: InspectedFile) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: file.symbol).foregroundStyle(.secondary).frame(width: 15)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.path.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    if file.path.text != file.path.name {
                        Text(file.path.text).lineLimit(1).truncationMode(.middle)
                        Text("·").accessibilityHidden(true)
                    }
                    Text(file.submodule ? "\(file.change) Submodule" : file.symbolicLink ? "\(file.change) Symbolic Link" : file.change)
                        .lineLimit(1)
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 2)
            Text(file.code).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .help(file.original.map { "\($0.text) → \(file.path.text)" } ?? file.path.text)
        .accessibilityElement(children: .combine)
        .accessibilityHint(file.section.rawValue)
        .padding(.vertical, 3)
    }

    @ViewBuilder private func fileActions(_ file: InspectedFile) -> some View {
        if operations != nil, file.section != .conflicted {
            let staged = file.section == .staged
            Button(staged ? "Unstage File" : "Stage File") {
                change(staged ? .unstageFile : .stageFile, [file])
            }.disabled(writesDisabled)
            Divider()
        }
        Button("Open File in Preferred Editor") { open(file, false) }.disabled(file.code == "D")
        Button("Reveal File in Finder") { open(file, true) }.disabled(file.code == "D")
        Divider()
        Button("Copy Relative Path") { copy(file.path.text, "Relative path copied") }
        Button("Copy Absolute Path") { copy(file.path.absolutePath(in: repository.path), "Absolute path copied") }
        if let original = file.original {
            Button("Copy Original Relative Path") { copy(original.text, "Original path copied") }
        }
    }
}


private enum WorkingTreeUIError: LocalizedError {
    case busy
    var errorDescription: String? { "Another Git operation is active or the repository is unavailable." }
}

extension InspectedFile {
    var reviewPath: String { original.map { $0.text + " → " + path.text } ?? path.text }
}
