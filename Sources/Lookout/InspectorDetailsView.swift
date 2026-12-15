import LookoutCore
import SwiftUI

struct InspectorValue: View {
    let label: String
    let value: String?
    let monospaced: Bool
    let copy: (String, String) -> Void

    init(_ label: String, _ value: String?, monospaced: Bool = false, copy: @escaping (String, String) -> Void) {
        self.label = label
        self.value = value
        self.monospaced = monospaced
        self.copy = copy
    }

    var body: some View {
        GridRow(alignment: .top) {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value ?? "—")
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .accessibilityLabel(label).accessibilityValue(value ?? "Unavailable")
                .contextMenu {
                    if let value { Button("Copy \(label)") { copy(value, "\(label) copied") } }
                }
        }
    }
}

struct InspectorDetailsView: View {
    let repository: Repository
    let monitor: Monitor
    let preferences: Preferences
    let inspector: RepositoryInspector
    let available: Bool
    let reload: Int
    let copy: (String, String) -> Void
    let refresh: () -> Void
    let openWebsite: (URL) -> Void

    @Environment(\.themePalette) private var palette
    @ViewState<InspectionDetails?> private var detail: InspectionDetails?
    @ViewState<String?> private var failure: String?

    private struct Request: Equatable {
        let reload: Int
        let checked: Date?
        let available: Bool
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                diagnostics
                GitHubRepositoryActions(repository: repository, inspector: true)
                group("General") {
                    value("Repository", repository.name)
                    value("Repository Path", repository.path)
                    value("Monitored Root", monitor.folders.filter { $0.repositories.contains(repository.path) }
                        .max(by: { $0.path.utf8.count < $1.path.utf8.count })?.path)
                    value("Git Directory", repository.layout?.directory)
                    value("Shared Git Directory", repository.layout?.commonDirectory)
                    value("Type", repository.layout.map { layout in
                        switch layout.kind {
                        case .repository: "Working tree"
                        case .worktree: "Linked worktree"
                        case .submodule: "Submodule"
                        }
                    })
                    value("Shallow History", detail.map { $0.isShallow ? "Yes" : "No" })
                }
                group("Branch") {
                    value("Branch Name", repository.tree?.branch)
                    if let branch = repository.tree?.branch, let issue = preferences.issue(for: repository, branch: branch) {
                        LocalIssueLink(issue: issue)
                    }
                    value("HEAD", repository.tree?.head, monospaced: true)
                    value("Detached HEAD", repository.tree.map { $0.branch == nil ? "Yes" : "No" })
                    value("Upstream Branch", repository.upstreamLabel)
                    value("Upstream Remote", repository.remote.upstream?.remote)
                    value("Ahead", repository.remote.divergence.map { String($0.ahead) })
                    value("Behind", repository.remote.divergence.map { String($0.behind) })
                }
                group("Activity") {
                    value("Last Local Commit", formatted(repository.lastCommit))
                    value("Last Successful Local Check", formatted(repository.localCheckedAt))
                    value("Last Successful Remote Check", formatted(repository.remote.checkedAt))
                    if let fetched = repository.lastExplicitFetch { value("Last Explicit Fetch", formatted(fetched)) }
                    value("Last Remote Check Attempt", formatted(repository.remote.attemptedAt))
                }
                group("Monitoring") {
                    RepositoryMonitoringView(monitor: monitor, preferences: preferences, repository: repository)
                    value("Monitoring", repository.isPaused ? "Paused" : available ? "Active" : "Unavailable")
                    value("Local Interval", duration(preferences.intervals.local))
                    value("Remote Interval", duration(preferences.intervals.remote))
                    value("Discovery Interval", duration(preferences.intervals.discovery))
                    value("Filesystem Events", preferences.filesystemMonitoring ? "On" : "Off")
                    value("Comparison", repository.inspectorFreshness)
                    value("Retry After", formatted(repository.remote.retryAfter))
                }
                remotes
            }
            .frame(maxWidth: 920, alignment: .leading)
            .padding(16)
        }
        .task(id: Request(reload: reload, checked: repository.localCheckedAt, available: available)) {
            guard available else { detail = nil; failure = nil; return }
            do {
                let latest = try await inspector.details(in: repository.path)
                guard !Task.isCancelled else { return }
                detail = latest
                failure = nil
            } catch {
                guard !Task.isCancelled else { return }
                detail = nil
                failure = error.localizedDescription
            }
        }
    }

    private var diagnostics: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                    Label(message, systemImage: "info.circle").fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Refresh Repository", action: refresh)
                    Button("Copy Diagnostics") { copy(diagnosticsText, "Diagnostics copied") }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: { Label("Diagnostics", systemImage: "stethoscope").font(.headline) }
    }

    @ViewBuilder private var remotes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Remotes").font(.headline)
            if let detail {
                if detail.remotes.isEmpty { Text("No remotes configured.").foregroundStyle(.secondary) }
                ForEach(detail.remotes) { remote in
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                        value("Name", remote.name)
                        ForEach(Array(remote.fetch.enumerated()), id: \.offset) { _, link in value("Fetch URL", link.copyURL) }
                        ForEach(Array(remote.push.enumerated()), id: \.offset) { _, link in value("Push URL", link.copyURL) }
                        if let url = remote.fetch.compactMap(\.webURL).first {
                            GridRow(alignment: .top) {
                                Text("Repository Web URL").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                                Button(url.absoluteString) { openWebsite(url) }
                                    .buttonStyle(.link)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contextMenu {
                                        Button("Copy Repository Web URL") { copy(url.absoluteString, "Repository web URL copied") }
                                    }
                            }
                        }
                    }
                    ThemeDivider()
                }
            } else if available && failure == nil {
                ProgressView("Reading repository details…").controlSize(.small)
            } else {
                Text("Remote details are unavailable.").foregroundStyle(.secondary)
            }
        }
    }

    private var messages: [String] {
        var messages: [String] = []
        if !available { messages.append(advice(.folderUnavailable)) }
        if let local = repository.localIssue, local != .folderUnavailable { messages.append(advice(local)) }
        if let remote = repository.remote.issue { messages.append(advice(remote)) }
        if repository.inspectorFreshness == "Stale" { messages.append("The comparison uses previously available data.") }
        if repository.isPaused { messages.append("Resume monitoring from the repository’s menu to request a fresh remote check.") }
        if detail?.isShallow == true { messages.append("Shallow history can omit older commits and first-parent diffs.") }
        if let failure { messages.append("Git details could not be read. \(failure)") }
        return messages.isEmpty ? ["No monitoring errors reported."] : messages
    }

    private func advice(_ issue: CheckIssue) -> String {
        let next: String
        switch issue {
        case .gitUnavailable: next = "Install Git or Apple Command Line Tools, then relaunch Lookout."
        case .folderUnavailable: next = "Check that the working tree still exists, reconnect its volume and check folder permissions."
        case .localFailure: next = "Check that Git recognises this working tree and that its metadata is readable."
        case .timedOut: next = "Check the repository volume or network connection and try refreshing again."
        case .authentication: next = "Check your Git credential helper or SSH key and access to the upstream."
        case .remoteUnavailable: next = "Check the remote configuration, connectivity and server availability."
        case .noRemote: next = "Check the configured remote in your Git client."
        case .noUpstream: next = "Configure a tracking branch in your Git client to see incoming and outgoing commits."
        case .detached: next = "History follows this commit. Branch comparison requires a checked-out tracking branch."
        case .unborn: next = "History and branch comparison become available after the first commit."
        case .upstreamUnavailable: next = "Check whether the configured branch still exists and whether its history is available locally."
        case .upstreamMissing: next = "Check the remote, then choose a new upstream or publish a branch if appropriate."
        case .dns: next = "Check the remote hostname, DNS and any required VPN or proxy."
        case .ssh: next = "Check the SSH host, host key and SSH configuration."
        case .network: next = "Check the connection, VPN or proxy and whether the server is reachable."
        }
        return issue.label + ". " + next
    }

    private var diagnosticsText: String {
        (["Lookout repository diagnostics", "Comparison: \(repository.inspectorFreshness)",
          "Last successful local check: \(formatted(repository.localCheckedAt) ?? "Unavailable")",
          "Last successful remote check: \(formatted(repository.remote.checkedAt) ?? "Unavailable")",
          "Last remote check attempt: \(formatted(repository.remote.attemptedAt) ?? "Unavailable")",
          "Retry after: \(formatted(repository.remote.retryAfter) ?? "Unavailable")"] + messages)
            .joined(separator: "\n")
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(palette.primaryText)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5, content: content)
        }
    }

    private func value(_ label: String, _ value: String?, monospaced: Bool = false) -> InspectorValue {
        InspectorValue(label, value, monospaced: monospaced, copy: copy)
    }

    private func formatted(_ date: Date?) -> String? {
        date?.formatted(date: .abbreviated, time: .standard)
    }

    private func duration(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
    }
}
