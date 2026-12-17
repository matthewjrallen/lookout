import Darwin
import Foundation

public enum RepositoryIconSource: String, Codable, CaseIterable, Sendable {
    case localFile, applicationAsset, wordPressTheme, localWebsite, productionWebsite, importedImage

    public var title: String {
        switch self {
        case .localFile: "Local Files"
        case .applicationAsset: "Application Assets"
        case .wordPressTheme: "WordPress Themes"
        case .localWebsite: "Local Website"
        case .productionWebsite: "Production Website"
        case .importedImage: "Imported Image"
        }
    }
}

public struct RepositoryIconOrigin: Codable, Equatable, Sendable {
    public let source: RepositoryIconSource
    public let location: String
    public let width: Int
    public let height: Int
    public let format: String

    public var themeDirectory: String? {
        source == .wordPressTheme ? LocalRepositoryIcons.theme(in: location) : nil
    }
}

public struct RepositoryIconCandidate: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let png: Data
    public let origin: RepositoryIconOrigin
    var preference: Int

    init(image: RepositoryIconLibrary.DecodedImage, source: RepositoryIconSource, location: String,
         preference: Int) {
        png = image.png
        id = RepositoryIconLibrary.identifier(image.png)
        origin = .init(source: source, location: String(location.prefix(1024)),
                       width: image.width, height: image.height, format: image.format)
        self.preference = preference
    }
}

public struct RepositoryIconDiscovery: Sendable {
    public enum WebsiteStatus: String, Codable, Sendable {
        case notConfigured, readyToScan, found, noIcons, unavailable
    }

    public let candidates: [RepositoryIconCandidate]
    public let recommended: RepositoryIconCandidate?
    public let websiteStatus: [RepositoryIconSource: WebsiteStatus]

    init(candidates: [RepositoryIconCandidate], nativeApp: Bool,
         websiteStatus: [RepositoryIconSource: WebsiteStatus]) {
        func score(_ candidate: RepositoryIconCandidate) -> Int {
            if nativeApp, candidate.origin.source == .applicationAsset, candidate.preference == 3 { return 0 }
            return candidate.preference
        }
        let sorted = candidates.sorted {
            let left = $0.origin
            let right = $1.origin
            let leftRank = score($0)
            let rightRank = score($1)
            if leftRank != rightRank { return leftRank < rightRank }
            let leftSquare = left.width == left.height
            let rightSquare = right.width == right.height
            if leftSquare != rightSquare { return leftSquare }
            let leftSize = min(left.width, left.height)
            let rightSize = min(right.width, right.height)
            if leftSize != rightSize { return leftSize > rightSize }
            return (left.source.rawValue, left.location) < (right.source.rawValue, right.location)
        }
        // Keep copies across sources (and across WordPress themes) so the origin remains visible.
        var seen: [String: Set<String>] = [:]
        self.candidates = sorted.filter { candidate in
            let origin = candidate.origin
            let theme = origin.themeDirectory ?? ""
            return seen[origin.source.rawValue + "/" + theme, default: []].insert(candidate.id).inserted
        }
        recommended = sorted.first { $0.origin.source != .wordPressTheme }
        self.websiteStatus = websiteStatus
    }
}

struct LocalRepositoryIcons: Sendable {
    private static let excluded = Set(["node_modules", "vendor", "deriveddata", "dist", "build", "backups",
                                       "backup", "dependencies", "carthage", "pods", "bower_components",
                                       "coverage", "target", "third_party", "third-party"])
    private static let locations = ["public", "static", "app", "assets", "assets/images", "assets/icons",
                                    "images", "Resources", "src/assets", "wp-content/themes"]
    private static let iconName = #/^(apple(?:[-_]?touch)?[-_]?icon|favicon|site[-_]?icon)(?:[-_](?:precomposed|[0-9]{2,4}(?:x[0-9]{2,4})?))*\.(png|jpe?g|webp|ico|svg)$/#
    private static let appName = #/^app[-_ ]?icon(?:[-_ ][a-z0-9]+)?\.icns$/#

    var candidates: [RepositoryIconCandidate] = []
    var nativeApp = false

    static func theme(in path: String) -> String? {
        let parts = path.split(separator: "/")
        guard let index = parts.indices.dropLast(2).first(where: {
            parts[$0].lowercased() == "wp-content" && parts[$0 + 1].lowercased() == "themes"
        }) else { return nil }
        return parts[...(index + 2)].joined(separator: "/")
    }

    static func scan(_ path: String) -> Self {
        var result = Self()
        let root = URL(filePath: path, directoryHint: .isDirectory).resolvingSymlinksInPath()
        let descriptor = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return result }
        defer { close(descriptor) }

        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(450)
        var pending = [""] + locations
        var visited = Set<String>()
        var inspected = 0
        var decoded = 0
        var decodedImages: [String: RepositoryIconLibrary.DecodedImage] = [:]

        func canContinue() -> Bool {
            !Task.isCancelled && clock.now < deadline && decoded < 48
        }

