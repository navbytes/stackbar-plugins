import StackbarKit
import Foundation

// MARK: - Checks and deployments

/// One check on a pull request's latest commit: a GitHub Actions job or
/// another app's check run, or a commit status.
struct CheckItem: Equatable, Identifiable {
    enum State: Int, Comparable {
        case failed, cancelled, running, queued, passed, neutral, skipped
        static func < (a: State, b: State) -> Bool { a.rawValue < b.rawValue }
    }
    let id: String
    let name: String
    /// The workflow (or app) it belongs to: "CI".
    let group: String?
    let state: State
    let isRequired: Bool
    let url: String?
    let startedAt: Date?
    let completedAt: Date?
    /// The first step that failed: "Run swift test".
    let failedStep: String?
    /// The first errors it reported, "path:line message".
    let annotations: [String]
    /// The Actions workflow run, which Re-run restarts.
    let runID: Int?
    /// A commit status's description.
    let note: String?

    var title: String { group.map { "\($0) / \(name)" } ?? name }
}

/// A deployment of the pull request's latest commit.
struct DeployItem: Equatable, Identifiable {
    let id: String
    let environment: String
    /// SUCCESS, ACTIVE, IN_PROGRESS, QUEUED, PENDING, FAILURE, ERROR, INACTIVE.
    let state: String
    let url: String?
    let logURL: String?
    let createdAt: Date
}

/// What a pull request's checks and deployments look like now.
struct PRDetails: Equatable {
    var checks: [CheckItem]
    var deployments: [DeployItem]
    var fetchedAt: Date

    var failed: [CheckItem] { checks.filter { $0.state == .failed } }
    var isRunning: Bool { checks.contains { $0.state == .running || $0.state == .queued } || deployments.contains { ["IN_PROGRESS", "QUEUED", "PENDING"].contains($0.state) } }

    /// "2 failed · 1 running · 14 passed".
    var summary: String {
        let count = { (state: CheckItem.State) in self.checks.filter { $0.state == state }.count }
        let parts: [(Int, String)] = [(count(.failed), "failed"), (count(.cancelled), "cancelled"), (count(.running), "running"),
                                      (count(.queued), "queued"), (count(.passed), "passed"), (count(.skipped) + count(.neutral), "skipped")]
        let text = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " · ")
        return text.isEmpty ? "No checks" : text
    }
}

/// The reply for several pull requests' checks, one alias (`p0`, `p1`…)
/// each; an alias GitHub couldn't answer comes back null.
struct BatchDetailsReply: Decodable {
    let data: [String: DetailsReply.Repository?]?
}

/// The GraphQL reply for one pull request's checks and deployments.
struct DetailsReply: Decodable {
    struct Problem: Decodable { let message: String }
    struct Payload: Decodable { let repository: Repository? }
    struct Repository: Decodable { let pullRequest: PullRequest? }
    struct PullRequest: Decodable { let commits: Commits }
    struct Commits: Decodable { let nodes: [Node] }
    struct Node: Decodable { let commit: Commit }
    struct Commit: Decodable {
        let oid: String
        let statusCheckRollup: Rollup?
        let deployments: Deployments?
    }
    struct Rollup: Decodable { let contexts: Contexts }
    struct Contexts: Decodable { let nodes: [Context?] }
    struct Context: Decodable {
        let __typename: String
        let isRequired: Bool?
        // CheckRun
        let databaseId: Int?
        let name: String?
        let status: String?
        let conclusion: String?
        let detailsUrl: String?
        let startedAt: Date?
        let completedAt: Date?
        let checkSuite: Suite?
        let steps: Steps?
        let annotations: Annotations?
        // StatusContext
        let context: String?
        let state: String?
        let targetUrl: String?
        let description: String?
        let createdAt: Date?
    }
    struct Suite: Decodable { let workflowRun: Run?; let app: App? }
    struct Run: Decodable { let databaseId: Int?; let workflow: Workflow? }
    struct Workflow: Decodable { let name: String }
    struct App: Decodable { let name: String }
    struct Steps: Decodable { let nodes: [Step?] }
    struct Step: Decodable { let name: String; let conclusion: String? }
    struct Annotations: Decodable { let nodes: [Annotation?] }
    struct Annotation: Decodable { let message: String; let path: String?; let location: Location? }
    struct Location: Decodable { let start: Position }
    struct Position: Decodable { let line: Int }
    struct Deployments: Decodable { let nodes: [Deployment?] }
    struct Deployment: Decodable {
        let id: String
        let environment: String?
        let state: String?
        let createdAt: Date
        let latestStatus: Status?
    }
    struct Status: Decodable { let state: String; let environmentUrl: String?; let logUrl: String? }

