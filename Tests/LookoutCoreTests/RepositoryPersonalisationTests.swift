import Foundation
@testable import LookoutCore
import Testing

struct RepositoryPersonalisationTests {
    @Test @MainActor func preferencesFollowRepositoryIdentityAndSearchBothNames() throws {
        let key = "Lookout.Personalisation." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let preferences = Preferences(defaults: defaults)
        var repository = Repository(path: "/Projects/ember-and-tide")
        repository.identity = "stable-test-identity"
        var appearance = RepositoryPersonalisation()
        appearance.name = "  Ember & Tide  "
        appearance.colour = "28948F"
        appearance.icon = .symbol("globe")
        preferences.setPersonalisation(appearance, for: repository)
        let restored = Preferences(defaults: defaults)
        #expect(restored.displayName(for: repository) == "Ember & Tide")
        #expect(repository.name == "ember-and-tide")
        for query in [repository.name, "Ember & Tide"] {
            let list = RepositoryList(repositories: [repository], folders: [], favourites: [],
                                      query: query, filter: .all, sort: .nameAscending, grouping: .status,
                                      visibility: .show, separateFavourites: false, personalisations: restored.personalisations)
            #expect(list.matchingCount == 1)
        }
        var moved = Repository(path: "/Projects/Moved")
        moved.identity = repository.identity
        #expect(restored.personalisation(for: moved).icon == .symbol("globe"))
        #expect(restored.personalisation(for: moved).colour == "28948F")
        restored.setPersonalisation(.init(), for: moved)
        #expect(restored.displayName(for: repository) == repository.name)
        #expect(restored.personalisations.isEmpty)
    }

    @Test func validatesAndStoresBoundedImagesIndependentlyOfSource() async throws {
        let fixture = try Fixture()
        let source = fixture.root.appending(path: "selected.png")
        let png = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a8boAAAAASUVORK5CYII="))
        try png.write(to: source)
        let library = RepositoryIconLibrary(directory: fixture.root.appending(path: "icons"))
        let id = try await library.importFile(source)
        try FileManager.default.removeItem(at: source)
        let stored = try #require(await library.imageData(id))
        #expect(RepositoryIconLibrary.identifier(stored) == id)
        #expect(await library.imageData("../selected") == nil)
        #expect(throws: RepositoryIconError.self) { try RepositoryIconLibrary.canonicalImage(Data("<svg/>".utf8)) }
        #expect(throws: RepositoryIconError.self) {
            try RepositoryIconLibrary.canonicalImage(Data(count: 4 * 1024 * 1024 + 1))
        }
    }
}
