import AppKit
import Observation

public enum DeveloperApplicationKind: String, CaseIterable {
    case editor = "Code Editor"
    case terminal = "Terminal Application"
    case browser = "Preferred Browser"

    public var symbol: String {
        switch self {
        case .editor: "chevron.left.forwardslash.chevron.right"
        case .terminal: "terminal"
        case .browser: "globe"
        }
    }

    var preferenceKey: String {
        switch self {
        case .editor: "preferredEditor"
        case .terminal: "preferredTerminal"
        case .browser: "preferredBrowser"
        }
    }

    var applications: [(id: String, name: String)] {
        switch self {
        case .editor:
            [
                ("com.microsoft.VSCode", "Visual Studio Code"),
                ("com.microsoft.VSCodeInsiders", "Visual Studio Code Insiders"),
                ("com.todesktop.230313mzl4w4u92", "Cursor"),
                ("dev.zed.Zed", "Zed"),
                ("com.sublimetext.4", "Sublime Text"),
                ("com.sublimetext.3", "Sublime Text"),
                ("com.panic.Nova", "Nova"),
                ("com.exafunction.windsurf", "Windsurf")
            ]
        case .terminal:
            [
                ("com.apple.Terminal", "Terminal"),
                ("com.googlecode.iterm2", "iTerm2"),
                ("com.mitchellh.ghostty", "Ghostty"),
                ("dev.warp.Warp-Stable", "Warp"),
                ("dev.warp.Warp-Preview", "Warp Preview"),
                ("com.superlogical.rex", "Rex"),
                ("org.alacritty", "Alacritty"),
                ("net.kovidgoyal.kitty", "Kitty"),
                ("com.github.wez.wezterm", "WezTerm")
            ]
        case .browser:
            [
                ("com.apple.Safari", "Safari"),
                ("com.google.Chrome", "Google Chrome"),
                ("org.mozilla.firefox", "Firefox")
            ]
        }
    }

    public var defaultName: String { self == .browser ? "System Default" : applications[0].name }

    func launch(folder: URL, id: String, declaresFolders: Bool) -> ApplicationLaunch? {
        guard self != .browser else { return nil }
        if self == .editor {
            return applications.contains { $0.id == id } || declaresFolders ? .open(folder) : nil
        }
        switch id {
        case "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.superlogical.rex":
            return .open(folder)
        case "dev.warp.Warp-Stable", "dev.warp.Warp-Preview":
            var target = URLComponents()
            target.scheme = id == "dev.warp.Warp-Stable" ? "warp" : "warppreview"
            target.host = "action"
            target.path = "/new_tab"
            target.queryItems = [URLQueryItem(name: "path", value: folder.path)]
            // A plus sign can be decoded as a space by form-style URL handlers.
            target.percentEncodedQuery = target.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return target.url.map(ApplicationLaunch.open)
        case "org.alacritty":
            return .newInstance(["--working-directory", folder.path])
        case "net.kovidgoyal.kitty":
            return .newInstance(["--directory", folder.path])
        case "com.github.wez.wezterm":
            return .newInstance(["start", "--always-new-process", "--cwd", folder.path])
        case "org.tabby":
            return .newInstance(["open", folder.path])
        default:
            return nil
        }
    }
}

enum ApplicationLaunch: Equatable {
    case open(URL)
    case newInstance([String])
}

public struct DeveloperApplication: Identifiable {
    public let id: String
    public let name: String
    public let url: URL
    public let icon: NSImage
    let declaresFolders: Bool
    let declaresWebSchemes: Bool
}

@MainActor @Observable
public final class DeveloperApplications {
    private struct Selection: Codable {
        let id: String
        let name: String
        let bookmark: Data?
    }

    private let defaults: UserDefaults
    private let workspace: NSWorkspace
    private let locate: (String) -> URL?
    private let discoverBrowsers: () -> [URL]
    private let openWebURL: (URL, URL?) async throws -> Void
    private var installed: [DeveloperApplicationKind: [DeveloperApplication]] = [:]
    private var selections: [DeveloperApplicationKind: Selection] = [:]
    private var preferred: [DeveloperApplicationKind: DeveloperApplication] = [:]
    public private(set) var systemBrowser: DeveloperApplication?
    private static let webProbe = URL(string: "https://example.invalid")!

    public convenience init() { self.init(defaults: .standard) }

    init(defaults: UserDefaults, workspace: NSWorkspace = .shared, locate: ((String) -> URL?)? = nil,
         discoverBrowsers: (() -> [URL])? = nil, openWebURL: ((URL, URL?) async throws -> Void)? = nil) {
        self.defaults = defaults
        self.workspace = workspace
        self.locate = locate ?? { workspace.urlForApplication(withBundleIdentifier: $0) }
        self.discoverBrowsers = discoverBrowsers ?? { workspace.urlsForApplications(toOpen: Self.webProbe) }
        self.openWebURL = openWebURL ?? { url, browser in
            if let browser {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.promptsUserIfNeeded = false
                _ = try await workspace.open([url], withApplicationAt: browser, configuration: configuration)
            } else if !workspace.open(url) {
                throw LaunchError.websiteUnavailable
            }
        }
        for kind in DeveloperApplicationKind.allCases {
            if let data = defaults.data(forKey: kind.preferenceKey) {
                selections[kind] = try? PropertyListDecoder().decode(Selection.self, from: data)
            }
        }
        refresh()
    }

