import LookoutCore
import SwiftUI

struct IssueBranchSource {
    let issue: BranchIssue
    let title: String
    let labels: [String]
    let defaultBranch: String?

    static func matches(_ name: String, in repositories: [Repository]) -> [Repository] {
        repositories.filter { !$0.isPaused && !$0.isUnavailable && $0.githubRemotes.values.contains(name) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func start(in snapshot: BranchSnapshot, repository: Repository) -> String? {
        guard let defaultBranch else { return nil }
        let matching = repository.githubRemotes.filter { $0.value == issue.repository }
        let remotes = matching.keys.sorted()
        let preferred = [repository.remote.upstream?.remote, "origin"].compactMap { $0 }
        for remote in preferred.filter({ matching[$0] != nil }) + remotes {
            let reference = "refs/remotes/\(remote)/\(defaultBranch)"
            if snapshot.branches.contains(where: { $0.id == reference }) { return reference }
        }
        let local = "refs/heads/" + defaultBranch
        return snapshot.branches.contains(where: { $0.id == local }) ? local : nil
    }
}

struct IssueBranchChooser: View {
    let store: GitHubStore
    let item: GHItem
    @Environment(\.dismiss) private var dismiss
    @ViewState<String> private var selected = ""

    private var copies: [Repository] { IssueBranchSource.matches(item.repo, in: store.monitor.repositories) }

    var body: some View {
        let candidates = copies
        let repository = candidates.count == 1 ? candidates.first : candidates.first { $0.notificationID == selected }
        VStack(alignment: .leading, spacing: 14) {
            Label("Create Branch from Issue", systemImage: "arrow.triangle.branch").font(.title2.bold())
            Text("\(item.repo)\(item.badge) · \(item.heading)").textSelection(.enabled)
            if candidates.isEmpty {
                Text("Branch creation requires an available monitored working tree with a remote for this GitHub repository.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Local working directory", selection: $selected) {
                    Text("Choose a working directory").tag("")
                    ForEach(candidates, id: \.notificationID) { Text($0.path).tag($0.notificationID) }
                }
                .onAppear { if candidates.count == 1 { selected = candidates[0].notificationID } }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Continue…") {
                    guard let repository, let number = item.number, let issue = BranchIssue(repository: item.repo, number: number) else { return }
                    let defaultBranch = store.errors[item.repo] == nil ? store.information[item.repo]?.default_branch : nil
                    store.issueBranchItem = nil
                    store.branchAction?(.issue(.init(issue: issue, title: item.heading, labels: item.tags,
                                                     defaultBranch: defaultBranch)), repository)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(repository == nil || store.branchAction == nil)
            }
        }
        .padding(22).frame(width: 490)
    }
}

struct IssueBranchNamingSettings: View {
    let preferences: Preferences
    @ViewState<IssueBranchNaming> private var draft = .init()
    @ViewState<IssueBranchNaming?> private var checked: IssueBranchNaming?

    var body: some View {
        Section("Branches from issues") {
            TextField("Branch name template", text: $draft.template)
            TextField("Default prefix", text: $draft.defaultPrefix)
            Text("Use {prefix}, {number} and {slug}. The default prefix applies when no label suggests one.")
                .font(.caption).foregroundStyle(.secondary)
            if let example = draft.name(number: 42, title: "Improve repository search", labels: []) {
                LabeledContent("Example", value: example).font(.callout.monospaced())
            }
            Button("Save Naming Preferences") { preferences.issueBranchNaming = draft }
                .disabled(checked != draft || draft == preferences.issueBranchNaming)
        }
        .onAppear { draft = preferences.issueBranchNaming }
        .task(id: draft) {
            let candidate = draft
            let git = BranchIntelligence(git: GitClient())
            guard let example = candidate.name(number: 42, title: "Improve repository search", labels: []),
                  await git.isValidName(example), !Task.isCancelled else {
                if !Task.isCancelled { checked = nil }
                return
            }
            checked = candidate
        }
    }
}

struct LocalIssueLink: View {
    let issue: BranchIssue

    var body: some View {
        if let url = issue.url {
            Link(destination: url) {
                Label("Local issue association · \(issue.repository)#\(issue.number)", systemImage: "link")
            }
        }
    }
}
