import LookoutCore
import SwiftUI

struct RepositoryOrganisationView: View {
    let monitor: Monitor
    @Bindable var preferences: Preferences
    @Environment(\.dismiss) private var dismiss
    @ViewState<Set<String>> private var selection = []
    @ViewState<RepositoryGroupDefinition?> private var editingGroup = nil
    @ViewState<RepositoryTag?> private var editingTag = nil
    @ViewState<Bool> private var showsTags = false
    @ViewState<Bool> private var showsReset = false
    @ViewState<String?> private var message = nil

    private var selected: [Repository] { monitor.repositories.filter { selection.contains($0.notificationID) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Manage Repositories").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding([.horizontal, .top], 16)
            HSplitView {
                groups.frame(minWidth: 210, idealWidth: 245)
                repositories.frame(minWidth: 418)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16) }
            HStack {
                Text("\(selected.count) selected").font(.caption).foregroundStyle(.secondary)
                Spacer()
                bulkActions
            }.padding([.horizontal, .bottom], 16)
        }
        .frame(width: 735, height: 485)
        .sheet(item: $editingGroup) { group in
            OrganisationGroupEditor(group: group, save: preferences.saveGroup)
        }
        .sheet(item: $editingTag) { tag in
            OrganisationTagEditor(tag: tag, save: preferences.saveTag)
        }
        .confirmationDialog("Reset Personalisation for Selected Repositories?", isPresented: $showsReset, titleVisibility: .visible) {
            Button("Reset Personalisation", role: .destructive) {
                preferences.updateOrganisation(for: selected) { $0 = .init() }
            }
        } message: {
            Text("Resets display names, icons, colours, group assignments and Lookout tags for the selection.")
        }
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Groups").font(.headline)
                Spacer()
                Button("New Group", systemImage: "plus") { editingGroup = .init(name: "") }.labelStyle(.iconOnly)
            }.padding(.horizontal, 12)
            List {
                Label("Ungrouped", systemImage: "tray")
                    .dropDestination(for: String.self) { values, _ in drop(values, group: nil) }
                ForEach(preferences.repositoryOrganisation.groups) { group in
                    Button { editingGroup = group } label: {
                        Label(group.name, systemImage: group.symbol)
                            .foregroundStyle(Color(repositoryHex: group.colour) ?? .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                        .draggable("lookout-group:" + group.id.uuidString)
                        .dropDestination(for: String.self) { values, _ in drop(values, group: group.id) }
                        .contextMenu {
                            Button("Edit Group…") { editingGroup = group }
                            Button("Move Up") { moveGroup(group.id, by: -1) }
                            Button("Move Down") { moveGroup(group.id, by: 1) }
                            Divider()
                            Button("Delete Group", role: .destructive) { preferences.deleteGroup(group.id) }
                        }
                }
            }
            DisclosureGroup("Lookout Tags", isExpanded: $showsTags) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(preferences.repositoryOrganisation.tags) { tag in
                            Button { editingTag = tag } label: {
                                Label(tag.name, systemImage: "tag")
                                    .foregroundStyle(Color(repositoryHex: tag.colour) ?? .primary)
                            }.buttonStyle(.plain)
                                .contextMenu {
                                    Button("Edit Tag…") { editingTag = tag }
                                    Button("Delete Unused Tag", role: .destructive) {
                                        message = preferences.deleteUnusedTag(tag.id) ? nil : "Remove this tag from its repositories first."
                                    }
                                }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 110)
                Button("New Tag…", systemImage: "plus") { editingTag = .init(name: "") }
            }.padding(.horizontal, 12)
        }
    }

    private var repositories: some View {
        let groups = preferences.repositoryOrganisation.groups
        let tags = preferences.repositoryOrganisation.tags
        let ordered = monitor.repositories.sorted {
            let order = preferences.displayName(for: $0).localizedStandardCompare(preferences.displayName(for: $1))
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
        return List(ordered, id: \.notificationID, selection: $selection) { repository in
            let appearance = preferences.personalisation(for: repository)
            HStack {
                RepositoryIdentityIcon(path: repository.path, appearance: appearance, websites: preferences.websites(for: repository))
                VStack(alignment: .leading, spacing: 3) {
                    Text(appearance.customName ?? repository.name).font(.headline).lineLimit(1)
                    Text(repository.path).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Text(groups.first { $0.id == appearance.group }?.name ?? "Ungrouped")
                        + Text(tags.filter { appearance.tags?.contains($0.id) == true }.map { " · " + $0.name }.joined())
                }.font(.caption)
                Spacer()
                if preferences.favourites.contains(where: { $0.path == repository.path }) {
                    Image(systemName: "pin.fill").accessibilityLabel("Favourite")
                }
                if repository.isPaused { Image(systemName: "pause.circle").accessibilityLabel("Monitoring Paused") }
            }
            .padding(.vertical, 2).tag(repository.notificationID)
            .draggable("lookout-repository:" + repository.notificationID)
            .contextMenu {
                Menu("Move to Group") {
                    Button("Ungrouped") { assign([repository], group: nil) }
                    ForEach(groups) { group in Button(group.name) { assign([repository], group: group.id) } }
                }
                Button("Move Earlier in Custom Order") { moveRepository(repository, by: -1) }
                Button("Move Later in Custom Order") { moveRepository(repository, by: 1) }
            }
        }
    }

    private var bulkActions: some View {
        Menu("Organise Selection") {
            Menu("Assign to Group") {
                Button("Ungrouped") { assign(selected, group: nil) }
                ForEach(preferences.repositoryOrganisation.groups) { group in Button(group.name) { assign(selected, group: group.id) } }
            }
            Menu("Add Lookout Tag") {
                ForEach(preferences.repositoryOrganisation.tags) { tag in
                    Button(tag.name) { preferences.updateOrganisation(for: selected) { $0.tags = ($0.tags ?? []).union([tag.id]) } }
                }
            }.disabled(preferences.repositoryOrganisation.tags.isEmpty)
            Menu("Remove Lookout Tag") {
                ForEach(preferences.repositoryOrganisation.tags) { tag in
                    Button(tag.name) { preferences.updateOrganisation(for: selected) { $0.tags?.remove(tag.id) } }
                }
            }.disabled(preferences.repositoryOrganisation.tags.isEmpty)
            Divider()
            Button("Reset Personalisation…") { showsReset = true }
        }.disabled(selection.isEmpty)
    }

    private func assign(_ repositories: [Repository], group: UUID?) {
        preferences.updateOrganisation(for: repositories) { $0.group = group }
    }

    private func drop(_ items: [String], group: UUID?) -> Bool {
        let selected = Set(items.filter { $0.hasPrefix("lookout-repository:") }.map { String($0.dropFirst("lookout-repository:".count)) })
        if !selected.isEmpty {
            let copies = monitor.repositories.filter { selected.contains($0.notificationID) }
            assign(copies, group: group)
            return !copies.isEmpty
        }
        guard let group, let first = items.first, first.hasPrefix("lookout-group:"),
              let dragged = UUID(uuidString: String(first.dropFirst("lookout-group:".count))), dragged != group,
              let source = preferences.repositoryOrganisation.groups.firstIndex(where: { $0.id == dragged }),
              let destination = preferences.repositoryOrganisation.groups.firstIndex(where: { $0.id == group }) else { return false }
        preferences.repositoryOrganisation.groups.move(fromOffsets: [source], toOffset: destination + (source < destination ? 1 : 0))
        return true
    }

    private func moveGroup(_ id: UUID, by step: Int) {
        guard let from = preferences.repositoryOrganisation.groups.firstIndex(where: { $0.id == id }),
              preferences.repositoryOrganisation.groups.indices.contains(from + step) else { return }
        preferences.repositoryOrganisation.groups.swapAt(from, from + step)
    }

    private func moveRepository(_ repository: Repository, by step: Int) {
        let known = preferences.repositoryOrganisation.manualOrder
        let knownSet = Set(known)
        let sameGroup = monitor.repositories.filter {
            preferences.personalisation(for: $0).group == preferences.personalisation(for: repository).group
        }
        let members = Set(sameGroup.map(\.notificationID))
        let defaults = sameGroup.sorted {
            let order = preferences.displayName(for: $0).localizedStandardCompare(preferences.displayName(for: $1))
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }.map(\.notificationID).filter { !knownSet.contains($0) }
        var order = known.filter { members.contains($0) } + defaults
        guard let from = order.firstIndex(of: repository.notificationID), order.indices.contains(from + step) else { return }
        order.swapAt(from, from + step)
        preferences.repositoryOrganisation.manualOrder = known.filter { !members.contains($0) } + order
    }
}

