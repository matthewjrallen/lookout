import SwiftUI
import LookoutCore

struct PopoverView: View {
    let monitor: Monitor
    let updates: Updates
    let addFolder: () -> Void
    let settings: () -> Void
    let about: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 17).padding(.vertical, 14)
            Divider()
            if monitor.repositories.isEmpty && (monitor.gitAvailable || monitor.folders.isEmpty) {
                placeholder
            } else {
                if !monitor.repositories.isEmpty { overview.padding(.horizontal, 16).padding(.vertical, 11) }
                if !monitor.gitAvailable {
                    banner("Git is unavailable", "Install Git to check your repositories.", icon: "exclamationmark.circle")
                } else if !monitor.repositories.isEmpty && monitor.repositories.contains(where: { !$0.isPaused && $0.remote.issue?.isConfiguration != true })
                    && monitor.repositories.filter({ !$0.isPaused }).allSatisfy({ !$0.isSynchronized &&
                    ($0.remote.divergence == nil || $0.remote.needsRemoteCheck || $0.remote.isStale) }) {
                    banner("Remote status is unavailable", "See each repository for its upstream or check status.",
                           icon: "cloud.slash")
                }
                if !monitor.repositories.isEmpty { repositoryList }
            }
            Divider()
            footer.padding(.horizontal, 16).padding(.vertical, 9)
        }
        .frame(width: 426)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().aspectRatio(contentMode: .fit).frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Lookout").font(.headline)
                Text("\(monitor.repositories.count) repositories · \(monitor.summary.attention) need attention")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: monitor.refresh) {
                Image(systemName: "arrow.clockwise").frame(width: 20, height: 20)
            }
            .help("Refresh repositories")
            .accessibilityLabel("Refresh repositories")
            .disabled(monitor.isRefreshing || monitor.folders.isEmpty)
            Button(action: settings) {
                Image(systemName: "gearshape").frame(width: 20, height: 20)
            }
            .help("Lookout Settings")
            .accessibilityLabel("Lookout Settings")
        }
        .buttonStyle(.borderless)
    }

    private var overview: some View {
        let summary = monitor.summary
        return HStack(spacing: 6) {
            metric("Uncommitted", count: summary.uncommitted, icon: "pencil.line", color: .orange)
            metric("To push", count: summary.outgoing, icon: "arrow.up", color: .purple)
            metric("To pull", count: summary.incoming, icon: "arrow.down", color: .blue)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Repository overview")
    }

    private func metric(_ label: String, count: Int, icon: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(color).accessibilityHidden(true)
            Text(count.formatted()).fontWeight(.semibold).monospacedDigit()
            Text(label).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.caption)
        .frame(maxWidth: .infinity, minHeight: 30)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) repositories · \(label)")
    }

    private var repositoryList: some View {
        let needs = monitor.repositories.filter(\.needsAttention)
        let current = monitor.repositories.filter(\.isSynchronized)
        let unknown = monitor.repositories.filter { !$0.isPaused && !$0.needsAttention && !$0.isSynchronized }
        let paused = monitor.repositories.filter(\.isPaused)
        // Cap the viewport while keeping short lists compact and expandable by scrolling.
        let sectionCount = [needs, current, unknown, paused].filter { !$0.isEmpty }.count
        let height = min(CGFloat(360), CGFloat(monitor.repositories.count * 70 + sectionCount * 23 + 12))
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 11) {
                section("Needs attention", repositories: needs)
                section("Up to date", repositories: current)
                section("Other repositories", repositories: unknown)
                section("Paused", repositories: paused)
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .frame(height: height)
    }

    @ViewBuilder private func section(_ title: String, repositories: [Repository]) -> some View {
        if !repositories.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader).padding(.bottom, 4)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(repositories) { repository in
                        if repository.id != repositories.first?.id { Divider().padding(.leading, 10) }
                        RepositoryRow(repository: repository)
                            .contentShape(Rectangle())
                            .contextMenu {
                                Button(repository.isPaused ? "Resume Monitoring" : "Pause Monitoring") {
                                    monitor.setPaused(repository.path, !repository.isPaused)
                                }
                                Button("Exclude Repository") { monitor.exclude(repository.path) }
                            }
                    }
                }
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var placeholder: some View {
        let fresh = monitor.folders.isEmpty
        let unavailable = monitor.folders.contains { $0.availability == .unavailable || $0.availability == .partial }
        let title = fresh ? "Add a folder to get started" : monitor.isRefreshing ? "Looking for repositories"
            : unavailable ? "Some folders are unavailable" : "No Git repositories found"
        let message = fresh ? "Choose a folder such as Developer. Lookout will find the Git repositories inside it."
            : monitor.isRefreshing ? "Scanning your monitored folders and their subfolders."
            : unavailable ? "Check the monitored folders in Settings and refresh when they’re available."
            : "Choose another folder or refresh after creating a repository."
        return VStack(spacing: 9) {
            Image(systemName: unavailable && !monitor.isRefreshing ? "folder.badge.questionmark" : "folder")
                .font(.system(size: 27, weight: .light)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 280)
            if !monitor.isRefreshing || fresh {
                Button(action: unavailable && !fresh ? settings : addFolder) {
                    Label(unavailable && !fresh ? "Monitored Folders" : "Add Folder…",
                          systemImage: unavailable && !fresh ? "gearshape" : "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }

    private func banner(_ title: String, _ message: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(message).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .padding(9)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, 16).padding(.bottom, 10)
        .padding(.top, monitor.repositories.isEmpty ? 10 : 0)
    }

    private var footer: some View {
        HStack(spacing: 7) {
            if monitor.isRefreshing {
                ProgressView().controlSize(.small).scaleEffect(0.72)
                    .accessibilityHidden(true)
                Text(monitor.checkedCount == 0 ? "Refreshing…" : "Refreshing · \(monitor.checkedCount)/\(monitor.repositories.count)")
                    .accessibilityLabel("Refreshing repositories")
            } else {
                Image(systemName: "clock").accessibilityHidden(true)
                if let checked = monitor.lastChecked {
                    Text("Last checked \(checked.formatted(date: .omitted, time: .shortened))")
                        .help(checked.formatted(date: .abbreviated, time: .standard))
                } else {
                    Text("No successful check yet")
                }
            }
            Spacer()
            Menu {
                Button("Check for Updates…", action: updates.check).disabled(!updates.canCheck)
                Button("Settings…", action: settings)
                Button("About Lookout", action: about)
                Divider()
                Button("Quit Lookout") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Lookout actions")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private struct RepositoryRow: View {
    let repository: Repository

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Text(repository.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                if repository.layout?.kind == .worktree {
                    typeIndicator("Linked worktree", icon: "arrow.triangle.branch")
                } else if repository.layout?.kind == .submodule {
                    typeIndicator("Git submodule", icon: "square.stack")
                }
                Spacer(minLength: 4)
                if let branch = repository.tree?.branchLabel {
                    Label(branch, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            HStack(spacing: 9) {
                if let tree = repository.tree, !tree.isClean {
                    mark("\(tree.changed) \(tree.changed == 1 ? "file" : "files") changed",
                         "pencil.line", .orange,
                         detail: "\(tree.staged) staged · \(tree.unstaged) unstaged · \(tree.untracked) untracked")
                }
                if let counts = repository.remote.divergence {
                    if counts.ahead > 0 { mark("\(counts.ahead) to push", "arrow.up", .purple) }
                    if counts.behind > 0 { mark("\(counts.behind) to pull", "arrow.down", .blue) }
                    if counts.isDiverged { mark("Diverged", "arrow.triangle.branch", .secondary) }
                }
                if repository.isSynchronized { mark("Clean and synchronised", "checkmark.circle.fill", .green) }
            }
            if let tree = repository.tree, !tree.isClean {
                Text("\(tree.staged) staged · \(tree.unstaged) unstaged · \(tree.untracked) untracked")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let conflicts = repository.tree?.conflicts, conflicts > 0 {
                mark("\(conflicts) \(conflicts == 1 ? "conflict" : "conflicts")", "exclamationmark.circle.fill", .red)
            }
            if repository.isPaused {
                mark(repository.localCheckedAt == nil ? "Paused" : "Paused · cached status", "pause.circle", .secondary)
            }
            if repository.isUnavailable {
                mark("Repository unavailable", "folder.badge.questionmark", .secondary)
            } else if let issue = repository.localIssue {
                mark(issue.label, "exclamationmark.circle", issue == .folderUnavailable ? .secondary : .red)
            }
            if let issue = repository.remote.issue {
                let detail = repository.remote.isStale ? "\(issue.label) · stale" : issue.label
                mark(detail, "cloud.slash", .secondary)
            } else if !repository.isPaused && !repository.isUnavailable
                        && (repository.remote.divergence == nil || repository.remote.needsRemoteCheck) && repository.localIssue == nil {
                mark("Remote status unknown", "cloud", .secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .help(tooltip)
        .accessibilityElement(children: .combine)
    }

    private var tooltip: String {
        var lines = [repository.path]
        if let upstream = repository.remote.upstream?.label ?? repository.tree?.upstream {
            lines.append("Upstream · \(upstream)")
        }
        lines.append("Last successful local check · " + (repository.localCheckedAt?.formatted() ?? "Never"))
        lines.append("Last successful remote fetch · " + (repository.remote.checkedAt?.formatted() ?? "Never"))
        if repository.remote.divergence != nil {
            lines.append(repository.remote.comparisonIsLocal ? "Compared with locally observed upstream" : "Compared with fetched upstream")
        }
        if repository.isPaused || repository.isUnavailable { lines.append("Showing the last available status") }
        return lines.joined(separator: "\n")
    }

    private func typeIndicator(_ title: String, icon: String) -> some View {
        Image(systemName: icon).font(.caption).foregroundStyle(.secondary)
            .accessibilityLabel(title).help(title)
    }

    private func mark(_ title: String, _ icon: String, _ color: Color, detail: String? = nil) -> some View {
        Label {
            Text(title).lineLimit(1)
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
        .font(.caption)
        .help(detail ?? title)
    }
}
