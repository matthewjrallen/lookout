import Foundation
@testable import LookoutCore
import Testing

struct DeveloperWorkflowTests {
    @Test(arguments: [
        ("https://person:token@github.com/org/project.git?access_token=secret#hidden", "https://github.com/org/project"),
        ("git@github.com:org/project.git", "https://github.com/org/project"),
        ("ssh://git@github.com:22/org/project", "https://github.com/org/project"),
        ("ssh://git@gitlab.example.org/team/subteam/project.git", "https://gitlab.example.org/team/subteam/project"),
        ("http://bitbucket.org/team/project.git", "http://bitbucket.org/team/project"),
        ("git@github.example.org:org/project.git", "https://github.example.org/org/project")
    ])
    func normalisesHostedRemote(input: String, webURL: String) {
        let remote = RemoteLink(name: "origin", location: input)
        #expect(remote.webURL?.absoluteString == webURL)
        for secret in ["person", "token", "secret", "hidden"] {
            #expect(remote.copyURL?.contains(secret) == false)
        }
    }

    @Test(arguments: [
        "/tmp/local project.git", "../repo.git", "file:///tmp/repo.git",
        "git@ssh-alias:owner/repo.git", "ssh://git@github.com:8443/org/project.git",
        "https://unknown.example.org/org/project.git", "ext::helper %S repo",
        "https://github.com/org/project.git\ninvalid", "https://github.com/org/project/extra",
        "git@github.com:/srv/local/repo.git"
    ])
    func unsupportedBrowserLinks(address: String) {
        #expect(RemoteLink(name: "other", location: address).webURL == nil)
    }

    @Test func gitCachesSanitisedRemotesAndMeaningfulActivity() async throws {
        let fixture = try Fixture()
        let path = try fixture.repository("nested/München repo")
        try fixture.run(path, "remote", "add", "origin", "https://username:secret@github.com/owner/repository.git?key=token")
        try fixture.run(path, "remote", "add", "team.backup", "git@gitlab.com:team/nested/repository.git")
        try fixture.run(path, "config", "branch.trunk.remote", "team.backup")
        try fixture.run(path, "config", "branch.trunk.merge", "refs/heads/trunk")
        let git = GitClient(executable: fixture.git)
        let first = await git.check(Repository(path: RepositoryDiscovery.canonicalPath(path)), fetch: false, force: false)
        #expect(first.preferredRemoteLink?.name == "team.backup")
        #expect(first.remoteLinks.map(\.name) == ["origin", "team.backup"])
        #expect(first.remoteLinks.first?.copyURL == "https://github.com/owner/repository.git")
        #expect(first.lastCommit != nil)
        #expect(first.lastActivity == nil)

        let repeated = await git.check(first, fetch: false, force: false)
        #expect(repeated.lastActivity == first.lastActivity)
        #expect(repeated.lastCommit == first.lastCommit)
        try fixture.write("working edit", "content", in: path)
        let changed = await git.check(repeated, fetch: false, force: false)
        #expect(changed.lastActivity != nil)
        #expect(changed.lastCommit == first.lastCommit)
        try fixture.run(path, "config", "--unset", "branch.trunk.remote")
        let withoutUpstream = await git.check(changed, fetch: false, force: false)
        #expect(withoutUpstream.preferredRemoteLink?.name == "origin")
        try fixture.run(path, "remote", "remove", "origin")
        let single = await git.check(withoutUpstream, fetch: false, force: false)
        #expect(single.preferredRemoteLink?.name == "team.backup")
        try fixture.run(path, "remote", "add", "another", "/tmp/remote.git")
        let multiple = await git.check(single, fetch: false, force: false)
        #expect(multiple.preferredRemoteLink == nil)
    }

