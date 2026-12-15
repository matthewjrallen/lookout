import AppKit
import LookoutCore
import SwiftUI

enum BranchPage {
    case branches, stashes, review(BranchRequest), issue(IssueBranchSource), commit(InspectedCommit)

    var title: String {
        switch self {
        case .branches: "Branch Manager"
        case .stashes: "Stash Manager"
        case .review(let request): request.action.rawValue
        case .issue: "Create Branch from Issue"
        case .commit(let commit): "Inspect Commit · " + commit.shortHash
        }
    }
}

@MainActor
final class BranchWindows: NSObject, NSWindowDelegate {
    weak var github: GitHubStore?
    let monitor: Monitor
    let preferences: Preferences
    let queue: GitOperationQueue
    let applications: DeveloperApplications
    let handoff: () -> Void
    let inspect: (Repository) -> Void
    let activity: () -> Void
    let inspector: RepositoryInspector
    private var windows: [String: NSWindow] = [:]

    init(monitor: Monitor, preferences: Preferences, queue: GitOperationQueue, applications: DeveloperApplications,
         handoff: @escaping () -> Void, inspect: @escaping (Repository) -> Void, activity: @escaping () -> Void) {
        self.monitor = monitor
        self.preferences = preferences
        self.queue = queue
        self.applications = applications
        self.handoff = handoff
        self.inspect = inspect
        self.activity = activity
        inspector = queue.inspector
    }

    func fetch(_ repository: Repository, remote: String?) {
        queue.request(.fetch, repository: repository, remote: remote)
        activity()
    }

    @discardableResult
    func show(_ page: BranchPage, _ repository: Repository) -> NSWindow {
        handoff()
        let review: Bool
        switch page {
        case .review, .issue: review = true
        default: review = false
        }
        let key = repository.notificationID + (review ? UUID().uuidString : page.title)
        if let window = windows[key] {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return window
        }
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        let host = NSHostingController(rootView: ThemedScene(preferences: preferences) {
            switch page {
            case .branches: BranchManager(initial: repository, windows: self).environment(github)
            case .stashes: StashManager(initial: repository, windows: self)
            case .review(let request):
                BranchConfirmation(repository: repository, windows: self, initial: request, close: { [weak window] in window?.close() })
            case .issue(let source):
                BranchConfirmation(repository: repository, windows: self, initial: .init(.create),
                                   close: { [weak window] in window?.close() }, issueSource: source)
            case .commit(let commit):
                InspectorCommitView(repository: repository.path, commit: commit, inspector: self.inspector,
                                    options: self.preferences.diffOptions, reload: 0, copy: { value, _ in LookoutClipboard.copy(value) })
            }
        })
        host.sizingOptions = []
        window.contentViewController = host
        window.title = "\(repository.name) — \(page.title)"
        window.isReleasedWhenClosed = false
        window.contentMinSize = review ? NSSize(width: 490, height: 402) : NSSize(width: 720, height: 480)
        window.setContentSize(review ? NSSize(width: 548, height: 500) : NSSize(width: 928, height: 610))
        window.center()
        window.delegate = self
        windows[key] = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== window }
        window.contentViewController = nil
    }

    func current(_ initial: Repository) -> Repository {
        if let live = monitor.repositories.first(where: { $0.notificationID == initial.notificationID }) { return live }
        var missing = initial
        missing.isUnavailable = true
        return missing
    }
}

extension Repository {
    var branchTitle: String {
        tree?.branch ?? tree?.head.map { "Detached HEAD · " + $0.prefix(9) } ?? "Unknown"
    }

    var trackingFreshness: String {
        let fetch = lastExplicitFetch.map { "Last explicit fetch here " + $0.formatted() } ?? "No recorded explicit fetch"
        return "Local tracking refs may be stale. " + fetch + "."
    }

    var offersPublish: Bool {
        remote.issue == .noUpstream && tree?.head != nil && tree?.branch != nil && !remoteLinks.isEmpty &&
            tree?.operationWarning == nil && tree?.conflicts == 0 && !isPaused && !isUnavailable
    }
}

struct BranchCommands: View {
    let windows: BranchWindows
    let repository: Repository
    var dismiss: () -> Void = {}
    var count: String {
        windows.preferences.branches.showCounts ? " (\(repository.tree?.stashCount ?? 0))" : ""
    }

    var body: some View {
        Button("Create New Branch…", systemImage: "plus.circle") { open(.review(.init(.createSwitch))) }
            .disabled(blocked)
        if repository.offersPublish {
            Button("Publish Branch…", systemImage: "arrow.up.circle") { open(.review(.init(.publish))) }
                .disabled(blocked)
        }
        Button("Manage Branches…", systemImage: "arrow.triangle.branch") { open(.branches) }
        Button("Manage Stashes" + count + "…", systemImage: "archivebox") { open(.stashes) }
    }

    private var blocked: Bool {
        repository.tree?.operationWarning != nil || repository.tree?.head == nil || repository.tree?.conflicts != 0 ||
            windows.queue.isBusy || repository.isUnavailable || repository.isPaused
    }

    private func open(_ page: BranchPage) {
        dismiss()
        windows.show(page, repository)
    }
}

struct RemoteRefresh: View {
    let windows: BranchWindows
    let repository: Repository
    var dismiss: () -> Void = {}
    var body: some View {
        Group {
            if repository.remoteLinks.count > 1 {
                Menu("Refresh Remote Branches", systemImage: "arrow.clockwise") {
                    ForEach(repository.remoteLinks) { remote in
                        Button(remote.name) { dismiss(); windows.fetch(repository, remote: remote.name) }
                    }
                }.fixedSize()
            } else {
                Button("Refresh Remote Branches", systemImage: "arrow.clockwise") {
                    dismiss()
                    windows.fetch(repository, remote: nil)
                }
            }
        }.disabled(repository.remoteLinks.isEmpty || repository.isPaused || windows.queue.isBusy)
    }
}

