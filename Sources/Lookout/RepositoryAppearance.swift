import AppKit
import LookoutCore
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init?(repositoryHex: String?) {
        guard let repositoryHex, repositoryHex.utf8.count == 6,
              let rgb = UInt32(repositoryHex, radix: 16) else { return nil }
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    var repositoryHex: String? {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
            .map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }
}

extension Notification.Name {
    static let repositoryIconRescanned = Notification.Name("repositoryIconRescanned")
}

struct RepositoryIdentityIcon: View {
    let path: String
    let appearance: RepositoryPersonalisation
    var websites = RepositoryWebsites()
    var size: CGFloat = 24
    var showsColour = true
    @ViewState<Data?> private var bitmap = nil
    @ViewState<Int> private var revision = 0

    private struct Request: Equatable {
        let path: String
        let icon: RepositoryIcon
        let websites: RepositoryWebsites
        let revision: Int
    }

    var body: some View {
        RepositoryIconArtwork(bitmap: bitmap, icon: appearance.icon, colour: showsColour ? appearance.colour : nil, size: size)
            .task(id: Request(path: path, icon: appearance.icon, websites: websites, revision: revision)) {
                let data = await RepositoryIconLibrary.shared.displayData(appearance.icon, path: path, websites: websites)
                if !Task.isCancelled { bitmap = data }
            }
            .onChange(of: appearance.icon) { _, _ in bitmap = nil }
            .onChange(of: path) { _, _ in bitmap = nil }
            .onReceive(NotificationCenter.default.publisher(for: .repositoryIconRescanned)) { notification in
                if appearance.icon == .automatic, notification.object as? String == path { revision += 1 }
            }
    }
}

struct RepositoryIconArtwork: View {
    let bitmap: Data?
    var icon: RepositoryIcon = .automatic
    var colour: String?
    var size: CGFloat = 24
    @Environment(\.themePalette) private var palette

    var body: some View {
        let accent = Color(repositoryHex: colour) ?? palette.secondaryAccent
        Group {
            if let bitmap, let image = NSImage(data: bitmap) {
                Image(nsImage: image).resizable().scaledToFit().padding(3)
            } else {
                Image(systemName: symbol).font(.system(size: size * 0.5, weight: .medium))
                    .foregroundStyle(palette.primaryText)
            }
        }
        .frame(width: size, height: size)
        .background(accent.opacity(0.25), in: RoundedRectangle(cornerRadius: size / 4))
        .accessibilityHidden(true)
    }

    private var symbol: String {
        if case .symbol(let name) = icon, NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            return name
        }
        return "folder"
    }
}

enum RepositoryIconChoice: Equatable {
    case automatic
    case image(RepositoryIconCandidate)
    case symbol(String)

    var icon: RepositoryIcon {
        switch self {
        case .automatic: .automatic
        case .image(let candidate): .image(candidate.id)
        case .symbol(let name): .symbol(name)
        }
    }

    var origin: RepositoryIconOrigin? {
        if case .image(let candidate) = self { return candidate.origin }
        return nil
    }
}

struct RepositoryAppearanceEditor: View {
    let repository: Repository
    let preferences: Preferences
    let close: () -> Void
    @ViewState<RepositoryPersonalisation> private var draft = RepositoryPersonalisation()
    @ViewState<RepositoryIconChoice?> private var choice = nil
    @ViewState<Bool> private var choosing = false
    @ViewState<Bool> private var saving = false
    @ViewState<String?> private var error = nil

    private var websites: RepositoryWebsites { preferences.websites(for: repository) }

