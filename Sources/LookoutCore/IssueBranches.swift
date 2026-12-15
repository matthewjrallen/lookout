import Foundation

public struct IssueBranchNaming: Codable, Equatable, Sendable {
    public var template = "{prefix}/{number}-{slug}"
    public var defaultPrefix = "feature"

    public init() {}

    public func name(number: Int, title: String, labels: [String]) -> String? {
        guard number > 0, template.utf8.count <= 180,
              defaultPrefix.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9_-]{0,23}$"#, options: .regularExpression) != nil
        else { return nil }
        let tags = Set(labels.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let prefix = tags.contains("bug") ? "fix"
            : tags.contains("documentation") ? "docs"
            : tags.contains("refactoring") ? "refactor"
            : tags.contains("maintenance") ? "chore"
            : !tags.isDisjoint(with: ["enhancement", "feature"]) ? "feature"
            : defaultPrefix
        let excerpt = String(title.prefix(240))
        let latin = excerpt.applyingTransform(.toLatin, reverse: false) ?? excerpt
        let words = latin.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
        let slug = String(words.prefix(64)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let result = template.replacingOccurrences(of: "{prefix}", with: prefix)
            .replacingOccurrences(of: "{number}", with: String(number))
            .replacingOccurrences(of: "{slug}", with: slug.isEmpty ? "issue" : slug)
        guard result.utf8.count <= 240, !result.contains("{"), !result.contains("}"),
              template.contains("{number}") || template.contains("{slug}") else { return nil }
        return result
    }
}

public struct BranchIssue: Codable, Equatable, Sendable {
    public let repository: String
    public let number: Int

    public init?(repository: String, number: Int) {
        guard number > 0,
              repository.range(of: #"^[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+\z"#, options: .regularExpression) != nil,
              !repository.hasSuffix("/."), !repository.hasSuffix("/..") else { return nil }
        self.repository = repository
        self.number = number
    }

    public var reference: String { "Refs \(repository)#\(number)" }
    public var url: URL? {
        guard Self(repository: repository, number: number) != nil else { return nil }
        return URL(string: "https://github.com/\(repository)/issues/\(number)")
    }
}
