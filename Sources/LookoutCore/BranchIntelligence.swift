import CryptoKit
import Foundation

public struct BranchPreferences: Codable, Equatable, Sendable {
    public var selectors = true
    public var suggestions = true
    public var staleDays = 30
    public var showStale = true
    public var showCounts = true
    public var includeUntracked = false
    public var restoreIndex = false
    public var repositories: [String: BranchRules] = [:]
    public init() {}
    public func rules(_ repository: Repository) -> BranchRules {
        repositories[repository.notificationID] ?? BranchRules()
    }
}

public struct BranchRules: Codable, Equatable, Sendable {
    public var comparison = ""
    public var protectedNames = ""
    public var days = 0
    public init() {}
    func protects(_ name: String) -> Bool {
        protectedNames.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == name }
    }
}

public struct BranchInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let commit: InspectedCommit
    public let upstream: String
    public let missing: Bool
    public let counts: Divergence?
    public let occupied: Bool
    public let remote: String?
    public var local: Bool { id.hasPrefix("refs/heads/") }
    public var name: String { String(id.dropFirst(local ? 11 : 13)) }
    public var label: String { (local ? "Local · " : "Remote · ") + name }
    public var suggestedName: String { remote.map { String(name.dropFirst($0.count + 1)) } ?? name }
    public var unpublished: Bool { local && upstream.isEmpty }
    public func stale(days: Int, now: Date = Date()) -> Bool {
        now.timeIntervalSince(commit.date) > Double(max(1, days)) * 86400
    }
}

public struct BranchSnapshot: Sendable {
    public let tree: WorkingTree
    public let remotes: [String]
    public let branches: [BranchInfo]
    public let comparison: BranchInfo?
    public let merged: Set<String>
    public let warning: String?
    let defaultNames: Set<String>
    let configDigest: String
    let status: Data
    public let current: BranchInfo?
    public func canDelete(_ branch: BranchInfo, rules: BranchRules) -> Bool {
        guard let comparison else { return false }
        return warning == nil && branch.local && !branch.occupied && branch.name != tree.branch &&
            !rules.protects(branch.name) && !defaultNames.contains(branch.name) &&
            branch.name != comparison.suggestedName && merged.contains(branch.id)
    }
}

public struct StashInfo: Identifiable, Equatable, Sendable {
    public let hash: String
    public let reference: String
    public let message: String
    public let date: Date
    public let parents: [String]
    public var id: String { hash + reference }
    public var origin: String? {
        guard let colon = message.firstIndex(of: ":") else { return nil }
        for prefix in ["WIP on ", "On "] where message.hasPrefix(prefix) {
            return String(message[..<colon].dropFirst(prefix.count))
        }
        return nil
    }
}

public struct StashFiles: Equatable, Sendable {
    public let staged: [String]
    public let unstaged: [String]
    public let untracked: [String]
    public var summary: String { "\(staged.count) staged · \(unstaged.count) unstaged · \(untracked.count) untracked" }
}

struct BranchProblem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private actor ComparisonCache {
    var results: [[String]: Divergence] = [:]
    func lookup(_ key: [String]) -> Divergence? { results[key] }
    func save(_ key: [String], _ value: Divergence) {
        if results.count >= 128 { results.removeAll(keepingCapacity: true) }
        results[key] = value
    }
}

public struct BranchIntelligence: Sendable {
    let git: GitClient
    private static let slots = GitProcessSlots()
    private let cache = ComparisonCache()
    public init(git: GitClient) { self.git = git }

    public func isValidName(_ name: String, in path: String = NSTemporaryDirectory()) async -> Bool {
        guard !name.isEmpty, !name.hasPrefix("-"), name != "HEAD", name != "@", !name.contains("\0"),
              !name.contains("@{"), name.utf8.count <= 1024,
              let checked = try? await read(path, ["check-ref-format", "--branch", name]) else { return false }
        return checked == Data((name + "\n").utf8)
    }

