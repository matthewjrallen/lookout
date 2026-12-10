import Foundation

public struct RepositoryPreference: Codable, Equatable, Identifiable, Sendable {
    public let path: String
    let identity: String?

    public var id: String { identity ?? path }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }

    init(path: String, identity: String?) {
        self.path = path
        self.identity = identity
    }

    func matches(path: String, identity: String?) -> Bool {
        if let saved = self.identity, let identity { return saved == identity }
        return self.path == path
    }
}

struct PausedRepository: Codable, Equatable {
    var preference: RepositoryPreference
    var snapshot: Repository
}
