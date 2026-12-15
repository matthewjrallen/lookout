import Foundation

struct GHPage {
    var items: [GHItem]
    var more: Bool
    var incompleteReviews = false
}

extension GitHubAPI {
    func get<T: Decodable>(_ path: String, fresh: Bool = false) async throws -> T {
        try JSONDecoder().decode(T.self, from: await read(path, fresh: fresh).data)
    }

    func pages<T: Decodable>(_ path: String, field: String? = nil, fresh: Bool = false) async throws -> [T] {
        var values: [T] = []
        var page = 1
        var remaining = 48 * 1024 * 1024
        repeat {
            let result: ([T], Bool, Int) = try await part(path, page: page, field: field, fresh: fresh)
            remaining -= result.2
            guard remaining >= 0 else { throw GitHubError.large }
            values += result.0
            if !result.1 { return values }
            page += 1
        } while !Task.isCancelled
        throw CancellationError()
    }

    private func part<T: Decodable>(_ path: String, page: Int, field: String? = nil,
                                    fresh: Bool = false) async throws -> ([T], Bool, Int) {
        let response = try await read(path + (path.contains("?") ? "&" : "?") + "per_page=100&page=\(page)", fresh: fresh)
        if let field {
            let map = try JSONSerialization.jsonObject(with: response.data) as? [String: Any]
            guard let records = map?[field] as? [Any] else { throw GitHubError.invalid }
            return (try JSONDecoder().decode([T].self, from: JSONSerialization.data(withJSONObject: records)), response.next, response.data.count)
        }
        return (try JSONDecoder().decode([T].self, from: response.data), response.next, response.data.count)
    }

    func list(_ section: GHSection, repo: String, page: Int) async throws -> GHPage {
        let suffix: String
        switch section {
        case .overview: throw GitHubError.invalid
        case .issues: suffix = "issues?state=all&sort=updated&direction=desc"
        case .pulls: suffix = "pulls?state=all&sort=updated&direction=desc"
        case .milestones: suffix = "milestones?state=all&sort=due_on&direction=asc"
        case .runs: suffix = "actions/runs"
        case .releases: suffix = "releases"
        }
        var (items, more, _): ([GHItem], Bool, Int) = try await part("/repos/\(repo)/\(suffix)", page: page,
                                                            field: section == .runs ? "workflow_runs" : nil)
        if section == .issues { items.removeAll { $0.pull_request != nil } }
        var decisions: [Int: GHDecision] = [:]
        if section == .pulls, !items.isEmpty {
            do { decisions = try await reviews(repo, numbers: items.compactMap(\.number)) }
            catch GitHubError.forbidden { decisions = [:] }
            catch is DecodingError { decisions = [:] }
        }
        for i in items.indices {
            items[i].repo = repo
            items[i].section = section
            if let d = decisions[items[i].number ?? -1], d.headRefOid == items[i].head?.sha {
                items[i].decision = d
            }
        }
        return GHPage(items: items, more: more, incompleteReviews: section == .pulls && items.contains { $0.decision == nil })
    }

    func allIssues(in repositories: [String]) async throws -> [GHItem] {
        var issues: [GHItem] = []
        for repo in repositories {
            guard GitHubID.valid(repo) == repo else { throw GitHubError.invalid }
            let pageItems: [GHItem] = try await pages("/repos/\(repo)/issues?state=all&sort=created&direction=asc")
            var seen = Set<Int>()
            for var item in pageItems where item.pull_request == nil && seen.insert(item.id).inserted {
                item.repo = repo
                item.section = .issues
                issues.append(item)
            }
        }
        return issues
    }

