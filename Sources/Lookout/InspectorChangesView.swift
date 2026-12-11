import LookoutCore
import SwiftUI

struct InspectorChangesView: View {
    let repository: Repository
    let inspector: RepositoryInspector
    let options: DiffOptions
    let reload: Int
    let copy: (String, String) -> Void
    let open: (InspectedFile, Bool) -> Void
    let changedCount: (Int, Date?) -> Void

    @Environment(\.themePalette) private var palette
    @ViewState<[InspectedFile]> private var files = []
    @ViewState<InspectedFile.ID?> private var selection: InspectedFile.ID?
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
            }
            .frame(minWidth: 220, idealWidth: 285, maxWidth: 345, maxHeight: .infinity)
            .background(palette.usesNativeSurface ? .clear : palette.secondaryBackground)
            diff.frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: Request(checkedAt: repository.localCheckedAt, reload: reload)) {
            do {
                let latest = try await inspector.changes(in: repository.path)
                guard !Task.isCancelled else { return }
                files = latest
                changedCount(Set(latest.map(\.path)).count, repository.localCheckedAt)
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
        guard !search.isEmpty else { return files }
        return files.filter {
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
                                    fileRow(file).tag(file.id).contextMenu { fileActions(file) }
                                        .modifier(InspectorRowBackground(selected: selection == file.id))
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
        if let selection, let file = files.first(where: { $0.id == selection }), failure == nil {
            VStack(spacing: 0) {
                HStack {
                    Text(file.path.text).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                        .help(file.path.text).textSelection(.enabled)
                    Spacer()
                    Menu("File Actions") { fileActions(file) }
                        .fixedSize()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                ThemeDivider()
                InspectorPatchView(source: .file(file.id, code: file.code, original: file.original), options: options,
                                   reload: reload, checkedAt: repository.localCheckedAt,
                                   heading: "\(file.section.rawValue) · \(file.change)",
                                   notice: diffNotice(file),
                                   load: { try await inspector.diff(for: file, in: repository.path, options: options) },
                                   copy: copy)
            }
        } else if selection != nil && loaded {
            ContentUnavailableView("Change Unavailable", systemImage: "doc.questionmark",
                                   description: Text("The selected change is no longer listed. Select a file to view its current diff."))
        } else {
            ContentUnavailableView("Select a Changed File", systemImage: "doc.text.magnifyingglass")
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
                Text(file.path.text).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(file.submodule ? "\(file.change) Submodule" : file.change)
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
