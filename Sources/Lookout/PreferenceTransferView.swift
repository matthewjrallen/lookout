import LookoutCore
import SwiftUI
import UniformTypeIdentifiers

struct PreferenceTransferView: View {
    let transfer: PreferenceTransfer
    @ViewState<Bool> private var choosingExport = false
    @ViewState<Bool> private var choosingImport = false
    @ViewState<Bool> private var savingExport = false
    @ViewState<Bool> private var restoring = false
    @ViewState<Bool> private var busy = false
    @ViewState<String?> private var message = nil
    @ViewState<PreferenceArchiveDocument?> private var document = nil
    @ViewState<PreferenceImportSession?> private var review = nil

    var body: some View {
        Form {
            Section("Transfer Preferences") {
                Button("Export Preferences…", systemImage: "square.and.arrow.up") { choosingExport = true }
                Button("Import Preferences…", systemImage: "square.and.arrow.down") { choosingImport = true }
                Text("Lookout saves a versioned JSON file. It excludes credentials, GitHub content, source files, drafts and operation logs.")
                    .foregroundStyle(.secondary)
            }.disabled(busy)
            Section("Recovery") {
                Button("Restore Recovery Snapshot…", systemImage: "clock.arrow.circlepath") { restoring = true }
                    .disabled(busy)
                Text("Lookout saves the current preferences locally before applying an import.")
                    .foregroundStyle(.secondary)
            }
            if busy { ProgressView().controlSize(.small) }
            if let message { Text(message).textSelection(.enabled) }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $choosingExport) {
            PreferenceExportOptions { categories in
                choosingExport = false
                busy = true
                let archive = transfer.capture(categories)
                Task {
                    defer { busy = false }
                    do {
                        document = PreferenceArchiveDocument(bytes: try await transfer.io.encode(archive, library: transfer.iconLibrary))
                        savingExport = true
                    } catch { message = error.localizedDescription }
                }
            }
        }
        .fileExporter(isPresented: $savingExport, document: document, contentType: .json,
                      defaultFilename: "Lookout Preferences") { result in
            switch result {
            case .success: message = "Preferences exported."
            case .failure(let error): message = error.localizedDescription
            }
            document = nil
        }
        .fileImporter(isPresented: $choosingImport, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            busy = true
            Task {
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped { url.stopAccessingSecurityScopedResource() }
                    busy = false
                }
                do {
                    let archive = try await transfer.io.read(url)
                    let repositories = transfer.monitor.repositories
                    let candidates = await Task.detached(priority: .utility) { archive.matches(repositories) }.value
                    review = .init(archive: archive, candidates: candidates)
                } catch { message = error.localizedDescription }
            }
        }
        .sheet(item: $review) { session in
            PreferenceImportReview(transfer: transfer, session: session) { message = $0 }
        }
        .confirmationDialog("Restore the recovery snapshot?", isPresented: $restoring, titleVisibility: .visible) {
            Button("Restore Preferences", role: .destructive) {
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        let archive = try await transfer.io.recover()
                        try await transfer.apply(archive, categories: archive.categories, mapping: [:],
                                                 folders: Set(archive.monitoredFolders ?? []), replace: true, recovery: true)
                        message = "Recovery snapshot restored."
                    } catch { message = error.localizedDescription }
                }
            }
        } message: { Text("This restores the preference categories that existed before the last import.") }
    }
}

struct PreferenceArchiveDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw PreferenceArchiveError.invalid }
        bytes = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

struct PreferenceExportOptions: View {
    let export: (Set<PreferenceCategory>) -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState<Set<PreferenceCategory>> private var selected = Set(PreferenceCategory.allCases.filter { $0 != .paths })

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export Preferences").font(.title2.bold())
            ForEach(PreferenceCategory.allCases) { category in
                Toggle(category.rawValue, isOn: Binding(get: { selected.contains(category) }, set: { isSelected in
                    if isSelected { selected.insert(category) } else { selected.remove(category) }
                }))
            }
            Text("Local paths can reveal usernames, project names and directory structure. Leave this category off when sharing a file.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") { export(selected) }.keyboardShortcut(.defaultAction).disabled(selected.isEmpty)
            }
        }.padding(22).frame(width: 465)
    }
}

struct PreferenceImportSession: Identifiable {
    let id = UUID()
    let archive: PreferenceArchive
    let candidates: [String: [String]]
    var automatic: [String: String] {
        let single = candidates.compactMapValues { $0.count == 1 ? $0.first : nil }
        let usage = Dictionary(grouping: single.values, by: { $0 })
        return single.filter { usage[$0.value]?.count == 1 }
    }
}