    // Use GitHub's aggregate decision. The most recent review alone cannot establish approval.
    func reviews(_ repo: String, numbers: [Int], fresh: Bool = false) async throws -> [Int: GHDecision] {
        struct Response: Decodable {
            struct Payload: Decodable { let repository: [String: GHDecision?]? }
            struct Problem: Decodable { let message: String? }
            let errors: [Problem]?
            let data: Payload?
        }
        let fields = numbers.map { number in
            """
            pr\(number): pullRequest(number:\(number)) {
              number headRefOid baseRefOid reviewDecision mergeable mergeStateStatus changedFiles
              mergeQueue { id }
              baseRef { branchProtectionRule { requiredApprovingReviewCount requiredStatusCheckContexts } }
              commits(last:1) { nodes { commit { statusCheckRollup { state } } } }
            }
            """
        }.joined(separator: "\n")
        let parts = repo.split(separator: "/")
        guard parts.count == 2 else { throw GitHubError.invalid }
        let query = "query($o:String!,$r:String!){repository(owner:$o,name:$r){\(fields)}}"
        let data = try JSONSerialization.data(withJSONObject: ["query": query, "variables": [
            "o": String(parts[0]), "r": String(parts[1])]])
        let response = try await read("/graphql", fresh: fresh, graph: data)
        let decoded = try JSONDecoder().decode(Response.self, from: response.data)
        guard let map = decoded.data?.repository, !fresh || decoded.errors?.isEmpty != false else {
            throw GitHubError.forbidden
        }
        var decisions = [Int: GHDecision]()
        for case let value? in map.values { decisions[value.number] = value }
        return decisions
    }

    func openCounts(_ repo: String) async throws -> [GHSection: Int] {
        struct Counts: Decodable {
            struct DataFields: Decodable {
                struct CountsByType: Decodable {
                    struct Total: Decodable { let totalCount: Int }
                    let issues: Total?
                    let pullRequests: Total?
                }
                let repository: CountsByType
            }
            let data: DataFields
        }
        let parts = repo.components(separatedBy: "/")
        guard parts.count == 2 else { throw GitHubError.invalid }
        let query = """
        query($o:String!, $r:String!) { repository(owner:$o, name:$r) {
            issues(states:OPEN) { totalCount }
            pullRequests(states:OPEN) { totalCount }
        } }
        """
        let data = try JSONSerialization.data(withJSONObject: ["query": query, "variables": ["o": parts[0], "r": parts[1]]])
        let response = try await read("/graphql", graph: data)
        let totals = try JSONDecoder().decode(Counts.self, from: response.data).data.repository
        var result = [GHSection: Int]()
        result[.issues] = totals.issues?.totalCount
        result[.pulls] = totals.pullRequests?.totalCount
        return result
    }

    func issueActivity(_ item: GHItem) async throws -> [GHComment] {
        struct Event: Decodable {
            let event: String?
            let source: GHComment.Source?
            let actor: GHUser?
            let created_at: String?
        }
        let events: [Event] = try await pages("/repos/\(item.repo)/issues/\(item.number ?? 0)/timeline")
        return events.enumerated().compactMap { i, e in
            guard e.event != "commented", let event = e.event else { return nil }
            return GHComment(id: i, user: e.actor, updated_at: e.created_at, event: event, source: e.source)
        }
    }

    func templates(repo: String, pull: Bool) async -> [String: String] {
        var result = [String: String]()
        let root = "/repos/\(repo)/contents/"
        let folder = pull ? "PULL_REQUEST_TEMPLATE" : "ISSUE_TEMPLATE"
        var candidates = [String]()
        for prefix in pull ? [".github/", "", "docs/"] : [".github/"] {
            candidates += [prefix + folder.lowercased() + ".md", prefix + folder + ".md"]
            let files: [GHContent] = (try? await get(root + prefix + folder)) ?? []
            for file in files.prefix(12) where file.type == "file" && file.name.lowercased().hasSuffix(".md") {
                candidates.append(prefix + folder + "/" + GitHubID.escape(file.name))
            }
        }
        for path in candidates {
            if Task.isCancelled { break }
            guard let file: GHContent = try? await get(root + path), file.type == "file",
                  let encoded = file.content, let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
                  data.count < 65536, let text = String(data: data, encoding: .utf8) else { continue }
            result[file.name] = text.replacingOccurrences(of: #"(?s)\A---\r?\n.*?\r?\n---\r?\n"#,
                                                         with: "", options: .regularExpression)
        }
        return result
    }
}