private struct OrganisationGroupEditor: View {
    @ViewState<RepositoryGroupDefinition> var group: RepositoryGroupDefinition
    let save: (RepositoryGroupDefinition) -> Bool
    @Environment(\.dismiss) private var dismiss
    @ViewState<Bool> private var pickingSymbol = false
    @ViewState<Bool> private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Repository Group").font(.title2.bold())
            TextField("Group name", text: $group.name)
            Button("Choose Icon…", systemImage: group.symbol) { pickingSymbol = true }
                .popover(isPresented: $pickingSymbol) {
                    RepositorySymbolPicker { group.symbol = $0; pickingSymbol = false }
                }
            RepositoryColourPicker(colour: $group.colour)
            if invalid { Text("Enter a unique group name.").foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if save(group) { dismiss() } else { invalid = true }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 445)
    }
}

private struct OrganisationTagEditor: View {
    @ViewState<RepositoryTag> var tag: RepositoryTag
    let save: (RepositoryTag) -> Bool
    @Environment(\.dismiss) private var dismiss
    @ViewState<Bool> private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Lookout Tag").font(.title2.bold())
            TextField("Tag name", text: $tag.name)
            RepositoryColourPicker(colour: $tag.colour)
            if invalid { Text("Enter a unique tag name.").foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if save(tag) { dismiss() } else { invalid = true }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 445)
    }
}