struct PreferenceImportReview: View {
    let transfer: PreferenceTransfer
    let session: PreferenceImportSession
    let finished: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState<Set<PreferenceCategory>> private var categories = []
    @ViewState<[String: String]> private var mapping = [:]
    @ViewState<Set<String>> private var folders = []
    @ViewState<Bool> private var replace = false
    @ViewState<Bool> private var showConfirmation = false
    @ViewState<Bool> private var writing = false
    @ViewState<String?> private var error = nil

    private var archive: PreferenceArchive { session.archive }
    private var duplicateTargets: Bool { Set(mapping.values).count != mapping.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Review Preference Import").font(.title2.bold())
            Text("Format \(archive.schemaVersion) · Exported by Lookout \(archive.lookoutVersion)")
                .foregroundStyle(.secondary)
            Text("\(archive.repositories?.count ?? 0) repository records · \(archive.organisation?.groups.count ?? 0) groups · \(archive.organisation?.tags.count ?? 0) tags · \(archive.icons?.count ?? 0) icons")
                .font(.caption)
            Picker("Apply Preferences", selection: $replace) {
                Text("Merge Selected Categories").tag(false)
                Text("Replace Selected Categories").tag(true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(PreferenceCategory.allCases.filter { archive.categories.contains($0) }) { category in
                        Toggle(category.rawValue, isOn: Binding(get: { categories.contains(category) }, set: { selected in
                            if selected { categories.insert(category) } else { categories.remove(category) }
                        }))
                    }
                    if categories.contains(.repositories), let records = archive.repositories, !records.isEmpty { repositoryMatches(records) }
                    if categories.contains(.paths), let paths = archive.monitoredFolders, !paths.isEmpty { folderChoices(paths) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error { Text(error).foregroundStyle(.secondary).textSelection(.enabled) }
            if duplicateTargets { Text("Choose a different working directory for each repository record.").foregroundStyle(.secondary) }
            HStack {
                Text(replace ? "Selected settings and matched records can be replaced." : "Keeps existing repository customisations and adds missing values.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if writing { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).disabled(writing)
                Button("Apply…") {
                    if replace { showConfirmation = true } else { apply() }
                }.keyboardShortcut(.defaultAction).disabled(writing || categories.isEmpty || duplicateTargets)
            }
        }.padding(22).frame(width: 620, height: 570)
            .onAppear { categories = archive.categories; mapping = session.automatic }
            .interactiveDismissDisabled(writing)
            .confirmationDialog("Replace the selected preference categories?", isPresented: $showConfirmation,
                                titleVisibility: .visible) {
                Button("Replace Preferences", role: .destructive) { apply() }
            } message: { Text("Lookout saves a local recovery snapshot before making changes.") }
    }

    private func repositoryMatches(_ records: [PreferenceArchive.RepositoryRecord]) -> some View {
        let repositories = transfer.monitor.repositories
        return DisclosureGroup("\(records.count - mapping.count) unmapped repository records") {
            Text("Only matched working directories receive preferences. Choose a directory for each ambiguous match or skip it.")
                .font(.caption).foregroundStyle(.secondary)
            LazyVStack(alignment: .leading) {
                ForEach(records) { record in
                    let candidates = session.candidates[record.id] ?? []
                    let ordered = repositories.sorted { candidates.contains($0.notificationID) && !candidates.contains($1.notificationID) }
                    VStack(alignment: .leading, spacing: 2) {
                        Picker(record.appearance.customName ?? record.path.map { URL(filePath: $0).lastPathComponent }
                               ?? "Repository " + record.id.prefix(8),
                               selection: Binding(get: { mapping[record.id] ?? "" }, set: { value in
                            mapping[record.id] = value.isEmpty ? nil : value
                        })) {
                            Text("Skip").tag("")
                            ForEach(ordered, id: \.notificationID) { Text($0.path).tag($0.notificationID) }
                        }
                        if candidates.count > 1 { Text("Multiple working directories match").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    private func folderChoices(_ paths: [String]) -> some View {
        DisclosureGroup("Review Monitored Folders") {
            Text("Choose known folders explicitly. Lookout checks that each folder is accessible before adding it.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(Set(paths)).sorted(), id: \.self) { path in
                Toggle(path, isOn: Binding(get: { folders.contains(path) }, set: { selected in
                    if selected { folders.insert(path) } else { folders.remove(path) }
                }))
            }
        }
    }

    private func apply() {
        writing = true
        Task {
            defer { writing = false }
            do {
                try await transfer.apply(archive, categories: categories, mapping: mapping,
                                         folders: folders, replace: replace)
                finished("Preferences imported. A recovery snapshot is available in Settings.")
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
