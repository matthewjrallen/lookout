import SwiftUI
import LookoutCore

struct GitHubSettingsView: View {
    @Bindable var store: GitHubStore
    @ViewState<String> private var token = ""
    @ViewState<String?> private var cli = GitHubCLI.detect()

    var body: some View {
        Form {
            Section("Account") {
                Toggle("Enable GitHub integration", isOn: $store.settings.enabled)
                    .onChange(of: store.settings.enabled) {
                        if !store.settings.enabled { token = ""; Task { await store.disconnect() } }
                    }
                if store.settings.enabled { account }
            }.disabled(store.connecting || store.writing)
            if store.settings.enabled {
                sync
                Section("Repository appearance") {
                    Toggle("Show issue counts", isOn: $store.settings.showIssues)
                    Toggle("Show pull request counts", isOn: $store.settings.showPulls)
                    Toggle("Show workflow status", isOn: $store.settings.showRuns)
                    Toggle("Show GitHub indicators in collapsed rows", isOn: $store.settings.collapsed)
                    Toggle("Show GitHub dashboard button", isOn: $store.settings.button)
                }
                Section("Issues and pull requests") {
                    Toggle("Assign new issues to me", isOn: $store.settings.assignIssues)
                    Toggle("Assign new pull requests to me", isOn: $store.settings.assignPulls)
                    Toggle("Create draft pull requests by default", isOn: $store.settings.draft)
                    Picker("Default issue filter", selection: $store.settings.issues) {
                        ForEach(GHSection.issues.filters, id: \.self) { Text($0) }
                    }.onChange(of: store.settings.issues) { store.settings.filters[GHSection.issues.rawValue] = nil }
                    Picker("Default pull request filter", selection: $store.settings.pulls) {
                        ForEach(GHSection.pulls.filters, id: \.self) { Text($0) }
                    }.onChange(of: store.settings.pulls) { store.settings.filters[GHSection.pulls.rawValue] = nil }
                }
                IssueBranchNamingSettings(preferences: store.preferences)
                alerts
                Section("Codex prompts") {
                    Toggle("Include comments by default", isOn: $store.settings.comments)
                    Toggle("Highlight acceptance criteria and checklist excerpts", isOn: $store.settings.criteria)
                    TextField("Default prompt instructions", text: $store.settings.instructions, axis: .vertical)
                    TextField("Custom development instructions", text: $store.settings.custom, axis: .vertical)
                    Button("Restore Default Prompt Template") {
                        store.settings.instructions = GitHubPrompt.instructions
                        store.settings.custom = ""
                    }
                }
            }
        }.formStyle(.grouped)
    }

