import LookoutCore
import SwiftUI

struct AppearanceSettings: View {
    @Bindable var preferences: Preferences
    @Environment(\.themePalette) private var palette
    @Environment(\.colorScheme) private var scheme
    @ViewState<Bool> private var editDark = false
    @ViewState<String> private var query = ""

    private var activeDark: Bool { preferences.appearance.isDark(systemIsDark: scheme == .dark) }
    private var selected: ColourTheme { preferences.appearance.selection(dark: editDark) }
    private var results: [ColourTheme] {
        ColourTheme.allCases.filter { theme in
            query.split(whereSeparator: \.isWhitespace).allSatisfy { theme.title.localizedStandardContains(String($0)) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                application
                ThemeDivider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Git Status Accessibility").font(.headline).accessibilityAddTraits(.isHeader)
                    Picker("Status colours", selection: $preferences.statusAccessibility.palette) {
                        ForEach(StatusAccessibility.Palette.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Use full status labels", isOn: $preferences.statusAccessibility.expandedLabels)
                    Toggle("Emphasise status symbols", isOn: $preferences.statusAccessibility.prominentSymbols)
                }
                ThemeDivider()
                gallery
                Divider()
                Button("Restore Appearance Defaults") { preferences.appearance = AppearancePreferences() }
            }
            .padding(20)
        }
    }

    private var application: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Application appearance").font(.headline).accessibilityAddTraits(.isHeader)
            Picker("Appearance mode", selection: $preferences.appearance.mode) {
                ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityLabel("Appearance mode")
            .frame(maxWidth: 300)

            Toggle("Gradient backgrounds", isOn: $preferences.appearance.gradientBackgrounds)
                .help("Increase Contrast and Reduce Transparency also suppress gradients.")
            Toggle("Show repository icons", isOn: $preferences.repositoryDisplay.showsIcons)
            Toggle("Show repository colours", isOn: $preferences.repositoryDisplay.showsColours)
            Toggle("Use different themes for Light and Dark appearance", isOn: Binding(
                get: { preferences.appearance.usesSeparateThemes },
                set: { value in
                    preferences.appearance.setSeparateThemes(value, activeDark: activeDark)
                    editDark = activeDark
                }
            ))
        }
    }

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Colour themes").font(.headline).accessibilityAddTraits(.isHeader)
            if preferences.appearance.usesSeparateThemes {
                Picker("Choose a theme for", selection: $editDark) {
                    Text("Light").tag(false)
                    Text("Dark").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)
                if editDark != activeDark {
                    Text("This choice applies next time \(editDark ? "Dark" : "Light") appearance is active.")
                        .font(.callout).foregroundStyle(palette.secondaryText)
                }
            }
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.mutedText).accessibilityHidden(true)
                TextField("Search themes", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button("Clear Theme Search", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(palette.input, in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border) }

            if results.isEmpty {
                Text("No matching themes").foregroundStyle(palette.secondaryText).padding(.vertical, 12)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                    ForEach(results) { theme in card(theme) }
                }
            }
        }
    }

    private func card(_ theme: ColourTheme) -> some View {
        let selected = theme == self.selected
        return Button {
            if !preferences.appearance.usesSeparateThemes {
                preferences.appearance.family = theme
            } else if editDark {
                preferences.appearance.darkTheme = theme
            } else {
                preferences.appearance.lightTheme = theme
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    preview(theme, dark: false)
                    preview(theme, dark: true)
                }.accessibilityHidden(true)
                HStack(spacing: 5) {
                    Text(theme.title).font(.callout.weight(selected ? .semibold : .regular))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.focus).accessibilityHidden(true)
                    }
                }
            }
            .padding(8)
            .background(palette.card, in: .rect(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(selected ? palette.focus : palette.border, lineWidth: selected ? 2 : 1)
            }
            .contentShape(.rect(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.title + " theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func preview(_ theme: ColourTheme, dark: Bool) -> some View {
        let preview = ThemePalette(theme, dark: dark, increasedContrast: palette.increasedContrast,
                                   reduceTransparency: palette.reduceTransparency, gradients: preferences.appearance.gradientBackgrounds)
        return VStack(alignment: .leading, spacing: 3) {
            ThemePreview(palette: preview)
                .environment(\.colorScheme, dark ? .dark : .light)
            Text(dark ? "Dark" : "Light")
                .font(.caption2).foregroundStyle(palette.secondaryText)
        }
    }
}

struct ThemePreview: View {
    let palette: ThemePalette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Circle().fill(palette.accent).frame(width: 5, height: 5)
                Text("Lookout").font(.system(size: 8, weight: .semibold)).foregroundStyle(palette.primaryText)
            }
            HStack(spacing: 3) {
                Image(systemName: "folder.fill").foregroundStyle(palette.secondaryAccent)
                Text("Field Notes").lineLimit(1).foregroundStyle(palette.selectedText)
            }
            .font(.system(size: 8))
            .padding(.horizontal, 4).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.selectedRow, in: .rect(cornerRadius: 3))

            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.git(.clean))
                Text("Synced").lineLimit(1).foregroundStyle(palette.primaryText)
            }
            .font(.system(size: 7))
            .padding(.leading, 3)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ThemeBackground(palette: palette) }
        .clipShape(.rect(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(palette.border) }
    }
}
