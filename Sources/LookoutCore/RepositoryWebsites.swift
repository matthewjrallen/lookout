import Darwin
import Foundation

public struct WebsiteURL: Codable, Equatable, Sendable {
    public let url: URL

    public init?(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              !text.contains("\\"),
              let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = parts.host, !host.isEmpty,
              host.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              !host.contains(where: { "/\\@%#?".contains($0) }),
              parts.user == nil, parts.password == nil, parts.port.map({ (1...65535).contains($0) }) != false,
              let url = parts.url else { return nil }
        self.url = url
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        guard let parsed = WebsiteURL(try value.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid project website URL")
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(url.absoluteString)
    }
}

public struct RepositoryWebsites: Codable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case development = "Development", live = "Live"
        public var id: Self { self }
    }

    public var development: WebsiteURL?
    public var live: WebsiteURL?

    public init(development: WebsiteURL? = nil, live: WebsiteURL? = nil) {
        self.development = development
        self.live = live
    }

    public subscript(_ kind: Kind) -> WebsiteURL? {
        kind == .development ? development : live
    }
}

struct SavedRepositoryWebsites: Codable, Equatable {
    let repository: RepositoryPreference
    let websites: RepositoryWebsites
}

public enum DDEVWebsite {
    public static func suggestion(for root: URL) async -> WebsiteURL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let task = Task.detached(priority: .utility) { suggestion(for: root, home: home) }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    static func suggestion(for root: URL, home: URL) -> WebsiteURL? {
        do {
            guard let project = try settings(in: root.appendingPathComponent(".ddev"), base: "config") else { return nil }
            let global = try settings(in: home.appendingPathComponent(".ddev"), base: "global_config") ?? [:]
            if Task.isCancelled || global["omit_containers"]?.contains("ddev-router") == true { return nil }

            let name = project["name"] ?? root.lastPathComponent
            let domain = project["project_tld"] ?? global["project_tld"] ?? "ddev.site"
            let port = project["router_https_port"] ?? global["router_https_port"] ?? "443"
            guard validLabel(name), !domain.isEmpty,
                  domain.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ validLabel(String($0)) }),
                  let number = Int(port), (1...65535).contains(number) else { return nil }
            return WebsiteURL("https://\(name).\(domain)" + (number == 443 ? "" : ":\(number)"))
        } catch {
            return nil
        }
    }

    private enum ConfigError: Error { case unreadable, unsupported }

    private static func settings(in directory: URL, base: String) throws -> [String: String]? {
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if descriptor == -1 && errno == ENOENT { return nil }
        guard descriptor >= 0, let stream = fdopendir(descriptor) else {
            if descriptor >= 0 { close(descriptor) }
            throw ConfigError.unreadable
        }
        defer { closedir(stream) }

        var overrides: [String] = []
        var inspected = 0
        while let entry = readdir(stream) {
            try Task.checkCancellation()
            inspected += 1
            guard inspected <= 1024 else { throw ConfigError.unsupported }
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                    String(validatingUTF8: $0)
                }
            }
            if let name, name.hasPrefix(base + "."), name.hasSuffix(".yaml"), name != base + ".yaml" {
                overrides.append(name)
                guard overrides.count <= 16 else { throw ConfigError.unsupported }
            }
        }
        guard let config = try read(base + ".yaml", in: descriptor) else {
            if base == "global_config", !overrides.isEmpty { throw ConfigError.unsupported }
            return nil
        }
        var result = try fields(config)
        for name in overrides.sorted() {
            if let other = try read(name, in: descriptor) {
                let extra = try fields(other)
                // A disabled router is global and additive.
                if extra["omit_containers"]?.contains("ddev-router") == true {
                    result["omit_containers"] = "ddev-router"
                }
                result.merge(extra.filter { $0.key != "omit_containers" }) { _, latest in latest }
            }
        }
        return result
    }

    private static func read(_ name: String, in directory: Int32) throws -> String? {
        let descriptor = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if descriptor == -1 && errno == ENOENT { return nil }
        guard descriptor >= 0 else { throw ConfigError.unreadable }
        defer { close(descriptor) }
        var info = stat()
        let limit = 64 * 1024
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else {
            throw ConfigError.unreadable
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit, let text = String(data: data, encoding: .utf8) else { throw ConfigError.unreadable }
        return text
    }

    // Only read the top-level values that determine the standard router address.
    // DDEV configuration can also contain executable hooks and arbitrary extension data.
    private static func fields(_ text: String) throws -> [String: String] {
        var result: [String: String] = [:]
        let keys = ["name", "project_tld", "router_https_port", "omit_containers"]
        var readsOmittedContainers = false
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if readsOmittedContainers, trimmed.hasPrefix("- ") {
                if trimmed.dropFirst(2).contains("ddev-router") { result["omit_containers"] = "ddev-router" }
                continue
            }
            if line.first?.isWhitespace == true { continue }
            readsOmittedContainers = false
            if trimmed.hasPrefix("<<:") || trimmed.hasPrefix("{") || trimmed.hasPrefix("\"") || trimmed.hasPrefix("'") {
                throw ConfigError.unsupported
            }
            let parts = trimmed.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            guard keys.contains(key) else { continue }
            guard result[key] == nil else { throw ConfigError.unsupported }
            var value = parts[1].prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
            if key == "omit_containers" {
                guard value.isEmpty || (value.hasPrefix("[") && value.hasSuffix("]")) else { throw ConfigError.unsupported }
                result[key] = value
                readsOmittedContainers = value.isEmpty
                continue
            }
            if value.count >= 2, (value.hasPrefix("'") && value.hasSuffix("'")) || (value.hasPrefix("\"") && value.hasSuffix("\"")) {
                value = String(value.dropFirst().dropLast())
            }
            if value.isEmpty { continue }
            guard value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                || (97...122).contains($0) || $0 == 45 || $0 == 46 }) else { throw ConfigError.unsupported }
            result[key] = value
        }
        return result
    }

    private static func validLabel(_ text: String) -> Bool {
        (1...63).contains(text.utf8.count) && !text.hasPrefix("-") && !text.hasSuffix("-")
            && text.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }
    }
}