    public func refresh() {
        systemBrowser = workspace.urlForApplication(toOpen: Self.webProbe).flatMap { application(at: $0) }
        for kind in DeveloperApplicationKind.allCases {
            var applications = kind.applications.compactMap { candidate in
                locate(candidate.id).flatMap { application(at: $0, expectedID: candidate.id, name: candidate.name) }
            }
            if kind == .browser {
                for url in discoverBrowsers() {
                    if let app = application(at: url), supports(app, as: .browser), !applications.contains(where: { $0.id == app.id }) {
                        applications.append(app)
                    }
                }
            }
            let current: DeveloperApplication?
            if let selection = selections[kind] {
                current = resolve(selection, kind: kind)
            } else {
                switch kind {
                case .editor: current = applications.first
                case .terminal: current = applications.first { $0.id == kind.applications[0].id }
                case .browser: current = nil
                }
            }
            var options = applications
            if let current {
                options.removeAll { $0.id == current.id }
                options.append(current)
            }
            installed[kind] = options.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            preferred[kind] = current
        }
    }

    public func options(_ kind: DeveloperApplicationKind) -> [DeveloperApplication] { installed[kind] ?? [] }
    public func selected(_ kind: DeveloperApplicationKind) -> DeveloperApplication? { preferred[kind] }
    public func configuredBundleIdentifier(_ kind: DeveloperApplicationKind) -> String? { selections[kind]?.id }

    @discardableResult public func select(bundleIdentifier: String, as kind: DeveloperApplicationKind) -> Bool {
        guard let url = locate(bundleIdentifier), let candidate = application(at: url), candidate.id == bundleIdentifier else { return false }
        do { try select(url, as: kind); return true }
        catch { return false }
    }

    public func clearChoice(_ kind: DeveloperApplicationKind) {
        defaults.removeObject(forKey: kind.preferenceKey)
        selections.removeValue(forKey: kind)
        refresh()
    }
    public func unavailableName(_ kind: DeveloperApplicationKind) -> String { selections[kind]?.name ?? kind.defaultName }
    public var usesSystemBrowser: Bool { selections[.browser] == nil }

    public func selectSystemBrowser() {
        defaults.removeObject(forKey: DeveloperApplicationKind.browser.preferenceKey)
        selections.removeValue(forKey: .browser)
        refresh()
    }

    public func supports(_ app: DeveloperApplication, as kind: DeveloperApplicationKind) -> Bool {
        if kind == .browser { return app.declaresWebSchemes || kind.applications.contains { $0.id == app.id } }
        return kind.launch(folder: URL(fileURLWithPath: "/", isDirectory: true), id: app.id, declaresFolders: app.declaresFolders) != nil
    }

    public func select(_ url: URL, as kind: DeveloperApplicationKind) throws {
        guard let app = application(at: url), supports(app, as: kind) else {
            let name = FileManager.default.displayName(atPath: url.path)
            throw LaunchError.unsupported(name, kind)
        }
        let bookmark = try? url.bookmarkData(options: .minimalBookmark)
        let selection = Selection(id: app.id, name: app.name, bookmark: bookmark)
        defaults.set(try PropertyListEncoder().encode(selection), forKey: kind.preferenceKey)
        selections[kind] = selection
        refresh()
    }

    public func restoreDefaults() {
        for kind in DeveloperApplicationKind.allCases { defaults.removeObject(forKey: kind.preferenceKey) }
        selections.removeAll()
        refresh()
    }

    public func open(_ kind: DeveloperApplicationKind, repositoryPath: String) async throws {
        let app = try launchApplication(kind)
        do {
            try await open(app, kind: kind, repositoryPath: repositoryPath)
        } catch {
            refresh()
            throw error
        }
    }

    public func openWebsite(_ url: URL) async throws {
        guard let website = WebsiteURL(url.absoluteString) else { throw LaunchError.invalidWebsite }
        let executable = preferred[.browser].flatMap { Bundle(url: $0.url)?.executableURL }
        if !usesSystemBrowser, executable.map({ FileManager.default.isExecutableFile(atPath: $0.path) }) != true {
            refresh()
        }
        do {
            try await openWebURL(website.url, preferred[.browser]?.url)
        } catch {
            throw LaunchError.websiteUnavailable
        }
    }

    public func openFileInEditor(_ url: URL) async throws {
        try await requireExistingFile(url)
        let app = try launchApplication(.editor)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.promptsUserIfNeeded = false
        _ = try await workspace.open([url], withApplicationAt: app.url, configuration: configuration)
    }

    public func revealFile(_ url: URL) async throws {
        try await requireExistingFile(url)
        workspace.activateFileViewerSelecting([url])
    }

