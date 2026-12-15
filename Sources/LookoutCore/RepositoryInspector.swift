import Darwin
import Foundation

public enum InspectionError: LocalizedError {
    case comparisonUnavailable, invalidCommit, limit, unsupportedFile, fileUnavailable, command(CheckIssue)

    public var errorDescription: String? {
        switch self {
        case .comparisonUnavailable: "The upstream comparison is unavailable."
        case .invalidCommit: "This commit is no longer available locally."
        case .limit: "Git output exceeded the inspection limit."
        case .unsupportedFile: "A text preview is unavailable for this file type."
        case .fileUnavailable: "The file is missing or unreadable."
        case .command(let issue): issue.label
        }
    }
}

public struct InspectionRange: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case history = "History", incoming = "Incoming", outgoing = "Outgoing"
        public var id: Self { self }
    }

    public let kind: Kind
    let start: String?
    let exclude: String?
    public let count: Int?

    public init(_ kind: Kind, repository: Repository) {
        self.kind = kind
        let head = repository.tree?.head
        let upstream = repository.remote.comparisonCommit
        switch kind {
        case .history: (start, exclude, count) = (head, nil, nil)
        case .incoming: (start, exclude, count) = (upstream, head, repository.remote.divergence?.behind)
        case .outgoing: (start, exclude, count) = (head, upstream, repository.remote.divergence?.ahead)
        }
    }

    public init(_ kind: Kind, target: GitOperationTarget) {
        self.kind = kind
        switch kind {
        case .history: (start, exclude, count) = (target.head, nil, nil)
        case .incoming: (start, exclude, count) = (target.comparison, target.head, target.divergence?.behind)
        case .outgoing: (start, exclude, count) = (target.head, target.comparison, target.divergence?.ahead)
        }
    }
}

public struct InspectedCommit: Identifiable, Equatable, Sendable {
    public let id: String
    public let shortHash: String
    public let subject: String
    public let author: String
    public let date: Date
    public let decorations: String
}

public struct CommitPage: Sendable {
    public let commits: [InspectedCommit]
    public let hasMore: Bool
}

public struct CommitInspection: Sendable {
    public let message: String
    public let author: String
    public let authored: Date
    public let committer: String
    public let committed: Date
    public let parents: [String]
    public let missingParent: Bool
    public let files: [InspectedFile]
    public let filesOmitted: Bool
    public let containsSignature: Bool
}

public struct InspectionRemote: Identifiable, Sendable {
    public let name: String
    public let fetch: [RemoteLink]
    public let push: [RemoteLink]
    public var id: String { name }
}

public struct InspectionDetails: Sendable {
    public let remotes: [InspectionRemote]
    public let isShallow: Bool
}

public struct RepositoryInspector: Sendable {
    public static let pageSize = 50
    static let diffLimit = 512 * 1024
    static let previewLimit = 128 * 1024
    private static let commandLimit = 2 * 1024 * 1024
    private static let queue = GitProcessSlots()
    private let git: GitClient

    public init(git: GitClient = GitClient()) { self.git = git }

    public func changes(in path: String) async throws -> [InspectedFile] {
        var files = try await status(path)
        let existing = Set(files.map(\.id))
        for module in try await initialisedSubmodules(in: path) {
            try Task.checkCancellation()
            let change = InspectedFile(path: module, original: nil, section: .unstaged, code: "M", submodule: true)
            guard !existing.contains(change.id) else { continue }
            if let modified = try? await status(module.absolutePath(in: path), checkingSubmodule: true), !modified.isEmpty {
                files.append(change)
            }
        }
        try Task.checkCancellation()
        return files
    }

    public func diff(for file: InspectedFile, in path: String, options: DiffOptions) async throws -> InspectionDiff {
        if file.section == .untracked {
            let task = Task.detached(priority: .utility) { try Self.untracked(file.path, in: path) }
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        }
        let filters = file.section == .staged ? [] : try await filterOverrides(path)
        var arguments = filters + ["diff"] + diffOptions(options)
        if file.section == .staged { arguments.append("--cached") }
        if file.section == .conflicted { arguments.append("--ours") }
        if file.code == "C" { arguments += ["--find-copies", "--find-copies-harder"] }
        let paths = [file.path.bytes] + (file.original.map { [$0.bytes] } ?? [])
        return try await patch(path, arguments + ["--"], paths: paths)
    }