struct BranchSelector: View {
    let windows: BranchWindows
    let repository: Repository
    let dismiss: () -> Void
    @ViewState<String> private var search = ""
    @ViewState<BranchSnapshot?> private var snapshot = nil
    @ViewState<String?> private var error = nil
    @ViewState<String?> private var selection = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BranchSearch(text: $search, move: move, submit: {
                if let selected = matches.first(where: { $0.id == selection }) ?? matches.first(where: canChoose) { choose(selected) }
            }, cancel: dismiss).frame(height: 24)
            if let snapshot {
                if let warning = snapshot.warning { Label(warning, systemImage: "exclamationmark.triangle").font(.caption) }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            let list = matches
                            ForEach(Array(list.enumerated()), id: \.element.id) { index, branch in
                                if index == 0 || group(list[index - 1]) != group(branch) {
                                    Text(group(branch)).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 4)
                                }
                                Button { choose(branch) } label: {
                                    HStack {
                                        Image(systemName: snapshot.current?.id == branch.id ? "checkmark" : branch.local ? "arrow.triangle.branch" : "cloud")
                                            .frame(width: 15)
                                        Text(branch.name).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        if branch.id == snapshot.comparison?.id { Image(systemName: "star") }
                                        if branch.occupied && branch != snapshot.current { Image(systemName: "lock") }
                                    }.padding(5).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).help(branch.label)
                                .background(selection == branch.id ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                                .disabled(!canChoose(branch)).id(branch.id)
                            }
                            if list.isEmpty { Text("No matching branches").foregroundStyle(.secondary) }
                        }
                    }
                    .onChange(of: selection) { if let selection { proxy.scrollTo(selection) } }
                }
                .frame(height: min(265, CGFloat(matches.count * 29 + 52)))
            } else if let error { Text(error) } else { ProgressView().controlSize(.small) }
            Text(repository.trackingFreshness).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            BranchCommands(windows: windows, repository: repository, dismiss: dismiss)
            RemoteRefresh(windows: windows, repository: repository, dismiss: dismiss)
        }
        .buttonStyle(.borderless)
        .padding(13).frame(width: 330)
        .onExitCommand(perform: dismiss)
        .onChange(of: search) { selection = matches.first(where: canChoose)?.id }
        .task(id: repository.localCheckedAt) {
            do {
                let value = try await windows.queue.intelligence.snapshot(repository, rules: windows.preferences.branches.rules(repository),
                                                                          includeMerged: false)
                guard !Task.isCancelled else { return }
                snapshot = value
                error = nil
            } catch { if !Task.isCancelled { snapshot = nil; self.error = error.localizedDescription } }
        }
    }

    private var matches: [BranchInfo] {
        (snapshot?.branches ?? []).filter { search.isEmpty || $0.name.localizedStandardContains(search) }
    }
    private func group(_ branch: BranchInfo) -> String { branch.local ? "Local" : "Remote · " + (branch.remote ?? "Unknown") }
    private func canChoose(_ branch: BranchInfo) -> Bool {
        snapshot?.warning == nil && !windows.queue.isBusy && !branch.occupied && (branch.local || branch.remote != nil)
    }
    private func move(_ delta: Int) {
        let list = matches.filter(canChoose)
        guard !list.isEmpty else { return }
        let index = list.firstIndex { $0.id == selection } ?? (delta > 0 ? -1 : 0)
        selection = list[(index + delta + list.count) % list.count].id
    }
    private func choose(_ branch: BranchInfo) {
        guard canChoose(branch) else { return }
        dismiss()
        windows.show(.review(branch.switchRequest), repository)
    }
}

extension BranchInfo {
    var switchRequest: BranchRequest {
        var request = BranchRequest(local ? .switchBranch : .track, name: suggestedName)
        request.start = id
        return request
    }
}

// The parent popover can still own the field editor when SwiftUI first appears.
// Transfer focus once the selector has an actual window, including in accessory mode.
private struct BranchSearch: NSViewRepresentable {
    @Binding var text: String
    let move: (Int) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    final class Field: NSSearchField {
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard let window else { return }
            // A transient parent popover can consume Return before it reaches
            // the field editor. Limit the interception to this active search.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let owner = self.delegate as? Coordinator,
                      self.window?.isKeyWindow == true, event.window === self.window,
                      let editor = self.currentEditor() as? NSTextView, !editor.hasMarkedText(),
                      event.modifierFlags.intersection([.option, .control, .command, .shift]).isEmpty else { return event }
                switch event.keyCode {
                case 36, 76:
                    if !event.isARepeat { DispatchQueue.main.async(execute: owner.parent.submit) }
                case 125: owner.parent.move(1)
                case 126: owner.parent.move(-1)
                case 53: DispatchQueue.main.async(execute: owner.parent.cancel)
                default: return event
                }
                return nil
            }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, window.isVisible else { return }
                window.makeKey()
                window.makeFirstResponder(self)
            }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: BranchSearch
        init(_ parent: BranchSearch) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSSearchField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.insertNewline(_:)):
                // Finish the field editor command before tearing down its popover.
                let submit = parent.submit
                DispatchQueue.main.async { submit() }
            case #selector(NSResponder.cancelOperation(_:)):
                let cancel = parent.cancel
                DispatchQueue.main.async { cancel() }
            default: return false
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.placeholderString = "Search branches"
        field.setAccessibilityLabel("Search branches")
        field.delegate = context.coordinator
        return field
    }
    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }
}