    let data: Payload?
    let errors: [Problem]?

    /// The commit's checks and deployments for one pull request; `number`
    /// is `$number` in the one-pull query or a literal in a batch.
    static func selection(number: String) -> String {
        """
        commits(last: 1) { nodes { commit { oid \
        statusCheckRollup { contexts(first: 100) { nodes { __typename \
        ... on CheckRun { databaseId name status conclusion detailsUrl startedAt completedAt isRequired(pullRequestNumber: \(number)) \
        checkSuite { workflowRun { databaseId workflow { name } } app { name } } \
        steps(first: 60) { nodes { name conclusion } } \
        annotations(first: 5) { nodes { message path location { start { line } } } } } \
        ... on StatusContext { context state targetUrl description createdAt isRequired(pullRequestNumber: \(number)) } } } } \
        deployments(first: 5, orderBy: { field: CREATED_AT, direction: DESC }) { nodes { id environment state createdAt latestStatus { state environmentUrl logUrl } } } \
        } } }
        """
    }

    static let query = "query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $number) { \(selection(number: "$number")) } } }"

    /// The checks and deployments, newest deployment per environment.
    func details(at now: Date = Date()) -> PRDetails? {
        data?.repository?.pullRequest.flatMap { Self.details($0, at: now) }
    }

    static func details(_ pull: PullRequest, at now: Date = Date()) -> PRDetails? {
        guard let commit = pull.commits.nodes.last?.commit else { return nil }
        let checks = (commit.statusCheckRollup?.contexts.nodes ?? []).compactMap { $0 }.enumerated().compactMap { index, context -> CheckItem? in
            if context.__typename == "StatusContext" {
                let state: CheckItem.State = switch context.state {
                case "SUCCESS": .passed
                case "FAILURE", "ERROR": .failed
                default: .running
                }
                return CheckItem(id: "status-\(index)-\(context.context ?? "")", name: context.context ?? "Status", group: nil, state: state,
                                 isRequired: context.isRequired ?? false, url: context.targetUrl, startedAt: context.createdAt, completedAt: nil,
                                 failedStep: nil, annotations: [], runID: nil, note: context.description)
            }
            guard context.__typename == "CheckRun", let name = context.name else { return nil }
            let state: CheckItem.State
            if context.status != "COMPLETED" {
                state = context.status == "IN_PROGRESS" ? .running : .queued
            } else {
                state = switch context.conclusion {
                case "SUCCESS": .passed
                case "FAILURE", "TIMED_OUT", "STARTUP_FAILURE", "ACTION_REQUIRED": .failed
                case "CANCELLED": .cancelled
                case "SKIPPED": .skipped
                default: .neutral
                }
            }
            let failedStep = (context.steps?.nodes ?? []).compactMap { $0 }.first { ["FAILURE", "TIMED_OUT", "CANCELLED"].contains($0.conclusion ?? "") }?.name
            let annotations = (context.annotations?.nodes ?? []).compactMap { $0 }.map { note -> String in
                let place = note.path.map { path in note.location.map { "\(path):\($0.start.line)" } ?? path }
                let message = note.message.split(separator: "\n").first.map(String.init) ?? note.message
                return [place, message].compactMap { $0 }.joined(separator: " ")
            }
            let group = context.checkSuite?.workflowRun?.workflow?.name ?? context.checkSuite?.app.map(\.name).flatMap { $0 == "GitHub Actions" ? nil : $0 }
            return CheckItem(id: "run-\(context.databaseId ?? index)", name: name, group: group, state: state, isRequired: context.isRequired ?? false,
                             url: context.detailsUrl, startedAt: context.startedAt, completedAt: context.completedAt, failedStep: failedStep,
                             annotations: annotations, runID: context.checkSuite?.workflowRun?.databaseId, note: nil)
        }
        var seen: Set<String> = []
        let deployments = (commit.deployments?.nodes ?? []).compactMap { $0 }.compactMap { deployment -> DeployItem? in
            let environment = deployment.environment ?? "Deployment"
            guard seen.insert(environment).inserted else { return nil }
            return DeployItem(id: deployment.id, environment: environment, state: deployment.latestStatus?.state ?? deployment.state ?? "PENDING",
                              url: deployment.latestStatus?.environmentUrl.flatMap { $0.isEmpty ? nil : $0 },
                              logURL: deployment.latestStatus?.logUrl.flatMap { $0.isEmpty ? nil : $0 }, createdAt: deployment.createdAt)
        }
        let sorted = checks.sorted { ($0.state.rawValue, $0.isRequired ? 0 : 1, $0.title.lowercased()) < ($1.state.rawValue, $1.isRequired ? 0 : 1, $1.title.lowercased()) }
        return PRDetails(checks: sorted, deployments: deployments, fetchedAt: now)
    }
}

