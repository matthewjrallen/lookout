import Foundation

public enum RepositoryDiscovery {
    private static let exclusions: Set<String> = [
        ".git", ".build", ".cache", ".ddev", ".venv", "DerivedData", "node_modules", "vendor", "Pods"
    ]

    public static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    public static func scan(_ previous: MonitoredFolder) -> MonitoredFolder {
        var result = MonitoredFolder(path: previous.path)
        let manager = FileManager.default
        let root = URL(fileURLWithPath: result.path, isDirectory: true)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        var pending = [root]
        var inaccessible = Set<String>()

        while let directory = pending.popLast() {
            do {
                let children = try manager.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: Array(keys)
                )
                if children.contains(where: { $0.lastPathComponent == ".git" }) {
                    let marker = directory.appendingPathComponent(".git")
                    if manager.fileExists(atPath: marker.path) {
                        result.repositories.insert(canonicalPath(directory))
                    } else {
                        inaccessible.insert(directory.path)
                    }
                }

                for child in children where !exclusions.contains(child.lastPathComponent) {
                    do {
                        let values = try child.resourceValues(forKeys: keys)
                        if values.isDirectory == true && values.isSymbolicLink != true {
                            pending.append(child)
                        }
                    } catch {
                        inaccessible.insert(child.path)
                    }
                }
            } catch {
                inaccessible.insert(directory.path)
            }
        }

        result.availability = inaccessible.contains(root.path) ? .unavailable
            : inaccessible.isEmpty ? .available : .partial
        for repository in previous.repositories where inaccessible.contains(where: {
            repository == $0 || repository.hasPrefix($0 == "/" ? "/" : $0 + "/")
        }) {
            result.repositories.insert(repository)
        }
        return result
    }
}
