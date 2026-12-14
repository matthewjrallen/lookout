import Foundation

enum GitHubError: String, LocalizedError {
    case cli = "Install GitHub CLI and run gh auth login for github.com."
    case keychain = "Keychain access failed. Unlock your keychain and try again."
    case authentication = "Credentials expired or revoked. Reconnect to GitHub."
    case forbidden = "Access denied. Check token permissions, organisation approval and SSO."
    case missing = "Missing or inaccessible on GitHub. Check repository access and the remote."
    case moved = "Repository renamed or transferred. Review its new location and update the Git remote."
    case limited = "Rate limited. Refresh will resume after GitHub’s waiting period."
    case offline = "Cannot reach GitHub. Check the network connection."
    case service = "GitHub is temporarily unavailable."
    case invalid = "Unsupported GitHub response or feature. Open on GitHub."
    case conflict = "GitHub rejected the change. Check the fields, permissions and branch rules."
    case stale = "The remote version changed. Refresh and review it before submitting."
    case unsafe = "Review, checks or repository rules prevent this merge. Open on GitHub."
    case uncertain = "Remote outcome unknown. Check GitHub before trying again."
    case log = "Logs unavailable, expired, restricted, compressed or larger than 2 MiB."
    case large = "Response exceeds Lookout’s display limit. Open on GitHub."
    case cancelled = "Cancelled."
    var errorDescription: String? { rawValue }
    static func safe(_ error: Error) -> Self {
        (error as? Self) ?? (error is CancellationError ? .cancelled : .invalid)
    }
}

struct GitHubResponse: Sendable {
    let status: Int
    var data = Data()
    var headers: [String: String] = [:]
    var next: Bool { headers["link"]?.contains("rel=\"next\"") == true }
}

protocol GitHubTransport: Sendable {
    func send(_ request: URLRequest, limit: Int) async throws -> GitHubResponse
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

final class GitHubNetwork: GitHubTransport, Sendable {
    private let session: URLSession
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 45
        config.httpMaximumConnectionsPerHost = 3
        session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    func send(_ request: URLRequest, limit: Int) async throws -> GitHubResponse {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalid }
        var result = GitHubResponse(status: http.statusCode)
        for field in ["etag", "link", "retry-after", "x-ratelimit-remaining", "x-ratelimit-reset", "location"] {
            result.headers[field] = http.value(forHTTPHeaderField: field)
        }
        guard http.expectedContentLength <= limit else { throw GitHubError.large }
        for try await byte in bytes {
            guard result.data.count < limit else { throw GitHubError.large }
            result.data.append(byte)
        }
        return result
    }
}

