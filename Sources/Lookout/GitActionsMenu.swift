import AppKit
import LookoutCore
import SwiftUI

enum RepositoryMenuAction: String, CaseIterable {
    case fetch = "Fetch", pull = "Pull", push = "Push", publish = "Publish Branch…"
    case commit = "Commit Changes…", stash = "Stash Changes…"
    case branches = "Manage Branches…", stashes = "Manage Stashes…"

    var symbol: String {
        switch self {
        case .fetch: GitAction.fetch.symbol
        case .pull: GitAction.pull.symbol
        case .push: GitAction.push.symbol
        case .publish: GitAction.publish.symbol
        case .commit: GitAction.commit.symbol
        case .stash, .stashes: GitAction.stash.symbol
        case .branches: GitAction.switchBranch.symbol
        }
    }

    func disabledReason(in repository: Repository, busy: Bool) -> String? {
        if repository.isUnavailable || repository.localIssue == .folderUnavailable { return "Repository unavailable." }
        if self == .branches || self == .stashes { return nil }
        if busy { return "Git operation in progress." }
        if repository.isPaused { return "Monitoring paused." }
        guard let tree = repository.tree, repository.localIssue == nil else { return "Refresh repository status first." }
        let remotes = repository.remoteLinks
        if self == .fetch { return remotes.isEmpty ? "No configured remote." : nil }
        if tree.conflicts > 0 { return "Resolve conflicts first." }
        if let warning = tree.operationWarning { return warning }
        if self != .stash && tree.branch == nil { return "Check out a local branch first." }
        if self != .commit && tree.head == nil { return "Waiting for the first commit." }
        if self == .commit || self == .stash { return tree.isClean ? "No uncommitted changes." : nil }
        if remotes.isEmpty { return "No configured remote." }
        if self == .publish {
            if repository.remote.upstream != nil || tree.upstream != nil { return "Branch already has an upstream." }
            return repository.remote.issue == .noUpstream ? nil : "Refresh repository status first."
        }
        if let issue = repository.remote.issue { return issue.label + "." }
        guard let upstream = repository.remote.upstream, upstream.remote != ".",
              remotes.contains(where: { $0.name == upstream.remote }),
              let counts = repository.remote.divergence else { return "No verified remote tracking branch." }
        if counts.isDiverged { return "Branch has diverged." }
        if self == .push { return counts.ahead > 0 ? nil : "No outgoing commits." }
        if counts.behind == 0 { return "No incoming commits." }
        return tree.isClean ? nil : "Pull requires a clean working tree."
    }
}

struct GitActionsMenu: NSViewRepresentable {
    let repository: Repository
    let busy: Bool
    let perform: (RepositoryMenuAction) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.isBordered = false
        button.controlSize = .small
        button.imagePosition = .imageOnly
        button.toolTip = "Git Actions"
        button.setAccessibilityLabel("Git Actions")
        button.addItem(withTitle: "Git Actions")
        button.item(at: 0)?.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil)
        button.menu?.autoenablesItems = false
        for action in RepositoryMenuAction.allCases {
            if action == .commit || action == .branches { button.menu?.addItem(.separator()) }
            let item = NSMenuItem(title: action.rawValue, action: #selector(Coordinator.choose(_:)), keyEquivalent: "")
            item.target = context.coordinator
            item.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
            button.menu?.addItem(item)
        }
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.menu = self
        var reasons = [String]()
        for item in button.itemArray {
            guard let action = RepositoryMenuAction(rawValue: item.title) else { continue }
            let reason = action.disabledReason(in: repository, busy: busy)
            item.isEnabled = reason == nil
            item.toolTip = reason
            item.setAccessibilityHelp(reason)
            if let reason { reasons.append(action.rawValue + " " + reason) }
        }
        button.setAccessibilityHelp(reasons.joined(separator: " "))
    }

    @MainActor final class Coordinator: NSObject {
        var menu: GitActionsMenu
        init(_ menu: GitActionsMenu) { self.menu = menu }
        @objc func choose(_ item: NSMenuItem) {
            guard let action = RepositoryMenuAction(rawValue: item.title),
                  action.disabledReason(in: menu.repository, busy: menu.busy) == nil else { return }
            menu.perform(action)
        }
    }
}