extension PRCockpit {
    /// owner, name and number from a pull request's web URL, on github.com
    /// or an Enterprise server: `…/owner/name/pull/123`.
    static func parts(of url: String) -> (owner: String, name: String, number: Int)? {
        let path = URL(string: url)?.pathComponents.filter { $0 != "/" } ?? []
        guard path.count >= 4, path[path.count - 2] == "pull", let number = Int(path[path.count - 1]) else { return nil }
        return (path[path.count - 4], path[path.count - 3], number)
    }

    func pull(_ url: String) -> PullRequest? {
        (toReview + mine + searchResults + recentlyClosed).first { $0.url == url }
    }

    /// Fetches a pull request's checks and deployments, unless what is
    /// kept is younger than `maxAge` seconds.
    func loadDetails(_ url: String, maxAge: Double = 0) async {
        if let kept = details[url], Date().timeIntervalSince(kept.fetchedAt) < maxAge { return }
        guard let parts = Self.parts(of: url) else { detailErrors[url] = "That isn't a pull request link."; return }
        do {
            guard try await loadEnterpriseServer() else { throw HostError("Enter your GitHub Enterprise server as GITHUB_ENTERPRISE_URL.") }
            guard let token = await accessToken() else { throw HostError(connectMessage) }
            noteCredentials(token)
            struct Body: Encodable {
                struct Variables: Encodable { let owner: String; let name: String; let number: Int }
                let query: String
                let variables: Variables
            }
            let body = try JSONEncoder().encode(Body(query: DetailsReply.query, variables: .init(owner: parts.owner, name: parts.name, number: parts.number)))
            let response = try await Stackbar.http(HTTPRequest(url: graphqlURL, method: "POST", headers: [
                "Authorization": "Bearer \(token)", "Content-Type": "application/json", "Accept": "application/json",
            ], body: body, timeout: Self.refreshTimeout))
            guard (200..<300).contains(response.status) else {
                if response.status == 401 { tokenRefused() }
                throw HostError(response.status == 401 ? self.refusedHelp : "GitHub answered \(response.status)")
            }
            let reply = try Self.restDecoder.decode(DetailsReply.self, from: response.body)
            guard let found = reply.details() else {
                throw HostError(reply.errors?.map(\.message).joined(separator: "; ") ?? "GitHub has no checks for this pull request")
            }
            if details.count > 40, let oldest = details.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key { details[oldest] = nil }
            details[url] = found
            detailErrors[url] = nil
            if let pr = pull(url) { checksStamp[url] = Self.stamp(pr) }
        } catch {
            detailErrors[url] = "\(error)"
        }
    }

