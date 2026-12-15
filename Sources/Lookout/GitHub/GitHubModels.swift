import Foundation
import LookoutCore
import CryptoKit

enum GHSection: String, CaseIterable, Codable {
    case overview = "Overview", issues = "Issues", pulls = "Pull Requests", runs = "Actions"
    case milestones = "Milestones", releases = "Releases"

    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .issues: "circle.dotted"
        case .pulls: "arrow.triangle.pull"
        case .runs: "play.circle"
        case .milestones: "flag"
        case .releases: "tag"
        }
    }
    var filters: [String] {
        switch self {
        case .issues: ["All", "Open", "Closed", "Assigned to me", "Unassigned", "Created by me"]
        case .pulls: ["All", "Open", "Closed", "Merged", "Draft", "Assigned to me", "Created by me",
                      "Awaiting my review", "Failing checks", "Potentially ready"]
        case .milestones: ["All", "Open", "Closed"]
        case .releases: ["All", "Stable", "Pre-release", "Draft"]
        case .runs: ["All", "Active", "Failed", "Successful", "Cancelled", "Skipped", "Timed out", "Action required"]
        case .overview: ["All"]
        }
    }
}

extension Repository {
    var githubRemotes: [String: String] {
        var values: [String: String] = [:]
        for link in remoteLinks {
            guard let url = link.webURL, url.host?.lowercased() == "github.com", url.port == nil || url.port == 443,
                  let name = GitHubID.valid(String(url.path.dropFirst())) else { continue }
            values[link.name] = name
        }
        return values
    }
    func githubName(chosen: String? = nil) -> String? {
        let names = githubRemotes
        return [chosen, remote.upstream?.remote, "origin", names.keys.sorted().first]
            .compactMap { $0.flatMap { names[$0] } }.first
    }
    var githubTracking: (repo: String, branch: String)? {
        guard let upstream = remote.upstream, upstream.source.hasPrefix("refs/heads/"),
              let name = githubRemotes[upstream.remote] else { return nil }
        return (name, String(upstream.source.dropFirst(11)))
    }
}

enum GitHubID {
    static func valid(_ name: String) -> String? {
        guard name.range(of: #"^[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+\z"#, options: .regularExpression) != nil,
              !name.hasSuffix("/."), !name.hasSuffix("/..") else { return nil }
        return name.lowercased()
    }
    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func website(_ address: String?) -> URL? {
        guard let address, let url = URL(string: address), url.scheme == "https", url.host == "github.com",
              url.port == nil, url.user == nil, url.password == nil else { return nil }
        return url
    }
    static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }
}

struct GHUser: Decodable, Equatable {
    let login: String
    var id: Int?
    var name: String?
    var avatar_url: String?
}
struct GHLabel: Decodable, Equatable { let name: String }
struct GHRepo: Decodable, Equatable {
    struct Permission: Decodable, Equatable { let push: Bool? }
    let full_name: String
    var default_branch: String?
    var archived: Bool?
    var permissions: Permission?
    var allow_merge_commit: Bool?
    var allow_rebase_merge: Bool?
    var allow_squash_merge: Bool?
    var methods: [String] {
        [(allow_merge_commit, "merge"), (allow_squash_merge, "squash"), (allow_rebase_merge, "rebase")].compactMap {
            $0.0 == true ? $0.1 : nil
        }
    }
}
struct GHRef: Decodable, Equatable { let ref: String; let sha: String; let repo: GHRepo? }
struct GHAsset: Decodable, Equatable, Identifiable {
    let id: Int
    let name: String
    let size: Int64
    let download_count: Int
    let browser_download_url: String
}
struct GHMilestone: Decodable, Equatable {
    let number: Int
    let title: String
    var due_on: String?
}
struct GHDecision: Decodable, Equatable {
    struct CommitList: Decodable, Equatable {
        struct Node: Decodable, Equatable {
            struct Commit: Decodable, Equatable {
                struct Rollup: Decodable, Equatable { let state: String }
                let statusCheckRollup: Rollup?
            }
            let commit: Commit
        }
        let nodes: [Node]
    }
    struct Base: Decodable, Equatable {
        struct Requirements: Decodable, Equatable {
            let requiredApprovingReviewCount: Int?
            let requiredStatusCheckContexts: [String]?
        }
        let branchProtectionRule: Requirements?
    }
    struct Queue: Decodable, Equatable { let id: String }
    let baseRef: Base?
    let mergeQueue: Queue?
    let number: Int
    let headRefOid: String
    let baseRefOid: String
    let reviewDecision: String?
    let mergeStateStatus: String
    let mergeable: String
    let commits: CommitList
    let changedFiles: Int?
    var checks: String? { commits.nodes.first?.commit.statusCheckRollup?.state }
    var ready: Bool {
        mergeQueue == nil && mergeable == "MERGEABLE" && mergeStateStatus == "CLEAN" &&
        (checks == nil || checks == "SUCCESS") && (reviewDecision == nil || reviewDecision == "APPROVED")
    }
}

