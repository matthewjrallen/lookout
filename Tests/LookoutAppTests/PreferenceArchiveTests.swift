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
        let transfer = PreferenceTransfer(preferences: preferences, monitor: monitor, applications: apps, io: io,
                                          iconLibrary: RepositoryIconLibrary(directory: fixture.appending(path: "icons")))
        defaults.set("hidden test credential", forKey: "git-token")
        defaults.set("hidden test credential", forKey: "commitDraft.secret")
        preferences.appearance.family = .cobaltCurrent
        preferences.appearance.lightTheme = .emberCoast
        preferences.appearance.darkTheme = .violetFrequency
        preferences.appearance.usesSeparateThemes = true
        preferences.repositoryDisplay.mode = .expanded
        let exported = transfer.capture([.appearance, .display])
        let bytes = try await io.encode(exported)
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(!text.contains("hidden test credential"))
        #expect(!text.contains("\"connected\""))
        #expect(!text.contains("\"enabled\""))
        let path = fixture.appending(path: "export.json")
        try bytes.write(to: path)
        let parsed = try await io.read(path)
        #expect(parsed.categories == [.appearance, .display])

        preferences.appearance = .init()
        preferences.repositoryDisplay.mode = .compact
        try await transfer.apply(parsed, categories: [.appearance], mapping: [:], folders: [], replace: false)
        #expect(preferences.appearance.lightTheme == .emberCoast)
        #expect(preferences.appearance.darkTheme == .violetFrequency)
        #expect(preferences.repositoryDisplay.mode == .compact)
        #expect(defaults.string(forKey: "git-token") == "hidden test credential")
        let recovery = try await io.recover()
        try await transfer.apply(recovery, categories: [.appearance], mapping: [:], folders: [], replace: true, recovery: true)
        #expect(preferences.appearance.family == .native)
        #expect(defaults.string(forKey: "commitDraft.secret") == "hidden test credential")
    }

    @Test func chosenImagesAndOriginsRoundTripThroughPreferenceTransfer() async throws {
        let key = "Lookout.IconArchive." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        let root = FileManager.default.temporaryDirectory.appending(path: key, directoryHint: .isDirectory)
        defer { defaults.removePersistentDomain(forName: key); try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "favicon.png")
        let png = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a8boAAAAASUVORK5CYII="))
        try png.write(to: file)
        let originalLibrary = RepositoryIconLibrary(directory: root.appending(path: "original"))
        let candidate = try await originalLibrary.importCandidate(file)
        let identifier = try await originalLibrary.storeCandidate(candidate)
        let repository = Repository(path: root.path)
        let preferences = Preferences(defaults: defaults)
        let monitor = Monitor(preferences: preferences)
        let io = PreferenceArchiveIO(recoveryURL: root.appending(path: "recovery.json"))
        let apps = DeveloperApplications(defaults: defaults)
        var appearance = RepositoryPersonalisation()
        appearance.icon = .image(identifier)
        appearance.iconOrigin = candidate.origin
        preferences.setPersonalisation(appearance, for: repository)
        let sender = PreferenceTransfer(preferences: preferences, monitor: monitor, applications: apps, io: io,
                                        iconLibrary: originalLibrary)
        let archive = sender.capture([.repositories])
        let destination = root.appending(path: "archive.json")
        try await io.encode(archive, library: originalLibrary).write(to: destination)
        try FileManager.default.removeItem(at: file)
        let decoded = try await io.read(destination)
        #expect(decoded.repositories?.first?.appearance.iconOrigin == candidate.origin)
        #expect(decoded.icons?[identifier] == candidate.png)

        let incoming = RepositoryIconLibrary(directory: root.appending(path: "incoming"))
        let receiver = PreferenceTransfer(preferences: preferences, monitor: monitor, applications: apps, io: io,
                                          iconLibrary: incoming)
        preferences.setPersonalisation(.init(), for: repository)
        try await receiver.apply(decoded, categories: [.repositories], mapping: [:], folders: [], replace: true, recovery: true)
        #expect(preferences.personalisation(for: repository) == appearance)
        #expect(await incoming.displayData(appearance.icon, path: root.path) == candidate.png)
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
                                          applications: DeveloperApplications(defaults: defaults))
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

extension PreferenceArchiveTests {
    @Test func importsVersion070WithoutRestoringRetiredChoices() throws {
        let json = """
        {"schemaVersion":1,"lookoutVersion":"0.7.0","github":{"enabled":true,"minutes":5},
         "display":{"preferences":{"mode":"Expanded","showsIcons":true,"showsColours":true,"showsBranches":true,
         "showsTags":true,"showsGitHub":true,"keepsExpandedActions":true,"showsGroupCounts":true,
         "showsGroupAttention":true,"remembersGroups":true,"favouritesFirst":false,"reversesSort":false},
         "filters":{"status":"GitHub Repositories","tags":[],"matchesAllTags":false,
         "additionalStatuses":["GitHub Repositories","Diverged"]},
         "grouping":"By Status","sort":"Status Priority","visibility":"Show All","separateFavourites":true}}
        """
        let archive = try JSONDecoder().decode(PreferenceArchive.self, from: Data(json.utf8))
        #expect(archive.categories == [.display])
        #expect(archive.display?.preferences.mode == .expanded)
        #expect(archive.display?.filters.status == .all)
        #expect(archive.display?.filters.additionalStatuses == [.diverged])
        let exported = try JSONEncoder().encode(archive)
        #expect(!String(decoding: exported, as: UTF8.self).localizedCaseInsensitiveContains("github"))
    }

    @Test func migrationRetainsLocalNotificationsPreferencesAndDrafts() throws {
        let suite = "LookoutMigration." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let removed = ["github.settings", "branchIssues", "issueBranchNaming", "github.history.fixture", "github.activity.fixture"]
        for key in removed { defaults.set("old", forKey: key) }
        defaults.set("Refs #13", forKey: "commitDraft.fixture")
        let entry = NotificationHistoryEntry(date: Date(), kind: .incoming, title: "Incoming", detail: "Updates", submitted: true)
        let data = try PropertyListEncoder().encode([entry])
        let rows = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]])
        let mixed = rows + [["kind": "github"]]
        defaults.set(try PropertyListSerialization.data(fromPropertyList: mixed, format: .binary, options: 0), forKey: "notificationHistory")
        for _ in 0..<2 { IntegrationMigration.removePreferences(from: defaults) }
        #expect(removed.allSatisfy { defaults.object(forKey: $0) == nil })
        #expect(defaults.string(forKey: "commitDraft.fixture") == "Refs #13")
        let kept = try #require(defaults.data(forKey: "notificationHistory"))
        #expect(try PropertyListDecoder().decode([NotificationHistoryEntry].self, from: kept) == [entry])
        #expect(MacNotificationDelivery.destination(action: "inspect", category: "github", repositoryID: "old") == nil)
    }
}