/// Each authenticated session owns its transport, conditional cache and request group.
actor GitHubAPI {
    private let token: String
    private let transport: any GitHubTransport
    private let now: @Sendable () -> Date
    private var pending: [String: Task<GitHubResponse, Error>] = [:]
    private var cache: [String: GitHubResponse] = [:]
    private var order: [String] = []
    private var active = 0
    private var stopped = false
    private var blockedUntil = Date.distantPast
    private var delay: Double = 1
    private(set) var quota = "No rate information yet"

    init(token: String, transport: any GitHubTransport = GitHubNetwork(),
         now: @escaping @Sendable () -> Date = { Date() }) throws {
        guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw GitHubError.authentication }
        self.token = token
        self.transport = transport
        self.now = now
    }

    func clear(stop: Bool = false) {
        stopped = stopped || stop
        for task in pending.values { task.cancel() }
        cache.removeAll()
        order.removeAll()
    }

    func read(_ path: String, fresh: Bool = false, graph: Data? = nil) async throws -> GitHubResponse {
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        let key = path + (graph?.base64EncodedString() ?? "")
        if fresh {
            return try await perform(path, method: graph == nil ? "GET" : "POST", body: graph, write: false, fresh: true)
        }
        if let task = pending[key] {
            let value = try await task.value
            try Task.checkCancellation()
            return value
        }
        let task = Task { try await self.perform(path, method: graph == nil ? "GET" : "POST",
                                                body: graph, write: false, fresh: fresh) }
        pending[key] = task
        defer { pending[key] = nil }
        let response = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        try Task.checkCancellation()
        return response
    }

    func write(_ path: String, method: String, data: Data) async throws -> Data {
        try await perform(path, method: method, body: data, write: true, fresh: true).data
    }

    private func acquire() async throws {
        while active >= 3 { try await Task.sleep(for: .milliseconds(60)) }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        guard now() >= blockedUntil else { throw GitHubError.limited }
        active += 1
    }

    private func perform(_ path: String, method: String, body: Data?, write: Bool, fresh: Bool) async throws -> GitHubResponse {
        guard path.hasPrefix("/"), let url = URL(string: "https://api.github.com" + path),
              url.host == "api.github.com" else { throw GitHubError.invalid }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Lookout", forHTTPHeaderField: "User-Agent")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let existing = fresh ? nil : cache[path]
        request.setValue(existing?.headers["etag"], forHTTPHeaderField: "If-None-Match")
        try await acquire()
        defer { active -= 1 }
        for attempt in 0...1 {
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            guard now() >= blockedUntil else { throw GitHubError.limited }
            let result: GitHubResponse
            do { result = try await transport.send(request, limit: 12 * 1024 * 1024) }
            catch {
                if write { throw GitHubError.uncertain }
                try Task.checkCancellation()
                if let error = error as? GitHubError { throw error }
                if attempt == 1 { throw GitHubError.offline }
                try await Task.sleep(for: .seconds(1))
                continue
            }
            guard !stopped else { throw write ? GitHubError.uncertain : .cancelled }
            let headers = result.headers
            let remaining = headers["x-ratelimit-remaining"]
            let reset = headers["x-ratelimit-reset"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
            if let remaining { quota = "\(remaining) remaining" }
            let limited = result.status == 429 || (result.status == 403 && (remaining == "0" ||
                headers["retry-after"] != nil || String(decoding: result.data, as: UTF8.self).lowercased().contains("rate limit")))
            if limited || remaining == "0" {
                let wait = headers["retry-after"].flatMap(Double.init) ?? 60 * delay
                blockedUntil = max(blockedUntil, now().addingTimeInterval(wait), remaining == "0" ? reset ?? now() : now())
                quota = "Paused until " + blockedUntil.formatted()
                delay = min(32, delay * 2)
                if limited { throw GitHubError.limited }
            } else if now() >= blockedUntil { delay = 1 }
            switch result.status {
            case 200..<300:
                if write {
                    cache.removeAll()
                    order.removeAll()
                } else if method == "GET", headers["etag"] != nil, !path.hasSuffix("/logs"), !Task.isCancelled {
                    order.removeAll { $0 == path }
                    order.append(path)
                    cache[path] = result
                    while cache.count > 96 || cache.values.reduce(0, { $0 + $1.data.count }) > 24 * 1024 * 1024 {
                        cache[order.removeFirst()] = nil
                    }
                }
                return result
            case 304: if let existing { return existing }; throw GitHubError.invalid
            case 302 where path.hasSuffix("/logs"): return result
            case 300..<400: throw GitHubError.moved
            case 401: clear(stop: true); throw GitHubError.authentication
            case 403: throw GitHubError.forbidden
            case 404, 410: throw GitHubError.missing
            case 500...599:
                if write { throw GitHubError.uncertain }
                guard attempt == 0 else { throw GitHubError.service }
                try await Task.sleep(for: .seconds(1))
            default: throw GitHubError.conflict
            }
        }
        throw GitHubError.service
    }

    func jobLog(_ repo: String, job: Int) async throws -> String {
        let result = try await read("/repos/\(repo)/actions/jobs/\(job)/logs", fresh: true)
        guard let location = result.headers["location"], let url = URL(string: location),
              url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), [".blob.core.windows.net", ".actions.githubusercontent.com",
                                                ".githubusercontent.com"].contains(where: host.hasSuffix)
        else { throw GitHubError.log }
        try await acquire()
        defer { active -= 1 }
        // Signed URL gets a new, unauthenticated request. Never extract workflow archives.
        let log = try await transport.send(URLRequest(url: url), limit: 2 * 1024 * 1024)
        guard log.status == 200, !log.data.starts(with: [80, 75]), !log.data.contains(0),
              let value = String(data: log.data, encoding: .utf8) else { throw GitHubError.log }
        guard !stopped else { throw CancellationError() }
        return GitHubPrompt.redact(value)
    }
}