    @Test @MainActor func groupsSearchesAndPersistsWithoutDoubleCounting() throws {
        var current = Repository(path: "/Development/Projects/Zebra")
        current.tree = WorkingTree()
        current.identity = "current"
        current.remote.divergence = Divergence(ahead: 0, behind: 0)
        current.remote.checkedAt = Date()

        var dirty = Repository(path: "/Development/Projects/mixed-a")
        dirty.tree = WorkingTree()
        dirty.tree?.branch = "Fix/Directory"
        dirty.tree?.changed = 1
        dirty.remote.divergence = Divergence(ahead: 2, behind: 3)
        dirty.developmentRemotes = [RemoteLink(name: "company", location: "git@gitlab.com:owner/docsite.git")]

        var stale = Repository(path: "/Development/other")
        stale.tree = WorkingTree()
        stale.remote.divergence = Divergence(ahead: 0, behind: 0)
        stale.remote.issue = .remoteUnavailable
        stale.remote.checkedAt = Date()
        let repos = [current, dirty, stale]
        let all = MonitoredFolder(path: "/Development", repositories: Set(repos.map(\.id)))
        let nested = MonitoredFolder(path: "/Development/Projects", repositories: [current.id, dirty.id])
        let suite = "Lookout.workflow.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.setFavourite(current, true)
        preferences.setGroupExpanded("folder:/Development/Projects", false)
        preferences.repositoryGrouping = .folder
        preferences.repositorySort = .nameDescending
        preferences.currentVisibility = .hide
        preferences.focusSearch = false
        let restored = Preferences(defaults: defaults)
        #expect(!restored.isGroupExpanded("folder:/Development/Projects"))
        #expect(restored.repositoryGrouping == .folder)
        #expect(restored.repositorySort == .nameDescending)
        #expect(restored.currentVisibility == .hide)
        #expect(!restored.focusSearch)

        func list(_ query: String = "", filter: RepositoryFilter = .all, separate: Bool = true) -> RepositoryList {
            RepositoryList(repositories: repos, folders: [all, nested], favourites: restored.favourites,
                           query: query, filter: filter, sort: restored.repositorySort, grouping: restored.repositoryGrouping,
                           visibility: restored.currentVisibility, separateFavourites: separate)
        }
        let grouped = list()
        #expect(grouped.groups.first?.id == "favourites")
        #expect(grouped.groups.flatMap(\.repositories).count == 3)
        #expect(grouped.groups.first { $0.id == "folder:/Development/Projects" }?.repositories.map(\.id) == [dirty.id])
        #expect(RepositorySummary(repos).attention == 1)
        for filter in [RepositoryFilter.attention, .uncommitted, .outgoing, .incoming, .diverged] {
            #expect(list("DoCsItE", filter: filter).groups.flatMap(\.repositories).map(\.id) == [dirty.id])
        }
        #expect(list("DIRECTORY").matchingCount == 1)
        #expect(list("PROJECTS").matchingCount == 2)
        #expect(list("missing").matchingCount == 0)
        #expect(list(separate: false).hiddenCount == 1)
        #expect(list(filter: .current, separate: false).hiddenCount == 0)
        #expect(list(filter: .current, separate: false).matchingCount == 1)
        #expect(list(filter: .favourites, separate: false).matchingCount == 1)
        #expect(list(filter: .unknown).groups.flatMap(\.repositories).contains { $0.id == stale.id })

        restored.updatePaths(["current": "/Development/new-location"])
        var moved = Repository(path: "/Development/new-location")
        moved.identity = "current"
        let movedList = RepositoryList(repositories: [moved], folders: [], favourites: restored.favourites,
                                       query: "", filter: .favourites, sort: .priority, grouping: .status,
                                       visibility: .show, separateFavourites: true)
        #expect(movedList.favourites == [moved.id])
        restored.setFavourite(moved, false)
        #expect(Preferences(defaults: defaults).favourites.isEmpty)
    }

