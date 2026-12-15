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

struct RepositoryIdentityIcon: View {
    let path: String
    let appearance: RepositoryPersonalisation
    var size: CGFloat = 24
    var showsColour = true
    @Environment(\.themePalette) private var palette
    @ViewState<Data?> private var bitmap = nil

    private struct Request: Equatable {
        let path: String
        let icon: RepositoryIcon
    }

    var body: some View {
        let accent = (showsColour ? Color(repositoryHex: appearance.colour) : nil) ?? palette.secondaryAccent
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
        .task(id: Request(path: path, icon: appearance.icon)) {
            bitmap = nil
            let data = await RepositoryIconLibrary.shared.displayData(appearance.icon, path: path)
            if !Task.isCancelled { bitmap = data }
        }
    }

    private var symbol: String {
        if case .symbol(let name) = appearance.icon, NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
            return name
        }
        return "folder"
    }
}

struct RepositoryAppearanceEditor: View {
    let repository: Repository
    let preferences: Preferences
    let close: () -> Void
    @ViewState<RepositoryPersonalisation> private var draft = RepositoryPersonalisation()
    @ViewState<Bool> private var showsIcons = false
    @ViewState<Bool> private var importingIcon = false
    @ViewState<Bool> private var processing = false
    @ViewState<String?> private var error = nil

    var body: some View {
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
                LabeledContent("Icon") {
                    HStack {
                        Button("Choose Symbol…") { showsIcons = true }
                            .popover(isPresented: $showsIcons) {
                                RepositorySymbolPicker { draft.icon = .symbol($0); showsIcons = false }
                            }
                        Button("Import Image…") { importingIcon = true }.disabled(processing)
                        Button("Reset to Default") { draft.icon = .automatic }.disabled(draft.icon == .automatic || processing)
                    }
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
            HStack {
                RepositoryIdentityIcon(path: repository.path, appearance: draft, size: 30)
                VStack(alignment: .leading) {
                    Text(draft.customName ?? repository.name).font(.headline).lineLimit(1)
                    Text(repository.branchTitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine).accessibilityLabel("Repository row preview")
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            HStack {
                Button("Reset to Defaults") { draft = .init() }.disabled(processing)
                Spacer()
                if processing { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Save") {
                    preferences.setPersonalisation(draft, for: repository)
                    close()
                }
                .keyboardShortcut(.defaultAction).disabled(processing)
            }
        }
        .padding(22).frame(width: 575)
        .onAppear { draft = preferences.personalisation(for: repository) }
        .fileImporter(isPresented: $importingIcon,
                      allowedContentTypes: [.png, .jpeg, UTType("com.apple.icns") ?? .image, UTType("com.microsoft.ico") ?? .image]) { result in
            guard case .success(let url) = result else { return }
            processing = true
            Task {
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped { url.stopAccessingSecurityScopedResource() }
                    processing = false
                }
                do {
                    draft.icon = .image(try await RepositoryIconLibrary.shared.importFile(url))
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
        }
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
