import Foundation

struct IconHTTPResponse: Sendable {
    let url: URL
    let bytes: Data
}

struct IconHTTPClient: Sendable {
    typealias Load = @Sendable (URL, Int) async throws -> IconHTTPResponse
    let load: Load

    enum Failure: Error { case invalidResponse, tooLarge, timeout }

    func get(_ url: URL, limit: Int) async throws -> IconHTTPResponse {
        guard let requested = Self.validURL(url.absoluteString) else { throw Failure.invalidResponse }
        let response = try await load(requested, limit)
        guard let finalURL = Self.validURL(response.url.absoluteString),
              requested.scheme?.lowercased() != "https" || finalURL.scheme?.lowercased() == "https" else {
            throw Failure.invalidResponse
        }
        guard response.bytes.count <= limit else { throw Failure.tooLarge }
        return .init(url: finalURL, bytes: response.bytes)
    }

    static func validURL(_ value: String, relativeTo base: URL? = nil) -> URL? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 4096, !text.contains("\\"),
              text.rangeOfCharacter(from: .controlCharacters) == nil,
              let url = URL(string: text, relativeTo: base)?.absoluteURL,
              let validated = WebsiteURL(url.absoluteString),
              var parts = URLComponents(url: validated.url, resolvingAgainstBaseURL: false) else { return nil }
        parts.fragment = nil
        return parts.url
    }

    static func sourceLabel(_ url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.query = nil
        parts?.fragment = nil
        return parts?.string ?? ""
    }

    static let network = Self { url, limit in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3
        let delegate = IconHTTPDelegate()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("Lookout", forHTTPHeaderField: "User-Agent")
        let (stream, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              let finalURL = response.url else { throw Failure.invalidResponse }
        guard response.expectedContentLength <= Int64(limit) else { throw Failure.tooLarge }

        var bytes = Data(capacity: max(0, Int(response.expectedContentLength)))
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        for try await byte in stream {
            if bytes.count >= limit { throw Failure.tooLarge }
            if bytes.count.isMultiple(of: 4096) {
                try Task.checkCancellation()
                guard clock.now < deadline else { throw Failure.timeout }
            }
            bytes.append(byte)
        }
        return .init(url: finalURL, bytes: bytes)
    }
}

private final class IconHTTPDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // URLSession calls delegate methods on its serial delegate queue. Each session handles one request.
    private var redirects = 0

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= 3, let target = request.url,
              let url = IconHTTPClient.validURL(target.absoluteString),
              response.url?.scheme?.lowercased() != "https" || url.scheme?.lowercased() == "https" else {
            completionHandler(nil)
            return
        }
        var cleanRequest = URLRequest(url: url)
        cleanRequest.setValue("Lookout", forHTTPHeaderField: "User-Agent")
        completionHandler(cleanRequest)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust: completionHandler(.performDefaultHandling, nil)
        default: completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

struct WebsiteRepositoryIcons {
    struct Result: Codable, Sendable {
        let candidates: [RepositoryIconCandidate]
        let available: Bool
    }

