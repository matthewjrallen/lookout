import Darwin
import Foundation

public struct DirectoryExclusions: Equatable, Sendable {
    public static let defaults = [
        "node_modules", "vendor", ".ddev", ".build", ".next", ".nuxt", ".cache",
        "DerivedData", "Pods", "__pycache__", ".venv"
    ].sorted()

    public var disabledDefaults: Set<String> = []
    public var names: Set<String> = []
    public var paths: Set<String> = []

    public init() {}

    public func contains(_ path: String) -> Bool {
        var directory = path
        while directory != "/" {
            if paths.contains(directory) || excludesName(RepositoryDiscovery.name(of: directory)) { return true }
            directory = RepositoryDiscovery.parent(of: directory)
        }
        return paths.contains("/")
    }

    func excludesChild(_ url: URL) -> Bool {
        paths.contains(url.path) || excludesName(url.lastPathComponent)
    }

    func excludesName(_ name: String) -> Bool {
        name == ".git" || names.contains(name)
            || (Self.defaults.contains(name) && !disabledDefaults.contains(name))
    }
}

public enum RepositoryDiscovery {
    public static func canonicalPath(_ url: URL) -> String {
        var cursor = url.standardizedFileURL
        var tail: [String] = []
        while cursor.path != "/" {
            if let resolved = realpath(cursor.path, nil) {
                defer { free(resolved) }
                let base = String(cString: resolved)
                return tail.isEmpty ? base : base + "/" + tail.reversed().joined(separator: "/")
            }
            tail.append(cursor.lastPathComponent)
            cursor.deleteLastPathComponent()
        }
        return "/" + tail.reversed().joined(separator: "/")
    }

    public static func identity(at path: String) -> String? {
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_ino != 0, info.st_birthtimespec.tv_sec > 0,
              let volume = try? directory.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        else { return nil }
        return "\(volume):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)"
    }

    public static func scan(
        _ previous: MonitoredFolder, exclusions: DirectoryExclusions = .init(),
        cancelled: () -> Bool = { false }
    ) -> MonitoredFolder {
        var result = MonitoredFolder(path: previous.path)
        let manager = FileManager.default
        let root = URL(fileURLWithPath: result.path, isDirectory: true)
        guard !exclusions.contains(root.path) else {
            result.availability = .available
            return result
        }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        var pending = [root]
        var inaccessible = Set<String>()

        while let directory = pending.popLast() {
            if cancelled() { return previous }
            do {
                let children = try manager.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: Array(keys)
                )
                if children.count >= 4 && children.contains(where: { $0.lastPathComponent == "HEAD" }) {
                    let names = Set(children.map(\.lastPathComponent))
                    // Bare repositories and separate Git directories are metadata, too.
                    if !names.contains(".git"), names.contains("config"),
                       names.contains("objects"), names.contains("refs") || names.contains("reftable") {
                        continue
                    }
                }
                for child in children {
                    if child.lastPathComponent == ".git" {
                        let marker = markerState(child)
                        if marker == .available {
                            result.repositories.insert(directory.path)
                            result.identities[directory.path] = identity(at: directory.path)
                        } else if marker == .unavailable {
                            inaccessible.insert(directory.path)
                        }
                        continue
                    }
                    guard !exclusions.excludesChild(child) else { continue }
                    do {
                        let values = try child.resourceValues(forKeys: keys)
                        if values.isDirectory == true && values.isSymbolicLink != true {
                            pending.append(child)
                        }
                    } catch {
                        if !isMissing(error) { inaccessible.insert(child.path) }
                    }
                }
            } catch {
                if directory.path == root.path || !isMissing(error) { inaccessible.insert(directory.path) }
            }
        }

        result.availability = inaccessible.contains(root.path) ? .unavailable
            : inaccessible.isEmpty ? .available : .partial
        for repository in previous.repositories where !exclusions.contains(repository) && inaccessible.contains(where: {
            contains(repository, in: $0)
        }) && !result.repositories.contains(repository) {
            result.repositories.insert(repository)
            result.identities[repository] = previous.identities[repository]
            result.unavailableRepositories.insert(repository)
        }
        return result
    }

    enum MarkerState { case available, missing, unavailable }

    static func markerState(_ marker: URL) -> MarkerState {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: marker.path)
            switch attributes[.type] as? FileAttributeType {
            case .typeDirectory:
                return fileState(marker.appendingPathComponent("HEAD"))
            case .typeRegular:
                let handle = try FileHandle(forReadingFrom: marker)
                defer { try? handle.close() }
                guard let data = try handle.read(upToCount: Int(PATH_MAX) + 16),
                      let text = String(data: data, encoding: .utf8), text.hasPrefix("gitdir: ")
                else { return .missing }
                var target = String(text.dropFirst(8))
                while target.last == "\n" || target.last == "\r" { target.removeLast() }
                guard !target.isEmpty else { return .missing }
                let destination = URL(fileURLWithPath: target, isDirectory: true, relativeTo: marker.deletingLastPathComponent())
                return fileState(destination.appendingPathComponent("HEAD"))
            case .typeSymbolicLink:
                let resolved = canonicalPath(marker)
                guard resolved != marker.path else { return .missing }
                return fileState(URL(fileURLWithPath: resolved).appendingPathComponent("HEAD"))
            default:
                return .missing
            }
        } catch {
            return isMissing(error) ? .missing : .unavailable
        }
    }

    private static func fileState(_ url: URL) -> MarkerState {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return .available
        } catch {
            return isMissing(error) ? .missing : .unavailable
        }
    }

    static func parent(of path: String) -> String {
        guard let separator = path.lastIndex(of: "/"), separator > path.startIndex else { return "/" }
        return String(path[..<separator])
    }

    static func name(of path: String) -> String {
        guard let separator = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: separator)...])
    }

    static func contains(_ path: String, in directory: String) -> Bool {
        path == directory || path.hasPrefix(directory == "/" ? "/" : directory + "/")
    }

    private static func isMissing(_ error: Error) -> Bool {
        let error = error as NSError
        return (error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code))
            || (error.domain == NSPOSIXErrorDomain && [Int(ENOENT), Int(ENOTDIR)].contains(error.code))
    }
}