// REST list and detail resources use the same snake_case field names. Keep null distinct from zero.
struct GHItem: Decodable, Equatable, Identifiable {
    let id: Int
    var number: Int?
    var title: String?
    var body: String?
    var state: String?
    var user: GHUser?
    var author: GHUser?
    var assignees: [GHUser]?
    var labels: [GHLabel]?
    var milestone: GHMilestone?
    var comments: Int?
    var created_at: String?
    var updated_at: String?
    var html_url: String?
    var pull_request: PullMarker?
    struct PullMarker: Decodable, Equatable { var merged_at: String? }
    var draft: Bool?
    var merged_at: String?
    var head: GHRef?
    var base: GHRef?
    var requested_reviewers: [GHUser]?
    var changed_files: Int?
    var mergeable: Bool?
    var mergeable_state: String?
    var description: String?
    var due_on: String?
    var open_issues: Int?
    var closed_issues: Int?
    var name: String?
    var display_title: String?
    struct Status: Decodable, Equatable {
        let value: String?
        init(from decoder: Decoder) throws {
            // A workflow status is a string. Issues may have a separate structured status field.
            value = try? decoder.singleValueContainer().decode(String.self)
        }
    }
    var workflowStatus: Status?
    var status: String? { workflowStatus?.value }
    var conclusion: String?
    var event: String?
    var actor: GHUser?
    var run_number: Int?
    var head_branch: String?
    var head_sha: String?
    var head_repository: GHRepo?
    var run_started_at: String?
    var tag_name: String?
    var prerelease: Bool?
    var published_at: String?
    var assets: [GHAsset]?

    // Enriched locally. Never take the routing destination from an API response.
    var repo = ""
    var section = GHSection.issues
    var decision: GHDecision?
    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, user, author, assignees, labels, milestone, comments, created_at,
             updated_at, html_url, pull_request, draft, merged_at, head, base, requested_reviewers, changed_files,
             mergeable, mergeable_state, description, due_on, open_issues, closed_issues, name, display_title, workflowStatus = "status",
             conclusion, event, actor, run_number, head_branch, head_sha, head_repository, run_started_at, tag_name,
             prerelease, published_at, assets
    }
    var key: String { "\(repo)/\(section.rawValue)/\(id)" }
    var heading: String { title ?? name ?? tag_name ?? display_title ?? "Untitled" }
    var text: String { body ?? description ?? display_title ?? "" }
    var creator: String { user?.login ?? actor?.login ?? author?.login ?? "Unknown" }
    var people: [String] { assignees?.map(\.login) ?? [] }
    var tags: [String] { labels?.map(\.name) ?? [] }
    var badge: String { (number ?? run_number).map { "#\($0)" } ?? tag_name ?? "" }
    var date: String { published_at ?? updated_at ?? created_at ?? "" }
    var address: String { GitHubID.website(html_url)?.absoluteString ?? "https://github.com/\(repo)" }
    var progress: Double {
        Double(closed_issues ?? 0) / max(1, Double(open_issues ?? 0) + Double(closed_issues ?? 0))
    }
    var phase: String {
        if section == .releases { return draft == true ? "Draft" : prerelease == true ? "Pre-release" : "Stable" }
        if section == .runs {
            switch conclusion ?? status {
            case "failure": return "Failed"
            case "success": return "Successful"
            default: return (conclusion ?? status ?? "Unknown").replacingOccurrences(of: "_", with: " ").capitalizedFirst
            }
        }
        if merged_at != nil { return "Merged" }
        return state?.capitalizedFirst ?? "Unknown"
    }
    var review: String { decision?.reviewDecision?.replacingOccurrences(of: "_", with: " ").lowercased().capitalizedFirst ??
        (requested_reviewers?.isEmpty == false ? "Awaiting review" : "No decision") }
    var checks: String { decision?.checks?.lowercased().capitalizedFirst ?? "Unknown" }
    var failing: Bool { ["FAILURE", "ERROR"].contains(decision?.checks ?? "") }
    var ready: Bool { state == "open" && draft == false && decision?.ready == true }
    var active: Bool { section == .runs && status != "completed" }
    var branchStatus: String {
        if phase != "Open" { return phase }
        if draft == true { return "Draft PR" }
        if failing { return "Checks failed" }
        if decision?.checks == "PENDING" { return "Checks pending" }
        return review
    }
    func matches(_ filter: String, login: String) -> Bool {
        switch filter {
        case "All": return true
        case "Assigned to me": return people.contains(login) && state == "open"
        case "Created by me": return creator == login
        case "Unassigned": return people.isEmpty
        case "Awaiting my review": return requested_reviewers?.contains { $0.login == login } == true && state == "open"
        case "Failing checks": return failing && state == "open"
        case "Potentially ready": return ready
        case "Draft": return draft == true && (section == .releases || state == "open")
        case "Active": return active
        default: return phase == filter
        }
    }
    func identifiesHead(_ repo: String, _ ref: String, sha: String? = nil) -> Bool {
        head?.repo?.full_name.lowercased() == repo && head?.ref == ref && (sha == nil || head?.sha == sha)
    }
    func isRun(for repo: String, branch: String, sha: String) -> Bool {
        section == .runs && head_repository?.full_name.lowercased() == repo && head_branch == branch && head_sha == sha
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var ghDate: Date? { ISO8601DateFormatter().date(from: self) }
}

struct GHComment: Decodable, Identifiable {
    let id: Int
    var user: GHUser?
    var body: String?
    var updated_at: String?
    var state: String?
    var path: String?
    var event: String?
    var source: Source?
    struct Source: Decodable { let issue: GHItem? }
}

struct GHJob: Decodable, Identifiable {
    struct Step: Decodable { let name: String; let conclusion: String?; let status: String }
    let id: Int
    let name: String
    let status: String
    let conclusion: String?
    let started_at: String?
    let completed_at: String?
    let steps: [Step]?
    var failure: String {
        ([name] + (steps ?? []).filter { $0.conclusion == "failure" }.map(\.name)).joined(separator: " → ")
    }
}

struct GHFile: Decodable { let filename: String; let patch: String?; let status: String }
struct GHCommit: Decodable { let sha: String; let commit: Message; struct Message: Decodable { let message: String } }
struct GHCheck: Decodable { let name: String; let conclusion: String?; let status: String }
struct GHContent: Decodable { let name: String; let content: String?; let type: String }
