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
        "Choose a PNG, JPEG, ICO or ICNS image up to 4 MB and 4,096 pixels per side."
    }
}

public actor RepositoryIconLibrary {
    public static let shared = RepositoryIconLibrary(directory: URL.applicationSupportDirectory
        .appending(path: "Lookout/Repository Icons", directoryHint: .isDirectory))
    private static let maximumBytes = 4 * 1024 * 1024
    private static let allowedTypes = Set([UTType.png.identifier, UTType.jpeg.identifier, "com.microsoft.ico", "com.apple.icns"])
    private let directory: URL
    private enum Cached { case image(Data), absent }
    private var cache: [String: Cached] = [:]

    public init(directory: URL) { self.directory = directory }

    public func displayData(_ icon: RepositoryIcon, path: String) -> Data? {
        let key: String
        switch icon {
        case .automatic: key = "automatic:" + path
        case .symbol: return nil
        case .image(let id): key = id
        }
        if let cached = cache[key] {
            if case .image(let data) = cached { return data }
            return nil
        }
        let image: Data?
        switch icon {
        case .automatic: image = discover(at: path)
        case .image(let id): image = imageData(id)
        case .symbol: return nil
        }
        if cache.count >= 192 { cache.removeAll(keepingCapacity: true) }
        cache[key] = image.map(Cached.image) ?? .absent
        return image
    }

    public func importFile(_ url: URL) throws -> String {
        guard let data = Self.read(url, limit: Self.maximumBytes) else { throw RepositoryIconError.invalidImage }
        return try store(data)
    }

    public func store(_ data: Data) throws -> String {
        let png = try Self.canonicalImage(data)
        let id = Self.identifier(png)
        let url = directory.appending(path: id + ".png")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if imageData(id) == nil { try png.write(to: url, options: .atomic) }
        cache[id] = .image(png)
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

    public static func canonicalImage(_ data: Data) throws -> Data {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, options),
              let type = CGImageSourceGetType(source), allowedTypes.contains(type as String),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(width),
              let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(height),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 128
              ] as CFDictionary) else { throw RepositoryIconError.invalidImage }
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else { throw RepositoryIconError.invalidImage }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), png.length <= 150_000 else { throw RepositoryIconError.invalidImage }
        return png as Data
    }

    private static func read(_ url: URL, limit: Int) -> Data? {
        guard url.isFileURL else { return nil }
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= limit else { return nil }
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return data
    }

    private func discover(at path: String) -> Data? {
        let root = URL(filePath: path, directoryHint: .isDirectory).resolvingSymlinksInPath()
        let names = ["favicon.ico", "apple-touch-icon.png", "public/favicon.ico", "public/apple-touch-icon.png",
                     "app/favicon.ico", "Resources/AppIcon.icns", "AppIcon.icns"]
        for name in names {
            let url = root.appending(path: name)
            guard url.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
                  let bytes = Self.read(url, limit: Self.maximumBytes),
                  let png = try? Self.canonicalImage(bytes) else { continue }
            return png
        }
        return nil
    }
}