    private func launchApplication(_ kind: DeveloperApplicationKind) throws -> DeveloperApplication {
        if preferred[kind].map({ FileManager.default.isExecutableFile(atPath: $0.url.path) }) != true { refresh() }
        guard let app = preferred[kind] else { throw LaunchError.unavailable(unavailableName(kind)) }
        return app
    }

    private func requireExistingFile(_ url: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let exists = url.withUnsafeFileSystemRepresentation { path in
                var info = stat()
                return path.map { lstat($0, &info) == 0 } ?? false
            }
            guard exists else { throw LaunchError.fileUnavailable }
        }.value
    }

    public func openInFinder(repositoryPath: String) async throws {
        let folder = try await accessibleFolder(repositoryPath)
        guard let finder = workspace.urlForApplication(withBundleIdentifier: "com.apple.finder") else {
            throw LaunchError.unavailable("Finder")
        }
        _ = try await workspace.open([folder], withApplicationAt: finder, configuration: .init())
    }

    private func open(_ app: DeveloperApplication, kind: DeveloperApplicationKind, repositoryPath: String) async throws {
        let folder = try await accessibleFolder(repositoryPath)
        // iTerm2 matches these document extensions before checking whether the item is a directory.
        if app.id == "com.googlecode.iterm2",
           ["its", "itermtab", "itermcolors", "itr", "iterm2arrangement", "it2triggers", "iterm2passwords"]
            .contains(folder.pathExtension) {
            throw LaunchError.reservedExtension(app.name)
        }
        guard let launch = kind.launch(folder: folder, id: app.id, declaresFolders: app.declaresFolders) else {
            throw LaunchError.unsupported(app.name, kind)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.promptsUserIfNeeded = false
        switch launch {
        case .open(let target):
            _ = try await workspace.open([target], withApplicationAt: app.url, configuration: configuration)
        case .newInstance(let arguments):
            configuration.createsNewApplicationInstance = true
            configuration.arguments = arguments
            _ = try await workspace.openApplication(at: app.url, configuration: configuration)
        }
    }

    private func accessibleFolder(_ path: String) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue,
                  Darwin.access(path, R_OK | X_OK) == 0 else { throw LaunchError.repositoryUnavailable }
            return URL(fileURLWithPath: path, isDirectory: true)
        }.value
    }

    private func resolve(_ selection: Selection, kind: DeveloperApplicationKind) -> DeveloperApplication? {
        if let bookmark = selection.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
               let app = application(at: url, expectedID: selection.id), supports(app, as: kind) {
                if stale, let updated = try? url.bookmarkData(options: .minimalBookmark),
                   let data = try? PropertyListEncoder().encode(Selection(id: app.id, name: app.name, bookmark: updated)) {
                    defaults.set(data, forKey: kind.preferenceKey)
                }
                return app
            }
        }
        return locate(selection.id).flatMap { application(at: $0, expectedID: selection.id) }
            .flatMap { supports($0, as: kind) ? $0 : nil }
    }

    private func application(at url: URL, expectedID: String? = nil, name: String? = nil) -> DeveloperApplication? {
        guard let bundle = Bundle(url: url), bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path),
              let id = bundle.bundleIdentifier, expectedID == nil || id == expectedID else { return nil }
        let documents = bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        let declaresFolders = documents.contains {
            let types = $0["LSItemContentTypes"] as? [String] ?? []
            return ($0["CFBundleTypeRole"] as? String) != "None"
                && types.contains { $0 == "public.folder" || $0 == "public.directory" }
        }
        let urlTypes = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let schemes = Set(urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }.map { $0.lowercased() })
        let displayed = FileManager.default.displayName(atPath: url.path)
        let displayName = displayed.hasSuffix(".app") ? String(displayed.dropLast(4)) : displayed
        return DeveloperApplication(id: id, name: name ?? displayName, url: url,
            icon: workspace.icon(forFile: url.path), declaresFolders: declaresFolders,
            declaresWebSchemes: schemes.isSuperset(of: ["http", "https"]))
    }

    private enum LaunchError: LocalizedError {
        case unavailable(String)
        case unsupported(String, DeveloperApplicationKind)
        case repositoryUnavailable
        case fileUnavailable
        case reservedExtension(String)
        case invalidWebsite
        case websiteUnavailable

        var errorDescription: String? {
            switch self {
            case .unavailable(let name):
                "\(name) is unavailable. Choose an installed application in Developer Tools."
            case .unsupported(let name, let kind):
                switch kind {
                case .terminal: "Lookout has no verified way to start \(name) in a repository folder."
                case .editor: "\(name) doesn’t declare support for opening folders."
                case .browser: "\(name) doesn’t declare support for opening HTTP and HTTPS URLs."
                }
            case .reservedExtension(let name):
                "\(name) reserves this folder’s extension for its own documents. Choose a different terminal."
            case .repositoryUnavailable:
                "The repository folder is missing or cannot be accessed."
            case .fileUnavailable:
                "The file is missing or cannot be accessed."
            case .invalidWebsite:
                "Enter a valid HTTP or HTTPS address."
            case .websiteUnavailable:
                "Lookout couldn’t open the website. Check the preferred browser in Developer Tools."
            }
        }
    }
}
