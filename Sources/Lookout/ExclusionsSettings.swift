import LookoutCore
import SwiftUI

struct ExclusionsSettings: View {
    @Bindable var preferences: Preferences
    let monitor: Monitor
    private typealias EditorState = State<RuleEditor?>
    private typealias InputState = State<String>
    @EditorState private var editor = nil
    @InputState private var input = ""

    var body: some View {
        Form {
            Section("Default directory names") {
                LabeledContent(".git", value: "Always excluded")
                ForEach(DirectoryExclusions.defaults, id: \.self) { name in
                    Toggle(name, isOn: Binding(
                        get: { !preferences.exclusions.disabledDefaults.contains(name) },
                        set: { enabled in
                            if enabled { preferences.exclusions.disabledDefaults.remove(name) }
                            else { preferences.exclusions.disabledDefaults.insert(name) }
                            monitor.exclusionsChanged()
                        }
                    ))
                }
                Button("Restore Default Exclusions") {
                    preferences.exclusions.disabledDefaults.removeAll()
                    monitor.exclusionsChanged()
                }
                .disabled(preferences.exclusions.disabledDefaults.isEmpty)
            }
            Section("Custom directory names") {
                Text("Matches the full directory name, including case.").foregroundStyle(.secondary)
                rules(preferences.exclusions.names, paths: false)
            }
            Section("Specific directory paths") {
                Text("Excludes an absolute directory path and everything under it.").foregroundStyle(.secondary)
                rules(preferences.exclusions.paths, paths: true)
            }
            Section("Excluded repositories") {
                if preferences.excluded.isEmpty {
                    Text("No repositories excluded").foregroundStyle(.secondary)
                } else {
                    ForEach(preferences.excluded.sorted { $0.path < $1.path }) { record in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(record.name)
                                Text(record.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                Text(repositoryAvailability(record)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Restore Monitoring") { monitor.restore(record) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editor) { rule in
            VStack(alignment: .leading, spacing: 16) {
                Text(rule.title).font(.headline)
                TextField(rule.paths ? "Absolute directory path" : "Directory name", text: $input)
                HStack {
                    Spacer()
                    Button("Cancel") { editor = nil }.keyboardShortcut(.cancelAction)
                    Button("Save") { save(rule) }.keyboardShortcut(.defaultAction)
                        .disabled(validInput(for: rule) == nil)
                }
            }
            .padding(20)
            .frame(width: 410)
        }
    }

    @ViewBuilder private func rules(_ values: Set<String>, paths: Bool) -> some View {
        ForEach(values.sorted(), id: \.self) { value in
            HStack {
                Text(value).lineLimit(1).truncationMode(.middle).help(value)
                Spacer()
                Button("Edit…") { open(value, paths: paths) }.accessibilityLabel("Edit \(value)")
                Button("Remove") {
                    if paths { preferences.exclusions.paths.remove(value) }
                    else { preferences.exclusions.names.remove(value) }
                    monitor.exclusionsChanged()
                }
                .accessibilityLabel("Remove \(value)")
            }
        }
        Button(paths ? "Add Directory Path…" : "Add Directory Name…") { open(nil, paths: paths) }
    }

    private func repositoryAvailability(_ record: RepositoryPreference) -> String {
        switch monitor.excludedAvailability[record.id] {
        case .some(true): "Available on disk"
        case .some(false): "Missing or inaccessible"
        case .none: "Waiting to check availability"
        }
    }

    private func open(_ value: String?, paths: Bool) {
        input = value ?? ""
        editor = RuleEditor(value: value, paths: paths)
    }

    private func validInput(for rule: RuleEditor) -> String? {
        guard !input.isEmpty, !input.contains("\0") else { return nil }
        if rule.paths {
            guard input.hasPrefix("/") else { return nil }
            return RepositoryDiscovery.canonicalPath(URL(fileURLWithPath: input, isDirectory: true))
        }
        guard ![".", "..", ".git"].contains(input), !input.contains("/") else { return nil }
        return input
    }

    private func save(_ rule: RuleEditor) {
        guard let value = validInput(for: rule) else { return }
        if rule.paths {
            if let old = rule.value { preferences.exclusions.paths.remove(old) }
            preferences.exclusions.paths.insert(value)
        } else {
            if let old = rule.value { preferences.exclusions.names.remove(old) }
            preferences.exclusions.names.insert(value)
        }
        editor = nil
        monitor.exclusionsChanged()
    }

    private struct RuleEditor: Identifiable {
        let id = UUID()
        let value: String?
        let paths: Bool
        var title: String {
            (value == nil ? "Add " : "Edit ") + (paths ? "Directory Path" : "Directory Name")
        }
    }
}
