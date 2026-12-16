import Foundation

public enum RepositoryDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact = "Compact"
    case standard = "Standard"
    case expanded = "Expanded"
    public var id: Self { self }
}

public struct RepositoryDisplayPreferences: Codable, Equatable, Sendable {
    public var mode = RepositoryDisplayMode.standard
    public var showsIcons = true
    public var showsColours = true
    public var showsBranches = true
    public var showsTags = true
    public var keepsExpandedActions = true
    public var showsGroupCounts = true
    public var showsGroupAttention = true
    public var remembersGroups = true
    public var favouritesFirst = false
    public var reversesSort = false
    public init() {}
}

public struct RepositoryGroupDefinition: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var symbol = "folder"
    public var colour: String?

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

public struct RepositoryTag: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var colour: String?

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

public struct RepositoryOrganisation: Codable, Equatable, Sendable {
    public var groups: [RepositoryGroupDefinition] = []
    public var tags: [RepositoryTag] = []
    public var manualOrder: [String] = []
    public init() {}

    public static func normalisedName(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
    }

    public static func equivalentNames(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                  locale: Locale(identifier: "en_US_POSIX")) == .orderedSame
    }
}

public struct RepositoriesFilter: Codable, Equatable, Sendable {
    public var status = RepositoryFilter.all
    public var tags: Set<UUID> = []
    public var group: UUID?
    public var matchesAllTags = false
    public var additionalStatuses: Set<RepositoryFilter> = []
    public init() {}
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        status = try values.decode(RepositoryFilter.self, forKey: .status)
        tags = try values.decode(Set<UUID>.self, forKey: .tags)
        group = try values.decodeIfPresent(UUID.self, forKey: .group)
        matchesAllTags = try values.decode(Bool.self, forKey: .matchesAllTags)
        additionalStatuses = try values.decode(Set<RepositoryFilter>.self, forKey: .additionalStatuses).subtracting([.all])
    }

    public var isActive: Bool { status != .all || !tags.isEmpty || group != nil || !additionalStatuses.isEmpty }
}
