import LookoutCore
import SwiftUI

struct AppearanceSettings: View {
    @Bindable var preferences: Preferences
    @Environment(\.themePalette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Appearance mode").font(.headline)
                    Picker("Appearance mode", selection: $preferences.appearance.mode) {
                        ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Appearance mode")
                    .frame(maxWidth: 300)
                }
                ThemeDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Colour theme").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 10)], spacing: 9) {
                        ForEach(ColourTheme.allCases) { theme in themeButton(theme) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Colour theme")
                }
                ThemeDivider()
                HStack {
                    Toggle("Gradient backgrounds", isOn: $preferences.appearance.gradientBackgrounds)
                        .help("Applies to colour themes. Increase Contrast and Reduce Transparency also suppress gradients.")
                    Spacer()
                    Button("Restore Appearance Defaults") { preferences.appearance = AppearancePreferences() }
                }
            }
            .foregroundStyle(palette.primaryText)
            .padding(16)
        }
    }

    private func themeButton(_ theme: ColourTheme) -> some View {
        let preview = ThemePalette(theme, dark: scheme == .dark, increasedContrast: palette.increasedContrast,
                                   reduceTransparency: palette.reduceTransparency)
        let selected = preferences.appearance.theme == theme
        return Button {
            preferences.appearance.theme = theme
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                ThemePreview(palette: preview).frame(height: 48)
                HStack(spacing: 3) {
                    Text(theme.title).font(.callout.weight(selected ? .semibold : .regular))
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(palette.accent)
                            .accessibilityHidden(true)
                    }
                }
            }
            .padding(6)
            .background(palette.card, in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(selected ? palette.focus : palette.border, lineWidth: selected ? 2 : 1)
            }
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.title + " theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ThemePreview: View {
    let palette: ThemePalette

    var body: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 4) {
                Circle().fill(palette.accent).frame(width: 7, height: 7)
                RoundedRectangle(cornerRadius: 2).fill(palette.selectedRow).frame(height: 8)
                    .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(palette.selectionHighlight) }
                Spacer(minLength: 0)
            }
            .padding(5)
            .frame(width: 29)
            .background(palette.secondaryBackground)
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(palette.accent).frame(width: 26, height: 3)
                RoundedRectangle(cornerRadius: 2).fill(palette.card)
                    .overlay(alignment: .leading) {
                        Capsule().fill(palette.secondaryAccent).frame(width: 17, height: 2).padding(.leading, 4)
                    }
                RoundedRectangle(cornerRadius: 2).fill(palette.card)
            }
            .padding(5)
        }
        .background { ThemeBackground(palette: palette) }
        .clipShape(.rect(cornerRadius: 4))
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(palette.border) }
        .accessibilityHidden(true)
    }
}
