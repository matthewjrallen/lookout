import AppKit
import LookoutCore
import SwiftUI
import UniformTypeIdentifiers

struct DeveloperToolsSettings: View {
    let applications: DeveloperApplications
    @ViewState<String?> private var message: String?

    var body: some View {
        Form {
            Section("Preferred Applications") {
                ForEach(DeveloperApplicationKind.allCases, id: \.self) { kind in
                    applicationPicker(kind)
                }
                Text("These preferences apply to repositories opened from Lookout.")
                    .foregroundStyle(.secondary)
            }
            Button("Restore Defaults") {
                applications.restoreDefaults()
                message = nil
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
        .onAppear { applications.refresh() }
    }

    private func applicationPicker(_ kind: DeveloperApplicationKind) -> some View {
        Picker(kind.rawValue, selection: Binding<String?>(
            get: { applications.selected(kind)?.id },
            set: { id in
                guard let id else { return }
                if id.isEmpty {
                    pick(kind)
                } else if let app = applications.options(kind).first(where: { $0.id == id }) {
                    choose(app.url, as: kind)
                }
            }
        )) {
            if applications.selected(kind) == nil {
                Label("\(applications.unavailableName(kind)) (Unavailable)", systemImage: kind.symbol)
                    .tag(nil as String?)
                    .disabled(true)
            }
            ForEach(applications.options(kind)) { app in
                Label {
                    Text(app.name)
                } icon: {
                    AppActionIcon(app: app, symbol: kind.symbol)
                }
                .tag(Optional(app.id))
            }
            Divider()
            Text("Other…").tag(Optional(""))
        }
    }

    private func pick(_ kind: DeveloperApplicationKind) {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        picker.prompt = "Choose Application"
        picker.message = kind == .editor ? "Choose an editor that opens folders."
            : "Choose a terminal with supported repository-folder launching."
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = picker.url else { return }
            choose(url, as: kind)
        }
        if let window = NSApp.keyWindow {
            picker.beginSheetModal(for: window, completionHandler: done)
        } else {
            picker.begin(completionHandler: done)
        }
    }

    private func choose(_ url: URL, as kind: DeveloperApplicationKind) {
        do {
            try applications.select(url, as: kind)
            message = nil
        } catch { message = error.localizedDescription }
    }
}

struct AppActionIcon: View {
    var app: DeveloperApplication?
    let symbol: String

    var body: some View {
        if let app {
            Image(nsImage: app.icon).resizable().aspectRatio(contentMode: .fit).frame(width: 16, height: 16)
                .accessibilityHidden(true)
        } else {
            Image(systemName: symbol).frame(width: 16, height: 16).accessibilityHidden(true)
        }
    }
}
