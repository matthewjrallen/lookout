import Foundation

enum GHAction: String {
    case issue = "Create Issue", edit = "Edit Issue", comment = "Add Comment", revise = "Edit Comment"
    case close = "Close Issue", reopen = "Reopen Issue", milestone = "Create Milestone"
    case editMilestone = "Edit Milestone", closeMilestone = "Close Milestone", reopenMilestone = "Reopen Milestone"
    case pull = "Create Pull Request", review = "Submit Review", request = "Request Reviews", merge = "Merge Pull Request"

    var editsMetadata: Bool { [.issue, .edit, .pull].contains(self) }
    var isMilestone: Bool { [.milestone, .editMilestone, .closeMilestone, .reopenMilestone].contains(self) }
    var editsText: Bool { [.issue, .edit, .pull, .milestone, .editMilestone, .comment, .revise, .review].contains(self) }
}

struct GHMutation: Identifiable {
    var id = UUID()
    let action: GHAction
    var repo: String
    var original: GHItem?
    var comment: GHComment?
    var title = ""
    var body = ""
    var labels = Set<String>()
    var assignees = Set<String>()
    var reviewers = Set<String>()
    var milestone: Int?
    var due: Date?
    var source = ""
    var branch = ""
    var base = ""
    var draft = false
    var reason = "completed"
    var review = "COMMENT"
    var plan: GHMergePlan?
    var method = ""
    var localID: String?

    init(_ action: GHAction, repo: String, item: GHItem? = nil, comment: GHComment? = nil) {
        self.action = action
        self.repo = repo
        self.original = item
        self.comment = comment
        if action == .edit || action == .editMilestone, let item {
            title = item.heading
            body = item.text
            labels = Set(item.tags)
            assignees = Set(item.people)
            milestone = item.milestone?.number
            due = item.due_on?.ghDate
        }
        if action == .revise { body = comment?.body ?? "" }
    }

    var metadata: [String: Any] {
        ["labels": labels.sorted(), "assignees": assignees.sorted(), "milestone": milestone as Any? ?? NSNull()]
    }
    func applied(to item: GHItem) -> Bool {
        Set(item.tags) == labels && Set(item.people) == assignees && item.milestone?.number == milestone
    }
    var valid: Bool {
        switch action {
        case .issue, .edit, .milestone, .editMilestone: !title.trimmed.isEmpty
        case .pull: !title.trimmed.isEmpty && !base.isEmpty && !branch.isEmpty && !(source == repo && base == branch)
        case .comment, .revise: !body.trimmed.isEmpty
        case .review: review == "APPROVE" || !body.trimmed.isEmpty
        case .request: !reviewers.isEmpty
        case .merge: plan?.methods.contains(method) == true && (method == "rebase" || !title.trimmed.isEmpty)
        default: true
        }
    }
}

struct GHMergePlan: Equatable {
    struct Protection: Decodable, Equatable {
        let protected: Bool
        let commit: Tip
        struct Tip: Decodable, Equatable { let sha: String }
    }
    let repo: String
    let number: Int
    let title: String
    let head: String
    let base: String
    let decision: GHDecision
    let protected: Bool
    let rules: [String]
    let requiredChecks: [String]
    let approvals: Int
    let methods: [String]
}

struct GHResult {
    var number: Int?
    var partial: String?
    var existing = false
}

