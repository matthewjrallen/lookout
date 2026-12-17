import AppKit
import LookoutCore
import SwiftUI

@MainActor
enum LookoutClipboard {
    @discardableResult
    static func copy(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

@MainActor
final class InspectorWindows: NSObject, NSWindowDelegate {
    private var windows: [String: NSWindow] = [:]
    private var appearanceWindows: [String: NSWindow] = [:]
    private let monitor: Monitor
    private let preferences: Preferences
    private let applications: DeveloperApplications
    private let inspector: RepositoryInspector
    private let frameName: String
    private let gitOperations: GitOperationQueue?
    private let performGitAction: (GitAction, Repository) -> Void
    private let showGitHistory: () -> Void
    private let notifications: NotificationService?
    private let branches: BranchWindows?
    private var navigation: [String: InspectorNavigation] = [:]

    init(monitor: Monitor, preferences: Preferences, applications: DeveloperApplications,
         inspector: RepositoryInspector = RepositoryInspector(), frameName: String = "Repository Inspector",
         gitOperations: GitOperationQueue? = nil, performGitAction: @escaping (GitAction, Repository) -> Void = { _, _ in },
         showGitHistory: @escaping () -> Void = {}, notifications: NotificationService? = nil, branches: BranchWindows? = nil) {
        self.monitor = monitor
        self.preferences = preferences
        self.applications = applications
        self.inspector = inspector
        self.frameName = frameName
        self.gitOperations = gitOperations
        self.performGitAction = performGitAction
        self.showGitHistory = showGitHistory
        self.notifications = notifications
        self.branches = branches
    }

    @discardableResult
    func present(_ repository: Repository, action: GitAction? = nil, target: GitOperationTarget? = nil) -> NSWindow {
        let window = windows[repository.path] ?? makeWindow(repository)
        if let action, let target {
            let kind: InspectionRange.Kind = action == .pull ? .incoming : .outgoing
            navigation[repository.path]?.request = .init(kind: kind, range: InspectionRange(kind, target: target),
                                                         previewID: gitOperations?.preview?.id)
        }
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func showChanges(_ repository: Repository) {
        present(repository)
        navigation[repository.path]?.changes = UUID()
    }

    func editWebsites(for repository: Repository) {
        let parent = present(repository)
        guard parent.attachedSheet == nil else { return }
        let sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        sheet.contentViewController = NSHostingController(rootView: ThemedScene(preferences: preferences) {
            WebsiteEditor(
                repository: repository, preferences: preferences, close: { [weak parent, weak sheet] in
                    if let sheet { parent?.endSheet(sheet) }
                }
            )
        })
        parent.beginSheet(sheet)
    }

    func personalise(_ repository: Repository) {
        if let window = appearanceWindows[repository.path] {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let parent = present(repository)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        let host = NSHostingController(rootView: ThemedScene(preferences: preferences) {
            RepositoryAppearanceEditor(repository: repository, preferences: preferences, close: { [weak self, weak parent, weak window] in
                if let self { parent?.title = self.preferences.displayName(for: repository) + " — Repository Inspector" }
                window?.close()
            })
        })
        host.sizingOptions = [.minSize, .preferredContentSize]
        window.contentViewController = host
        window.title = "Personalise Repository"
        window.isReleasedWhenClosed = false
        window.setAccessibilityIdentifier("repositoryAppearance")
        window.setContentSize(NSSize(width: 575, height: 350))
        window.center()
        window.delegate = self
        appearanceWindows[repository.path] = window
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(_ repository: Repository) -> NSWindow {
        let navigation = InspectorNavigation()
        self.navigation[repository.path] = navigation
        let view = InspectorView(initial: repository, monitor: monitor, preferences: preferences,
                                 applications: applications, inspector: inspector,
                                 editWebsites: { [weak self] in self?.editWebsites(for: $0) }, navigation: navigation,
                                 gitOperations: gitOperations, performGitAction: performGitAction,
                                 showGitHistory: showGitHistory, notifications: notifications, branches: branches,
                                 personalise: { [weak self] in self?.personalise($0) })
        let host = NSHostingController(rootView: ThemedScene(preferences: preferences) { view })
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = "\(preferences.displayName(for: repository)) — Repository Inspector"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 740, height: 520)
        window.setAccessibilityIdentifier("repositoryInspector")
        window.setContentSize(NSSize(width: 1020, height: 680))
        window.center()
        window.setFrameUsingName(frameName)
        if !windows.isEmpty { window.cascadeTopLeft(from: NSPoint(x: window.frame.minX, y: window.frame.maxY)) }
        window.delegate = self
        windows[repository.path] = window
        return window
    }

    func windowDidMove(_ notification: Notification) { saveFrame(notification) }
    func windowDidResize(_ notification: Notification) { saveFrame(notification) }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if let key = appearanceWindows.first(where: { $0.value === window })?.key {
            appearanceWindows.removeValue(forKey: key)
            window.contentViewController = nil
            return
        }
        guard let key = windows.first(where: { $0.value === window })?.key else { return }
        saveFrame(notification)
        appearanceWindows[key]?.close()
        windows.removeValue(forKey: key)
        navigation.removeValue(forKey: key)
        window.contentViewController = nil
    }

    private func saveFrame(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, windows.values.contains(window) else { return }
        window.saveFrame(usingName: frameName)
    }
}

@MainActor @Observable
final class InspectorNavigation {
    struct Request: Equatable {
        let kind: InspectionRange.Kind
        let range: InspectionRange
        let previewID: UUID?
    }
    var request: Request?
    var changes = UUID()
}

struct InspectorView: View {
    let initial: Repository
    let monitor: Monitor
    @Bindable var preferences: Preferences
    let applications: DeveloperApplications
    let inspector: RepositoryInspector
    let editWebsites: (Repository) -> Void
    let navigation: InspectorNavigation
    let gitOperations: GitOperationQueue?
    let performGitAction: (GitAction, Repository) -> Void
    let showGitHistory: () -> Void
    var notifications: NotificationService? = nil
    var branches: BranchWindows?
    var personalise: ((Repository) -> Void)? = nil

    @Environment(\.themePalette) private var palette
    @ViewState<Section> private var section = .changes
    @ViewState<Int> private var reload = 0
    @ViewState<String?> private var feedback: String?
    @ViewState<String?> private var actionError: String?

    private enum Section: String, CaseIterable, Identifiable {
        case changes = "Changes", history = "History", incoming = "Incoming", outgoing = "Outgoing", branches = "Branches", details = "Details"
        var id: Self { self }

        var range: InspectionRange.Kind? { InspectionRange.Kind(rawValue: rawValue) }
    }

    private var current: Repository? { monitor.repositories.first { $0.path == initial.path } }
    private var repository: Repository {
        if let current { return current }
        var unavailable = initial
        unavailable.isUnavailable = true
        return unavailable
    }
    private var available: Bool { current != nil && !repository.isUnavailable && repository.localIssue != .folderUnavailable }

    var body: some View {
        VStack(spacing: 0) {
            header
            ThemeDivider()
            Group {
                if section == .details {
                    InspectorDetailsView(repository: repository, monitor: monitor, preferences: preferences,
                                         inspector: inspector, available: available, reload: reload,
                                         copy: copy, refresh: refresh, openWebsite: openWebsite)
                } else if !available {
                    ContentUnavailableView("Repository Unavailable", systemImage: "externaldrive.badge.exclamationmark",
                                           description: Text("Check Details for monitoring and recovery information."))
                } else if section == .branches, let branches {
                    BranchManager(initial: repository, windows: branches, embedded: true)
                } else if let kind = section.range {
                    InspectorCommitsView(repository: repository, kind: kind, inspector: inspector,
                                         options: preferences.diffOptions, reload: reload, copy: copy,
                                         confirmedRange: confirmedRange(kind), reuse: { commit in
                                             guard let branch = repository.tree?.branch else { return }
                                             let draft = preferences.commitDraft(for: repository, branch: branch)
                                             if draft == CommitDraft() {
                                                 preferences.saveCommitDraft(CommitDraft(message: commit), for: repository, branch: branch)
                                                 section = .changes
                                             } else {
                                                 feedback = "A draft is already open. Copy the message or select it from Templates."
                                             }
                                         },
                                         action: gitOperations == nil || kind == .history ? nil : {
                                            performGitAction(kind == .incoming ? .pull : .push, repository)
                                         }, actionDisabled: gitOperations?.isBusy == true || repository.isPaused ||
                                            repository.remote.divergence?.isDiverged == true)
                        .id(kind)
                } else {
                    InspectorChangesView(repository: repository, inspector: inspector, options: preferences.diffOptions,
                                         reload: reload, copy: copy, open: openChangedFile, preferences: preferences,
                                         operations: gitOperations, showOperations: branches?.activity ?? {},
                                         openTerminal: {
                                             perform { try await applications.open(.terminal, repositoryPath: repository.path) }
                                         }, publish: branches.map { windows in
                                             { windows.show(.review(.init(.publish)), repository) }
                                         }, push: { performGitAction(.push, repository) })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let feedback {
                ThemeDivider()
                Label(feedback, systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary).padding(7)
            }
        }
        .background { ThemeBackground(palette: palette) }
        .alert("Couldn’t Open Item", isPresented: Binding(get: { actionError != nil }, set: {
            if !$0 { actionError = nil }
        })) {
            Button("OK", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
        .onChange(of: navigation.changes) { section = .changes }
        .onChange(of: navigation.request, initial: true) {
            if let kind = navigation.request?.kind, let selected = Section(rawValue: kind.rawValue) {
                section = selected
            }
        }
        .task(id: feedback) {
            if feedback != nil {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { feedback = nil }
            }
        }
    }

    private func confirmedRange(_ kind: InspectionRange.Kind) -> InspectionRange? {
        guard let request = navigation.request, request.kind == kind,
              let previewID = request.previewID, gitOperations?.preview?.id == previewID else { return nil }
        return request.range
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        if preferences.repositoryDisplay.showsIcons {
                            RepositoryIdentityIcon(path: repository.path, appearance: preferences.personalisation(for: repository),
                                                   websites: preferences.websites(for: repository),
                                                   size: 28, showsColour: preferences.repositoryDisplay.showsColours)
                        }
                        Text(preferences.displayName(for: repository)).font(.title2.weight(.semibold)).lineLimit(1)
                            .foregroundStyle(palette.primaryText)
                        if let personalise {
                            Button("Personalise Repository…", systemImage: "paintbrush") { personalise(repository) }
                                .labelStyle(.iconOnly).help("Personalise Repository")
                        }
                    }
                    Text(repository.path).font(.callout).foregroundStyle(palette.secondaryText)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        .help(repository.path)
                        .contextMenu { Button("Copy Repository Path") { copy(repository.path, "Repository path copied") } }
                }
                Spacer()
                actionButtons
            }
            HStack(alignment: .top, spacing: 14) {
                summary("Branch", repository.tree?.branch ?? (repository.tree == nil ? "Unknown" : "Detached HEAD"),
                        copyValue: repository.tree?.branch)
                summary("Upstream", repository.upstreamLabel ?? "Unavailable", copyValue: repository.upstreamLabel)
                summary("Working Tree", repository.tree.map(worktreeLabel) ?? "Unknown")
                summary("Changed", repository.tree.map { String($0.changed) } ?? "—")
                summary("Incoming", comparisonCount(repository.remote.divergence?.behind))
                summary("Outgoing", comparisonCount(repository.remote.divergence?.ahead))
                summary("Comparison", repository.inspectorFreshness)
            }
            HStack {
                Picker("Inspector Section", selection: $section) {
                    ForEach(Section.allCases.filter { $0 != .branches || branches != nil }) { item in Text(item.rawValue).tag(item) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                Spacer()
                diffSettings
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    private func comparisonCount(_ count: Int?) -> String {
        guard let count else { return "—" }
        return repository.inspectorFreshness == "Local refs only" ? "\(count) local" : String(count)
    }

    private var actionButtons: some View {
        HStack(spacing: 6) {
            Button { perform { try await applications.open(.editor, repositoryPath: repository.path) } } label: {
                AppActionIcon(app: applications.selected(.editor), symbol: "chevron.left.forwardslash.chevron.right")
            }
            .help("Open in Preferred Editor").accessibilityLabel("Open in Preferred Editor")
            .disabled(!available || applications.selected(.editor) == nil)
            Button { perform { try await applications.open(.terminal, repositoryPath: repository.path) } } label: {
                AppActionIcon(app: applications.selected(.terminal), symbol: "terminal")
            }
            .help("Open in Preferred Terminal").accessibilityLabel("Open in Preferred Terminal")
            .disabled(!available || applications.selected(.terminal) == nil)
            websiteActions.quickAccess
            if let gitOperations {
                ControlGroup {
                    GitRepositoryActions(repository: repository, isBusy: gitOperations.isBusy, iconOnly: true,
                                         run: performGitAction)
                }.fixedSize()
            }
            Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh Repository").accessibilityLabel("Refresh Repository")
                .keyboardShortcut("r", modifiers: .command)
            Menu {
                Button("Open in Finder") { perform { try await applications.openInFinder(repositoryPath: repository.path) } }
                    .disabled(!available)
                if let link = repository.preferredRemoteLink?.webURL {
                    Button("Open Remote Repository") { openWebsite(link) }
                } else {
                    Menu("Open Remote Repository") {
                        ForEach(repository.remoteLinks.filter { $0.webURL != nil }) { remote in
                            Button(remote.name) { if let link = remote.webURL { openWebsite(link) } }
                        }
                    }
                    .disabled(!repository.remoteLinks.contains { $0.webURL != nil })
                }
                Divider()
                websiteActions.menuItems
                if let notifications {
                    RepositoryNotificationMenu(repository: repository, preferences: preferences, service: notifications).disabled(!available)
                }
                if gitOperations != nil { Button("Git Operation History", action: showGitHistory) }
                Divider()
                Button("Copy Repository Path") { copy(repository.path, "Repository path copied") }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuIndicator(.hidden).fixedSize()
            .help("Repository Actions").accessibilityLabel("Repository Actions")
        }
    }

    private var websiteActions: WebsiteActions {
        WebsiteActions(websites: preferences.websites(for: repository), open: openWebsite,
                       copy: copy, edit: { editWebsites(repository) })
    }

    private func openWebsite(_ url: URL) {
        perform { try await applications.openWebsite(url) }
    }

    private var diffSettings: some View {
        Menu {
            Toggle("Wrap Lines", isOn: $preferences.diffOptions.wraps)
            Toggle("Ignore Whitespace in Diffs", isOn: $preferences.diffOptions.ignoresWhitespace)
            Picker("Context Lines", selection: $preferences.diffOptions.context) {
                ForEach([0, 1, 3, 5, 10, 20], id: \.self) { Text(String($0)).tag($0) }
            }
            Picker("Font Size", selection: $preferences.diffOptions.fontSize) {
                ForEach([10, 11, 12, 13, 14, 16, 18], id: \.self) { Text("\($0) pt").tag($0) }
            }
        } label: { Label("Diff Settings", systemImage: "slider.horizontal.3") }
        .fixedSize()
    }

    private func worktreeLabel(_ tree: WorkingTree) -> String {
        if repository.isUnavailable || repository.localIssue != nil { return "Cached" }
        if tree.conflicts > 0 { return "Conflicted" }
        return tree.isClean ? "Clean" : "Modified"
    }

    private func summary(_ label: String, _ value: String, copyValue: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(palette.secondaryText)
            Text(value).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                .help(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .contextMenu {
            if let copyValue { Button("Copy \(label)") { copy(copyValue, "\(label) copied") } }
        }
    }

    private func refresh() {
        if let current {
            if current.isUnavailable { monitor.scan() }
            else { monitor.refresh(current) }
        } else {
            monitor.scan()
        }
        reload += 1
    }

    private func copy(_ value: String, _ message: String) {
        if LookoutClipboard.copy(value) { feedback = message }
    }

    private func openChangedFile(_ file: InspectedFile, reveal: Bool) {
        let url = file.path.fileURL(in: repository.path)
        perform {
            if reveal { try await applications.revealFile(url) }
            else { try await applications.openFileInEditor(url) }
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() }
            catch { actionError = error.localizedDescription }
        }
    }
}

extension Repository {
    var upstreamLabel: String? { remote.upstream?.label ?? tree?.upstream }

    var inspectorFreshness: String {
        if remote.divergence == nil { return "Unknown" }
        if isUnavailable || isPaused || localIssue != nil || remote.isStale { return "Stale" }
        if remote.upstream?.remote == "." { return "Local branch" }
        if remote.checkedAt == nil { return "Local refs only" }
        return "Current"
    }
}

struct InspectorProblem: View {
    let title: String
    let message: String
    var body: some View {
        ContentUnavailableView(title, systemImage: "exclamationmark.circle", description: Text(message))
    }
}