    /// When a pull request's checks were last seen to change: GitHub moves
    /// `updatedAt` on a push and the rollup state when a check finishes.
    static func stamp(_ pr: PullRequest) -> String {
        "\(pr.updatedAt.timeIntervalSince1970)|\(pr.checks ?? "")"
    }

    /// The listed pull requests whose checks aren't kept or changed since,
    /// at most ten, fetched together so the palette can preview them.
    func prefetchChecks() async {
        var seen: Set<String> = []
        let stale = (shownReview + shownMine).prefix(20).filter { pr in
            guard seen.insert(pr.url).inserted else { return false }
            return details[pr.url] == nil || checksStamp[pr.url] != Self.stamp(pr)
        }
        guard !stale.isEmpty else { return }
        await loadDetails(Array(stale.prefix(10)))
    }

    /// Several pull requests' checks and deployments in one GraphQL request,
    /// one alias each. It runs in the background, so a failure is left for
    /// the panel and the checks view, which ask again and say why.
    func loadDetails(_ pulls: [PullRequest]) async {
        let named = { (text: String) in !text.isEmpty && text.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) } }
        let targets = pulls.compactMap { pr in Self.parts(of: pr.url).map { (pr: pr, parts: $0) } }.filter { named($0.parts.owner) && named($0.parts.name) }
        guard !targets.isEmpty else { return }
        do {
            guard try await loadEnterpriseServer(), let token = await accessToken() else { return }
            let fields = targets.enumerated().map { index, target in
                "p\(index): repository(owner: \"\(target.parts.owner)\", name: \"\(target.parts.name)\") { pullRequest(number: \(target.parts.number)) { \(DetailsReply.selection(number: "\(target.parts.number)")) } }"
            }
            let body = try JSONEncoder().encode(["query": "query { \(fields.joined(separator: " ")) }"])
            let response = try await Stackbar.http(HTTPRequest(url: graphqlURL, method: "POST", headers: [
                "Authorization": "Bearer \(token)", "Content-Type": "application/json", "Accept": "application/json",
            ], body: body, timeout: Self.refreshTimeout))
            guard (200..<300).contains(response.status) else { return }
            let reply = try Self.restDecoder.decode(BatchDetailsReply.self, from: response.body)
            let now = Date()
            for (index, target) in targets.enumerated() {
                guard let pull = reply.data?["p\(index)"]??.pullRequest, let found = DetailsReply.details(pull, at: now) else { continue }
                details[target.pr.url] = found
                detailErrors[target.pr.url] = nil
                checksStamp[target.pr.url] = Self.stamp(target.pr)
            }
            while details.count > 40, let oldest = details.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
                details[oldest] = nil
                checksStamp[oldest] = nil
            }
        } catch {}
    }

    func toggleChecks(_ pr: PullRequest) async {
        if expanded == pr.url {
            expanded = nil
            return
        }
        expanded = pr.url
        expandedAt = Date()
        markSeen(pr)
        await loadDetails(pr.url, maxAge: 15)
    }

    /// While the open pull request's checks run, fetches them again: every
    /// 20 seconds, for 10 minutes after it was opened.
    func followOpenChecks() async {
        guard let url = expanded, let expandedAt, Date().timeIntervalSince(expandedAt) < 600 else { return }
        let rollupMoved = pull(url).map { pr in
            guard let kept = details[url] else { return true }
            return (pr.checks == "PENDING" || pr.checks == "EXPECTED") != kept.isRunning
        } ?? false
        guard details[url]?.isRunning == true || rollupMoved else { return }
        await loadDetails(url, maxAge: 15)
    }

    /// Re-runs a workflow run's failed jobs (or all of them). The actions
    /// carry confirm, so Stackbar holds the first press.
    func rerun(_ url: String, runID: Int, failedOnly: Bool) async {
        guard let parts = Self.parts(of: url) else { return }
        do {
            _ = try await rest("/repos/\(parts.owner)/\(parts.name)/actions/runs/\(runID)/\(failedOnly ? "rerun-failed-jobs" : "rerun")", method: "POST", body: Data("{}".utf8), timeout: Self.refreshTimeout)
            Stackbar.hud(failedOnly ? "Re-running the failed jobs" : "Re-running every job")
            expanded = url
            expandedAt = Date()
            try? await Task.sleep(for: .seconds(2))
            await loadDetails(url)
        } catch {
            let text = "\(error)"
            Stackbar.hud(text.contains("403") || text.contains("404") ? "Re-running needs Actions write: gh auth refresh -s workflow, or Actions write on the pasted token" : text, isError: true)
        }
    }

    /// The failures in words, to paste into a chat or an issue.
    /// The palette's preview of a pull request's checks: problems first, in
    /// color, then deployments. Kept to a few dozen nodes, since every row
    /// carries its preview in each render; older hosts show `checksText`.
    @ViewBuilder
    func checksPreview(_ pr: PullRequest, _ found: PRDetails) -> ViewContent {
        let sorted = found.checks.sorted { $0.state < $1.state }
        let shown = sorted.prefix(Self.previewChecks)
        let failing = !found.failed.isEmpty
        PreviewDetail(pr.title, subtitle: "\(pr.id) · \(pr.repo)", symbol: "checkmark.seal", theme: failing ? .critical : found.isRunning ? .warning : .success) {
            Metadata("Checks", pill: found.summary, theme: failing ? .critical : found.isRunning ? .warning : .success)
            ForEach(Array(shown)) { check in
                let (word, role) = Self.word(check.state)
                HStack(spacing: Space.s) {
                    Image(systemName: Self.symbol(check.state)).foreground(Self.theme(role).textPaint)
                    Text(check.title)
                    Spacer(minLength: Space.s)
                    Text(word).role(role).typography(.caption)
                }
            }
            if sorted.count > shown.count {
                Text("\(sorted.count - shown.count) more").role(.secondary).typography(.caption)
            }
            ForEach(Array(found.deployments.prefix(3))) { deployment in
                Metadata(deployment.environment, Self.deployWord(deployment.state), role: Self.deployRole(deployment.state))
            }
        }
    }

    /// How many checks a preview lists, so it stays well under the host's node budget.
    static let previewChecks = 8

    static func theme(_ role: Role) -> Theme {
        switch role {
        case .critical: return .critical
        case .warning: return .warning
        case .success: return .success
        case .primary, .secondary, .accent: return .neutral
        }
    }

    static func deployRole(_ state: String) -> Role {
        switch state {
        case "SUCCESS", "ACTIVE": return .success
        case "FAILURE", "ERROR": return .critical
        case "IN_PROGRESS", "QUEUED", "PENDING": return .warning
        default: return .secondary
        }
    }

    func checksText(_ pr: PullRequest?, _ found: PRDetails) -> String {
        var lines: [String] = []
        if let pr { lines.append("\(pr.title) (\(pr.id)): \(found.summary)") } else { lines.append(found.summary) }
        for check in found.checks where check.state == .failed || check.state == .cancelled {
            lines.append("✕ \(check.title)\(check.failedStep.map { ": \($0)" } ?? "")\(check.url.map { " \($0)" } ?? "")")
            lines += check.annotations.map { "    \($0)" }
            if let note = check.note { lines.append("    \(note)") }
        }
        for deployment in found.deployments {
            lines.append("\(deployment.environment): \(Self.deployWord(deployment.state))\(deployment.url.map { " \($0)" } ?? "")")
        }
        return lines.joined(separator: "\n")
    }

    static func symbol(_ state: CheckItem.State) -> String {
        switch state {
        case .failed: return "xmark.octagon.fill"
        case .cancelled: return "slash.circle"
        case .running: return "arrow.triangle.2.circlepath"
        case .queued: return "clock"
        case .passed: return "checkmark.circle.fill"
        case .neutral, .skipped: return "minus.circle"
        }
    }

    static func word(_ state: CheckItem.State) -> (String, Role) {
        switch state {
        case .failed: return ("Failed", .critical)
        case .cancelled: return ("Cancelled", .secondary)
        case .running: return ("Running", .warning)
        case .queued: return ("Queued", .secondary)
        case .passed: return ("Passed", .success)
        case .neutral: return ("Neutral", .secondary)
        case .skipped: return ("Skipped", .secondary)
        }
    }

    static func deployWord(_ state: String) -> String {
        switch state {
        case "SUCCESS", "ACTIVE": return "deployed"
        case "IN_PROGRESS": return "deploying"
        case "QUEUED", "PENDING", "WAITING": return "waiting"
        case "FAILURE", "ERROR": return "failed"
        case "INACTIVE", "DESTROYED": return "replaced"
        default: return state.lowercased()
        }
    }

    /// "3m 12s", or how long it has been running.
    static func duration(_ check: CheckItem, now: Date = Date()) -> String? {
        guard let start = check.startedAt else { return nil }
        let seconds = Int((check.completedAt ?? now).timeIntervalSince(start))
        guard seconds >= 0 else { return nil }
        let text = seconds < 60 ? "\(seconds)s" : seconds < 3600 ? "\(seconds / 60)m \(seconds % 60)s" : "\(seconds / 3600)h \(seconds / 60 % 60)m"
        return check.completedAt == nil ? "running \(text)" : text
    }

    func checkRow(_ check: CheckItem, in url: String) -> Row {
        let detail = [check.failedStep, check.annotations.first, check.note, Self.duration(check)].compactMap { $0 }.joined(separator: " · ")
        var row = Row(check.title, subtitle: detail.isEmpty ? nil : detail, symbol: Self.symbol(check.state), key: "check-\(url)-\(check.id)")
        let word = Self.word(check.state)
        row = row.badge(word.0, role: word.1)
        if check.isRequired { row = row.badge("Required", role: check.state == .failed ? .critical : .secondary) }
        if let link = check.url { row = row.action("Open log") { Stackbar.open(link) } }
        if let runID = check.runID, check.state == .failed || check.state == .cancelled {
            row = row.action("Re-run failed jobs", confirm: "re-run the failed jobs of \(check.title)") { await self.rerun(url, runID: runID, failedOnly: true) }
        }
        if let runID = check.runID, check.state == .failed || check.state == .cancelled {
            row = row.action("Re-run all jobs", confirm: "re-run every job of \(check.title)") { await self.rerun(url, runID: runID, failedOnly: false) }
        }
        if !check.annotations.isEmpty {
            row = row.preview(text: check.annotations.joined(separator: "\n"), caption: check.failedStep)
                .action("Copy errors") { Stackbar.copy(check.annotations.joined(separator: "\n")) }
        }
        return row.hiddenFromPalette()
    }

    func deployRow(_ deployment: DeployItem, in url: String) -> Row {
        let failed = ["FAILURE", "ERROR"].contains(deployment.state)
        let done = ["SUCCESS", "ACTIVE"].contains(deployment.state)
        var row = Row(deployment.environment, subtitle: [deployment.url, Self.ago(deployment.createdAt) + " ago"].compactMap { $0 }.joined(separator: " · "),
                      symbol: "shippingbox", key: "deploy-\(url)-\(deployment.id)")
            .badge(Self.deployWord(deployment.state).capitalized, role: failed ? .critical : done ? .success : .warning)
        if let site = deployment.url { row = row.action("Open \(deployment.environment)") { Stackbar.open(site) }.action("Copy link") { Stackbar.copy(site) } }
        if let log = deployment.logURL { row = row.action("Open deployment log") { Stackbar.open(log) } }
        return row.hiddenFromPalette()
    }

    func summaryRow(_ found: PRDetails, url: String) -> Row {
        let failedRuns = Array(Set(found.checks.filter { $0.state == .failed }.compactMap(\.runID))).sorted()
        var summary = Row(found.summary, subtitle: found.deployments.isEmpty ? "Checks" : "Checks and deployments", symbol: found.failed.isEmpty ? (found.isRunning ? "hourglass" : "checkmark.seal") : "exclamationmark.triangle.fill", key: "checks-\(url)")
            .action("Open checks page") { Stackbar.open(url + "/checks") }
        if failedRuns.count == 1, let run = failedRuns.first {
            summary = summary.action("Re-run failed jobs", confirm: "re-run the failed jobs") { await self.rerun(url, runID: run, failedOnly: true) }
        }
        summary = summary.action("Copy summary") { Stackbar.copy(self.checksText(self.pull(url), found)) }
            .action("Refresh checks") { await self.loadDetails(url) }
            .action("Hide checks") { self.expanded = nil }
        return summary.hiddenFromPalette()
    }

    /// The rows under an open pull request: a summary with the actions for
    /// all of them, then failures first, then deployments. Passing checks
    /// fold into one row when there are many.
    @ViewBuilder func checkRows(_ url: String) -> ViewContent {
        if let found = details[url] {
            summaryRow(found, url: url)
            if let problem = detailErrors[url] { Row("Couldn't refresh the checks", subtitle: problem, symbol: "exclamationmark.triangle", key: "checks-error-\(url)").hiddenFromPalette() }
            let passed = found.checks.filter { $0.state >= .passed }
            let rest = found.checks.filter { $0.state < .passed }
            ForEach(rest) { check in checkRow(check, in: url) }
            if passed.count > 4 && !showAllPassed.contains(url) {
                Row("\(passed.count) passed or skipped", symbol: "checkmark.circle", key: "passed-\(url)")
                    .action("Show them") { self.showAllPassed.insert(url) }
                    .hiddenFromPalette()
            } else {
                ForEach(passed) { check in checkRow(check, in: url) }
            }
            ForEach(found.deployments) { deployment in deployRow(deployment, in: url) }
        } else if let problem = detailErrors[url] {
            Row("Couldn't load the checks", subtitle: problem, symbol: "exclamationmark.triangle", key: "checks-error-\(url)")
                .action("Try again") { await self.loadDetails(url) }
                .hiddenFromPalette()
        } else {
            Row("Loading checks…", symbol: "hourglass", key: "checks-loading-\(url)").hiddenFromPalette()
        }
    }

    /// A pull request's row, with its checks under it while it is open.
    @ViewBuilder func rowWithChecks(_ pr: PullRequest, showAuthor: Bool, place: String = "") -> ViewContent {
        row(pr, showAuthor: showAuthor, place: place)
        if expanded == pr.url { checkRows(pr.url) }
    }

    /// The palette's view of one pull request's checks and deployments.
    @ViewBuilder func checksView(_ url: String) -> ViewContent {
        if details[url] == nil, let problem = detailErrors[url] {
            ContentUnavailableView("Can't load the checks", symbol: "exclamationmark.triangle", message: problem)
        } else if let found = details[url] {
            List(searchable: true) {
                Section(pull(url).map { "\($0.title) · \($0.id)" } ?? (Self.parts(of: url).map { "\($0.owner)/\($0.name)#\($0.number)" } ?? "Checks")) {
                    checkRows(url)
                }
                if found.checks.isEmpty && found.deployments.isEmpty {
                    Row("This pull request has no checks", symbol: "checkmark.circle", key: "no-checks").action("Open in browser") { Stackbar.open(url) }
                }
            }
        } else {
            ContentUnavailableView("Loading checks…", symbol: "hourglass")
        }
    }
}
