import Foundation
@testable import LookoutCore
import Testing

struct RepositoryPersonalisationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_BENCHMARK"] == "1"))
    func benchmarksLargeOrganisedCollection() {
        var organisation = RepositoryOrganisation()
        organisation.groups = (0..<30).map { RepositoryGroupDefinition(name: "Group \($0)") }
        organisation.tags = (0..<55).map { RepositoryTag(name: "Tag \($0)") }
        let repositories = (0..<2_000).map { Repository(path: "/Projects/Project \($0)") }
        var values: [String: RepositoryPersonalisation] = [:]
        for (index, repository) in repositories.enumerated() {
            var value = RepositoryPersonalisation()
            value.name = "Custom \(index)"
            value.group = organisation.groups[index % organisation.groups.count].id
            value.tags = [organisation.tags[index % organisation.tags.count].id, organisation.tags[0].id]
            values[repository.notificationID] = value
        }
        var filters = RepositoriesFilter()
        filters.tags = [organisation.tags[0].id]
        var timings: [Duration] = []
        for _ in 0..<7 {
            let start = ContinuousClock.now
            let result = RepositoryList(repositories: repositories, folders: [], favourites: [], query: "Custom",
                filter: .all, sort: .nameAscending, grouping: .custom, visibility: .show,
                separateFavourites: false, personalisations: values, organisation: organisation, filters: filters)
            timings.append(start.duration(to: .now))
            #expect(result.matchingCount == repositories.count)
            #expect(result.groups.count == organisation.groups.count)
        }
        print("Organised list: 2,000 repositories, 30 groups, 55 tags, median \(timings.sorted()[3])")
    }

    @Test @MainActor func groupsTagsFiltersAndDisplayPersist() throws {
        let key = "Lookout.Organisation." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let preferences = Preferences(defaults: defaults)
        var clients = RepositoryGroupDefinition(name: "  Client   Projects ")
        let tools = RepositoryGroupDefinition(name: "Tools")
        let swift = RepositoryTag(name: "Swift")
        let production = RepositoryTag(name: "Production")
        #expect(preferences.saveGroup(clients))
        #expect(preferences.saveGroup(tools))
        #expect(preferences.saveTag(swift))
        #expect(!preferences.saveTag(RepositoryTag(name: " swift ")))
        #expect(preferences.saveTag(production))
        clients.name = "Client work"
        #expect(preferences.saveGroup(clients))
        preferences.repositoryOrganisation.groups.swapAt(0, 1)
        preferences.repositoryDisplay.mode = .compact
        preferences.repositoryGrouping = .custom
        preferences.setGroupExpanded("custom:" + clients.id.uuidString, false)
        var app = Repository(path: "/Work/Atlas")
        app.tree = WorkingTree()
        app.tree?.changed = 3
        let library = Repository(path: "/Tools/Beacon")
        let ungrouped = Repository(path: "/Side/Archive")
        preferences.updateOrganisation(for: [app]) { $0.group = clients.id; $0.tags = [swift.id, production.id] }
        preferences.updateOrganisation(for: [library]) { $0.group = tools.id; $0.tags = [swift.id] }
        let restored = Preferences(defaults: defaults)
        #expect(restored.repositoryDisplay.mode == .compact)
        #expect(restored.repositoryGrouping == .custom)
        #expect(!restored.isGroupExpanded("custom:" + clients.id.uuidString))

        func list(_ query: String, _ filters: RepositoriesFilter = .init()) -> RepositoryList {
            RepositoryList(repositories: [app, library, ungrouped], folders: [], favourites: [], query: query,
                           filter: .all, sort: .changed, grouping: .custom, visibility: .show,
                           separateFavourites: false, personalisations: restored.personalisations,
                           organisation: restored.repositoryOrganisation, filters: filters)
        }
        #expect(list("").groups.map(\.name) == ["Tools", "Client work", "Ungrouped"])
        #expect(list("client work").groups.flatMap(\.repositories).map(\.id) == [app.id])
        #expect(list("uncommitted").groups.first?.attention == 1)
        var filters = RepositoriesFilter()
        filters.tags = [swift.id, production.id]
        #expect(list("", filters).matchingCount == 2)
        filters.matchesAllTags = true
        #expect(list("", filters).groups.flatMap(\.repositories).map(\.id) == [app.id])
        #expect(!restored.deleteUnusedTag(swift.id))
        restored.deleteGroup(clients.id)
        #expect(restored.personalisation(for: app).group == nil)
        #expect(restored.personalisation(for: app).tags == [swift.id, production.id])
    }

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
