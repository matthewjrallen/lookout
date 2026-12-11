import LookoutCore
import SwiftUI

struct WebsiteActions {
    let websites: RepositoryWebsites
    let open: (URL) -> Void
    let copy: (String, String) -> Void
    let edit: () -> Void

    @ViewBuilder var quickAccess: some View {
        let configured = RepositoryWebsites.Kind.allCases.filter { websites[$0] != nil }
        if let kind = configured.first, configured.count == 1, let url = websites[kind]?.url {
            Button { open(url) } label: { Image(systemName: "globe") }
                .buttonStyle(.borderless)
                .help("Open \(kind.rawValue) Website")
                .accessibilityLabel("Open \(kind.rawValue) Website")
        } else if configured.count == 2 {
            Menu { openItems } label: { Image(systemName: "globe") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Open Project Website").accessibilityLabel("Open Project Website")
        }
    }

    @ViewBuilder var menuItems: some View {
        openItems
        ForEach(RepositoryWebsites.Kind.allCases) { kind in
            if let url = websites[kind]?.url {
                Button("Copy \(kind.rawValue) URL") { copy(url.absoluteString, "\(kind.rawValue) URL copied") }
            }
        }
        Button("Edit Project Websites…", action: edit)
    }

    @ViewBuilder private var openItems: some View {
        ForEach(RepositoryWebsites.Kind.allCases) { kind in
            if let url = websites[kind]?.url {
                Button("Open \(kind.rawValue) Website") { open(url) }
            }
        }
    }
}

struct WebsiteEditor: View {
    let repository: Repository
    let preferences: Preferences
    let close: () -> Void
    @ViewState<String> private var development: String
    @ViewState<String> private var live: String
    @ViewState<WebsiteURL?> private var suggestion: WebsiteURL?

    init(repository: Repository, preferences: Preferences, close: @escaping () -> Void) {
        self.repository = repository
        self.preferences = preferences
        self.close = close
        let saved = preferences.websites(for: repository)
        _development = ViewState(initialValue: saved.development?.url.absoluteString ?? "")
        _live = ViewState(initialValue: saved.live?.url.absoluteString ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Project Websites").font(.title3.weight(.semibold))
                Text(repository.path).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(repository.path)
            }
            VStack(alignment: .leading, spacing: 10) {
                field("Development URL", text: $development, prompt: "http://localhost:8080")
                if let suggestion, development.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text(suggestion.url.absoluteString).textSelection(.enabled)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Use DDEV Suggestion") { development = suggestion.url.absoluteString }
                    }
                    .font(.callout)
                }
                field("Live URL", text: $live, prompt: "https://example.com")
                Text("Leave a field empty to remove its link.").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
                    .disabled(!valid(development) || !valid(live))
            }
        }
        .padding(20)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            let detected = await DDEVWebsite.suggestion(for: URL(fileURLWithPath: repository.path, isDirectory: true))
            if !Task.isCancelled { suggestion = detected }
        }
    }

    private func field(_ label: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout.weight(.medium))
            TextField(label, text: text, prompt: Text(prompt))
                .labelsHidden().textFieldStyle(.roundedBorder)
            if !valid(text.wrappedValue) {
                Text("Enter an HTTP or HTTPS URL without embedded credentials.")
                    .font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func valid(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || WebsiteURL(value) != nil
    }

    private func save() {
        guard valid(development), valid(live) else { return }
        preferences.setWebsites(RepositoryWebsites(development: WebsiteURL(development), live: WebsiteURL(live)),
                                for: repository)
        close()
    }
}