    // This tokeniser reads link attributes as text. It never instantiates a browser or evaluates page content.
    private static let tags = try! NSRegularExpression(pattern:
        #"(?is)<!--.*?(?:-->|\z)|<(script|style|title|textarea|template|noscript)\b[^>]*>.*?(?:</\1\s*>|\z)|</?([a-z][a-z0-9:-]*)(?=[\s/>])((?:[^"'<>]++|"[^"]*"|'[^']*')*)>"#)
    private static let attributes = try! NSRegularExpression(pattern:
        #"(?is)([^\s=/<>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?"#)
    private static let entities = try! NSRegularExpression(pattern: #"&(#(?:[0-9]{1,7}|[xX][0-9A-Fa-f]{1,6})|amp|quot|apos|lt|gt);"#)

    struct Link {
        let url: URL
        let size: Int
        let priority: Int
    }

    static func links(in html: String, page: URL) -> (icons: [Link], manifest: URL?) {
        let text = html as NSString
        var icons: [(href: String, size: Int, priority: Int)] = []
        var manifest: String?
        var base: URL?
        tags.enumerateMatches(in: html, range: NSRange(location: 0, length: text.length)) { match, _, stop in
            guard let match, match.range(at: 2).location != NSNotFound else { return }
            let tag = text.substring(with: match.range(at: 2)).lowercased()
            if tag == "body" { stop.pointee = true }
            guard tag == "link" || tag == "base", !text.substring(with: NSRange(location: match.range.location, length: 2)).hasSuffix("/") else { return }
            let raw = text.substring(with: match.range(at: 3)) as NSString
            var fields: [String: String] = [:]
            for field in attributes.matches(in: raw as String, range: NSRange(location: 0, length: raw.length)).prefix(32) {
                let key = raw.substring(with: field.range(at: 1)).lowercased()
                guard fields[key] == nil else { continue }
                let value = (2...4).map { field.range(at: $0) }.first { $0.location != NSNotFound }
                fields[key] = value.map { unescape(raw.substring(with: $0)) } ?? ""
            }
            guard let href = fields["href"] else { return }
            if tag == "base", base == nil { base = IconHTTPClient.validURL(href, relativeTo: page) }
            let rel = Set((fields["rel"] ?? "").lowercased().split(whereSeparator: \.isWhitespace))
            if rel.contains("manifest"), manifest == nil { manifest = href }
            if icons.count < 40, !rel.isDisjoint(with: ["apple-touch-icon", "apple-touch-icon-precomposed", "icon"]) {
                icons.append((href, size(fields["sizes"]), rel.contains("icon") ? 1 : 0))
            }
        }
        let documentBase = base ?? page
        return (icons.compactMap { icon in
            IconHTTPClient.validURL(icon.href, relativeTo: documentBase).map {
                Link(url: $0, size: icon.size, priority: icon.priority)
            }
        }, manifest.flatMap { IconHTTPClient.validURL($0, relativeTo: documentBase) })
    }

    private static func size(_ sizes: String?) -> Int {
        (sizes ?? "").lowercased().split(whereSeparator: \.isWhitespace).compactMap { value -> Int? in
            let pair = value.split(separator: "x").compactMap { Int($0) }
            guard pair.count == 2, pair[0] == pair[1], (1...4096).contains(pair[0]) else { return nil }
            return pair[0]
        }.max() ?? 0
    }

    private static func unescape(_ value: String) -> String {
        let text = NSMutableString(string: value)
        let named = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">"]
        for match in entities.matches(in: value, range: NSRange(location: 0, length: text.length)).reversed() {
            let key = text.substring(with: match.range(at: 1))
            if let replacement = named[key] { text.replaceCharacters(in: match.range, with: replacement) }
            if key.hasPrefix("#") {
                let number = key.dropFirst()
                let isHex = number.lowercased().hasPrefix("x")
                if let code = UInt32(isHex ? number.dropFirst() : number, radix: isHex ? 16 : 10),
                   let scalar = Unicode.Scalar(code) {
                    text.replaceCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return text as String
    }

    private struct Manifest: Decodable {
        struct Icon: Decodable {
            let src: String
            let sizes: String?
        }
        let icons: [Icon]
    }

    static func discover(_ site: URL, source: RepositoryIconSource, http: IconHTTPClient,
                         images: WebsiteIconImages) async -> Result {
        let limit = ContinuousClock.now + .seconds(7)
        let page = try? await http.get(site, limit: 512 * 1024)
        let pageURL = page?.url ?? site
        var links: [Link] = []
        if let page {
            let html = String(data: page.bytes, encoding: .utf8) ?? String(data: page.bytes, encoding: .windowsCP1252) ?? ""
            let declared = Self.links(in: html, page: pageURL)
            links = declared.icons
            if let url = declared.manifest, !Task.isCancelled, let response = try? await http.get(url, limit: 128 * 1024),
               let manifest = try? JSONDecoder().decode(Manifest.self, from: response.bytes) {
                links.append(contentsOf: manifest.icons.prefix(32).compactMap { icon in
                    IconHTTPClient.validURL(icon.src, relativeTo: response.url).map {
                        Link(url: $0, size: size(icon.sizes), priority: 2)
                    }
                })
            }
        }

        var seen = Set<URL>()
        let ordered = links.sorted {
            if $0.size != $1.size { return $0.size > $1.size }
            return $0.priority < $1.priority
        }.filter { seen.insert($0.url).inserted }
        var candidates: [RepositoryIconCandidate] = []
        for link in ordered.prefix(6) where ContinuousClock.now < limit && !Task.isCancelled {
            if let icon = await images.get(link.url) {
                candidates.append(candidate(icon, source: source))
            }
        }
        if candidates.isEmpty, ContinuousClock.now < limit, !Task.isCancelled,
           let fallback = IconHTTPClient.validURL("/favicon.ico", relativeTo: pageURL),
           !ordered.prefix(6).contains(where: { $0.url == fallback }), let icon = await images.get(fallback) {
            candidates.append(candidate(icon, source: source))
        }
        return Result(candidates: candidates, available: page != nil || !candidates.isEmpty)
    }

    private static func candidate(_ icon: WebsiteIconImages.Image, source: RepositoryIconSource) -> RepositoryIconCandidate {
        .init(image: icon.decoded, source: source, location: IconHTTPClient.sourceLabel(icon.url), preference: 4)
    }
}

actor WebsiteIconImages {
    struct Image: Sendable {
        let url: URL
        let decoded: RepositoryIconLibrary.DecodedImage
    }

    let http: IconHTTPClient
    private var requests: [URL: Task<Image?, Never>] = [:]

    init(http: IconHTTPClient) { self.http = http }

    func get(_ url: URL) async -> Image? {
        guard !Task.isCancelled else { return nil }
        if let request = requests[url] { return await request.value }
        let request = Task { [http] in
            guard let response = try? await http.get(url, limit: RepositoryIconLibrary.maximumBytes),
                  let image = try? RepositoryIconLibrary.decode(response.bytes) else { return nil as Image? }
            return Image(url: response.url, decoded: image)
        }
        requests[url] = request
        return await request.value
    }

    func cancel() {
        for request in requests.values { request.cancel() }
    }
}
