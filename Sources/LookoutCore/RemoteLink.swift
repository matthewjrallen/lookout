import Foundation

public struct RemoteLink: Codable, Equatable, Identifiable, Sendable {
    public let name: String
    public let copyURL: String?
    public let webURL: URL?
    public var id: String { name }

    init(name: String, location: String) {
        self.name = name
        (copyURL, webURL) = Self.links(location)
    }

    public func commitURL(_ hash: String) -> URL? {
        guard [40, 64].contains(hash.utf8.count), hash.allSatisfy(\.isHexDigit) else { return nil }
        return browserLink(github: "commit", gitlab: "-/commit", bitbucket: "commits", target: hash)
    }

    public func branchURL(upstream: Upstream) -> URL? {
        guard upstream.remote == name, upstream.source.hasPrefix("refs/heads/") else { return nil }
        let branch = String(upstream.source.dropFirst("refs/heads/".count))
        return browserLink(github: "tree", gitlab: "-/tree", bitbucket: "src", target: branch)
    }

    private func browserLink(github: String, gitlab: String, bitbucket: String, target: String) -> URL? {
        guard let webURL, let host = webURL.host?.lowercased() else { return nil }
        let parts = target.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        let route: String
        if host.split(separator: ".").contains("github") { route = github }
        else if host.split(separator: ".").contains("gitlab") { route = gitlab }
        else if host == "bitbucket.org" { route = bitbucket }
        else { return nil }
        return webURL.appendingPathComponent(route).appendingPathComponent(target)
    }

    private static func links(_ location: String) -> (String?, URL?) {
        guard !location.isEmpty, location.rangeOfCharacter(from: .controlCharacters) == nil else {
            return (nil, nil)
        }
        if location.hasPrefix("/") || location.hasPrefix("./") || location.hasPrefix("../")
            || !location.contains(":") {
            return (location, nil)
        }

        var components: URLComponents
        if location.contains("://") {
            guard let parsed = URLComponents(string: location) else { return (nil, nil) }
            components = parsed
        } else {
            let pieces = location.split(separator: ":", maxSplits: 1)
            guard pieces.count == 2, !pieces[0].contains("/"),
                  let host = pieces[0].split(separator: "@").last, !pieces[1].hasPrefix("/"),
                  !pieces[1].contains("?"), !pieces[1].contains("#") else { return (nil, nil) }
            components = URLComponents()
            components.scheme = "ssh"
            components.host = String(host)
            if pieces[0].hasPrefix("git@") { components.user = "git" }
            components.path = "/" + pieces[1]
        }

        guard let scheme = components.scheme?.lowercased(), ["file", "http", "https", "ssh", "git"].contains(scheme)
        else { return (nil, nil) }
        // Drop credentials before storing or displaying anything. Git hosting normally
        // uses this literal SSH account, so keep it for a usable clone URL.
        if scheme != "ssh" || components.user != "git" || components.password != nil { components.user = nil }
        components.password = nil
        components.query = nil
        components.fragment = nil
        guard !components.path.isEmpty,
              components.path.rangeOfCharacter(from: .controlCharacters) == nil,
              let address = components.string else { return (nil, nil) }
        guard scheme != "file" else { return (address, nil) }
        guard let host = components.host?.lowercased(), !host.isEmpty else { return (nil, nil) }

        let labels = host.split(separator: ".")
        let gitlab = host == "gitlab.com" || (labels.count >= 2 && labels.contains("gitlab"))
        let github = host == "github.com" || (labels.count >= 2 && labels.contains("github"))
        let bitbucket = host == "bitbucket.org"
        guard gitlab || github || bitbucket else { return (address, nil) }

        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(".git") { path.removeLast(4) }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let project = parts.dropFirst()
        guard parts.first == "", gitlab ? project.count >= 2 : project.count == 2,
              project.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." &&
                  $0.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) }
              }) else { return (address, nil) }

        if scheme != "https" && scheme != "http" {
            guard (scheme == "ssh" && (components.port == nil || components.port == 22))
                    || (scheme == "git" && components.port == nil) else { return (address, nil) }
            components.scheme = "https"
            components.port = nil
        }
        components.user = nil
        components.path = path
        return (address, components.url)
    }
}

public extension Repository {
    var remoteLinks: [RemoteLink] { developmentRemotes ?? [] }

    var preferredRemoteLink: RemoteLink? {
        if let name = remote.upstream?.remote, let upstream = remoteLinks.first(where: { $0.name == name }) {
            return upstream
        }
        return remoteLinks.first { $0.name == "origin" } ?? (remoteLinks.count == 1 ? remoteLinks.first : nil)
    }
}
