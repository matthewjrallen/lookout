import Foundation
import LookoutCore

enum GHNotice: String, CaseIterable, Codable {
    case issue = "Issues assigned to me", comments = "New issue comments", pull = "Pull requests assigned to me"
    case review = "Review requests", changes = "Changes requested", ready = "Potentially ready to merge"
    case failed = "Failed workflows", success = "Successful workflows", merged = "Merged pull requests"
    case release = "New releases"

    func event(_ item: GHItem, login: String) -> String? {
        let mine = item.people.contains(login)
        let created = item.creator == login
        switch (item.section, self) {
        case (.issues, .issue) where mine && item.state == "open": return "assigned"
        case (.issues, .comments) where mine || created: return item.comments.map(String.init)
        case (.pulls, .pull) where mine && item.state == "open": return "assigned"
        case (.pulls, .review) where item.matches("Awaiting my review", login: login): return "requested"
        case (.pulls, .changes) where created && item.state == "open" && item.decision?.reviewDecision == "CHANGES_REQUESTED":
            return item.head?.sha
        case (.pulls, .ready) where item.ready: return item.head?.sha
        case (.pulls, .merged): return item.merged_at
        case (.runs, .failed) where ["failure", "timed_out", "action_required"].contains(item.conclusion ?? ""): return item.date
        case (.runs, .success) where item.conclusion == "success": return item.date
        case (.releases, .release) where item.draft != true: return item.published_at
        default: return nil
        }
    }
}

struct GHBaseline: Codable {
    var scopes: Set<String> = []
    var seen = [String]()
    mutating func observe(_ items: [GHItem], scope: String, login: String,
                          enabled: Set<GHNotice>) -> [(GHItem, GHNotice)] {
        let first = scopes.insert(scope).inserted
        var known = Set(seen)
        var alerts = [(GHItem, GHNotice)]()
        for item in items {
            for kind in GHNotice.allCases {
                guard let value = kind.event(item, login: login) else { continue }
                let key = GitHubID.digest(scope + item.key + kind.rawValue + value)
                guard known.insert(key).inserted else { continue }
                seen.append(key)
                if !first && enabled.contains(kind) && !(kind == .comments && value == "0") {
                    alerts.append((item, kind))
                }
            }
        }
        seen = Array(seen.suffix(20000))
        return alerts
    }
}

struct GitHubSettings: Codable {
    var enabled = false
    var connected = false
    var method = GitHubMethod.cli
    var automatic = true
    var minutes = 5
    var showIssues = true
    var showPulls = true
    var showRuns = true
    var collapsed = true
    var button = true
    var assignPulls = true
    var assignIssues = false
    var draft = false
    var issues = "Open"
    var pulls = "Open"
    var notifications = false
    var types: Set<GHNotice> = [.issue, .review, .failed, .changes]
    var muted = Set<String>()
    var instructions = GitHubPrompt.instructions
    var comments = true
    var criteria = true
    var logs = false
    var custom = ""
    var remotes = [String: String]()
    var section = GHSection.overview
    var scope = "All"
    var filters = [String: String]()
}

struct GHRecord: Codable, Identifiable {
    var id = UUID()
    let repo: String
    let action: String
    let start: Date
    var number: Int?
    var end: Date?
    var result = "Unknown outcome"
}

struct GHRoute {
    let repoHash: String
    let section: GHSection
    let id: Int
    init(_ item: GHItem, account: String) {
        repoHash = GitHubID.digest(account + "/" + item.repo)
        section = item.section
        id = item.number ?? item.id
    }
    init?(_ string: String) {
        let pieces = string.components(separatedBy: "|")
        guard pieces.count == 3, let section = GHSection(rawValue: pieces[1]),
              let id = Int(pieces[2]), id > 0 else { return nil }
        repoHash = pieces[0]
        self.section = section
        self.id = id
    }
    var encoded: String { "\(repoHash)|\(section.rawValue)|\(id)" }
}
