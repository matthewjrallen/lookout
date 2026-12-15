import CoreServices
import Foundation

public struct FilesystemEvent: Sendable {
    public let path: String
    public let isDirectoryChange: Bool
    public let requiresReconciliation: Bool

    public init(path: String, isDirectoryChange: Bool = false, requiresReconciliation: Bool = false) {
        self.path = path
        self.isDirectoryChange = isDirectoryChange
        self.requiresReconciliation = requiresReconciliation
    }
}

@MainActor
public protocol FilesystemWatching: AnyObject {
    func watch(_ paths: Set<String>, handler: @escaping @MainActor ([FilesystemEvent]) -> Void)
    func stop()
}

@MainActor
final class FilesystemEvents: FilesystemWatching {
    private var stream: FSEventStreamRef?
    private var roots: Set<String> = []
    private var handler: (@MainActor ([FilesystemEvent]) -> Void)?
    private var cursor = FSEventStreamEventId(kFSEventStreamEventIdSinceNow)

    func watch(_ paths: Set<String>, handler: @escaping @MainActor ([FilesystemEvent]) -> Void) {
        self.handler = handler
        var compact = Set<String>()
        for path in paths.sorted(by: { $0.count < $1.count }) {
            if !compact.contains(where: { RepositoryDiscovery.contains(path, in: $0) }) { compact.insert(path) }
        }
        guard compact != roots else { return }
        invalidate()
        roots = compact
        guard !roots.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                          retain: nil, release: nil, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer
        let callback: FSEventStreamCallback = { _, info, count, rawPaths, flags, ids in
            guard let info, count > 0 else { return }
            let watcher = Unmanaged<FilesystemEvents>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(rawPaths, to: NSArray.self) as? [String] ?? []
            let reconciles = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped
                | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount
            let structural = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
                | kFSEventStreamEventFlagItemRenamed
            let events = paths.enumerated().compactMap { index, path -> FilesystemEvent? in
                let bits = Int(flags[index])
                guard bits & kFSEventStreamEventFlagHistoryDone == 0 else { return nil }
                return FilesystemEvent(path: path,
                    isDirectoryChange: bits & kFSEventStreamEventFlagItemIsDir != 0 && bits & structural != 0,
                    requiresReconciliation: bits & reconciles != 0)
            }
            let last = UnsafeBufferPointer(start: ids, count: count).max() ?? 0
            MainActor.assumeIsolated {
                if last > 0 { watcher.cursor = last }
                if !events.isEmpty { watcher.handler?(events) }
            }
        }
        guard let stream = FSEventStreamCreate(nil, callback, &context, roots.sorted() as CFArray, cursor,
                                               0.15, FSEventStreamCreateFlags(flags)) else {
            roots = []
            return
        }
        FSEventStreamSetDispatchQueue(stream, .main)
        if FSEventStreamStart(stream) {
            self.stream = stream
        } else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            roots = []
        }
    }

    func stop() {
        invalidate()
        roots = []
        handler = nil
        cursor = FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
    }

    private func invalidate() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}

enum FilesystemInvalidation {
    static func route(_ events: [FilesystemEvent], roots: [String], rules: DirectoryExclusions,
                      items: [String: Repository], metadataOwners: [String: Set<String>])
        -> (checks: Set<String>, scans: Set<String>, modified: Set<String>) {
        if events.contains(where: \.requiresReconciliation) { return (Set(items.keys), Set(roots), []) }
        var checks = Set<String>()
        var scans = Set<String>()
        var modified = Set<String>()
        for event in events {
            if RepositoryDiscovery.name(of: event.path) == ".git" {
                let parent = RepositoryDiscovery.parent(of: event.path)
                guard !rules.contains(parent) else { continue }
                scans.formUnion(roots.filter { RepositoryDiscovery.contains(event.path, in: $0) })
                checks.insert(parent)
                continue
            }
            var cursor = event.path
            var crossedGit = false
            while cursor != "/" {
                if let owners = metadataOwners[cursor] {
                    let relative = event.path.dropFirst(cursor.count).dropFirst()
                    if Self.isRelevantMetadata(relative) {
                        checks.formUnion(owners)
                        if relative == "HEAD" || relative.hasPrefix("refs/heads/") || relative == "packed-refs" {
                            for owner in owners where items[owner]?.layout?.kind == .submodule {
                                checks.formUnion(activeAncestors(of: RepositoryDiscovery.parent(of: owner), items: items))
                            }
                        }
                    }
                    crossedGit = true
                    break
                }
                if RepositoryDiscovery.name(of: cursor) == ".git" { crossedGit = true }
                cursor = RepositoryDiscovery.parent(of: cursor)
            }
            guard !crossedGit, !rules.contains(event.path) else { continue }
            let affected = activeAncestors(of: event.path, items: items)
            checks.formUnion(affected)
            modified.formUnion(affected)
            if event.isDirectoryChange {
                scans.formUnion(roots.filter { RepositoryDiscovery.contains(event.path, in: $0)
                    || RepositoryDiscovery.contains($0, in: event.path) })
            }
        }
        return (checks, scans, modified)
    }

    private static func activeAncestors(of path: String, items: [String: Repository]) -> Set<String> {
        var cursor = path
        var checks = Set<String>()
        while true {
            if let item = items[cursor], !item.isPaused, !item.isUnavailable { checks.insert(item.path) }
            if cursor == "/" { return checks }
            cursor = RepositoryDiscovery.parent(of: cursor)
        }
    }

    private static func isRelevantMetadata(_ path: Substring) -> Bool {
        guard !path.hasSuffix(".lock") else { return false }
        return ["HEAD", "index", "packed-refs", "config", "config.worktree", "commondir", "gitdir",
                "BISECT_START", "logs/refs/stash", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "refs", "refs/heads", "refs/remotes", "refs/stash", "reftable"].contains(path)
            || path.hasPrefix("rebase-") || path.hasPrefix("sequencer") || path.hasPrefix("worktrees/")
            || path.hasPrefix("refs/heads/") || path.hasPrefix("refs/remotes/") || path.hasPrefix("reftable/")
    }

}