extension GitHubAPI {
    func mergePlan(_ repo: String, number: Int) async throws -> GHMergePlan {
        struct Rule: Decodable {
            struct Parameters: Decodable {
                struct Check: Decodable { let context: String }
                let required_status_checks: [Check]?
                let required_approving_review_count: Int?
                let allowed_merge_methods: [String]?
            }
            let type: String
            let parameters: Parameters?
        }
        let path = "/repos/\(repo)"
        let info: GHRepo = try await get(path, fresh: true)
        let pull: GHItem = try await get(path + "/pulls/\(number)", fresh: true)
        guard let head = pull.head, let base = pull.base, info.permissions?.push == true,
              info.full_name.lowercased() == repo, info.archived == false, !info.methods.isEmpty,
              pull.draft == false, pull.state == "open", pull.mergeable == true, pull.mergeable_state == "clean",
              let decision = try await reviews(repo, numbers: [number], fresh: true)[number],
              decision.headRefOid == head.sha, decision.baseRefOid == base.sha, decision.ready else {
            throw GitHubError.unsafe
        }
        let branch = GitHubID.escape(base.ref)
        let protection: GHMergePlan.Protection = try await get(path + "/branches/" + branch, fresh: true)
        let rules: [Rule] = try await pages(path + "/rules/branches/" + branch, fresh: true)
        guard protection.commit.sha == base.sha, !rules.contains(where: { $0.type == "merge_queue" }) else {
            throw GitHubError.unsafe
        }
        let classic = decision.baseRef?.branchProtectionRule
        let checks = Set((classic?.requiredStatusCheckContexts ?? []) + rules.flatMap {
            $0.parameters?.required_status_checks?.map(\.context) ?? []
        })
        let approvals = max(classic?.requiredApprovingReviewCount ?? 0,
                            rules.compactMap { $0.parameters?.required_approving_review_count }.max() ?? 0)
        let methods = rules.compactMap { $0.parameters?.allowed_merge_methods }.reduce(info.methods) { methods, allowed in
            methods.filter(allowed.contains)
        }
        guard !methods.isEmpty, checks.isEmpty || decision.checks == "SUCCESS",
              approvals == 0 || decision.reviewDecision == "APPROVED" else { throw GitHubError.unsafe }
        return GHMergePlan(repo: repo, number: number, title: pull.heading,
                           head: (head.repo?.full_name ?? "Unknown") + ":" + head.ref, base: base.ref,
                           decision: decision, protected: protection.protected, rules: rules.map(\.type).sorted(),
                           requiredChecks: checks.sorted(), approvals: approvals, methods: methods)
    }

    private func submit(_ path: String, _ fields: [String: Any], method: String = "POST") async throws -> Data {
        try await write(path, method: method, data: JSONSerialization.data(withJSONObject: fields))
    }

    private func submitItem(_ path: String, _ fields: [String: Any], method: String) async throws -> GHItem {
        let data = try await submit(path, fields, method: method)
        guard let item = try? JSONDecoder().decode(GHItem.self, from: data), item.number != nil else {
            throw GitHubError.uncertain
        }
        return item
    }