    var body: some View {
        VStack(spacing: 0) {
            if choosing {
                RepositoryIconPicker(repository: repository, appearance: draft, websites: websites, display: preferences.repositoryDisplay,
                                     initial: choice, choose: { choice = $0; choosing = false }, cancel: { choosing = false })
            } else {
                editor
            }
        }
        .onAppear { draft = preferences.personalisation(for: repository) }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Personalise Repository").font(.title2.bold())
            VStack(alignment: .leading, spacing: 2) {
                Text(repository.name).font(.headline)
                Text(repository.path).font(.caption).foregroundStyle(.secondary)
            }.textSelection(.enabled)
            Form {
                HStack {
                    TextField("Display name", text: $draft.name, prompt: Text(repository.name))
                    Button("Restore Original Name") { draft.name = "" }.disabled(draft.name.isEmpty)
                }
                RepositoryColourPicker(colour: $draft.colour, allowsThemeAccent: true)
                Picker("Group", selection: $draft.group) {
                    Text("Ungrouped").tag(UUID?.none)
                    ForEach(preferences.repositoryOrganisation.groups) { Text($0.name).tag(Optional($0.id)) }
                }
                if !preferences.repositoryOrganisation.tags.isEmpty {
                    Menu("Lookout Tags") {
                        ForEach(preferences.repositoryOrganisation.tags) { tag in
                            Toggle(tag.name, isOn: Binding(get: { draft.tags?.contains(tag.id) == true }, set: { selected in
                                var tags = draft.tags ?? []
                                if selected { tags.insert(tag.id) } else { tags.remove(tag.id) }
                                draft.tags = tags
                            }))
                        }
                    }
                }
            }
            .disabled(saving)
            HStack {
                Text("Repository icon").font(.subheadline.weight(.medium))
                Text((choice?.icon ?? draft.icon) == .automatic ? "Automatic" : "Manual")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Choose Repository Icon…") { choosing = true }
            }
            .disabled(saving)
            RepositoryIconRowPreview(repository: repository, appearance: draft, display: preferences.repositoryDisplay) { size in
                if case .image(let candidate) = choice {
                    RepositoryIconArtwork(bitmap: candidate.png,
                                          colour: preferences.repositoryDisplay.showsColours ? draft.colour : nil, size: size)
                } else {
                    RepositoryIdentityIcon(path: repository.path, appearance: previewAppearance, websites: websites, size: size,
                                           showsColour: preferences.repositoryDisplay.showsColours)
                }
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            HStack {
                Button("Reset to Defaults") { draft = .init(); choice = nil }.disabled(saving)
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction).disabled(saving)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(saving)
            }
        }
        .padding(22).frame(width: 575)
    }

    private var previewAppearance: RepositoryPersonalisation {
        var value = draft
        if let choice { value.icon = choice.icon; value.iconOrigin = choice.origin }
        return value
    }

    private func save() {
        let value = previewAppearance
        guard case .image(let candidate) = choice else {
            preferences.setPersonalisation(value, for: repository)
            close()
            return
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                _ = try await RepositoryIconLibrary.shared.storeCandidate(candidate)
                preferences.setPersonalisation(value, for: repository)
                close()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct RepositoryIconRowPreview<Artwork: View>: View {
    let repository: Repository
    let appearance: RepositoryPersonalisation
    let display: RepositoryDisplayPreferences
    @ViewBuilder let artwork: (CGFloat) -> Artwork
    @Environment(\.themePalette) private var palette

    var body: some View {
        HStack(spacing: 7) {
            artwork(display.mode == .compact ? 17 : display.mode == .expanded ? 31 : 24)
            VStack(alignment: .leading, spacing: display.mode == .compact ? 2 : 4) {
                Text(appearance.customName ?? repository.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Label(repository.branchTitle, systemImage: "arrow.triangle.branch")
                    .font(.caption).foregroundStyle(palette.secondaryText)
            }
            Spacer()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.border.opacity(0.55)) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Repository row preview, \(appearance.customName ?? repository.name), \(repository.branchTitle)")
    }
}

struct RepositoryColourPicker: View {
    @Binding var colour: String?
    var allowsThemeAccent = false
    private let swatches = [("Blue", "4079DF"), ("Red", "D94F56"), ("Green", "2D9566"), ("Purple", "9958C7"),
                            ("Yellow", "CCA130"), ("Orange", "D87537"), ("Teal", "28948F"), ("Pink", "CF6299"),
                            ("Indigo", "6764D9"), ("Grey", "80858F")]

    var body: some View {
        LabeledContent("Colour") {
            HStack(spacing: 7) {
                ForEach(swatches, id: \.1) { name, hex in
                    Button { colour = hex } label: {
                        Circle().fill(Color(repositoryHex: hex) ?? .accentColor)
                            .overlay { if colour == hex { Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(.white) } }
                            .frame(width: 18, height: 18)
                    }.buttonStyle(.plain).help(name).accessibilityLabel(name)
                        .accessibilityAddTraits(colour == hex ? .isSelected : [])
                }
                ColorPicker("Custom colour", selection: Binding(get: { Color(repositoryHex: colour) ?? .accentColor },
                    set: { colour = $0.repositoryHex }), supportsOpacity: false).labelsHidden()
                Button(allowsThemeAccent ? "Use Theme Accent" : "Clear Colour") { colour = nil }.disabled(colour == nil)
            }
        }
    }
}

struct RepositorySymbolPicker: View {
    let choose: (String) -> Void
    @ViewState<String> private var search = ""
    private let catalogue: [(String, [String])] = [
        ("Applications", ["app", "macwindow", "iphone", "rectangle.stack", "shippingbox"]),
        ("Web development", ["globe", "network", "chevron.left.forwardslash.chevron.right", "link"]),
        ("Databases", ["cylinder", "externaldrive", "tablecells", "server.rack"]),
        ("Infrastructure", ["cloud", "gearshape", "bolt", "cpu", "wrench.and.screwdriver"]),
        ("Design", ["paintbrush", "paintpalette", "scribble", "photo", "square.stack.3d.up"]),
        ("Terminal", ["terminal", "command", "arrow.triangle.branch", "hammer", "curlybraces"]),
        ("Documentation", ["doc", "book", "text.alignleft", "note.text", "list.bullet"]),
        ("Games", ["gamecontroller", "dice", "puzzlepiece", "sparkles", "flag"]),
        ("Personal projects", ["folder", "star", "heart", "house", "lightbulb"])
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search symbols", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(catalogue, id: \.0) { category, symbols in
                        let matches = symbols.filter {
                            search.isEmpty || category.localizedStandardContains(search) || $0.localizedStandardContains(search)
                        }
                        if !matches.isEmpty {
                            Text(category).font(.caption.bold())
                            HStack {
                                ForEach(matches, id: \.self) { name in
                                    Button { choose(name) } label: {
                                        Image(systemName: name).frame(width: 28, height: 24)
                                    }.help(name).accessibilityLabel(name.replacingOccurrences(of: ".", with: " "))
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(12).frame(width: 320, height: 310)
    }
}