    @Test func terminalLaunchPreservesDirectoryData() throws {
        let path = "/tmp/Projects + München & 'quoted' #fragment"
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let terminal = DeveloperApplicationKind.terminal
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.superlogical.rex"] {
            #expect(terminal.launch(folder: folder, id: id, declaresFolders: false) == .open(folder))
        }
        let warp = try #require(terminal.launch(folder: folder, id: "dev.warp.Warp-Stable", declaresFolders: false))
        guard case .open(let url) = warp else { Issue.record("Unexpected Warp launch plan"); return }
        #expect(url.scheme == "warp")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "path", value: path)])
        #expect(url.absoluteString.contains("%2B"))
        #expect(terminal.launch(folder: folder, id: "org.alacritty", declaresFolders: false) == .newInstance(["--working-directory", path]))
        #expect(terminal.launch(folder: folder, id: "net.kovidgoyal.kitty", declaresFolders: false) == .newInstance(["--directory", path]))
        #expect(terminal.launch(folder: folder, id: "com.github.wez.wezterm", declaresFolders: false)
                == .newInstance(["start", "--always-new-process", "--cwd", path]))
        #expect(terminal.launch(folder: folder, id: "org.tabby", declaresFolders: false) == .newInstance(["open", path]))
        #expect(terminal.launch(folder: folder, id: "example.unknown", declaresFolders: true) == nil)
        #expect(DeveloperApplicationKind.editor.launch(folder: folder, id: "example.custom", declaresFolders: false) == nil)
        #expect(DeveloperApplicationKind.editor.launch(folder: folder, id: "example.custom", declaresFolders: true) == .open(folder))
    }

    @Test @MainActor func choosesRemembersAndRestoresDevelopmentApplications() async throws {
        let fixture = try Fixture()
        func app(_ name: String, id: String, folders: Bool = false) throws -> URL {
            let root = fixture.root.appendingPathComponent(name + ".app", isDirectory: true)
            let contents = root.appendingPathComponent("Contents", isDirectory: true)
            let executable = contents.appendingPathComponent("MacOS/Test")
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            let documentTypes = folders ? [["CFBundleTypeRole": "Editor", "LSItemContentTypes": ["public.folder"]]] : []
            let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL",
                                       "CFBundleExecutable": "Test", "CFBundleDocumentTypes": documentTypes]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            return root
        }
        let code = try app("Editor", id: "com.microsoft.VSCode")
        let apple = try app("Terminal", id: "com.apple.Terminal")
        let ghostty = try app("Ghostty", id: "com.mitchellh.ghostty")
        let custom = try app("Custom", id: "example.lookout.editor", folders: true)
        var registered = ["com.microsoft.VSCode": code, "com.apple.Terminal": apple, "com.mitchellh.ghostty": ghostty]
        let name = "Lookout.tools.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let tools = DeveloperApplications(defaults: defaults, locate: { registered[$0] })
        #expect(tools.selected(.editor)?.id == "com.microsoft.VSCode")
        #expect(tools.selected(.terminal)?.id == "com.apple.Terminal")
        try tools.select(custom, as: .editor)
        try tools.select(ghostty, as: .terminal)
        #expect(throws: (any Error).self) { try tools.select(custom, as: .terminal) }
        let renamed = fixture.root.appendingPathComponent("Renamed.app", isDirectory: true)
        try FileManager.default.moveItem(at: custom, to: renamed)
        registered["example.lookout.editor"] = renamed
        let restarted = DeveloperApplications(defaults: defaults, locate: { registered[$0] })
        #expect(restarted.selected(.editor)?.url.standardizedFileURL == renamed.standardizedFileURL)
        #expect(restarted.selected(.terminal)?.id == "com.mitchellh.ghostty")
        try FileManager.default.removeItem(at: ghostty)
        restarted.refresh()
        #expect(restarted.selected(.terminal) == nil)
        await #expect(throws: (any Error).self) {
            try await restarted.open(.editor, repositoryPath: fixture.root.appendingPathComponent("missing").path)
        }
        restarted.restoreDefaults()
        #expect(restarted.selected(.editor)?.id == "com.microsoft.VSCode")
        #expect(restarted.selected(.terminal)?.id == "com.apple.Terminal")
    }
}
