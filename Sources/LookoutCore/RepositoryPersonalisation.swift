import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum RepositoryIcon: Codable, Equatable, Hashable, Sendable {
    case automatic
    case symbol(String)
    case image(String)
}

public struct RepositoryPersonalisation: Codable, Equatable, Sendable {
    public var name = ""
    public var icon = RepositoryIcon.automatic
    public var iconOrigin: RepositoryIconOrigin?
    public var colour: String?
    public var group: UUID?
    public var tags: Set<UUID>?

    public init() {}

    public var customName: String? {
        let name = self.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(120))
    }
}

public enum RepositoryIconError: LocalizedError {
    case invalidImage

    public var errorDescription: String? {
        "Choose a PNG, JPEG, WebP, ICO or ICNS image up to 4 MB and 4,096 pixels per side."
    }
}

public actor RepositoryIconLibrary {
    public static let shared = RepositoryIconLibrary(directory: URL.applicationSupportDirectory
        .appending(path: "Lookout/Repository Icons", directoryHint: .isDirectory))
    static let maximumBytes = 4 * 1024 * 1024
    private static let formats = [UTType.png.identifier: "PNG", UTType.jpeg.identifier: "JPEG",
                                  "com.microsoft.ico": "ICO", "com.apple.icns": "ICNS", "org.webmproject.webp": "WebP"]
    private let directory: URL
    private let http: IconHTTPClient
    private var localCache: [String: LocalRepositoryIcons] = [:]
    private var localOrder: [String] = []
    private var localCost = 0
    private var manualCache: [String: Data] = [:]
    private var websiteCache: [String: [RepositoryIconSource: SavedWebsite]] = [:]
    private var scans: [String: UUID] = [:]

    private struct SavedWebsite: Codable {
        let address: String
        let candidates: [RepositoryIconCandidate]
        let status: RepositoryIconDiscovery.WebsiteStatus
    }

    public init(directory: URL) { self.init(directory: directory, http: .network) }

    init(directory: URL, http: IconHTTPClient) {
        self.directory = directory
        self.http = http
    }

    public func displayData(_ icon: RepositoryIcon, path: String, websites: RepositoryWebsites = .init()) -> Data? {
        switch icon {
        case .automatic: discovery(path: path, websites: websites).recommended?.png
        case .symbol: nil
        case .image(let id): manualCache[id] ?? imageData(id)
        }
    }

    public func discovery(path: String, websites: RepositoryWebsites) -> RepositoryIconDiscovery {
        let local = localIcons(path)
        let sources = Self.websites(websites)
        let saved = sources.allSatisfy { $0.1 == nil } ? [:] : savedWebsites(path)
        var candidates = local.candidates
        var status: [RepositoryIconSource: RepositoryIconDiscovery.WebsiteStatus] = [:]
        for (source, url) in sources {
            guard let url else {
                status[source] = .notConfigured
                continue
            }
            guard let entry = saved[source], entry.address == Self.address(url) else {
                status[source] = .readyToScan
                continue
            }
            candidates.append(contentsOf: entry.candidates)
            status[source] = entry.status
        }
        return RepositoryIconDiscovery(candidates: candidates, nativeApp: local.nativeApp, websiteStatus: status)
    }

    public func rescan(path: String, websites: RepositoryWebsites) async -> RepositoryIconDiscovery {
        guard !Task.isCancelled else { return discovery(path: path, websites: websites) }
        if let previous = localCache.removeValue(forKey: path) {
            localCost -= Self.cost(previous)
            localOrder.removeAll { $0 == path }
        }
        _ = localIcons(path)

        let targets = Self.websites(websites).compactMap { source, url in url.map { (source, $0) } }
        guard !targets.isEmpty else { return discovery(path: path, websites: websites) }
        let token = UUID()
        scans[path] = token
        let images = WebsiteIconImages(http: http)
        let results = await withTaskCancellationHandler {
            await withTaskGroup(of: (RepositoryIconSource, URL, WebsiteRepositoryIcons.Result).self) { group in
                for (source, url) in targets {
                    group.addTask { [http] in
                        (source, url, await WebsiteRepositoryIcons.discover(url, source: source, http: http, images: images))
                    }
                }
                var results: [(RepositoryIconSource, URL, WebsiteRepositoryIcons.Result)] = []
                for await result in group { results.append(result) }
                return results
            }
        } onCancel: {
            Task { await images.cancel() }
        }
        if scans[path] == token {
            scans.removeValue(forKey: path)
            if !Task.isCancelled {
                var saved = savedWebsites(path)
                for (source, url, result) in results {
                    let address = Self.address(url)
                    let previous = saved[source]
                    let retained = previous?.address == address ? previous?.candidates ?? [] : []
                    let status: RepositoryIconDiscovery.WebsiteStatus = result.available
                        ? (result.candidates.isEmpty ? .noIcons : .found) : .unavailable
                    saved[source] = SavedWebsite(address: address,
                        candidates: result.candidates.isEmpty ? retained : result.candidates, status: status)
                }
                rememberWebsites(saved, path: path)
            }
        }
        return discovery(path: path, websites: websites)
    }

    private func localIcons(_ path: String) -> LocalRepositoryIcons {
        if let cached = localCache[path] { return cached }
        let result = LocalRepositoryIcons.scan(path)
        guard !Task.isCancelled else { return result }
        let cost = Self.cost(result)
        while let oldest = localOrder.first, localOrder.count >= 128 || localCost + cost > 12 * 1024 * 1024 {
            if let evicted = localCache.removeValue(forKey: oldest) { localCost -= Self.cost(evicted) }
            localOrder.removeFirst()
        }
        localCache[path] = result
        localOrder.append(path)
        localCost += cost
        return result
    }

    private static func cost(_ result: LocalRepositoryIcons) -> Int {
        result.candidates.reduce(0) { $0 + $1.png.count }
    }

    private static func websites(_ websites: RepositoryWebsites) -> [(RepositoryIconSource, URL?)] {
        [(.localWebsite, websites.development?.url), (.productionWebsite, websites.live?.url)]
    }

    private static func address(_ url: URL) -> String {
        identifier(Data(url.absoluteString.utf8))
    }

    private func websiteFile(_ path: String) -> URL {
        directory.appending(path: "Website Discoveries", directoryHint: .isDirectory)
            .appending(path: Self.identifier(Data(path.utf8)) + ".plist")
    }

    private func savedWebsites(_ path: String) -> [RepositoryIconSource: SavedWebsite] {
        if let cached = websiteCache[path] { return cached }
        let bytes = Self.read(websiteFile(path), limit: 320_000)
        let saved = bytes.flatMap { try? PropertyListDecoder().decode([RepositoryIconSource: SavedWebsite].self, from: $0) }
        let entries = saved ?? [:]
        cacheWebsites(entries, path: path)
        return entries
    }

    private func cacheWebsites(_ entries: [RepositoryIconSource: SavedWebsite], path: String) {
        if websiteCache.count >= 12, websiteCache[path] == nil, let evicted = websiteCache.keys.first {
            websiteCache.removeValue(forKey: evicted)
        }
        websiteCache[path] = entries
    }

    private func rememberWebsites(_ entries: [RepositoryIconSource: SavedWebsite], path: String) {
        cacheWebsites(entries, path: path)
        let best = entries.mapValues { entry in
            let selected = RepositoryIconDiscovery(candidates: entry.candidates, nativeApp: false, websiteStatus: [:]).recommended
            return SavedWebsite(address: entry.address, candidates: selected.map { [$0] } ?? [], status: entry.status)
        }
        let file = websiteFile(path)
        if let bytes = try? PropertyListEncoder().encode(best) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? bytes.write(to: file, options: .atomic)
        }
    }

    public func importCandidate(_ url: URL) throws -> RepositoryIconCandidate {
        guard let data = Self.read(url, limit: Self.maximumBytes) else { throw RepositoryIconError.invalidImage }
        return .init(image: try Self.decode(data), source: .importedImage, location: url.lastPathComponent, preference: 0)
    }

    public func importFile(_ url: URL) throws -> String {
        try storeCandidate(importCandidate(url))
    }

    public func storeCandidate(_ candidate: RepositoryIconCandidate) throws -> String {
        try storePNG(candidate.png)
    }

    public func store(_ data: Data) throws -> String {
        let image = try Self.decode(data)
        // Preserve validated canonical PNG bytes when restoring a preference archive.
        if image.format == "PNG", max(image.width, image.height) <= 128, data.count <= 150_000 {
            let source = CGImageSourceCreateWithData(data as CFData, nil)
            if let source, CGImageSourceGetCount(source) == 1 { return try storePNG(data) }
        }
        return try storePNG(image.png)
    }

    private func storePNG(_ png: Data) throws -> String {
        let id = Self.identifier(png)
        let url = directory.appending(path: id + ".png")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if imageData(id) == nil { try png.write(to: url, options: .atomic) }
        if manualCache.count >= 64, let oldest = manualCache.keys.first { manualCache.removeValue(forKey: oldest) }
        manualCache[id] = png
        return id
    }

    public func imageData(_ id: String) -> Data? {
        guard id.utf8.count == 64, id.allSatisfy({ "0123456789abcdef".contains($0) }),
              let data = Self.read(directory.appending(path: id + ".png"), limit: 150_000),
              Self.identifier(data) == id else { return nil }
        return data
    }

    public static func identifier(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func canonicalImage(_ data: Data) throws -> Data { try decode(data).png }

    struct DecodedImage: Sendable {
        let png: Data
        let width: Int
        let height: Int
        let format: String
    }

    static func decode(_ data: Data) throws -> DecodedImage {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, options),
              let type = CGImageSourceGetType(source), let format = formats[type as String] else {
            throw RepositoryIconError.invalidImage
        }
        let count = ["ICNS", "ICO"].contains(format) ? min(CGImageSourceGetCount(source), 32) : 1
        let frames = (0..<count).compactMap { index -> (Int, Int, Int)? in
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, options) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(width),
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(height),
                  width * height <= 8_388_608 else { return nil }
            return (index, width, height)
        }
        let ordered = frames.sorted { left, right in
            if (left.1 == left.2) != (right.1 == right.2) { return left.1 == left.2 }
            return min(left.1, left.2) > min(right.1, right.2)
        }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 128
        ] as CFDictionary
        for (index, width, height) in ordered {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions) else { continue }
            let png = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else { break }
            CGImageDestinationAddImage(destination, image, nil)
            if CGImageDestinationFinalize(destination), png.length <= 150_000 {
                return DecodedImage(png: png as Data, width: width, height: height, format: format)
            }
        }
        throw RepositoryIconError.invalidImage
    }

    private static func read(_ url: URL, limit: Int) -> Data? {
        guard url.isFileURL else { return nil }
        return read(open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW), limit: limit)
    }

    static func read(_ descriptor: Int32, limit: Int) -> Data? {
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= limit else { return nil }
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return data
    }
}