    func execute(_ change: GHMutation, login: String) async throws -> GHResult {
        guard change.valid, GitHubID.valid(change.repo) == change.repo else { throw GitHubError.invalid }
        let root = "/repos/\(change.repo)"
        let original = change.original
        let n = original?.number ?? 0
        let issue = root + "/issues/\(n)"
        let pull = root + "/pulls/\(n)"
        let milestone = root + "/milestones/\(n)"
        var fields: [String: Any] = ["title": change.title.trimmed, "body": change.body]
        switch change.action {
        case .issue, .edit, .close, .reopen:
            let new = change.action == .issue
            if !new {
                let current: GHItem = try await get(issue, fresh: true)
                guard let original, current.id == original.id, current.updated_at == original.updated_at,
                      current.text == original.text, current.title == original.title, current.state == original.state,
                      current.tags == original.tags, current.people == original.people,
                      current.milestone == original.milestone else { throw GitHubError.stale }
            }
            if change.action == .close { fields = ["state": "closed", "state_reason": change.reason] }
            else if change.action == .reopen { fields = ["state": "open", "state_reason": "reopened"] }
            else { fields.merge(change.metadata) { _, rhs in rhs } }
            if new && change.milestone == nil { fields["milestone"] = nil }
            let saved = try await submitItem(new ? root + "/issues" : issue, fields, method: new ? "POST" : "PATCH")
            let partial = change.action.editsMetadata && !change.applied(to: saved)
            return GHResult(number: saved.number, partial: partial ? "Saved. Some labels, assignees or the milestone were not applied." : nil)
        case .comment:
            _ = try await submit(issue + "/comments", ["body": change.body])
        case .revise:
            guard let comment = change.comment, comment.user?.login == login else { throw GitHubError.forbidden }
            let path = root + "/issues/comments/\(comment.id)"
            let current: GHComment = try await get(path, fresh: true)
            guard current.user?.login == login, current.updated_at == comment.updated_at,
                  current.body == comment.body else { throw GitHubError.stale }
            _ = try await submit(path, ["body": change.body], method: "PATCH")
        case .milestone, .editMilestone, .closeMilestone, .reopenMilestone:
            let new = change.action == .milestone
            if !new {
                let current: GHItem = try await get(milestone, fresh: true)
                guard current.id == original?.id, current.updated_at == original?.updated_at,
                      current.title == original?.title, current.description == original?.description,
                      current.due_on == original?.due_on else { throw GitHubError.stale }
            }
            fields = ["title": change.title.trimmed, "description": change.body,
                      "due_on": change.due?.ISO8601Format() as Any? ?? NSNull()]
            if change.action == .closeMilestone { fields = ["state": "closed"] }
            if change.action == .reopenMilestone { fields = ["state": "open"] }
            let saved = try await submitItem(new ? root + "/milestones" : milestone, fields, method: new ? "POST" : "PATCH")
            return GHResult(number: saved.number)
        case .pull:
            guard let source = GitHubID.valid(change.source) else { throw GitHubError.invalid }
            let owner = String(source.prefix(while: { $0 != "/" }))
            let head = owner + ":" + change.branch
            let existing: [GHItem] = try await pages(root + "/pulls?state=open&head=" + GitHubID.escape(head)
                                                    + "&base=" + GitHubID.escape(change.base), fresh: true)
            if let match = existing.first(where: { $0.identifiesHead(source, change.branch) && $0.base?.ref == change.base }) {
                return GHResult(number: match.number, existing: true)
            }
            let _: GHMergePlan.Protection = try await get("/repos/\(source)/branches/" + GitHubID.escape(change.branch), fresh: true)
            fields["head"] = source == change.repo ? change.branch : head
            if source != change.repo && change.repo.hasPrefix(owner + "/") { fields["head_repo"] = String(source.split(separator: "/")[1]) }
            fields["base"] = change.base
            fields["draft"] = change.draft
            let saved = try await submitItem(root + "/pulls", fields, method: "POST")
            guard let number = saved.number else { throw GitHubError.uncertain }
            var partial = [String]()
            if !change.applied(to: saved) {
                do {
                    let updated = try await submitItem(root + "/issues/\(number)", change.metadata, method: "PATCH")
                    if !change.applied(to: updated) { partial.append("metadata incomplete") }
                } catch { partial.append("metadata unconfirmed") }
            }
            if !change.reviewers.isEmpty {
                do { _ = try await submit(root + "/pulls/\(number)/requested_reviewers", ["reviewers": change.reviewers.sorted()]) }
                catch { partial.append("review requests unconfirmed") }
            }
            return GHResult(number: number, partial: partial.isEmpty ? nil : "Created. Check " + partial.joined(separator: ", "))
        case .review, .request:
            let current: GHItem = try await get(pull, fresh: true)
            guard current.state == "open", let sha = current.head?.sha, sha == original?.head?.sha else { throw GitHubError.stale }
            if change.action == .review {
                guard current.creator != login || change.review == "COMMENT" else { throw GitHubError.forbidden }
                _ = try await submit(pull + "/reviews", ["body": change.body, "event": change.review, "commit_id": sha])
            } else {
                _ = try await submit(pull + "/requested_reviewers", ["reviewers": change.reviewers.sorted()])
            }
        case .merge:
            guard let plan = change.plan, plan.repo == change.repo, plan.number == n,
                  plan.methods.contains(change.method), try await mergePlan(change.repo, number: n) == plan else {
                throw GitHubError.stale
            }
            fields = ["sha": plan.decision.headRefOid, "merge_method": change.method]
            if change.method != "rebase" {
                fields["commit_title"] = change.title
                fields["commit_message"] = change.body
            }
            let data = try await submit(pull + "/merge", fields, method: "PUT")
            struct Receipt: Decodable { let merged: Bool }
            guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data) else { throw GitHubError.uncertain }
            guard receipt.merged else { throw GitHubError.conflict }
        }
        return GHResult(number: n)
    }
}
