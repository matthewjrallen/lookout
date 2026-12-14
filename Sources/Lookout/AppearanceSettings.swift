import LookoutCore
import SwiftUI
import UniformTypeIdentifiers

struct AppearanceSettings: View {
    @Bindable var preferences: Preferences
    @Environment(\.themePalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @ViewState<ImportedTheme.Scheme> private var collection = .light
    @ViewState<String> private var query = ""
    @ViewState<Bool> private var removing = false
    @ViewState<String?> private var message = nil

    private var dark: Bool { collection == .dark }
    private var selected: String { preferences.appearance.selection(dark: dark) }
    private var imported: [ImportedTheme] { preferences.appearance.importedThemes.filter { $0.scheme == collection } }
    private var legacy: ColourTheme? {
        guard let theme = ColourTheme(rawValue: selected), theme != .native else { return nil }
        return theme
    }
    private func matches(_ label: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { label.localizedStandardContains(String($0)) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                application
                ThemeDivider()
                themes
            }
            .foregroundStyle(palette.primaryText)
            .padding(20)
        }
        .confirmationDialog("Remove imported themes?", isPresented: $removing) {
            Button("Remove Imported Themes", role: .destructive) {
                preferences.appearance.removeImportedThemes()
                message = nil
            }
        } message: {
            Text("Selections using imported themes return to Native.")
        }
    }

    private var application: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Application appearance").font(.headline).accessibilityAddTraits(.isHeader)
            Picker("Appearance mode", selection: $preferences.appearance.mode) {
                ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityLabel("Appearance mode")
            .frame(maxWidth: 300)
            Toggle("Gradient backgrounds", isOn: $preferences.appearance.gradientBackgrounds)
                .help("Applies to colour themes. Increase Contrast and Reduce Transparency also suppress gradients.")
        }
    }

    private var themes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Colour themes").font(.headline).accessibilityAddTraits(.isHeader)
            Picker("Theme collection", selection: $collection) {
                Text("Light Themes").tag(ImportedTheme.Scheme.light)
                Text("Dark Themes").tag(ImportedTheme.Scheme.dark)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityLabel("Theme collection")
            .frame(maxWidth: 300)
            Text(preferences.appearance.isDark(systemIsDark: scheme == .dark) == dark ?
                 "Selections apply live in the current appearance." : "Selections apply when this appearance is active.")
                .font(.callout).foregroundStyle(palette.secondaryText)
            HStack {
                TextField("Search themes", text: $query)
                    .textFieldStyle(.roundedBorder)
                if !query.isEmpty {
                    Button("Clear Theme Search", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
            if preferences.appearance.importedThemes.isEmpty {
                Text("Import a local Rex themes.json file to browse its Light and Dark palettes. The themes are saved on this Mac.")
                    .font(.callout).foregroundStyle(palette.secondaryText)
            }
            HStack {
                Button("Choose Theme File…", action: chooseThemeFile)
                if !preferences.appearance.importedThemes.isEmpty {
                    Menu("Manage Themes") {
                        Button("Remove Imported Themes…") { removing = true }
                    }
                    .fixedSize()
                }
                Spacer(minLength: 4)
            }
            if let message {
                Text(message).foregroundStyle(palette.secondaryText).textSelection(.enabled)
            }
            gallery
            HStack {
                Spacer(minLength: 0)
                Button("Restore Appearance Defaults") { preferences.appearance.restoreDefaults() }
            }
        }
    }

    private var gallery: some View {
        let results = imported.filter { matches($0.name) }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 11)], alignment: .leading, spacing: 11) {
            if matches("Native") { card(id: "native", title: "Native") }
            if let legacy, matches(legacy.title) { card(id: legacy.id, title: legacy.title + " (Legacy)", legacy: legacy) }
            ForEach(results) { theme in card(id: theme.id, title: theme.name, imported: theme) }
            if results.isEmpty && !matches("Native") && (legacy.map { !matches($0.title) } ?? true) {
                Text("No matching themes").foregroundStyle(palette.secondaryText)
            }
        }
    }

    private func card(id: String, title: String, legacy: ColourTheme = .native, imported: ImportedTheme? = nil) -> some View {
        let preview = ThemePalette(legacy, dark: dark, increasedContrast: palette.increasedContrast,
                                   reduceTransparency: palette.reduceTransparency,
                                   gradients: preferences.appearance.gradientBackgrounds, imported: imported)
        let isSelected = id == selected
        return Button {
            if dark { preferences.appearance.darkTheme = id }
            else { preferences.appearance.lightTheme = id }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ThemePreview(palette: preview)
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .environment(\.themePalette, preview)
                    .accessibilityHidden(true)
                HStack(alignment: .top, spacing: 5) {
                    Text(title).font(.callout.weight(isSelected ? .semibold : .regular))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.focus)
                    }
                }
                .frame(height: 34, alignment: .topLeading)
            }
            .padding(8)
            .background(palette.card, in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isSelected ? palette.focus : palette.border, lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title + " theme")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func chooseThemeFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "Import"
        panel.message = "Choose a local theme catalogue."
        if let bundle = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex") {
            let resources = bundle.appendingPathComponent("Contents/Resources/SuperUI_SuperDesignTokens.bundle/Contents/Resources")
            if FileManager.default.isReadableFile(atPath: resources.path) { panel.directoryURL = resources }
        }
        let complete: (NSApplication.ModalResponse) -> Void = { [weak panel] response in
            guard response == .OK, let url = panel?.url else { return }
            importCatalogue(url)
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: complete) }
        else { panel.begin(completionHandler: complete) }
    }

    private func importCatalogue(_ url: URL) {
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize, size <= 8_000_000 else {
                throw ImportedTheme.ImportError.invalidCatalogue
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: 8_000_001) ?? Data()
            try preferences.appearance.importThemes(data)
            let light = preferences.appearance.importedThemes.filter { $0.scheme == .light }.count
            let dark = preferences.appearance.importedThemes.count - light
            message = "Imported \(light) Light and \(dark) Dark themes."
        } catch {
            message = "Could not import themes. \(error.localizedDescription)"
        }
    }
}

struct ThemePreview: View {
    let palette: ThemePalette

    var body: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 4) {
                Circle().fill(palette.accent).frame(width: 7, height: 7)
                Capsule().fill(palette.selectionHighlight).frame(height: 3)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(width: 25)
            .background(palette.secondaryBackground)
            VStack(alignment: .leading, spacing: 4) {
                Text("Repositories").font(.system(size: 9, weight: .semibold)).foregroundStyle(palette.primaryText)
                HStack(spacing: 3) {
                    Image(systemName: "folder.fill").foregroundStyle(palette.secondaryAccent)
                    Text("Lookout").foregroundStyle(palette.primaryText)
                }
                .font(.system(size: 9))
                .padding(.horizontal, 4).padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.selectedRow, in: .rect(cornerRadius: 3))
                Capsule().fill(palette.secondaryText).frame(width: 39, height: 2)
            }
            .padding(.trailing, 5)
        }
        .frame(height: 58)
        .background { ThemeBackground(palette: palette) }
        .clipShape(.rect(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(palette.border) }
    }
}
