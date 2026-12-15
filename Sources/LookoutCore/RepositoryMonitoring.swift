import Foundation

public struct RepositoryMonitoring: Codable, Equatable, Sendable {
    public var local: Int?
    public var remote: Int?

    public init(local: Int? = nil, remote: Int? = nil) {
        self.local = local.map { min(300, max(15, $0)) }
        self.remote = remote.map { min(1800, max(60, $0)) }
    }

    public var validated: Self { Self(local: local, remote: remote) }

    public func effective(global: RefreshIntervals) -> RefreshIntervals {
        let values = validated
        return RefreshIntervals(local: values.local ?? global.local, remote: values.remote ?? global.remote,
                                discovery: global.discovery)
    }
}
