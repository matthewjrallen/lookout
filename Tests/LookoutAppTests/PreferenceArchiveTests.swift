import AppKit
import LookoutCore
import SwiftUI
import Testing
@testable import Lookout
@testable import LookoutCore

@MainActor
struct PreferenceArchiveTests {
    @Test func transfersSelectedPreferencesAndRestoresRecovery() async throws {
        let key = "Lookout.Archive." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        let fixture = FileManager.default.temporaryDirectory.appending(path: key, directoryHint: .isDirectory)
        defer { defaults.removePersistentDomain(forName: key); try? FileManager.default.removeItem(at: fixture) }
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        let preferences = Preferences(defaults: defaults)
        let monitor = Monitor(preferences: preferences)
        let io = PreferenceArchiveIO(recoveryURL: fixture.appending(path: "recovery.json"))
        let apps = DeveloperApplications(defaults: defaults)
        let notifications = NotificationService(monitor: monitor, preferences: preferences, delivery: GHDelivery(), defaults: defaults)
        let github = GitHubStore(monitor: monitor, preferences: preferences, notifications: notifications,
                                defaults: defaults, credentials: TestVault())
        github.settings.enabled = true
        github.settings.connected = true
        github.settings.minutes = 30
        github.settings.custom = "hidden test credential"
        let transfer = PreferenceTransfer(preferences: preferences, monitor: monitor, applications: apps, github: github, io: io,
                                          iconLibrary: RepositoryIconLibrary(directory: fixture.appending(path: "icons")))
        defaults.set("hidden test credential", forKey: "git-token")
        defaults.set("hidden test credential", forKey: "commitDraft.secret")
        preferences.appearance.family = .cobaltCurrent
        preferences.appearance.lightTheme = .emberCoast
        preferences.appearance.darkTheme = .violetFrequency
        preferences.appearance.usesSeparateThemes = true
        preferences.repositoryDisplay.mode = .expanded
        let exported = transfer.capture([.appearance, .display, .github])
        let bytes = try await io.encode(exported)
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(!text.contains("hidden test credential"))
        #expect(!text.contains("\"connected\""))
        #expect(!text.contains("\"enabled\""))
        let path = fixture.appending(path: "export.json")
        try bytes.write(to: path)
        let parsed = try await io.read(path)
        #expect(parsed.categories == [.appearance, .display, .github])

        preferences.appearance = .init()
        preferences.repositoryDisplay.mode = .compact
        github.settings.enabled = false
        github.settings.connected = false
        github.settings.minutes = 5
        try await transfer.apply(parsed, categories: [.appearance, .github], mapping: [:], folders: [], replace: false)
        #expect(preferences.appearance.lightTheme == .emberCoast)
        #expect(preferences.appearance.darkTheme == .violetFrequency)
        #expect(preferences.repositoryDisplay.mode == .compact)
        #expect(github.settings.minutes == 30)
        #expect(!github.settings.enabled && !github.settings.connected)
        #expect(defaults.string(forKey: "git-token") == "hidden test credential")
        let recovery = try await io.recover()
        try await transfer.apply(recovery, categories: [.appearance, .github], mapping: [:], folders: [], replace: true, recovery: true)
        #expect(preferences.appearance.family == .native)
        #expect(github.settings.minutes == 5)
        #expect(defaults.string(forKey: "commitDraft.secret") == "hidden test credential")
    }

    @Test func rejectsDuplicateIDsUnsafeImagesAndUnsupportedVersions() throws {
        let source = Repository(path: "/Project/Repo")
        let item = PreferenceArchive.RepositoryRecord(id: source.notificationID, path: nil, remoteIdentities: [],
                                                       appearance: .init(), monitoring: .init(), favourite: nil)
        var archive = PreferenceArchive(lookoutVersion: "0.7.0", repositories: [item, item])
        #expect(throws: PreferenceArchiveError.self) { try archive.validate() }
        archive.repositories = [item]
        archive.schemaVersion = 99
        #expect(throws: PreferenceArchiveError.self) { try archive.validate() }
        archive.schemaVersion = 1
        let invalid = Data("<svg/>".utf8)
        archive.icons = [RepositoryIconLibrary.identifier(invalid): invalid]
        #expect(throws: PreferenceArchiveError.self) { try archive.validate() }
    }

    @Test func remoteMatchingTreatsClonesAsAmbiguousAndWorksAfterRelocation() {
        var source = Repository(path: "/Source/Repo")
        source.developmentRemotes = [.init(name: "company", location: "https://user:secret@github.com/studio/atlas.git?token=private")]
        var first = Repository(path: "/Target/First")
        first.developmentRemotes = [.init(name: "origin", location: "git@github.com:studio/atlas.git")]
        var second = first
        second = Repository(path: "/Target/Second")
        second.developmentRemotes = first.developmentRemotes
        let record = PreferenceArchive.RepositoryRecord(id: source.notificationID, remoteIdentities: PreferenceArchive.remoteIdentities(source),
                                                         appearance: .init(), monitoring: .init())
        let archive = PreferenceArchive(lookoutVersion: "0.7.0", repositories: [record])
        #expect(archive.matches([first])[record.id] == [first.notificationID])
        #expect(archive.matches([])[record.id] == [])
        let session = PreferenceImportSession(archive: archive, candidates: archive.matches([first, second]))
        #expect(session.candidates[record.id]?.count == 2)
        #expect(session.automatic.isEmpty)
        #expect(!record.remoteIdentities.isEmpty && record.remoteIdentities.allSatisfy { $0.count == 64 })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_TEST"] == "1"))
    func rendersTransferMonitoringAndAccessibilityControls() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let key = "Lookout.TransferNative." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let preferences = Preferences(defaults: defaults)
        let monitor = Monitor(preferences: preferences)
        let transfer = PreferenceTransfer(preferences: preferences, monitor: monitor,
                                          applications: DeveloperApplications(defaults: defaults), github: nil)
        let repository = Repository(path: "/Projects/Field Notes")
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func render<V: View>(_ view: V, width: Int, height: Int, name: String, expected: String) async throws {
            window.contentViewController = NSHostingController(rootView: ThemedScene(preferences: preferences) { view })
            window.setContentSize(NSSize(width: width, height: height))
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(350))
            #expect(LookoutNativeCapture.text(window).localizedStandardContains(expected))
            try LookoutNativeCapture.write(window, named: name, version: "0.7.0")
        }
        try await render(PreferenceExportOptions { _ in }, width: 465, height: 450, name: "export-preferences", expected: "Export Preferences")
        let archive = transfer.capture([.appearance, .monitoring, .organisation])
        try await render(PreferenceImportReview(transfer: transfer, session: .init(archive: archive, candidates: [:])) { _ in },
                         width: 620, height: 570, name: "import-preview", expected: "Review Preference Import")
        preferences.setMonitoring(.init(local: 120, remote: 900), for: repository)
        try await render(RepositoryMonitoringView(monitor: monitor, preferences: preferences, repository: repository).padding(),
                         width: 445, height: 200, name: "monitoring", expected: "Reduced")
        preferences.statusAccessibility.palette = .redGreen
        try await render(AppearanceSettings(preferences: preferences), width: 690, height: 620,
                         name: "accessibility", expected: "Git Status Accessibility")
        try await render(RepositoryOrganisationView(monitor: monitor, preferences: preferences),
                         width: 735, height: 485, name: "manage-repositories", expected: "Manage Repositories")
        try await render(RepositorySymbolPicker { _ in }, width: 320, height: 310,
                         name: "repository-symbols", expected: "Web development")
    }
}
