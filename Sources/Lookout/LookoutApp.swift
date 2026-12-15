import AppKit
import Carbon
import KeyboardShortcuts
import LookoutCore
import SwiftUI

@main
@MainActor
enum LookoutApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = Preferences(
        previewDefault: Bundle.main.object(forInfoDictionaryKey: "LookoutDefaultPreRelease") as? Bool ?? true
    )
    private let git = GitClient()
    private lazy var monitor = Monitor(preferences: preferences, checker: git)
    private lazy var gitOperations: GitOperationQueue = {
        let queue = GitOperationQueue(monitor: monitor, service: GitOperationService(git: git), preferences: preferences)
        queue.didPush = { [weak self] repository in
            guard let self, github.name(repository) != nil else { return }
            github.refresh(manual: false)
        }
        return queue
    }()
    private let gitWindow = GitOperationsWindow()
    private lazy var updates = Updates(preferences: preferences)
    private let login = LoginRegistration()
    private let applications = DeveloperApplications()
    private let keyboard = PopoverKeyboard()
    private lazy var repositoryState: MainRepositoryState = {
        let state = MainRepositoryState()
        state.filter = preferences.repositoryFilters.status
        return state
    }()
    private let settingsNavigation = SettingsNavigation()
    private let summarySelection = NotificationSummarySelection()
    private lazy var notificationDelivery = MacNotificationDelivery()
    private lazy var notificationService = NotificationService(monitor: monitor, preferences: preferences,
                                                               delivery: notificationDelivery)
    private lazy var github = GitHubStore(monitor: monitor, preferences: preferences, notifications: notificationService)
    private var githubWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var summaryWindow: NSWindow?
    private var pendingNotificationActions: [NotificationDestination] = []
    private var launched = false
    private lazy var mainWindow = MainWindowPresentation(
        keyboard: keyboard, dockAction: { [weak self] in self?.redock() },
        closed: { [weak self] in self?.returnToMenuBar() }
    )
    private lazy var popoverPresentation = PopoverPresentation(keyboard: keyboard)
    private var statusItem: NSStatusItem?
    private var menuBarArtwork: MenuBarArtwork?
    private var settingsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private lazy var branches: BranchWindows = BranchWindows(
        monitor: monitor, preferences: preferences, queue: gitOperations, applications: applications,
        handoff: { [weak self] in self?.popoverPresentation.closeForWindowPresentation() },
        inspect: { [weak self] in self?.inspectors.showChanges($0) },
        activity: { [weak self] in self?.showGitOperations(.activity) }
    )
    private lazy var inspectors: InspectorWindows = InspectorWindows(
        monitor: monitor, preferences: preferences, applications: applications, inspector: RepositoryInspector(git: git),
        gitOperations: gitOperations, performGitAction: { [weak self] in self?.requestGitAction($0, repository: $1) },
        showGitHistory: { [weak self] in self?.showGitOperations(.history) },
        notifications: notificationService, branches: branches
    )

    func applicationWillFinishLaunching(_ notification: Notification) {
        notificationDelivery.onResponse = { [weak self] in self?.handleNotification($0) }
        notificationDelivery.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installApplicationMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.button?.action = #selector(statusItemClicked)
        item.button?.target = self
        popoverPresentation.popover.contentViewController = NSHostingController(rootView: mainInterface(standalone: false))
        updates.bringForward = { [weak self] in
            self?.popoverPresentation.closeForWindowPresentation()
            NSApp.activate()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleLookout) { [weak self] in self?.toggleMainInterface() }
        observeStatus()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didMountNotification, object: nil)
        workspace.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didUnmountNotification, object: nil)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(clockChanged), name: .NSSystemClockDidChange, object: nil)
        center.addObserver(self, selector: #selector(clockChanged), name: .NSSystemTimeZoneDidChange, object: nil)
        github.present = { [weak self] in self?.showGitHub() }
        github.openSettings = { [weak self] in
            self?.settingsNavigation.select(.github)
            self?.openSettings()
        }
        github.branchAction = { [weak self] in self?.branches.show($0, $1) }
        branches.github = github
        gitWindow.github = github
        monitor.start()
        github.start()
        notificationService.start()
        updates.start()
        launched = true
        if preferences.mainInterface.opensWindow(lastWasStandalone: preferences.lastInterfaceWasStandalone,
                                                launchedAtLogin: Self.launchedAtLogin) {
            undock()
        }
        drainNotificationActions()
    }

    private static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        let marker = AEKeyword(keyAELaunchedAsLogInItem)
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == marker
            || event.paramDescriptor(forKeyword: marker) != nil
    }

    private func mainInterface(standalone: Bool) -> some View {
        let view = PopoverView(
            monitor: monitor, updates: updates, preferences: preferences, applications: applications,
            keyboard: keyboard, dismiss: { [weak self] in self?.dismissMainInterface() }, addFolder: { [weak self] in self?.selectFolders() },
            settings: { [weak self] in self?.openSettings() }, about: { [weak self] in self?.openAbout() },
            editWebsites: { [weak self] repository in
                self?.popoverPresentation.closeForWindowPresentation()
                self?.inspectors.editWebsites(for: repository)
            },
            inspect: { [weak self] in self?.inspect($0) },
            commitChanges: { [weak self] repository in
                self?.popoverPresentation.closeForWindowPresentation()
                self?.inspectors.showChanges(repository)
            },
            gitOperations: gitOperations,
            performGitAction: { [weak self] in self?.requestGitAction($0, repository: $1) },
            showGitOperations: { [weak self] history in self?.showGitOperations(history ? .history : .activity) },
            interaction: repositoryState, standalone: standalone, undock: { [weak self] in self?.undock() },
            notifications: notificationService,
            showNotificationHistory: { [weak self] in self?.showNotificationHistory() },
            showSummary: { [weak self] in self?.showSummary() }, branches: branches,
            personalise: { [weak self] repository in
                self?.popoverPresentation.closeForWindowPresentation()
                self?.inspectors.personalise(repository)
            }
        )
        return ThemedScene(preferences: preferences, blendsTitleBar: standalone) { view.environment(github) }
    }

    private func installApplicationMenu() {
        let bar = NSMenu()
        let app = NSMenuItem()
        bar.addItem(app)
        let menu = NSMenu(title: "Lookout")
        menu.addItem(withTitle: "About Lookout", action: #selector(openAbout), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Lookout", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = menu
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        bar.addItem(editItem)
        let windowItem = NSMenuItem()
        bar.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimise", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        NSApp.mainMenu = bar
        NSApp.windowsMenu = windowMenu
    }

    private func observeStatus() {
        withObservationTracking {
            renderStatus()
            _ = monitor.localRefreshing
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeStatus()
                self?.drainNotificationActions()
            }
        }
    }

    private func renderStatus() {
        guard let statusItem, let button = statusItem.button else { return }
        let count = monitor.summary.attention
        let refreshing = monitor.isRefreshing
        let operation = gitOperations.batch
        let hasUnknown = !monitor.gitAvailable || monitor.folders.contains {
            $0.availability == .unavailable || $0.availability == .partial
        } || monitor.repositories.contains {
            !$0.isPaused && ($0.isUnavailable || $0.localIssue != nil
                || ($0.remote.issue?.isConfiguration != true && ($0.remote.issue != nil
                    || $0.remote.divergence == nil || $0.remote.needsRemoteCheck)))
        }
        let presentation = MenuBarPresentation(icon: preferences.menuBarIcon, count: count, showsCount: preferences.showCount,
                                               statusPalette: preferences.statusAccessibility.palette)
        if statusItem.length != presentation.width { statusItem.length = presentation.width }
        if let menuBarArtwork {
            if menuBarArtwork.presentation != presentation { menuBarArtwork.presentation = presentation }
        } else {
            let artwork = MenuBarArtwork(presentation: presentation)
            artwork.frame = button.bounds
            artwork.autoresizingMask = [.width, .height]
            button.addSubview(artwork)
            menuBarArtwork = artwork
        }
        let description: String
        if let operation, operation.isRunning {
            let progress = "\(operation.title), \(operation.finishedCount) of \(operation.entries.count) completed"
            description = count > 0 ? progress + ". " + presentation.countDescription : progress
        } else if refreshing {
            description = count > 0 ? "Refreshing repositories. " + presentation.countDescription : "Refreshing repositories"
        } else if count > 0 {
            description = presentation.countDescription
        } else if hasUnknown {
            description = "Some statuses are unavailable"
        } else {
            description = monitor.folders.isEmpty ? "Add a folder to start monitoring" : "Monitoring repositories"
        }
        button.toolTip = "Lookout · " + description
        button.setAccessibilityLabel("Lookout. " + description)
    }

    @objc private func statusItemClicked() {
        if repositoryState.isStandalone { mainWindow.bringForward() }
        else { togglePopover() }
    }

    private func toggleMainInterface() {
        if repositoryState.isStandalone { mainWindow.toggleVisibility() }
        else { togglePopover() }
    }

    private var pendingRedock: UUID?

    private func togglePopover(preservingSelection: Bool = false) {
        pendingRedock = nil
        guard let button = statusItem?.button else { return }
        applications.refresh()
        popoverPresentation.toggle(relativeTo: button, preservingSelection: preservingSelection)
    }

    private func dismissMainInterface() {
        if repositoryState.isStandalone { mainWindow.window?.orderOut(nil) }
        else { popoverPresentation.dismiss() }
    }

    private func undock() {
        if repositoryState.isStandalone { mainWindow.bringForward(); return }
        guard NSApp.setActivationPolicy(.regular) else { return }
        popoverPresentation.closeForWindowPresentation()
        repositoryState.isStandalone = true
        preferences.lastInterfaceWasStandalone = true
        mainWindow.present(mainInterface(standalone: true))
    }

    private func redock() {
        guard let window = mainWindow.window else { return }
        window.close()
        // Let AppKit finish switching activation policy. Its resign-active
        // notification can otherwise dismiss the newly presented popover.
        let request = UUID()
        pendingRedock = request
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300)) { [weak self] in
            guard let self, self.pendingRedock == request, !self.repositoryState.isStandalone,
                  !self.popoverPresentation.popover.isShown else { return }
            self.togglePopover(preservingSelection: true)
        }
    }

    private func returnToMenuBar() {
        repositoryState.isStandalone = false
        preferences.lastInterfaceWasStandalone = false
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItemClicked()
        return false
    }

    @objc private func didWake() {
        notificationService.didWake()
        monitor.didWake()
        github.didWake()
    }

    @objc private func willSleep() {
        popoverPresentation.closeForWindowPresentation()
        notificationService.willSleep()
        monitor.willSleep()
        github.willSleep()
    }

    @objc private func volumesChanged() { monitor.volumesChanged() }
    @objc private func clockChanged() { notificationService.clockChanged() }

    func applicationDidBecomeActive(_ notification: Notification) {
        login.refresh()
        Task { await notificationService.refreshPermission() }
        if settingsWindow?.isVisible == true { applications.refresh() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        popoverPresentation.stop()
        mainWindow.stop()
        notificationService.willSleep()
    }

    private func selectFolders() {
        popoverPresentation.closeForWindowPresentation()
        let picker = NSOpenPanel()
        picker.prompt = "Add Folders"
        picker.message = "Lookout will scan these folders and their subfolders for Git repositories."
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = true
        let add: (NSApplication.ModalResponse) -> Void = { [weak self, weak picker] response in
            guard response == .OK, let self, let picker else { return }
            if self.preferences.add(picker.urls) { self.monitor.foldersChanged() }
        }
        NSApp.activate()
        if let parent = NSApp.keyWindow, parent === settingsWindow || parent === mainWindow.window {
            picker.beginSheetModal(for: parent, completionHandler: add)
        } else {
            picker.begin(completionHandler: add)
        }
    }

    @objc private func openSettings() {
        login.refresh()
        if settingsWindow == nil {
            let view = SettingsView(
                preferences: preferences, monitor: monitor, updates: updates, login: login, applications: applications,
                addFolder: { [weak self] in self?.selectFolders() },
                gitOperations: gitOperations, showGitHistory: { [weak self] in self?.showGitOperations(.history) },
                navigation: settingsNavigation, notifications: notificationService,
                showNotificationHistory: { [weak self] in self?.showNotificationHistory() },
                previewSummary: { [weak self] in self?.showSummary() }
            )
            settingsWindow = SettingsWindow.make(ThemedScene(preferences: preferences) { view.environment(github) })
        }
        Task { await notificationService.refreshPermission() }
        present(settingsWindow)
    }

    private func showGitHub() {
        if githubWindow == nil {
            let window = makeWindow("GitHub — Lookout", view: GitHubDashboard(store: github), resizable: true)
            window.contentMinSize = NSSize(width: 920, height: 555)
            window.setContentSize(NSSize(width: 1170, height: 740))
            window.center()
            window.setFrameAutosaveName("LookoutGitHub")
            githubWindow = window
        }
        present(githubWindow)
        github.dashboardDidOpen()
    }

    private func inspect(_ repository: Repository) {
        popoverPresentation.closeForWindowPresentation()
        inspectors.present(repository)
    }

    private func showNotificationHistory() {
        notificationService.pruneHistory()
        if historyWindow == nil {
            historyWindow = makeWindow("Notification History", view: NotificationHistoryView(service: notificationService,
                monitor: monitor, inspect: { [weak self] in self?.handleNotification(.inspect($0)) }), resizable: true)
        }
        present(historyWindow)
    }

    private func showSummary(submitted: Bool = false) {
        summarySelection.showsSubmitted = submitted
        if summaryWindow == nil {
            summaryWindow = makeWindow("End-of-day Summary", view: NotificationSummaryView(service: notificationService,
                selection: summarySelection, monitor: monitor, inspect: { [weak self] in self?.handleNotification(.inspect($0)) }),
                resizable: true)
        }
        present(summaryWindow)
    }

    private func handleNotification(_ action: NotificationDestination) {
        pendingNotificationActions.append(action)
        drainNotificationActions()
    }

    private func drainNotificationActions() {
        guard launched, !pendingNotificationActions.isEmpty else { return }
        let actions = pendingNotificationActions
        pendingNotificationActions.removeAll()
        for action in actions {
            switch action {
            case .history: showNotificationHistory()
            case .github(let route):
                github.route = GHRoute(route)
                showGitHub()
                github.resolveRoute()
            case .summary: showSummary(submitted: true)
            case .settings:
                settingsNavigation.select(.notifications)
                openSettings()
            case .inspect(let id), .editor(let id), .snooze(let id):
                if let repository = monitor.repositories.first(where: { $0.notificationID == id && !$0.isPaused && !$0.isUnavailable }) {
                    switch action {
                    case .inspect: inspect(repository)
                    case .snooze: notificationService.snooze(id, minutes: 60)
                    case .editor:
                        popoverPresentation.closeForWindowPresentation()
                        Task {
                            do { try await applications.open(.editor, repositoryPath: repository.path) }
                            catch { inspect(repository) }
                        }
                    default: break
                    }
                } else if monitor.localRefreshing {
                    pendingNotificationActions.append(action)
                } else if action != .snooze(id) {
                    showNotificationHistory()
                }
            }
        }
    }

    private func requestGitAction(_ action: GitAction, repository: Repository?) {
        gitOperations.request(action, repository: repository)
        showGitOperations(.activity)
    }

    private func showGitOperations(_ page: GitOperationsWindow.Page) {
        popoverPresentation.closeForWindowPresentation()
        gitWindow.present(page, operations: gitOperations, preferences: preferences, monitor: monitor) {
            [weak self] repository, action, target in
            self?.inspectors.present(repository, action: action, target: target)
        }
    }

    @objc private func openAbout() {
        if aboutWindow == nil { aboutWindow = makeWindow("About Lookout", view: AboutView()) }
        present(aboutWindow)
    }

    private func makeWindow<Content: View>(_ title: String, view: Content, resizable: Bool = false) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: ThemedScene(preferences: preferences) { view }))
        window.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable]
        window.title = title
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func present(_ window: NSWindow?) {
        popoverPresentation.closeForWindowPresentation()
        NSApp.activate()
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }
}

enum AppInfo {
    static let repository = URL(string: "https://github.com/matthewjrallen/lookout")!
    static let releases = repository.appendingPathComponent("releases")
    static let issues = repository.appendingPathComponent("issues/new")
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "LookoutReleaseVersion") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
}
