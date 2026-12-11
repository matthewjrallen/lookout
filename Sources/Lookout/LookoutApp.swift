import AppKit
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
    private lazy var gitOperations = GitOperationQueue(monitor: monitor, service: GitOperationService(git: git),
                                                       preferences: preferences)
    private let gitWindow = GitOperationsWindow()
    private lazy var updates = Updates(preferences: preferences)
    private let login = LoginRegistration()
    private let applications = DeveloperApplications()
    private let keyboard = PopoverKeyboard()
    private var keyboardMonitor: Any?
    private var previousApplication: NSRunningApplication?
    private let popover = NSPopover()
    private var statusItem: NSStatusItem?
    private var menuBarArtwork: MenuBarArtwork?
    private var settingsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private lazy var inspectors = InspectorWindows(
        monitor: monitor, preferences: preferences, applications: applications, inspector: RepositoryInspector(git: git),
        gitOperations: gitOperations, performGitAction: { [weak self] in self?.requestGitAction($0, repository: $1) },
        showGitHistory: { [weak self] in self?.showGitOperations(.history) }
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        installApplicationMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.button?.action = #selector(togglePopover)
        item.button?.target = self
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: ThemedScene(preferences: preferences) {
            PopoverView(
                monitor: monitor, updates: updates, preferences: preferences, applications: applications,
                keyboard: keyboard, dismiss: { [weak self] in self?.dismissPopover() }, addFolder: { [weak self] in self?.selectFolders() },
                settings: { [weak self] in self?.openSettings() },
                about: { [weak self] in self?.openAbout() },
                editWebsites: { [weak self] repository in
                    self?.popover.close()
                    self?.inspectors.editWebsites(for: repository)
                },
                inspect: { [weak self] repository in
                    self?.popover.close()
                    self?.inspectors.present(repository)
                },
                gitOperations: gitOperations,
                performGitAction: { [weak self] in self?.requestGitAction($0, repository: $1) },
                showGitOperations: { [weak self] history in self?.showGitOperations(history ? .history : .activity) }
            )
        })
        updates.bringForward = { [weak self] in
            self?.popover.close()
            NSApp.activate()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleLookout) { [weak self] in self?.togglePopover() }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.popover.isShown,
                  let window = self.popover.contentViewController?.view.window, window.isKeyWindow,
                  (window.firstResponder as? NSTextView)?.hasMarkedText() != true,
                  let key = PopoverKey(event: event) else { return event }
            if !event.isARepeat || key == .previous || key == .next { self.keyboard.keys.send(key) }
            return nil
        }
        observeStatus()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didMountNotification, object: nil)
        workspace.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didUnmountNotification, object: nil)
        monitor.start()
        updates.start()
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
        windowItem.submenu = windowMenu
        NSApp.mainMenu = bar
        NSApp.windowsMenu = windowMenu
    }

    private func observeStatus() {
        withObservationTracking {
            renderStatus()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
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
        let presentation = MenuBarPresentation(icon: preferences.menuBarIcon, count: count, showsCount: preferences.showCount)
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

    @objc private func togglePopover() {
        if popover.isShown {
            dismissPopover()
        } else if let button = statusItem?.button {
            let frontmost = NSWorkspace.shared.frontmostApplication
            previousApplication = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost
            applications.refresh()
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.popover.isShown else { return }
                self.popover.contentViewController?.view.window?.makeKey()
                self.keyboard.opened.send(())
            }
        }
    }

    private func dismissPopover() {
        popover.performClose(nil)
        if NSApp.isActive { previousApplication?.activate() }
        previousApplication = nil
    }

    @objc private func didWake() { monitor.didWake() }
    @objc private func willSleep() { monitor.willSleep() }
    @objc private func volumesChanged() { monitor.volumesChanged() }

    func applicationDidBecomeActive(_ notification: Notification) {
        login.refresh()
        if settingsWindow?.isVisible == true { applications.refresh() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
    }

    private func selectFolders() {
        popover.close()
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
        if let settingsWindow, settingsWindow.isVisible {
            picker.beginSheetModal(for: settingsWindow, completionHandler: add)
        } else {
            picker.begin(completionHandler: add)
        }
    }

    @objc private func openSettings() {
        login.refresh()
        if settingsWindow == nil {
            settingsWindow = makeWindow("Lookout Settings", view: SettingsView(
                preferences: preferences, monitor: monitor, updates: updates, login: login, applications: applications,
                addFolder: { [weak self] in self?.selectFolders() },
                gitOperations: gitOperations, showGitHistory: { [weak self] in self?.showGitOperations(.history) }
            ))
        }
        present(settingsWindow)
    }

    private func requestGitAction(_ action: GitAction, repository: Repository?) {
        gitOperations.request(action, repository: repository)
        showGitOperations(.activity)
    }

    private func showGitOperations(_ page: GitOperationsWindow.Page) {
        popover.close()
        gitWindow.present(page, operations: gitOperations, preferences: preferences, monitor: monitor) {
            [weak self] repository, action, target in
            self?.inspectors.present(repository, action: action, target: target)
        }
    }

    @objc private func openAbout() {
        if aboutWindow == nil { aboutWindow = makeWindow("About Lookout", view: AboutView()) }
        present(aboutWindow)
    }

    private func makeWindow<Content: View>(_ title: String, view: Content) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: ThemedScene(preferences: preferences) { view }))
        window.styleMask = [.titled, .closable]
        window.title = title
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func present(_ window: NSWindow?) {
        popover.close()
        NSApp.activate()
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
