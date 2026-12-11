import AppKit
import LookoutCore
import SwiftUI
import UniformTypeIdentifiers

struct DeveloperToolsSettings: View {
    let applications: DeveloperApplications
    @ViewState<String?> private var message: String?
    private enum Choice: Hashable { case app(String), system, unavailable, other }

    var body: some View {
        Form {
            Section("Preferred Applications") {
                ForEach(DeveloperApplicationKind.allCases, id: \.self) { kind in
                    applicationPicker(kind)
                }
                Text("Lookout uses these applications for repository folders, changed files and website links.")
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
        Picker(kind.rawValue, selection: Binding<Choice>(
            get: {
                if kind == .browser && applications.usesSystemBrowser { return .system }
                return applications.selected(kind).map { .app($0.id) } ?? .unavailable
            },
            set: { selection in
                switch selection {
                case .system: applications.selectSystemBrowser(); message = nil
                case .other: pick(kind)
                case .app(let id):
                    if let app = applications.options(kind).first(where: { $0.id == id }) { choose(app.url, as: kind) }
                case .unavailable: break
                }
            }
        )) {
            if kind == .browser {
                Label {
                    Text(applications.systemBrowser.map { "System Default (\($0.name))" } ?? "System Default")
                } icon: {
                    AppActionIcon(app: applications.systemBrowser, symbol: kind.symbol)
                }
                .tag(Choice.system)
            }
            if applications.selected(kind) == nil && (kind != .browser || !applications.usesSystemBrowser) {
                let name = applications.unavailableName(kind)
                Label(kind == .browser ? "\(name) (Using System Default)" : "\(name) (Unavailable)", systemImage: kind.symbol)
                    .tag(Choice.unavailable)
                    .disabled(true)
            }
            ForEach(applications.options(kind)) { app in
                Label {
                    Text(app.name)
                } icon: {
                    AppActionIcon(app: app, symbol: kind.symbol)
                }
                .tag(Choice.app(app.id))
            }
            Divider()
            Text("Other…").tag(Choice.other)
        }
    }

    private func pick(_ kind: DeveloperApplicationKind) {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        picker.prompt = "Choose Application"
        picker.message = switch kind {
        case .editor: "Choose an editor that opens folders."
        case .terminal: "Choose a terminal that can open a repository folder."
        case .browser: "Choose a browser that opens HTTP and HTTPS links."
        }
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