    public func commits(in path: String, range: InspectionRange, offset: Int = 0) async throws -> CommitPage {
        guard range.kind == .history || (range.count != nil && range.exclude != nil && range.start != nil)
        else { throw InspectionError.comparisonUnavailable }
        guard let start = range.start else { return CommitPage(commits: [], hasMore: false) }
        try requireHash(start)
        if let exclude = range.exclude { try requireHash(exclude) }
        let revision = range.exclude.map { "\($0)..\(start)" } ?? start
        let result = try await command(path, [
            "log", "--no-patch", "--no-notes", "--no-show-signature", "--decorate=short",
            "--encoding=UTF-8", "-z", "--format=tformat:%H%x00%h%x00%s%x00%an%x00%at%x00%D",
            "--skip=\(max(0, offset))", "--max-count=\(Self.pageSize + 1)", revision, "--"
        ])
        let fields = Self.fields(result.output)
        guard fields.count.isMultiple(of: 6) else { throw InspectionError.command(.localFailure) }
        let commits = stride(from: 0, to: fields.count, by: 6).map {
            InspectedCommit(id: fields[$0], shortHash: fields[$0 + 1], subject: fields[$0 + 2],
                            author: fields[$0 + 3], date: Self.date(fields[$0 + 4]), decorations: fields[$0 + 5])
        }
        return CommitPage(commits: Array(commits.prefix(Self.pageSize)), hasMore: commits.count > Self.pageSize)
    }

    public func commit(_ hash: String, in path: String) async throws -> CommitInspection {
        try requireHash(hash)
        let result = try await command(path, [
            "log", "-1", "--no-patch", "--no-notes", "--no-show-signature", "--encoding=UTF-8", "-z",
            "--format=tformat:%an <%ae>%x00%at%x00%cn <%ce>%x00%ct%x00%B", hash, "--"
        ])
        let fields = Self.fields(result.output)
        guard fields.count == 5 else { throw InspectionError.invalidCommit }
        let base = try await commitBase(hash, in: path)
        let filenames: [InspectedFile]
        let omitted: Bool
        if base.missing {
            filenames = []
            omitted = false
        } else {
            let summary = try await command(path, commitDiffArguments(hash, base.parents.first) + [
                "--name-status", "-z", "--find-renames", "--no-ext-diff", "--no-textconv", "--"
            ], allowsTruncation: true)
            filenames = summary.truncated ? [] : Self.commitFiles(summary.output)
            omitted = summary.truncated
        }
        return CommitInspection(message: fields[4], author: fields[0], authored: Self.date(fields[1]),
                                committer: fields[2], committed: Self.date(fields[3]), parents: base.parents,
                                missingParent: base.missing, files: filenames, filesOmitted: omitted,
                                containsSignature: base.containsSignature)
    }

    public func diff(forCommit hash: String, firstParent: String?, in path: String,
                     options: DiffOptions) async throws -> InspectionDiff {
        try requireHash(hash)
        if let firstParent { try requireHash(firstParent) }
        return try await patch(path, commitDiffArguments(hash, firstParent) + ["--patch"] + diffOptions(options) + ["--"])
    }

    public func diff(for stash: StashInfo, in path: String, options: DiffOptions) async throws -> InspectionDiff {
        try requireHash(stash.hash)
        return try await patch(path, ["stash", "show", "--include-untracked", "--patch"] + diffOptions(options) + [stash.hash])
    }

    public func isShallow(in path: String) async throws -> Bool {
        let shallow = try await command(path, ["rev-parse", "--is-shallow-repository"], limit: 32)
        return String(decoding: shallow.output, as: UTF8.self).hasPrefix("true")
    }