        while !pending.isEmpty && visited.count < 160 && inspected < 2400 && canContinue() {
            let relative = pending.removeFirst()
            guard visited.insert(relative).inserted, let directory = openDirectory(relative, from: descriptor) else { continue }
            defer { close(directory) }
            if relative.lowercased().hasSuffix(".appiconset") {
                let names = catalogueImages(in: directory)
                let belongsToTheme = theme(in: relative) != nil
                if !belongsToTheme, !names.isEmpty { result.nativeApp = true }
                for name in names where canContinue() {
                    add(name, at: relative, in: directory, source: belongsToTheme ? .wordPressTheme : .applicationAsset,
                        preference: belongsToTheme ? 7 : 3)
                }
                continue
            }
            let iterator = dup(directory)
            guard iterator >= 0 else { continue }
            guard let stream = fdopendir(iterator) else { close(iterator); continue }
            defer { closedir(stream) }
            var children: [String] = []
            var files: [String] = []
            var entries = 0
            let depth = relative.split(separator: "/").count
            while canContinue(), inspected < 2400, entries < 512, let entry = readdir(stream) {
                entries += 1
                inspected += 1
                guard let name = withUnsafePointer(to: entry.pointee.d_name, {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(validatingUTF8: $0) }
                }), !name.hasPrefix(".") else { continue }
                let lower = name.lowercased()
                let type = Int32(entry.pointee.d_type)
                let child = relative.isEmpty ? name : relative + "/" + name
                if type == DT_DIR || type == DT_UNKNOWN {
                    if (lower.hasSuffix(".xcodeproj") || lower.hasSuffix(".xcworkspace")), theme(in: child) == nil {
                        result.nativeApp = true
                    }
                    if depth < 6, shouldVisit(lower, relative: child, depth: depth) {
                        children.append(child)
                    }
                }
                if type == DT_REG || type == DT_UNKNOWN {
                    let appIcon = relative.split(separator: "/").last?.lowercased() == "app"
                        && ["icon.png", "icon.jpg", "icon.jpeg", "icon.webp"].contains(lower)
                    if appIcon || lower.wholeMatch(of: iconName) != nil || lower.wholeMatch(of: appName) != nil {
                        files.append(name)
                    }
                }
            }
            for name in files.sorted() where canContinue() {
                let lower = name.lowercased()
                if theme(in: relative + "/" + name) != nil {
                    add(name, at: relative, in: directory, source: .wordPressTheme, preference: 7)
                } else if lower.hasSuffix(".icns") {
                    add(name, at: relative, in: directory, source: .applicationAsset, preference: 3)
                } else {
                    let touch = lower.hasPrefix("apple")
                    add(name, at: relative, in: directory, source: .localFile,
                        preference: lower.hasSuffix(".ico") ? 5 : touch ? 1 : 2)
                }
            }
            pending.append(contentsOf: children.sorted())
        }
        return result

        func add(_ name: String, at relative: String, in directory: Int32, source: RepositoryIconSource, preference: Int) {
            guard let bytes = read(name, in: directory, limit: RepositoryIconLibrary.maximumBytes) else { return }
            decoded += 1
            let hash = RepositoryIconLibrary.identifier(bytes)
            guard let image = decodedImages[hash] ?? (try? RepositoryIconLibrary.decode(bytes)) else { return }
            decodedImages[hash] = image
            let location = relative.isEmpty ? name : relative + "/" + name
            let suitable = image.width == image.height && image.width >= 48
            guard source != .applicationAsset || image.width == image.height else { return }
            result.candidates.append(.init(image: image, source: source, location: location,
                                           preference: suitable ? preference : max(preference, 5)))
        }
    }

    private static func shouldVisit(_ name: String, relative: String, depth: Int) -> Bool {
        guard !excluded.contains(name), !name.hasSuffix(".bak"), !name.hasSuffix("-backup"),
              !name.hasSuffix("_backup"), !name.hasPrefix("backup-"), !name.hasPrefix("backup_"),
              !name.hasSuffix(".app"), !name.hasSuffix(".framework"),
              !name.hasSuffix(".xcodeproj"), !name.hasSuffix(".xcworkspace") else { return false }
        if name.hasSuffix(".xcassets") || name.hasSuffix(".appiconset") { return true }
        if relative.lowercased().contains("wp-content/themes") || theme(in: relative + "/") != nil { return true }
        if ["public", "static", "app", "assets", "images", "icons", "resources", "src", "sources", "wp-content",
            "themes", "web"].contains(name) { return true }
        return depth < 3 || relative.lowercased().split(separator: "/").contains("sources")
    }

    private static func openDirectory(_ path: String, from root: Int32) -> Int32? {
        var directory = dup(root)
        for component in path.split(separator: "/") {
            guard directory >= 0 else { return nil }
            let child = openat(directory, String(component), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(directory)
            directory = child
        }
        return directory >= 0 ? directory : nil
    }

    private struct Catalogue: Decodable {
        struct Image: Decodable {
            let filename: String?
            let idiom: String?
            let platform: String?
        }
        let images: [Image]
    }

    private static func catalogueImages(in directory: Int32) -> [String] {
        guard let data = read("Contents.json", in: directory, limit: 64 * 1024),
              let catalogue = try? JSONDecoder().decode(Catalogue.self, from: data) else { return [] }
        var seen = Set<String>()
        return Array(catalogue.images.compactMap { image -> String? in
            guard image.idiom == "mac" || image.idiom == "universal" || image.idiom == nil,
                  image.platform == nil || image.platform == "macos",
                  let name = image.filename, !name.isEmpty, !name.contains("/"), !name.hasPrefix("."),
                  !name.contains("\0"), seen.insert(name).inserted else { return nil }
            return name
        }.prefix(24))
    }

    private static func read(_ name: String, in directory: Int32, limit: Int) -> Data? {
        RepositoryIconLibrary.read(openat(directory, name, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW), limit: limit)
    }
}