    @ViewBuilder private var account: some View {
        Picker("Authentication", selection: $store.settings.method) {
            ForEach(GitHubMethod.allCases, id: \.self) { Text($0.rawValue) }
        }.disabled(store.user != nil)
        if store.settings.method == .cli {
            HStack {
                Text(cli == nil ? "GitHub CLI not found" : "GitHub CLI detected")
                Button("Detect") { cli = GitHubCLI.detect() }
                Link("Install", destination: URL(string: "https://cli.github.com/")!)
                Link("Sign in with gh", destination: URL(string: "https://cli.github.com/manual/gh_auth_login")!)
            }
        } else if store.user == nil {
            SecureField("Personal access token", text: $token)
            Link("Create a fine-grained token", destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
        }
        if let user = store.user {
            HStack {
                if let url = user.avatar_url.flatMap(URL.init(string:)), url.scheme == "https",
                   url.host == "avatars.githubusercontent.com", url.user == nil, url.password == nil {
                    AsyncImage(url: url) { image in image.resizable() } placeholder: { Image(systemName: "person.circle") }
                        .frame(width: 42, height: 42).clipShape(Circle())
                }
                VStack(alignment: .leading) {
                    Text(user.name ?? user.login).font(.headline)
                    Text("@" + user.login).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Dashboard") { store.open() }
            }
        }
        LabeledContent("Connection", value: store.status)
        if let failure = store.syncProblem {
            Label(failure, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Button(store.user == nil ? "Connect to GitHub" : "Test Connection") {
                let value = token
                token = ""
                Task { await store.connect(token: value) }
            }
            if store.user != nil || store.settings.connected || store.status.contains("Keychain") {
                Button("Disconnect GitHub") { Task { await store.disconnect() } }
            }
        }
        DisclosureGroup("Permissions") {
            Text("Select only the repositories you monitor. Allow Metadata read. Add Issues and Pull requests read for browsing or write for editing and reviews. Actions read covers runs and logs. Contents read covers releases, templates and branches. Merging needs Contents write. GitHub checks each request and organisation policy.")
            ForEach(store.information.keys.sorted(), id: \.self) { repo in
                LabeledContent(repo, value: store.information[repo]?.permissions?.push == true ? "Push access · token limits apply" : "No push access")
            }
        }
    }

    private var sync: some View {
        Section("Synchronisation") {
            Toggle("Automatic GitHub refresh", isOn: $store.settings.automatic)
            Picker("Refresh interval", selection: $store.settings.minutes) {
                ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0) minutes").tag($0) }
            }
            LabeledContent("Last complete refresh", value: store.lastRefresh?.formatted() ?? "None")
            LabeledContent("API limits", value: store.quota)
            LabeledContent("Session cache", value: "\(store.feeds.count) repositories")
            HStack {
                Button("Refresh Now") { store.refresh() }
                Button("Clear GitHub Cache") { store.clearContent() }
            }.disabled(store.busy || store.writing || store.user == nil)
        }
    }
    private var alerts: some View {
        Section("Notifications") {
            Toggle("Notify me of GitHub activity", isOn: $store.settings.notifications)
                .onChange(of: store.settings.notifications) {
                    if store.settings.notifications { Task { await store.notifications.enablePermission() } }
                }
            if store.settings.notifications {
                Text("macOS · " + store.notifications.permission.rawValue + " · Uses your working hours, quiet periods and snoozes.")
                ForEach(GHNotice.allCases, id: \.self) { kind in
                    Toggle(kind.rawValue, isOn: Binding(get: { store.settings.types.contains(kind) }, set: {
                        if $0 { store.settings.types.insert(kind) } else { store.settings.types.remove(kind) }
                    }))
                }
                DisclosureGroup("Repository overrides") {
                    ForEach(store.repositories.filter { store.name($0) != nil }) { repo in
                        Toggle("Mute GitHub for " + repo.name, isOn: Binding(get: {
                            store.settings.muted.contains(repo.notificationID)
                        }, set: {
                            if $0 { store.settings.muted.insert(repo.notificationID) }
                            else { store.settings.muted.remove(repo.notificationID) }
                        }))
                    }
                }
            }
        }
    }
}

struct GitHubHistory: View {
    let store: GitHubStore
    var body: some View {
        VStack {
            HStack {
                Text("GitHub operations").font(.headline)
                Spacer()
                Button("Clear GitHub History") { store.prune(clear: true) }.disabled(store.writing)
            }.padding()
            List(store.records) { entry in
                VStack(alignment: .leading) {
                    Text(entry.repo + " · " + entry.action + (entry.number.map { " #\($0)" } ?? "")).bold()
                    Text(entry.result)
                    Text(entry.start.formatted() + " → " + (entry.end?.formatted() ?? "Unconfirmed")).foregroundStyle(.secondary)
                }
            }
        }.onAppear { store.prune() }
    }
}

struct GitHubRepositoryActions: View {
    @Environment(GitHubStore.self) private var store: GitHubStore?
    let repository: Repository
    var inspector = false
    var body: some View {
        if let store, store.user != nil, let name = store.name(repository) {
            if inspector {
                Picker("GitHub association", selection: Binding(get: {
                    store.settings.remotes[repository.notificationID] ?? ""
                }, set: {
                    store.settings.remotes[repository.notificationID] = $0
                    store.tick()
                })) {
                    Text("Automatic · " + (repository.githubName() ?? name)).tag("")
                    ForEach(repository.githubRemotes.keys.sorted(), id: \.self) { remote in
                        Text(remote + " · " + (repository.githubRemotes[remote] ?? "")).tag(remote)
                    }
                }
            }
            Button("Open GitHub Dashboard") { store.open(name, .overview) }
            Button("Create Pull Request…") {
                store.open(name, .pulls)
                store.compose(.pull, repo: name, local: repository)
            }
        }
    }
}

struct GitHubRepositoryDestinations: View {
    let store: GitHubStore
    let name: String

    var body: some View {
        if store.user == nil {
            Button("Connect to GitHub…", action: store.openSettings)
            Divider()
        }
        ForEach(GHSection.allCases.dropFirst(), id: \.self) { section in
            Button(section.rawValue, systemImage: section.icon) { store.open(name, section) }
        }
        if let url = GitHubID.website("https://github.com/" + name) {
            Divider()
            Link("Open on GitHub", destination: url)
        }
    }
}

struct GitHubIndicators: View {
    let store: GitHubStore
    let repository: Repository
    var body: some View {
        if let repo = store.name(repository), let data = store.feeds[repo] {
            HStack(spacing: 9) {
                if store.settings.showIssues { count(data[.issues], .issues, repo, "issues") }
                if store.settings.showPulls { count(data[.pulls], .pulls, repo, "PRs") }
                if let tracking = repository.githubTracking, let sha = repository.tree?.head {
                    if store.settings.showRuns, let run = data[.runs]?.items.first(where: {
                        $0.isRun(for: tracking.repo, branch: tracking.branch, sha: sha)
                    }) {
                        indicator("CI " + run.phase.lowercased(), help: "Open matching workflow") {
                            store.open(repo, .runs, item: run)
                        }
                    }
                    if store.settings.showPulls, let pr = data[.pulls]?.items.first(where: {
                        $0.identifiesHead(tracking.repo, tracking.branch) && ($0.state == "open" || $0.head?.sha == sha)
                    }) {
                        indicator(pr.badge + " " + pr.branchStatus, help: "Open matching pull request") {
                            store.open(repo, .pulls, item: pr)
                        }
                    }
                }
                if store.errors[repo] != nil || data.values.contains(where: { $0.error != nil }) { Text("Stale") }
                Spacer(minLength: 0)
            }.lineLimit(1).font(.caption).padding(.horizontal, 10).padding(.bottom, 5)
        }
    }
    private func indicator(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.right").font(.caption2).accessibilityHidden(true)
            }
        }.buttonStyle(CompactActionStyle()).help(help)
    }

    @ViewBuilder private func count(_ feed: GHFeed?, _ section: GHSection, _ repo: String, _ label: String) -> some View {
        if let feed, feed.updated != nil, feed.error == nil {
            let amount = feed.openCount ?? feed.items.filter { $0.state == "open" }.count
            let text = "\(amount)" + (feed.next == nil || feed.openCount != nil ? " " : "+ ") + (amount == 1 ? String(label.dropLast()) : label)
            indicator(text, help: "Browse open " + section.rawValue.lowercased()) {
                store.settings.filters[section.rawValue] = "Open"
                store.open(repo, section)
            }
        }
    }
}