    public func details(in path: String) async throws -> InspectionDetails {
        let config = try await command(path, ["config", "--null", "--get-regexp", #"^remote\..*\."#],
                                       acceptedCodes: [0, 1])
        var names = Set<String>()
        var fetch: [String: [RemoteLink]] = [:]
        var push: [String: [RemoteLink]] = [:]
        for item in Self.fields(config.output) {
            let parts = item.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let end = parts[0].lastIndex(of: "."), end > parts[0].startIndex else { continue }
            let key = parts[0][..<end]
            guard key.count > 7 else { continue }
            let name = String(key.dropFirst(7))
            names.insert(name)
            let url = RemoteLink(name: name, location: String(parts[1]))
            switch parts[0][parts[0].index(after: end)...] {
            case "url": fetch[name, default: []].append(url)
            case "pushurl": push[name, default: []].append(url)
            default: break
            }
        }
        let remotes = names.sorted().map {
            InspectionRemote(name: $0, fetch: fetch[$0] ?? [], push: push[$0] ?? fetch[$0] ?? [])
        }
        return try await InspectionDetails(remotes: remotes, isShallow: isShallow(in: path))
    }

    private func filterOverrides(_ path: String) async throws -> [String] {
        let result = try await command(path, ["config", "--null", "--name-only", "--get-regexp",
                                             #"^filter\..*\.(clean|process|required)$"#], acceptedCodes: [0, 1])
        return Set(Self.fields(result.output)).sorted().flatMap {
            ["-c", "\($0)=\($0.hasSuffix(".required") ? "false" : "")"]
        }
    }

    func status(_ path: String, checkingSubmodule: Bool = false) async throws -> [InspectedFile] {
        let filters = try await filterOverrides(path)
        let result = try await command(path, filters + [
            "status", "--porcelain=v2", "-z", checkingSubmodule ? "--untracked-files=normal" : "--untracked-files=all",
            "--ignore-submodules=dirty"
        ], limit: checkingSubmodule ? 64 * 1024 : Self.commandLimit, allowsTruncation: checkingSubmodule)
        return InspectorStatus.files(result.output)
    }

    private func initialisedSubmodules(in path: String) async throws -> [InspectionPath] {
        guard FileManager.default.fileExists(atPath: path + "/.gitmodules") else { return [] }
        // Query each child's status ourselves. Git's recursive status can run a child
        // repository's clean filter without applying overrides for that child's config.
        let modules = try await command(path, ["config", "--blob=:.gitmodules", "--no-includes", "--null",
                                              "--get-regexp", #"^submodule\..*\.path$"#], acceptedCodes: [0, 1, 128])
        let root = RepositoryDiscovery.canonicalPath(URL(fileURLWithPath: path))
        let candidates = modules.output.split(separator: 0).compactMap { record -> InspectionPath? in
            guard let separator = record.firstIndex(of: 10),
                  let module = InspectionPath(record[record.index(after: separator)...]) else { return nil }
            let url = module.fileURL(in: root)
            let full = module.absolutePath(in: root)
            guard RepositoryDiscovery.canonicalPath(url) == full,
                  FileManager.default.fileExists(atPath: full + "/.git") else { return nil }
            return module
        }
        guard !candidates.isEmpty else { return [] }
        let unique = Array(Set(candidates))
        var modulesInIndex: [InspectionPath] = []
        // Keep each subprocess's argument list small even with long nested paths.
        for offset in stride(from: 0, to: unique.count, by: 16) {
            let batch = unique.dropFirst(offset).prefix(16)
            let index = try await command(path, ["ls-files", "--stage", "-z", "--"], paths: batch.map(\.bytes))
            for record in index.output.split(separator: 0) where record.starts(with: "160000 ".utf8) {
                guard let separator = record.firstIndex(of: 9),
                      record[record.index(before: separator)] == 48,
                      let module = InspectionPath(record[record.index(after: separator)...]), batch.contains(module)
                else { continue }
                modulesInIndex.append(module)
            }
        }
        return modulesInIndex.sorted { $0.bytes.lexicographicallyPrecedes($1.bytes) }
    }

    private func diffOptions(_ options: DiffOptions) -> [String] {
        var arguments = [
            "--no-ext-diff", "--no-textconv", "--no-color", "--no-relative", "--no-indent-heuristic",
            "--src-prefix=a/", "--dst-prefix=b/", "--output-indicator-new=+", "--output-indicator-old=-",
            "--output-indicator-context= ", "--diff-algorithm=myers", "--ignore-submodules=dirty",
            "--submodule=short", "--find-renames", "--inter-hunk-context=0", "--unified=\(min(20, max(0, options.context)))"
        ]
        if options.ignoresWhitespace { arguments.append("--ignore-all-space") }
        return arguments
    }

    private func patch(_ path: String, _ arguments: [String], paths: [Data] = []) async throws -> InspectionDiff {
        let result = try await command(path, arguments, paths: paths, limit: Self.diffLimit, allowsTruncation: true)
        return InspectionDiff(result.output, truncated: result.truncated)
    }

    private func commitBase(_ hash: String, in path: String) async throws -> (parents: [String], missing: Bool, containsSignature: Bool) {
        // Pretty formats hide parents at a shallow boundary. The commit object retains them.
        let raw = try await command(path, ["cat-file", "commit", hash])
        let header = raw.output.split(separator: 10, omittingEmptySubsequences: false)
            .prefix { !$0.isEmpty }
            .map { String(decoding: $0, as: UTF8.self) }
        let signature = header.contains { $0.hasPrefix("gpgsig ") || $0.hasPrefix("gpgsig-sha256 ") }
        let parents = header.filter { $0.hasPrefix("parent ") }
            .map { String($0.dropFirst(7)) }
        guard let first = parents.first else { return (parents, false, signature) }
        try requireHash(first)
        let exists = try await command(path, ["cat-file", "-e", first + "^{commit}"], acceptedCodes: [0, 1, 128])
        return (parents, exists.code != 0, signature)
    }

    public func verifyCommitSignature(_ hash: String, in path: String) async throws -> Bool {
        try requireHash(hash)
        let result = try await command(path, ["--no-replace-objects", "verify-commit", "--", hash],
                                       acceptedCodes: [0, 1, 128])
        return result.code == 0
    }

    private func commitDiffArguments(_ hash: String, _ parent: String?) -> [String] {
        if let parent { return ["diff", parent, hash] }
        return ["diff-tree", "--root", "--no-commit-id", "-r", hash]
    }

    private static func commitFiles(_ data: Data) -> [InspectedFile] {
        var paths = data.split(separator: 0).makeIterator()
        var files: [InspectedFile] = []
        while let status = paths.next(), let first = paths.next() {
            let renamed = status.first == 82 || status.first == 67
            let original = renamed ? InspectionPath(first) : nil
            guard let rawPath = renamed ? paths.next() : first, let path = InspectionPath(rawPath) else { continue }
            files.append(InspectedFile(path: path, original: original, section: .staged,
                                       code: String(decoding: status, as: UTF8.self), submodule: false))
        }
        return files
    }

    private func requireHash(_ hash: String) throws {
        guard [40, 64].contains(hash.utf8.count), hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw InspectionError.invalidCommit }
    }

    private static func date(_ value: String) -> Date { Date(timeIntervalSince1970: TimeInterval(value) ?? 0) }

    private static func fields(_ data: Data) -> [String] {
        guard !data.isEmpty else { return [] }
        return (data.last == 0 ? data.dropLast() : data).split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
    }

    private func command(
        _ path: String, _ arguments: [String], paths: [Data] = [], limit: Int = Self.commandLimit,
        acceptedCodes: [Int32] = [0], allowsTruncation: Bool = false
    ) async throws -> CommandResult {
        try await Self.queue.acquire()
        do {
            try Task.checkCancellation()
            let result = try await git.inspect(path, arguments, paths: paths, limit: limit)
            try Task.checkCancellation()
            if result.truncated {
                guard allowsTruncation else { throw InspectionError.limit }
            } else if !acceptedCodes.contains(result.code) {
                throw InspectionError.command(result.expired ? .timedOut : .localFailure)
            }
            await Self.queue.release()
            return result
        } catch {
            await Self.queue.release()
            if let issue = error as? CheckIssue { throw InspectionError.command(issue) }
            throw error
        }
    }

    private static func untracked(_ file: InspectionPath, in path: String) throws -> InspectionDiff {
        // Follow neither symlinked parents nor the leaf. A replaced leaf must also be a regular file.
        var descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw InspectionError.fileUnavailable }
        defer { close(descriptor) }
        let components = file.bytes.split(separator: 47)
        for (index, component) in components.enumerated() {
            try Task.checkCancellation()
            let flags = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
            let child = (Array(component) + [0]).withUnsafeBytes {
                openat(descriptor, $0.baseAddress!.assumingMemoryBound(to: CChar.self),
                       index == components.count - 1 ? flags : flags | O_DIRECTORY)
            }
            guard child >= 0 else {
                throw errno == ELOOP ? InspectionError.unsupportedFile : InspectionError.fileUnavailable
            }
            close(descriptor)
            descriptor = child
        }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw InspectionError.unsupportedFile }
        guard info.st_size <= previewLimit else { throw InspectionError.limit }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        let bytes = try handle.read(upToCount: previewLimit + 1) ?? Data()
        guard bytes.count <= previewLimit else { throw InspectionError.limit }
        let text = String(data: bytes, encoding: .utf8)
        guard text != nil, !bytes.contains(where: { $0 < 32 && ![9, 10, 13].contains($0) }) else {
            return InspectionDiff(Data("Binary file\n".utf8), preview: true, binaryPreview: true)
        }
        if bytes.isEmpty { return InspectionDiff(Data(), preview: true) }
        var lines = bytes.split(separator: 10, omittingEmptySubsequences: false)
        if bytes.last == 10 { lines.removeLast() }
        var patch = Data("@@ -0,0 +1,\(lines.count) @@\n".utf8)
        for line in lines {
            patch.append(43) // +
            patch.append(line)
            patch.append(10)
        }
        if bytes.last != 10 { patch.append(Data("\\ No newline at end of file\n".utf8)) }
        return InspectionDiff(patch, preview: true)
    }
}