    static func digest(_ data: Data) -> String { SHA256.hash(data: data).description }
    static func hash(_ value: String) -> Bool {
        [40, 64].contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func read(_ path: String, _ args: [String], accepting: [Int32] = [0]) async throws -> Data {
        try await Self.slots.acquire()
        let result: CommandResult
        do {
            result = try await git.inspect(path, ["--no-replace-objects", "-c", "core.ignoreStat=false"] + args, limit: 16 * 1024 * 1024)
        } catch {
            await Self.slots.release()
            throw error
        }
        await Self.slots.release()
        try Task.checkCancellation()
        if result.truncated { throw InspectionError.limit }
        guard accepting.contains(result.code) else {
            throw BranchProblem(result.expired ? "Git timed out." : "Could not verify \(args[0]) information. Check the repository in Terminal.")
        }
        return result.output
    }

    func status(_ path: String) async throws -> Data {
        try await read(path, ["status", "--porcelain=v2", "--branch", "--show-stash", "--no-ahead-behind",
                              "-z", "--untracked-files=all", "--ignore-submodules=none"])
    }

    public func snapshot(_ repository: Repository, rules: BranchRules, includeMerged: Bool = true) async throws -> BranchSnapshot {
        let path = repository.path
        guard let executable = git.executable, let layout = await git.resolveLayout(executable, path) else {
            throw BranchProblem("Repository unavailable.")
        }
        let data = try await status(path)
        let tree = Porcelain.parse(data)
        let config = try await read(path, ["config", "--null", "--list"])
        // Git omits %(upstream) when the configured remote or its mapping disappears.
        var settings = [String: String]()
        for item in config.split(separator: 0) where item.starts(with: "branch.".utf8) {
            guard let split = item.firstIndex(of: 10) else { continue }
            let key = String(decoding: item[..<split], as: UTF8.self)
            if key.hasSuffix(".merge") || key.hasSuffix(".remote") {
                settings[key] = String(decoding: item[item.index(after: split)...], as: UTF8.self)
            }
        }
        let remotes = try await read(path, ["remote"]).split(separator: 10).map { String(decoding: $0, as: UTF8.self) }
        let format = ["refname", "symref", "objectname", "committerdate:unix", "upstream",
                      "upstream:track,nobracket", "worktreepath", "authorname", "subject"]
            .map { "%(" + $0 + ")%00" }.joined()
        let raw = try await read(path, ["for-each-ref", "--format=" + format, "refs/heads", "refs/remotes"])
        var defaults: [String: String] = [:]
        var branches: [BranchInfo] = []
        var fields = raw.split(separator: 0, omittingEmptySubsequences: false).makeIterator()
        while let first = fields.next(), !first.isEmpty, first != Data([10]) {
            let refBytes = first.first == 10 ? first.dropFirst() : first[...]
            guard let ref = String(data: refBytes, encoding: .utf8) else { throw BranchProblem("Unsupported branch name encoding.") }
            let values = try (0..<8).map { _ -> String in
                guard let value = fields.next() else { throw BranchProblem("Incomplete branch information.") }
                return String(decoding: value, as: UTF8.self)
            }
            if !values[0].isEmpty {
                if let remote = remotes.first(where: { ref == "refs/remotes/\($0)/HEAD" }) { defaults[remote] = values[0] }
                continue
            }
            guard Self.hash(values[1]), let seconds = Double(values[2]) else { continue }
            let commit = InspectedCommit(id: values[1], shortHash: String(values[1].prefix(10)), subject: values[7],
                                         author: values[6], date: Date(timeIntervalSince1970: seconds), decorations: "")
            let tracking = values[4]
            func count(_ direction: String) -> Int {
                guard let start = tracking.range(of: direction + " ")?.upperBound else { return 0 }
                return Int(tracking[start...].prefix(while: \.isNumber)) ?? 0
            }
            let owners = remotes.filter { ref.hasPrefix("refs/remotes/\($0)/") }
            var upstream = values[3]
            var missing = tracking == "gone"
            if ref.hasPrefix("refs/heads/"), upstream.isEmpty {
                let key = "branch." + ref.dropFirst("refs/heads/".count)
                if settings[key + ".merge"] != nil || settings[key + ".remote"] != nil {
                    upstream = (settings[key + ".remote"] ?? "Unknown remote") + " · " + (settings[key + ".merge"] ?? "Unknown branch")
                    missing = true
                }
            }
            branches.append(.init(id: ref, commit: commit, upstream: upstream, missing: missing,
                                  counts: upstream.isEmpty || missing ? nil : Divergence(ahead: count("ahead"), behind: count("behind")),
                                  occupied: !values[5].isEmpty, remote: owners.count == 1 ? owners.first : nil))
        }
        guard Set(branches.map(\.id)).count == branches.count else { throw BranchProblem("Ambiguous branch names.") }
        let current = branches.first { $0.local && $0.name == tree.branch }
        let owner = current.flatMap { settings["branch." + $0.name + ".remote"] }
        let inferred = (owner ?? (remotes.count == 1 ? remotes.first : nil)).flatMap { defaults[$0] }
        let reference = rules.comparison.isEmpty ? inferred : rules.comparison
        let comparison = branches.first { $0.id == reference }
        var merged = Set<String>()
        if includeMerged, let comparison {
            merged = Set(try await read(path, ["for-each-ref", "--merged=" + comparison.commit.id, "--format=%(refname)",
                                              "refs/heads", "refs/remotes"]).split(separator: 10).map { String(decoding: $0, as: UTF8.self) })
        }
        let warning = GitOperationService(git: git).conflictingState(layout)
            ?? (tree.conflicts > 0 ? "Resolve the conflicts before continuing." : nil)
            ?? (tree.head == nil ? "Waiting for the first commit." : nil)
            ?? (repository.isPaused ? "Monitoring is paused." : nil)
        let names = Set(defaults.compactMap { remote, ref -> String? in
            let prefix = "refs/remotes/\(remote)/"
            return ref.hasPrefix(prefix) ? String(ref.dropFirst(prefix.count)) : nil
        })
        return .init(tree: tree, remotes: remotes, branches: branches, comparison: comparison, merged: merged,
                     warning: warning, defaultNames: names, configDigest: Self.digest(config), status: data, current: current)
    }

    public func compare(_ repository: Repository, tip: String, against other: BranchInfo) async throws -> Divergence {
        guard Self.hash(tip) else { throw InspectionError.invalidCommit }
        let key = [repository.path, tip, other.commit.id]
        if let result = await cache.lookup(key) { return result }
        let counts = try await read(repository.path, ["rev-list", "--left-right", "--count", tip + "..." + other.commit.id, "--"])
            .split(whereSeparator: { $0 == 9 || $0 == 10 }).compactMap { Int(String(decoding: $0, as: UTF8.self)) }
        guard counts.count == 2 else { throw InspectionError.comparisonUnavailable }
        let result = Divergence(ahead: counts[0], behind: counts[1])
        await cache.save(key, result)
        return result
    }

    public func stashes(_ path: String) async throws -> [StashInfo] {
        let data = try await read(path, ["stash", "list", "-z", "--format=%H%x00%ct%x00%P%x00%gs"])
        var fields = data.split(separator: 0, omittingEmptySubsequences: false).makeIterator()
        var entries: [StashInfo] = []
        while let field = fields.next(), !field.isEmpty {
            let hash = String(decoding: field, as: UTF8.self)
            guard Self.hash(hash), let stamp = fields.next(), let time = Double(String(decoding: stamp, as: UTF8.self)),
                  let rawParents = fields.next(), let message = fields.next() else { throw InspectionError.invalidCommit }
            let parents = rawParents.split(separator: 32).map { String(decoding: $0, as: UTF8.self) }
            guard (2...3).contains(parents.count), parents.allSatisfy(Self.hash) else { throw InspectionError.invalidCommit }
            entries.append(.init(hash: hash, reference: "stash@{\(entries.count)}", message: String(decoding: message, as: UTF8.self),
                                 date: Date(timeIntervalSince1970: time), parents: parents))
        }
        return entries
    }

    public func files(_ stash: StashInfo, in path: String) async throws -> StashFiles {
        func names(_ args: [String]) async throws -> [String] {
            try await read(path, args).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        }
        let diff = ["diff", "--no-ext-diff", "--no-textconv", "--name-only", "-z"]
        let staged = try await names(diff + [stash.parents[0], stash.parents[1], "--"])
        let unstaged = try await names(diff + [stash.parents[1], stash.hash, "--"])
        let untracked = stash.parents.count == 3 ? try await names(["ls-tree", "-rz", "--name-only", stash.parents[2]]) : []
        return .init(staged: staged, unstaged: unstaged, untracked: untracked)
    }
}
