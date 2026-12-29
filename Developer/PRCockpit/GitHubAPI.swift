import StackbarKit
import Foundation

extension PRCockpit {
    // MARK: Sign-in: a pasted GITHUB_TOKEN, or the gh command-line tool when chosen

    /// What a 401 says: the token in use is no longer accepted.
    var refusedHelp: String {
        useGh ? "GitHub rejected gh's token (401); run gh auth login in Terminal, then refresh"
            : "GitHub rejected the token (401); paste a fresh GITHUB_TOKEN, then refresh"
    }

    /// What the panel says when the chosen sign-in has no token.
    var connectMessage: String {
        if useGh {
            let why = tokenProblem.map { "Can't use gh: \($0). " } ?? ""
            return why + "Run gh auth login in Terminal, then Try Again, or paste a GITHUB_TOKEN instead by turning off Sign in with gh on the Settings page."
        }
        return "Paste a GITHUB_TOKEN: a classic token with the repo and read:org scopes, or a fine-grained one made for the organization whose pull requests you want (it sees one owner only). Already signed in to the gh command-line tool (gh auth login)? Turn on Sign in with gh on the Settings page instead."
    }

    /// The token to call GitHub with, from the chosen sign-in only: the
    /// `GITHUB_TOKEN` secret, read fresh so a token pasted over an old one
    /// takes effect at once, or, with Sign in with gh on, the signed-in gh
    /// command-line tool (the host runs `gh auth token`, which prints it
    /// without asking anything; for an Enterprise server, the token for
    /// that server's host). Nil when the chosen source has none;
    /// `tokenProblem` says why gh can't serve.
    func accessToken() async -> String? {
        guard useGh else {
            tokenProblem = nil
            let stored = (try? await Stackbar.secret("GITHUB_TOKEN")) ?? nil
            tokenMissing = stored?.isEmpty ?? true
            return tokenMissing ? nil : stored
        }
        // The answer is kept five minutes, a failure too, so a refresh with
        // its parallel requests, and a search's typing, run gh once per
        // stretch of requests instead of once per request.
        let host = enterprise ? URL(string: enterpriseServer ?? "")?.host ?? "" : "github.com"
        if let kept = ghAnswer, kept.host == host, Date().timeIntervalSince(kept.at) < Self.tokenTTL {
            tokenProblem = kept.problem
        } else {
            do {
                let result = try await Stackbar.run("gh", ["auth", "token", "--hostname", host], timeout: .seconds(10))
                let token = result.status == 0 && !result.truncated ? result.text.trimmingCharacters(in: .whitespacesAndNewlines) : ""
                ghAnswer = token.isEmpty ? (nil, "gh isn't signed in", host, Date()) : (token, nil, host, Date())
            } catch {
                ghAnswer = (nil, "gh isn't installed or can't be run", host, Date())
            }
            tokenProblem = ghAnswer?.problem
        }
        tokenMissing = ghAnswer?.token == nil
        return ghAnswer?.token
    }

    /// Forgets gh's answer after GitHub refuses its token (401): the user
    /// may have signed in again since, so the next request asks gh again.
    func tokenRefused() { ghAnswer = nil }

    /// Seconds a refresh request may take before it counts as failed.
    static let refreshTimeout = 20.0

    /// After this long a fetch counts as slow, and the panel says so.
    static let slowAfter: Duration = .seconds(6)
    static let clickWait: Duration = .milliseconds(1500)

    func refresh() async throws {
        try await refresh(retryGh: false)
    }

    /// Starts a refresh, and waits for it in full only when `wait` (Try
    /// Again, the Refresh command, agent tools: someone wants the answer).
    /// `retryGh` forgets gh's answer first, so an explicit refresh picks up
    /// a fresh sign-in instead of the five-minute memory of a failure.
    func refresh(retryGh: Bool, wait: Bool = false) async throws {
        if retryGh { ghAnswer = nil }
        // The 20-second timer follows open checks; the lists every two minutes.
        let interval = Stackbar.refreshReason == .interval
        let listsDue = !(interval && listsFetched.map { Date().timeIntervalSince($0) < 115 } == true)
        if fetching != nil {
            if listsDue && !interval {
                refetchQueued = true
                refetchRetriesGh = refetchRetriesGh || retryGh
            }
        } else {
            startFetch(lists: listsDue, retryGh: retryGh)
        }
        await waitForFetch(full: wait)
    }

    /// Runs one fetch in the background, then any asked for meanwhile. What
    /// it finds is drawn as each part lands (`Stackbar.redraw()`), not left
    /// for the next timer; a fetch that runs long redraws once to say so.
    func startFetch(lists: Bool, retryGh: Bool) {
        if lists {
            fetchStarted = Date()
            Task {
                try? await Task.sleep(for: Self.slowAfter)
                if self.fetchStarted != nil { Stackbar.redraw() }
            }
        }
        fetching = Task {
            if lists { await self.fetchAll(retryGh: retryGh) } else { await self.followOpenChecks() }
            self.fetchStarted = nil
            self.waitingOn = []
            self.fetching = nil
            Stackbar.redraw()
            if self.refetchQueued {
                let retry = self.refetchRetriesGh
                self.refetchQueued = false
                self.refetchRetriesGh = false
                if retry { self.ghAnswer = nil }
                if self.refetchQuiet {
                    self.refetchQuiet = false
                    self.everRequested = []
                    self.updatedAt = nil
                }
                self.startFetch(lists: true, retryGh: retry)
            }
        }
    }

    /// Waits for the background fetch: until it and any queued after it
    /// end when `full`, otherwise until it ends or `clickWait` passes.
    func waitForFetch(full: Bool) async {
        if full {
            while let task = fetching { await task.value }
            return
        }
        guard let task = fetching else { return }
        let gate = WaitGate()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            gate.continuation = done
            Task { await task.value; gate.open() }
            Task { try? await Task.sleep(for: Self.clickWait); gate.open() }
        }
    }

    /// Resumes a wait once, whichever of its two tasks gets there first.
    @MainActor final class WaitGate {
        var continuation: CheckedContinuation<Void, Never>?
        func open() {
            continuation?.resume()
            continuation = nil
        }
    }

    /// Runs one part of a fetch, then draws what it brought.
    func part(_ name: String, _ body: () async -> Void) async {
        await body()
        waitingOn.removeAll { $0 == name }
        Stackbar.redraw()
    }

    /// What the header says about fetching: refreshing, with what is still
    /// on its way once it runs slow, or when the lists were last fetched.
    var fetchStatus: String {
        if let fetchStarted {
            let seconds = Int(Date().timeIntervalSince(fetchStarted))
            if seconds >= 6, !waitingOn.isEmpty {
                return "Still waiting on GitHub for \(Self.listed(waitingOn))…"
            }
            return "Refreshing…"
        }
        return updatedAt.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" } ?? "Not loaded yet"
    }

    /// A failed request in words that say what happened and what comes
    /// next, instead of the network library's.
    nonisolated static func explained(_ error: Error, what: String) -> String {
        let text = "\(error)"
        if text.localizedCaseInsensitiveContains("timed out") {
            return "GitHub didn't send \(what) within 20 seconds. What was loaded before stays; PR Cockpit tries again in two minutes, or press Refresh."
        }
        if text.localizedCaseInsensitiveContains("offline") || text.localizedCaseInsensitiveContains("not connected") || text.localizedCaseInsensitiveContains("network connection was lost") {
            return "Can't reach GitHub: the Mac looks offline. PR Cockpit tries again once it's back."
        }
        return text
    }

    /// "pull requests, issues and inbox".
    nonisolated static func listed(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    /// Fetches the lists, issues, the inbox and the coverage check side by
    /// side, then the checks shown or previewed.
    func fetchAll(retryGh: Bool) async {
        listsFetched = Date()
        defer { loaded = true }
        let serverKnown: Bool
        do { serverKnown = try await loadEnterpriseServer() } catch {
            lastError = "\(error)"
            return
        }
        guard serverKnown else {
            lastError = "Enter your GitHub Enterprise server (https://github.example.com) as GITHUB_ENTERPRISE_URL."
            return
        }
        guard let token = await accessToken() else {
            lastError = connectMessage
            return
        }
        noteCredentials(token)
        // The three requests run side by side: a refresh takes as long as the
        // slowest one, not all three, and a tab click waits for less.
        waitingOn = ["pull requests", "issues"] + (showInbox ? ["inbox"] : [])
        async let pullRequests: Void = part("pull requests") { await self.loadPullRequests(token: token) }
        async let notifications: Void = showInbox ? part("inbox") { await self.refreshInbox(token: token) } : ()
        async let assigned: Void = part("issues") { await self.loadIssues() }
        async let covered: Void = enterprise ? () : checkCoverage(token: token, force: retryGh)
        _ = await (pullRequests, notifications, assigned, covered)
        await followOpenChecks()
        if previewChecks { await prefetchChecks() }
    }

    /// Both lists and what closed lately, in one GraphQL request.
    func loadPullRequests(token: String) async {
        let requested = includeTeams ? "review-requested:@me" : "user-review-requested:@me"
        let draft = includeDrafts ? "" : " draft:false"
        let recent = recentCutoff.map { " updated:>=\(Self.day($0))" } ?? ""
        let since = Self.day(Date().addingTimeInterval(-2 * 86400))
        let query = """
        query { \
        review: search(query: "is:pr is:open archived:false \(requested)\(draft)\(recent) sort:updated-desc", type: ISSUE, first: 40) { issueCount nodes { ...pr } } \
        mine: search(query: "is:pr is:open archived:false author:@me\(recent) sort:updated-desc", type: ISSUE, first: 40) { issueCount nodes { ...pr } } \
        closed: search(query: "is:pr is:closed archived:false author:@me closed:>=\(since)", type: ISSUE, first: 20) { nodes { ...pr } } \
        } \(Self.fragment)
        """
        // The watched repositories are read beside the searches, so the
        // refresh takes no longer.
        async let watched = loadWatched(token: token)
        do {
            let body = try JSONEncoder().encode(["query": query])
            let response = try await Stackbar.http(HTTPRequest(url: graphqlURL, method: "POST", headers: [
                "Authorization": "Bearer \(token)", "Content-Type": "application/json", "Accept": "application/json",
            ], body: body, timeout: Self.refreshTimeout))
            guard (200..<300).contains(response.status) else {
                let text = String(decoding: response.body.prefix(200), as: UTF8.self)
                if response.status == 401 { tokenRefused() }
                throw HostError(response.status == 401 ? self.refusedHelp
                    : response.status == 403 ? Self.refusal(403, message: text) : "GitHub answered \(response.status): \(text)")
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let reply = try decoder.decode(Reply.self, from: response.body)
            let errors = reply.errors?.map(\.message).joined(separator: "; ")
            guard let data = reply.data else { throw HostError(errors.map { Self.refusal(200, message: $0) } ?? "GitHub sent no data") }
            let direct = await watched
            let review = Self.merged(data.review.nodes, direct.review)
            let mine = Self.merged(data.mine.nodes, direct.mine)
            update(review: review, mine: mine, closed: data.closed?.nodes ?? [])
            // What search matched; its "40 of N" note is about search's cap.
            reviewTotal = data.review.issueCount ?? 0
            mineTotal = data.mine.issueCount ?? 0
            lastError = nil
        } catch {
            _ = await watched
            lastError = Self.explained(error, what: "your pull requests")
        }
    }

    /// A date as GitHub's search wants it: 2026-11-03.
    static func day(_ date: Date) -> String {
        ISO8601DateFormatter.string(from: date, timeZone: .gmt, formatOptions: [.withFullDate])
    }

    // MARK: Repositories checked directly, and why pull requests go missing


    struct CoverageNote: Equatable {
        let message: String
        var url: String? = nil
    }

    /// What kind of token this is, from its prefix: fine-grained tokens see
    /// one owner's repositories only.
    nonisolated static func tokenKind(_ token: String) -> String {
        if token.hasPrefix("github_pat_") { return "fine-grained" }
        if token.hasPrefix("ghp_") { return "classic" }
        if token.hasPrefix("gho_") { return "oauth" }
        if token.hasPrefix("ghu_") { return "app" }
        return "unknown"
    }

    /// A header by name, whatever case the server sent it in.
    nonisolated static func header(_ name: String, in headers: [String: String]) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// The organization ids in `X-GitHub-SSO: partial-results; organizations=1,2`:
    /// the organizations whose results GitHub left out because the token isn't
    /// authorized for their single sign-on.
    nonisolated static func ssoHiddenOrganizations(_ header: String?) -> [Int] {
        guard let header, header.contains("partial-results"),
              let list = header.components(separatedBy: "organizations=").dropFirst().first else { return [] }
        return list.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " }).compactMap { Int($0) }
    }

    /// `owner/name` from what was typed: a name, a URL or `owner/name#12`.
    nonisolated static func repoName(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        var parts = text.split(separator: "/").map(String.init)
        if parts.count > 2, parts[0].contains(".") { parts.removeFirst() }
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        var name = parts[1]
        if let hash = name.firstIndex(of: "#") { name = String(name[..<hash]) }
        if name.hasSuffix(".git") { name.removeLast(4) }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard !owner.isEmpty, !name.isEmpty,
              owner.unicodeScalars.allSatisfy(allowed.contains), name.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return owner + "/" + name
    }

    /// Why GitHub wouldn't show a repository, in words that say what to do.
    nonisolated static func watchedProblem(_ message: String, org: String, gh: Bool) -> String {
        if message.localizedCaseInsensitiveContains("SAML") {
            return gh ? "\(org) uses single sign-on and gh's sign-in isn't authorized for it: open github.com/orgs/\(org)/sso, then run gh auth login again and authorize \(org)."
                : "\(org) uses single sign-on and this token isn't authorized for it: on github.com, Settings › Developer settings › Tokens, Configure SSO next to the token."
        }
        if message.localizedCaseInsensitiveContains("OAuth App access restrictions") {
            return gh ? "\(org) hasn't approved the GitHub CLI app that gh signs in with. Request approval on github.com (Settings › Applications › GitHub CLI), or paste a classic token as GITHUB_TOKEN instead."
                : "\(org) hasn't approved the app this token belongs to. Ask an owner of \(org) to approve it, or use a classic token."
        }
        if message.localizedCaseInsensitiveContains("Could not resolve") {
            return "Not found, or this sign-in can't see it. A fine-grained token sees one owner's repositories: make it with \(org) as the resource owner, or use a classic token or Sign in with gh."
        }
        return message
    }

    /// One reviewer asked for on a pull request: a person or a team.
    struct Reviewer: Decodable, Equatable {
        let login: String?
        /// `org/slug` for a team.
        let combinedSlug: String?
    }

    /// An open pull request in a watched repository, with who was asked to review it.
    struct WatchedPull: Decodable {
        let pr: PullRequest
        let reviewers: [Reviewer]

        private enum Keys: String, CodingKey { case reviewRequests }
        private struct Requests: Decodable {
            struct Node: Decodable { let requestedReviewer: Reviewer? }
            let nodes: [Node?]
        }

        init(from decoder: Decoder) throws {
            pr = try PullRequest(from: decoder)
            let keys = try decoder.container(keyedBy: Keys.self)
            reviewers = (try keys.decodeIfPresent(Requests.self, forKey: .reviewRequests))?.nodes.compactMap { $0?.requestedReviewer } ?? []
        }
    }

    /// Which list a watched repository's pull request belongs on: yours,
    /// waiting on your review (asked of you, or of one of your teams when
    /// team requests are included), or neither.
    nonisolated static func place(_ pull: WatchedPull, viewer: String, teams: Set<String>, includeTeams: Bool) -> Tab? {
        if pull.pr.author?.login.lowercased() == viewer.lowercased() { return .mine }
        for reviewer in pull.reviewers {
            if let login = reviewer.login, login.lowercased() == viewer.lowercased() { return .review }
            if includeTeams, let team = reviewer.combinedSlug, teams.contains(team.lowercased()) { return .review }
        }
        return nil
    }

    struct WatchedReply: Decodable {
        struct Viewer: Decodable { let login: String }
        struct Repository: Decodable {
            struct Pulls: Decodable { let nodes: [WatchedPull] }
            let pullRequests: Pulls
        }
        struct Problem: Decodable {
            let message: String
            /// The alias the problem is about, `r0` for the first repository.
            let alias: String?
            private enum Keys: String, CodingKey { case message, path }
            init(from decoder: Decoder) throws {
                let keys = try decoder.container(keyedBy: Keys.self)
                message = try keys.decode(String.self, forKey: .message)
                var path = try? keys.nestedUnkeyedContainer(forKey: .path)
                alias = try? path?.decode(String.self)
            }
        }
        private struct AnyKey: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        let viewer: String?
        let repositories: [String: Repository]
        let errors: [Problem]

        private enum Keys: String, CodingKey { case data, errors }
        init(from decoder: Decoder) throws {
            let keys = try decoder.container(keyedBy: Keys.self)
            errors = try keys.decodeIfPresent([Problem].self, forKey: .errors) ?? []
            var found: [String: Repository] = [:]
            var login: String?
            if let data = try? keys.nestedContainer(keyedBy: AnyKey.self, forKey: .data) {
                for key in data.allKeys {
                    if key.stringValue == "viewer" {
                        login = try? data.decode(Viewer.self, forKey: key).login
                    } else if let repository = try? data.decodeIfPresent(Repository.self, forKey: key) {
                        found[key.stringValue] = repository
                    }
                }
            }
            viewer = login
            repositories = found
        }
    }

    /// The query for the watched repositories: `r0`, `r1`… one per repository.
    nonisolated static func watchedQuery(_ names: [String]) -> String {
        func literal(_ text: String) -> String {
            (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        }
        let fields = names.enumerated().compactMap { index, name -> String? in
            let parts = name.split(separator: "/")
            guard parts.count == 2 else { return nil }
            return "r\(index): repository(owner: \(literal(String(parts[0]))), name: \(literal(String(parts[1])))) { pullRequests(states: OPEN, first: 50, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { ...pr reviewRequests(first: 20) { nodes { requestedReviewer { ... on User { login } ... on Team { combinedSlug } } } } } } }"
        }
        return "query { viewer { login } " + fields.joined(separator: " ") + " } " + fragment
    }

    /// Your teams, as `org/slug`, read once an hour, only while a watched
    /// repository needs them. Needs the read:org scope; without it, review
    /// requests to your teams there don't show, and the coverage check says so.
    func loadTeams() async -> Set<String> {
        if let myTeams, Date().timeIntervalSince(myTeams.at) < 3600 { return myTeams.slugs }
        struct Team: Decodable {
            struct Org: Decodable { let login: String }
            let slug: String
            let organization: Org
        }
        var slugs: Set<String> = []
        do {
            for page in 1...3 {
                let teams = try Self.restDecoder.decode([Team].self, from: try await rest("/user/teams?per_page=100&page=\(page)", timeout: Self.refreshTimeout))
                slugs.formUnion(teams.map { "\($0.organization.login)/\($0.slug)".lowercased() })
                if teams.count < 100 { break }
            }
        } catch {
            // Kept empty for the hour: direct requests still show.
        }
        myTeams = (slugs, Date())
        return slugs
    }

    /// The open pull requests of the watched repositories that are yours or
    /// wait on your review, read by name instead of searched for. Each
    /// repository GitHub won't show gets the reason in `watchedErrors`.
    func loadWatched(token: String) async -> (review: [PullRequest], mine: [PullRequest]) {
        let names = watchedRepos
        guard !names.isEmpty else {
            watchedErrors = [:]; watchedCounts = [:]
            return ([], [])
        }
        let teams = includeTeams ? await loadTeams() : []
        do {
            let response = try await Stackbar.http(HTTPRequest(url: graphqlURL, method: "POST", headers: [
                "Authorization": "Bearer \(token)", "Content-Type": "application/json", "Accept": "application/json",
            ], body: try JSONEncoder().encode(["query": Self.watchedQuery(names)]), timeout: Self.refreshTimeout))
            guard (200..<300).contains(response.status) else {
                let text = String(decoding: response.body.prefix(300), as: UTF8.self)
                if response.status == 401 { tokenRefused() }
                let problem = response.status == 401 ? refusedHelp : "GitHub answered \(response.status): \(text)"
                watchedErrors = Dictionary(names.map { ($0, problem) }, uniquingKeysWith: { first, _ in first })
                return ([], [])
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let reply = try decoder.decode(WatchedReply.self, from: response.body)
            var review: [PullRequest] = []
            var mine: [PullRequest] = []
            var errors: [String: String] = [:]
            var counts: [String: Int] = [:]
            for (index, name) in names.enumerated() {
                let alias = "r\(index)"
                guard let repository = reply.repositories[alias] else {
                    let message = reply.errors.first { $0.alias == alias }?.message ?? reply.errors.first?.message ?? "GitHub sent nothing for it"
                    errors[name] = Self.watchedProblem(message, org: String(name.split(separator: "/").first ?? ""), gh: useGh)
                    continue
                }
                counts[name] = repository.pullRequests.nodes.count
                guard let viewer = reply.viewer else { continue }
                for pull in repository.pullRequests.nodes {
                    switch Self.place(pull, viewer: viewer, teams: teams, includeTeams: includeTeams) {
                    case .mine?:
                        if isRecent(pull.pr.updatedAt) { mine.append(pull.pr) }
                    case .review?:
                        if isRecent(pull.pr.updatedAt), includeDrafts || !pull.pr.isDraft { review.append(pull.pr) }
                    default: break
                    }
                }
            }
            watchedErrors = errors
            watchedCounts = counts
            return (review, mine)
        } catch {
            watchedErrors = Dictionary(names.map { ($0, "\(error)") }, uniquingKeysWith: { first, _ in first })
            return ([], [])
        }
    }

    /// Search's pull requests, then the watched repositories' ones search
    /// didn't list.
    nonisolated static func merged(_ searched: [PullRequest], _ direct: [PullRequest]) -> [PullRequest] {
        var seen = Set(searched.map(\.url))
        return searched + direct.filter { seen.insert($0.url).inserted }
    }

    /// Asks GitHub's REST search the review question once, for what its
    /// headers say about what search leaves out: organizations whose single
    /// sign-on the token isn't authorized for, and, for a classic or gh
    /// token, a missing read:org scope (team review requests need it). Runs
    /// every half hour, or sooner when asked.
    func checkCoverage(token: String, force: Bool) async {
        if !force, let coverageChecked, Date().timeIntervalSince(coverageChecked) < 1800 { return }
        coverageChecked = Date()
        signInKind = Self.tokenKind(token)
        var notes: [CoverageNote] = []
        do {
            let response = try await Stackbar.http(HTTPRequest(url: apiBase + "/search/issues?q=is%3Apr+is%3Aopen+review-requested%3A%40me&per_page=1", headers: [
                "Authorization": "Bearer \(token)", "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28",
            ], timeout: Self.refreshTimeout))
            for id in Self.ssoHiddenOrganizations(Self.header("X-GitHub-SSO", in: response.headers)) {
                let org = await organizationName(id)
                let name = org ?? "An organization (id \(id))"
                let fix = useGh
                    ? "run gh auth login again and authorize it (open its single sign-on page first)"
                    : "on github.com, Settings › Developer settings › Tokens, choose Configure SSO next to this token"
                notes.append(CoverageNote(message: "Pull requests from \(name) are hidden: it uses single sign-on and this sign-in isn't authorized for it. To fix, \(fix).",
                                          url: org.map { "https://github.com/orgs/\($0)/sso" } ?? "https://github.com/settings/tokens"))
            }
            // Only a classic or OAuth token (gh's) has scopes; a fine-grained
            // one's header is empty, and a refused request says nothing.
            if includeTeams, (200..<300).contains(response.status), ["classic", "oauth"].contains(signInKind ?? ""),
               let scopes = Self.header("X-OAuth-Scopes", in: response.headers) {
                let granted = Set(scopes.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
                if granted.isDisjoint(with: ["read:org", "write:org", "admin:org"]) {
                    notes.append(CoverageNote(message: useGh
                        ? "Review requests to your teams are missing: gh's sign-in lacks the read:org scope. Run gh auth refresh -s read:org."
                        : "Review requests to your teams are missing: this token lacks the read:org scope. Add it to the token on github.com.",
                        url: useGh ? nil : "https://github.com/settings/tokens"))
                }
            }
        } catch {
            // A failed check says nothing; the lists report their own errors.
        }
        coverage = notes
    }

    /// An organization's login from its id, asked of GitHub without the
    /// token (an organization's name is public, and its single sign-on would
    /// refuse the token), and remembered.
    func organizationName(_ id: Int) async -> String? {
        if let known = orgNames[id] { return known }
        struct Org: Decodable { let login: String }
        guard let response = try? await Stackbar.http(HTTPRequest(url: apiBase + "/organizations/\(id)", headers: ["Accept": "application/vnd.github+json"], timeout: 10)),
              (200..<300).contains(response.status),
              let org = try? JSONDecoder().decode(Org.self, from: response.body) else { return nil }
        orgNames[id] = org.login
        return org.login
    }


    /// Adds a repository to check directly, then fetches with it.
    func watch(_ text: String) {
        guard let name = Self.repoName(text) else {
            watchError = text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : "Type it as owner/name, like navbytes/stackbar"
            return
        }
        watchError = nil
        guard !watchedRepos.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        guard watchedRepos.count < Self.watchLimit else {
            watchError = "Up to \(Self.watchLimit) repositories"
            return
        }
        watchedRepos.append(name)
        Task { try? await self.refetch() }
    }

    /// How many repositories are read directly; each is one more field in
    /// the refresh's request.
    static let watchLimit = 25

    /// A watched repository's line in Settings: why it can't be read, or
    /// how many pull requests it has open.
    func watchedStatus(_ name: String) -> String {
        if let problem = watchedErrors[name] { return problem }
        guard let count = watchedCounts[name] else { return "Checked on the next refresh" }
        return count == 0 ? "No open pull requests" : "\(count) open pull request\(count == 1 ? "" : "s")" + (count >= 50 ? ", the 50 most recently updated read" : "")
    }

    /// What the coverage check and the watched repositories found missing,
    /// above the lists, each with the page that fixes it.
    @ViewBuilder var coverageBanners: ViewContent {
        ForEach(coverage) { note in
            Banner(note.message, symbol: "eye.trianglebadge.exclamationmark") {
                if let url = note.url {
                    IconButton("arrow.up.forward.square", label: "Fix on GitHub", theme: .warning) { Stackbar.open(url) }
                }
            }
        }
        if !watchedErrors.isEmpty {
            let names = watchedErrors.keys.sorted()
            Banner("Can't read \(names.count == 1 ? names[0] : "\(names.count) repositories you check") directly: \(watchedErrors[names[0]] ?? "")", symbol: "eye.trianglebadge.exclamationmark")
        }
    }

    /// What Settings says about missing pull requests for this sign-in.
    var signInCoverageHint: String {
        if useGh {
            return "gh signs in as the GitHub CLI app. An organization that restricts OAuth apps hides its pull requests from it until an owner approves GitHub CLI, and one with single sign-on until you authorize gh for it."
        }
        if signInKind == "classic" {
            return "A classic token needs the repo and read:org scopes, and Configure SSO on github.com for each organization that uses single sign-on."
        }
        if signInKind != "fine-grained" {
            return "A classic token needs the repo and read:org scopes, and Configure SSO for each organization that uses single sign-on. A fine-grained token sees one owner's repositories only: make it with the organization as the resource owner."
        }
        return "A fine-grained token sees one owner's repositories: one made for your account can't see an organization's private pull requests. Make one with the organization as the resource owner, or use a classic token (repo and read:org) or Sign in with gh."
    }

    /// The choices for how far back to look, and the days each one means.
    static let ages: [(title: String, days: Int)] = [("Any age", 0), ("1 week", 7), ("2 weeks", 14), ("1 month", 30), ("3 months", 90)]

    /// The oldest update still shown, or nil to show any age.
    var recentCutoff: Date? {
        recentDays > 0 ? Date().addingTimeInterval(-Double(recentDays) * 86400) : nil
    }

    func isRecent(_ date: Date) -> Bool { recentCutoff.map { date >= $0 } ?? true }

    /// GitHub's notifications inbox. The REST API takes a token with the
    /// `notifications` scope, which gh's sign-in doesn't include until asked
    /// for (`gh auth refresh -s notifications`).
    func refreshInbox(token: String) async {
        do {
            let response = try await Stackbar.http(HTTPRequest(url: apiBase + "/notifications?per_page=40", headers: [
                "Authorization": "Bearer \(token)", "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28",
            ], timeout: Self.refreshTimeout))
            guard (200..<300).contains(response.status) else {
                if response.status == 401 { tokenRefused() }
                throw HostError(response.status == 401 ? self.refusedHelp
                    : response.status == 403 || response.status == 404
                    ? "The inbox needs the notifications scope: gh auth refresh -s notifications, or a classic token pasted as GITHUB_TOKEN."
                    : "GitHub answered \(response.status) for notifications")
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let items = try decoder.decode([InboxItem].self, from: response.body)
            if notifyChanges, inboxLoaded {
                let known = Set(inbox.map(\.id))
                let mentions = items.filter { $0.unread && !known.contains($0.id) && ($0.reason == "mention" || $0.reason == "team_mention") }
                if mentions.count > 3 {
                    Stackbar.notify("\(mentions.count) new mentions on GitHub", body: mentions.prefix(3).map { $0.subject.title }.joined(separator: "\n"))
                } else {
                    for item in mentions {
                        Stackbar.notify("Mentioned: \(item.subject.title)", body: item.repository.full_name, actions: [NotificationAction("Open", url: item.webURL)])
                    }
                }
            }
            inbox = items.sorted { $0.updated_at > $1.updated_at }
            inboxLoaded = true
            inboxError = nil
        } catch {
            inboxError = Self.explained(error, what: "your inbox")
        }
    }

    /// The inbox for the palette, which asks on every keystroke. A fetch less
    /// than `maxAge` old is kept, and a failed one waits 30 s.

    /// Stale-while-revalidate for a view that asks on every keystroke: only
    /// the first `load` keeps it waiting on GitHub. After that the view
    /// answers from what is in hand, `load` (which skips a recent fetch)
    /// runs behind it, and the view redraws when it lands.
    func behindView(_ list: String, loaded: Bool, _ load: @escaping @MainActor () async -> Void) async {
        guard loaded else { return await load() }
        guard !reloadingViews.contains(list) else { return }
        reloadingViews.insert(list)
        Task {
            await Stackbar.updating { await load() }
            self.reloadingViews.remove(list)
            Stackbar.redraw()
        }
    }

    func loadInbox(maxAge: TimeInterval) async {
        if let at = inboxFetched, Date().timeIntervalSince(at) < (inboxError == nil ? maxAge : max(maxAge, 30)) { return }
        guard (try? await loadEnterpriseServer()) == true else {
            inboxError = "Enter your GitHub Enterprise server as GITHUB_ENTERPRISE_URL."
            inboxFetched = Date()
            return
        }
        guard let token = await accessToken() else {
            inboxError = connectMessage
            return
        }
        noteCredentials(token)
        await refreshInbox(token: token)
        inboxFetched = Date()
    }

    /// What Mark All as Read asks before it runs: Stackbar holds the first
    /// press. The inbox loads up to 40, so 40 may be only some of them.
    var markAllConfirm: Confirm {
        "mark \(inbox.count >= 40 ? "all your GitHub notifications" : "\(inbox.count)") as read"
    }

    /// Marks notifications as read on GitHub, up to the last fetch: GitHub
    /// marks the whole account unless told otherwise, and anything that arrived
    /// since would be marked read unseen.
    func markAllRead() async {
        let count = inbox.count
        do {
            guard let token = await accessToken() else { throw HostError(connectMessage) }
            let stamp = ISO8601DateFormatter().string(from: inboxFetched ?? updatedAt ?? Date())
            let body = try JSONSerialization.data(withJSONObject: ["read": true, "last_read_at": stamp])
            let response = try await Stackbar.http(HTTPRequest(url: apiBase + "/notifications", method: "PUT", headers: [
                "Authorization": "Bearer \(token)", "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28",
                "Content-Type": "application/json",
            ], body: body, timeout: Self.refreshTimeout))
            guard response.status == 202 || response.status == 205 else {
                if response.status == 401 { tokenRefused() }
                throw HostError(response.status == 401 ? self.refusedHelp : "GitHub answered \(response.status)")
            }
            inbox = []
            Stackbar.hud("Marked \(count) as read")
        } catch {
            Stackbar.hud("Couldn't mark them as read: \(error)", isError: true)
        }
    }

    func markRead(_ item: InboxItem) async {
        do {
            guard let token = await accessToken() else { throw HostError(connectMessage) }
            let response = try await Stackbar.http(HTTPRequest(url: apiBase + "/notifications/threads/\(item.id)", method: "PATCH", headers: [
                "Authorization": "Bearer \(token)", "Accept": "application/vnd.github+json",
            ], timeout: Self.refreshTimeout))
            guard (200..<300).contains(response.status) else {
                if response.status == 401 { tokenRefused() }
                throw HostError(response.status == 401 ? self.refusedHelp : "GitHub answered \(response.status)")
            }
            inbox.removeAll { $0.id == item.id }
        } catch {
            Stackbar.hud("Couldn't mark it as read: \(error)", isError: true)
        }
    }

    /// Takes a thread out of GitHub's inbox, as Done does on github.com.
    func markDone(_ item: InboxItem) async {
        do {
            _ = try await rest("/notifications/threads/\(item.id)", method: "DELETE", timeout: Self.refreshTimeout)
            inbox.removeAll { $0.id == item.id }
        } catch {
            Stackbar.hud("Couldn't mark it as done: \(error)", isError: true)
        }
    }

    func inboxRow(_ item: InboxItem) -> Row {
        var row = Row(item.subject.title, subtitle: [item.repository.full_name, item.reasonText, Self.ago(item.updated_at)].joined(separator: " · "), symbol: item.symbol, key: "inbox-\(item.id)")
        if item.unread { row = row.badge("Unread", role: .accent) }
        if item.reason == "mention" || item.reason == "team_mention" { row = row.badge("@", role: .warning) }
        return row.action("Open", shortcut: "cmd+return") {
            Stackbar.open(item.webURL)
            await self.markRead(item)
        }
        .action("Mark as read", shortcut: "cmd+u") { await self.markRead(item) }
        .action("Mark as done", shortcut: "cmd+e") { await self.markDone(item) }
        .action("Copy link") { Stackbar.copy(item.webURL) }
    }

    /// Takes the new lists, telling the user what changed since last time.
    func update(review: [PullRequest], mine fetchedMine: [PullRequest], closed: [PullRequest] = []) {
        // Search can list a PR that just closed under both queries for a refresh or two.
        let closedIDs = Set(closed.map(\.id))
        let newMine = fetchedMine.filter { !closedIDs.contains($0.id) }
        let notifying = notifyChanges && updatedAt != nil
        if notifying {
            let wasOpen = Set(mine.map(\.id))
            var ended: [PullRequest] = []
            for pr in closed where wasOpen.contains(pr.id) && announce(pr, "closed", as: pr.state ?? "CLOSED") { ended.append(pr) }
            if ended.count > 3 {
                Stackbar.notify("\(ended.count) of your pull requests merged or closed", body: ended.prefix(3).map(\.title).joined(separator: "\n"))
            } else {
                for pr in ended {
                    Stackbar.notify(pr.state == "MERGED" ? "Merged: \(pr.title)" : "Closed: \(pr.title)", body: pr.id, actions: [NotificationAction("Open", url: pr.url)])
                }
            }
            let added = review.filter { !everRequested.contains($0.id) }
            if added.count == 1, let pr = added.first {
                Stackbar.notify("Review requested: \(pr.title)", body: "\(pr.id) by \(pr.author?.login ?? "someone")", actions: [NotificationAction("Review", url: pr.url + "/files")])
            } else if added.count > 1 {
                Stackbar.notify("\(added.count) new review requests", body: added.map(\.title).prefix(3).joined(separator: "\n"))
            }
        }
        let before = Set(mine.map(\.id))
        for pr in newMine {
            // A PR seen for the first time records its state without a notification.
            let tell = notifying && before.contains(pr.id)
            if let decision = pr.reviewDecision, announce(pr, "review", as: decision), tell {
                if decision == "APPROVED" {
                    Stackbar.notify("Approved: \(pr.title)", body: pr.id, actions: [NotificationAction("Open", url: pr.url)])
                } else if decision == "CHANGES_REQUESTED" {
                    Stackbar.notify("Changes requested: \(pr.title)", body: pr.id, actions: [NotificationAction("Open", url: pr.url)])
                }
            }
            // An unknown merge state passes (GitHub recomputes it whenever the
            // base moves); running checks reset, so a new push that goes green is news.
            let outcome: String? = switch pr.checks {
            case "PENDING", "EXPECTED": "running"
            case _ where pr.checksFailed: "failed"
            case _ where pr.readyToMerge: "ready"
            case "SUCCESS" where pr.mergeable == "UNKNOWN": nil
            default: "blocked"
            }
            if let outcome, announce(pr, "checks", as: outcome), tell {
                if outcome == "failed" {
                    Stackbar.notify("Checks failed: \(pr.title)", body: pr.id, actions: [NotificationAction("See checks", url: pr.url + "/checks")])
                } else if outcome == "ready" {
                    Stackbar.notify("Ready to merge: \(pr.title)", body: pr.id, actions: [NotificationAction("Open", url: pr.url)])
                }
            }
        }
        let tracked = Set((newMine + closed).map(\.id))
        // Each assignment to a stored property rewrites the plugin's whole
        // file, so only assign what changed.
        let keptAnnounced = announced.filter { tracked.contains(String($0.key.split(separator: " ").first ?? "")) }
        if keptAnnounced != announced { announced = keptAnnounced }
        everRequested.formUnion(review.map(\.id))
        recentlyClosed = closed.sorted { $0.updatedAt > $1.updatedAt }
        toReview = review.sorted { $0.updatedAt > $1.updatedAt }
        mine = newMine.sorted { $0.updatedAt > $1.updatedAt }
        let current = Set((toReview + mine).map(\.url))
        if !seenStarted {
            seenStarted = true
            // First run: what is already there isn't news.
            seen = Dictionary((toReview + mine).map { ($0.url, $0.updatedAt) }, uniquingKeysWith: { first, _ in first })
        } else {
            let kept = seen.filter { current.contains($0.key) }
            if kept != seen { seen = kept }
        }
        let keptSnoozed = snoozed.filter { current.contains($0.key) }
        if keptSnoozed != snoozed { snoozed = keptSnoozed }
        history = Array((history + [Double(review.count)]).suffix(48))
        updatedAt = Date()
    }

    // MARK: Filtering and attention

    func isShown(_ pr: PullRequest) -> Bool {
        // Also checked here, so a new setting applies before the next fetch
        // and a PR ages out between fetches.
        if !isRecent(pr.updatedAt) { return false }
        if hiddenRepos.contains(pr.repo) { return false }
        if let at = snoozed[pr.url], pr.updatedAt <= at { return false }
        return true
    }

    var shownReview: [PullRequest] { toReview.filter(isShown) }
    var shownMine: [PullRequest] { mine.filter(isShown) }
    /// Snoozed or in a hidden repository; not the ones too old to show.
    var hiddenCount: Int {
        (toReview + mine).filter { isRecent($0.updatedAt) }.count - shownReview.count - shownMine.count
    }
    var shownIssues: [Issue] { issues.filter { isRecent($0.updated_at) } }

    func isNew(_ pr: PullRequest) -> Bool {
        guard let at = seen[pr.url] else { return true }
        return pr.updatedAt > at
    }

    func markSeen(_ pr: PullRequest) { seen[pr.url] = pr.updatedAt }

    /// Every listed pull request as seen, in one write instead of one each.
    func markAllSeen() {
        var marked = seen
        for pr in toReview + mine { marked[pr.url] = pr.updatedAt }
        seen = marked
    }

    /// Records `state` as the last one announced about `pr`'s `topic`, and
    /// says whether it is a change from what was announced before.
    func announce(_ pr: PullRequest, _ topic: String, as state: String) -> Bool {
        let key = "\(pr.id) \(topic)"
        guard announced[key] != state else { return false }
        announced[key] = state
        return true
    }

    func open(_ pr: PullRequest, path: String = "") {
        markSeen(pr)
        Stackbar.open(pr.url + path)
    }

    /// Approves a pull request, then refreshes the lists so it leaves the queue.
    /// The action carries confirm, so a stray click doesn't approve anything.
    func approve(_ pr: PullRequest) async {
        do {
            _ = try await rest("/repos/\(pr.repo)/pulls/\(pr.number)/reviews", method: "POST", body: JSONSerialization.data(withJSONObject: ["event": "APPROVE"]), timeout: Self.refreshTimeout)
            Stackbar.hud("Approved \(pr.id)")
            try? await refresh()
        } catch {
            Stackbar.hud("\(error)", isError: true)
        }
    }

    // MARK: Merging and drafts

    /// Merges one of your pull requests the way its repository's merge
    /// button does (squash, rebase or a merge commit).
    func merge(_ pr: PullRequest) async {
        do {
            let body = try JSONSerialization.data(withJSONObject: ["merge_method": pr.mergeMethod.lowercased()])
            _ = try await rest("/repos/\(pr.repo)/pulls/\(pr.number)/merge", method: "PUT", body: body, timeout: Self.refreshTimeout)
            Stackbar.hud("Merged \(pr.id)")
            try? await refresh()
        } catch {
            Stackbar.hud("\(error)", isError: true)
        }
    }

    /// Turns auto-merge on (GitHub merges once reviews and checks allow it)
    /// or off.
    func setAutoMerge(_ pr: PullRequest, on: Bool) async {
        do {
            guard let id = pr.nodeID else { throw HostError("Refresh first, then try again") }
            if on {
                try await mutate("enablePullRequestAutoMerge(input: {pullRequestId: \(Self.quoted(id)), mergeMethod: \(pr.mergeMethod)}) { clientMutationId }")
                Stackbar.hud("\(pr.id) merges by itself once it can")
            } else {
                try await mutate("disablePullRequestAutoMerge(input: {pullRequestId: \(Self.quoted(id))}) { clientMutationId }")
                Stackbar.hud("Auto-merge is off for \(pr.id)")
            }
            try? await refresh()
        } catch {
            Stackbar.hud("\(error)", isError: true)
        }
    }

    /// Takes one of your drafts out of draft, which asks its reviewers.
    func markReady(_ pr: PullRequest) async {
        do {
            guard let id = pr.nodeID else { throw HostError("Refresh first, then try again") }
            try await mutate("markPullRequestReadyForReview(input: {pullRequestId: \(Self.quoted(id))}) { clientMutationId }")
            Stackbar.hud("\(pr.id) is ready for review")
            try? await refresh()
        } catch {
            Stackbar.hud("\(error)", isError: true)
        }
    }

    /// A JSON string literal, which is also a GraphQL one.
    static func quoted(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    /// Runs one GraphQL mutation, turning GitHub's errors into a message.
    func mutate(_ field: String) async throws {
        guard try await loadEnterpriseServer() else { throw HostError("Enter your GitHub Enterprise server as GITHUB_ENTERPRISE_URL") }
        guard let token = await accessToken() else {
            throw HostError(connectMessage)
        }
        let body = try JSONEncoder().encode(["query": "mutation { \(field) }"])
        let response = try await Stackbar.http(HTTPRequest(url: graphqlURL, method: "POST", headers: [
            "Authorization": "Bearer \(token)", "Content-Type": "application/json", "Accept": "application/json",
        ], body: body, timeout: Self.refreshTimeout))
        guard (200..<300).contains(response.status) else {
            if response.status == 401 { tokenRefused() }
            throw HostError(response.status == 401 ? self.refusedHelp : "GitHub answered \(response.status)")
        }
        struct Reply: Decodable {
            struct Problem: Decodable { let message: String }
            let errors: [Problem]?
        }
        if let problem = (try? JSONDecoder().decode(Reply.self, from: response.body))?.errors?.first {
            throw HostError("GitHub said: \(problem.message)")
        }
    }

    // MARK: Files changed

    /// One file a pull request changes (REST).
    struct ChangedFile: Decodable, Equatable {
        let filename: String
        let status: String
        let additions: Int
        let deletions: Int
        let patch: String?
        let previous_filename: String?
    }


    /// Fetches the files a pull request changes, up to 300 (three pages).
    func loadFiles(_ url: String, maxAge: TimeInterval = 60) async {
        if let cached = changedFiles[url], Date().timeIntervalSince(cached.at) < maxAge { return }
        guard let parts = Self.parts(of: url) else { return }
        do {
            var files: [ChangedFile] = []
            for page in 1...3 {
                let data = try await rest("/repos/\(parts.owner)/\(parts.name)/pulls/\(parts.number)/files?per_page=100&page=\(page)", timeout: Self.refreshTimeout)
                let found = try Self.restDecoder.decode([ChangedFile].self, from: data)
                files += found
                if found.count < 100 { break }
            }
            changedFiles[url] = (files, Date())
            filesProblem[url] = nil
        } catch {
            filesProblem[url] = "\(error)"
        }
    }

    @ViewBuilder func filesView(_ url: String) -> ViewContent {
        if let problem = filesProblem[url] {
            ContentUnavailableView("Couldn't load the files", symbol: "exclamationmark.triangle", message: problem)
        } else if let files = changedFiles[url]?.files {
            if files.isEmpty {
                ContentUnavailableView("No files changed", symbol: "doc")
            } else {
                List {
                    ForEach(Array(files.enumerated())) { entry in
                        self.fileRow(entry.element, index: entry.offset, url: url)
                    }
                }
            }
        } else {
            ContentUnavailableView("Loading the files…", symbol: "hourglass")
        }
    }

    func fileRow(_ file: ChangedFile, index: Int, url: String) -> Row {
        let words = ["added": ("Added", Role.success), "removed": ("Deleted", Role.critical), "renamed": ("Renamed", Role.secondary)]
        let subtitle = [file.previous_filename.map { "from \($0)" }, "+\(file.additions) −\(file.deletions)"].compactMap { $0 }.joined(separator: " · ")
        let name = file.filename.split(separator: "/").last.map(String.init) ?? file.filename
        let folder = String(file.filename.dropLast(name.count).dropLast())
        var row = Row(name, subtitle: [folder, subtitle].filter { !$0.isEmpty }.joined(separator: " · "), symbol: "doc.text", key: "file-\(index)")
        if let word = words[file.status] { row = row.badge(word.0, role: word.1) }
        row = row.preview(text: file.patch ?? "No diff to show (a binary or very large file).", caption: file.filename)
        return row.action("Open on GitHub", shortcut: "cmd+return") { Stackbar.open(url + "/files") }
            .action("Copy path") { Stackbar.copy(file.filename) }
            .action("Copy diff") { Stackbar.copy(file.patch ?? "") }
    }

    // MARK: Issues and repositories (REST)

    static let restDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    func rest(_ path: String, method: String = "GET", body: Data? = nil, timeout: Double = 30) async throws -> Data {
        guard try await loadEnterpriseServer() else { throw HostError("Enter your GitHub Enterprise server as GITHUB_ENTERPRISE_URL") }
        guard let token = await accessToken() else {
            throw HostError(connectMessage)
        }
        noteCredentials(token)
        let response = try await Stackbar.http(HTTPRequest(url: apiBase + path, method: method, headers: [
            "Authorization": "Bearer \(token)",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "Content-Type": "application/json",
        ], body: body, timeout: timeout))
        switch response.status {
        case 200..<300: return response.body
        case 401: tokenRefused(); throw HostError(self.refusedHelp)
        case 403, 404:
            struct Message: Decodable { let message: String }
            let message = (try? JSONDecoder().decode(Message.self, from: response.body))?.message ?? "not allowed"
            throw HostError(Self.refusal(response.status, message: message))
        case 422: throw HostError("GitHub couldn't do that (422): \(String(decoding: response.body.prefix(200), as: UTF8.self))")
        default: throw HostError("GitHub answered \(response.status)")
        }
    }


    /// Open issues assigned to you, telling you about new ones. With a
    /// `maxAge`, a list fetched more recently than that is kept: the palette
    /// view calls this on every keystroke and filters the list locally.
    func loadIssues(maxAge: TimeInterval = 0) async {
        // While the last fetch failed, wait 30 s between tries instead of
        // retrying on every keystroke.
        if maxAge > 0, let at = issuesFetched, Date().timeIntervalSince(at) < (issuesError == nil ? maxAge : max(maxAge, 30)) { return }
        issuesFetched = Date()
        do {
            // Every assigned issue, not only recent ones: an old one that
            // changes must not look newly assigned. `shownIssues` filters by age.
            // The endpoint lists pull requests too, so read up to three pages
            // of 100 and drop them.
            var all: [Issue] = []
            for page in 1...3 {
                let data = try await rest("/issues?filter=assigned&state=open&per_page=100&page=\(page)&sort=updated", timeout: Self.refreshTimeout)
                let batch = try Self.restDecoder.decode([Issue].self, from: data)
                all += batch.filter { $0.pull_request == nil }
                if batch.count < 100 { break }
            }
            let fresh = all
            if notifyChanges, issuesLoaded {
                let known = Set(issues.map(\.id))
                let added = fresh.filter { !known.contains($0.id) }
                if added.count == 1, let issue = added.first {
                    Stackbar.notify("Assigned: \(issue.title)", body: issue.reference, actions: [NotificationAction("Open", url: issue.html_url)])
                } else if added.count > 1 {
                    Stackbar.notify("\(added.count) issues assigned to you", body: added.prefix(3).map(\.title).joined(separator: "\n"))
                }
            }
            issues = fresh
            issuesError = nil
            issuesLoaded = true
        } catch {
            issuesError = Self.explained(error, what: "your issues")
        }
    }

    /// Your repositories and your organizations', most recently pushed
    /// first; three pages of 100 at most. Kept for six hours.
    func loadRepos(force: Bool = false) async {
        if !force, !repos.isEmpty, let at = reposLoaded, Date().timeIntervalSince(at) < 6 * 3600 { return }
        // An empty account or an unreachable GitHub never fills the cache;
        // the palette asks on every keystroke, so wait between tries, unless
        // the token or server changed since the last one.
        try? await loadEnterpriseServer()
        let token = await accessToken() ?? ""
        let credentials = token + "|" + apiBase
        if !force, credentials == reposCredentials, let at = reposAttempted, Date().timeIntervalSince(at) < 15 { return }
        reposCredentials = credentials
        reposAttempted = Date()
        do {
            var all: [Repo] = []
            for page in 1...3 {
                let data = try await rest("/user/repos?sort=pushed&per_page=100&page=\(page)&affiliation=owner,collaborator,organization_member")
                let batch = try Self.restDecoder.decode([Repo].self, from: data)
                all += batch
                if batch.count < 100 { break }
            }
            repos = all
            reposLoaded = Date()
            reposError = nil
        } catch {
            reposError = "\(error)"
        }
    }

    /// GitHub search for repositories you don't have, once your own run short.
    func searchRepos(_ text: String) async {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard query.count >= 3, matchingRepos(query).count < 5 else {
            repoResults = []
            repoSearchError = nil
            return
        }
        if let known = repoSearches[query], Date().timeIntervalSince(known.at) < Self.repoSearchTTL {
            repoResults = known.items
            repoSearchError = nil
            return
        }
        struct Reply: Decodable { let items: [Repo] }
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        do {
            let items = try Self.restDecoder.decode(Reply.self, from: try await rest("/search/repositories?q=\(encoded)&per_page=10")).items
            if repoSearches.count >= 50 { repoSearches.removeAll() }
            repoSearches[query] = (items, Date())
            repoResults = items
            repoSearchError = nil
        } catch {
            // Not cached, so the next keystroke may succeed; but say why
            // nothing came back instead of looking like "no such repository".
            repoResults = []
            repoSearchError = "GitHub search failed: \(error)"
        }
    }

    func matchingRepos(_ text: String) -> [Repo] {
        let words = text.lowercased().split(separator: " ")
        return shownRepos.filter { repo in words.allSatisfy { repo.full_name.lowercased().contains($0) } }
    }

    /// Fetched pull requests named by `#123` or `repo#123` (owner optional).
    func rootPulls(_ text: String) -> [PullRequest] {
        let parts = text.trimmingCharacters(in: .whitespaces).lowercased().split(separator: "#", omittingEmptySubsequences: false)
        guard parts.count == 2, let number = Int(parts[1]) else { return [] }
        let repo = String(parts[0])
        var seen = Set<String>()
        return (toReview + mine).filter { pr in
            pr.number == number && (repo.isEmpty || pr.repository.nameWithOwner.lowercased().hasSuffix(repo)) && seen.insert(pr.url).inserted
        }
    }

    /// Saved repositories whose name contains `owner/re…`, recent first.
    func rootRepos(_ text: String) -> [Repo] {
        let typed = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard typed.contains("/"), !typed.contains("#") else { return [] }
        return Array(orderedRepos.filter { $0.full_name.lowercased().contains(typed) }.prefix(3))
    }

    var shownRepos: [Repo] { repos.filter { includeArchived || !$0.archived } }

    /// Recently opened first, then most recently pushed.
    var orderedRepos: [Repo] {
        let rank = Dictionary(recentRepos.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return shownRepos.sorted { (rank[$0.full_name] ?? Int.max, $0.pushed_at.map { -$0.timeIntervalSince1970 } ?? 0) < (rank[$1.full_name] ?? Int.max, $1.pushed_at.map { -$0.timeIntervalSince1970 } ?? 0) }
    }

    func opened(_ repo: Repo) {
        recentRepos = Array(([repo.full_name] + recentRepos.filter { $0 != repo.full_name }).prefix(10))
    }

    func repoRow(_ repo: Repo) -> Row {
        let fallback = "★ \(repo.stargazers_count) · \(repo.open_issues_count) open issue\(repo.open_issues_count == 1 ? "" : "s")"
        var row = Row(repo.full_name, subtitle: repo.description.flatMap { $0.isEmpty ? nil : $0 } ?? fallback, symbol: repo.private ? "lock" : "book.closed", key: "repo-\(repo.id)")
        if repo.archived { row = row.badge("archived") } else if repo.fork { row = row.badge("fork") }
        return row
            .action("Open") { self.opened(repo); Stackbar.open(repo.html_url) }
            .action("Pull Requests", shortcut: "cmd+p") { self.opened(repo); Stackbar.open(repo.html_url + "/pulls") }
            .action("Issues", shortcut: "cmd+i") { self.opened(repo); Stackbar.open(repo.html_url + "/issues") }
            .action("Actions", shortcut: "cmd+shift+a") { self.opened(repo); Stackbar.open(repo.html_url + "/actions") }
            .action("Copy Clone URL", shortcut: "cmd+shift+c") { Stackbar.copy(self.cloneWith == "HTTPS" ? repo.clone_url : repo.ssh_url) }
            .action("Copy URL", shortcut: "cmd+c") { Stackbar.copy(repo.html_url) }
            .navigate("New Issue", to: "create-issue", arguments: ["repo": repo.full_name], shortcut: "cmd+n")
            .action(watchedRepos.contains(repo.full_name) ? "Stop Checking Its Pull Requests" : "Always Check Its Pull Requests") {
                if self.watchedRepos.contains(repo.full_name) {
                    self.watchedRepos.removeAll { $0 == repo.full_name }
                } else {
                    self.watch(repo.full_name)
                }
            }
    }

    func issueRow(_ issue: Issue) -> Row {
        var row = Row(issue.title, subtitle: "\(issue.reference) · \(Self.ago(issue.updated_at))", symbol: "smallcircle.filled.circle", key: "issue-\(issue.id)")
        if let label = issue.labels.first { row = row.badge(label.name) }
        return row
            .action("Open", shortcut: "cmd+return") { Stackbar.open(issue.html_url) }
            .action("Copy Link", shortcut: "cmd+c") { Stackbar.copy(issue.html_url) }
            .action("Copy Reference", shortcut: "cmd+shift+c") { Stackbar.copy(issue.reference) }
    }

    @ViewBuilder func issueForm(repo: String?) -> ViewContent {
        let names = shownRepos.filter(\.has_issues).map(\.full_name)
        if names.isEmpty {
            ContentUnavailableView("No repositories yet", symbol: "book.closed", message: reposError ?? "GitHub isn't connected: gh auth login, or paste a GITHUB_TOKEN, then try again.")
        } else {
            Form(submit: "Create Issue", key: "issue") {
                FormField.picker("Repository", name: "repo", options: names, selection: repo.flatMap { names.contains($0) ? $0 : nil } ?? recentRepos.first { names.contains($0) } ?? names.first)
                FormField.text("Title", name: "title", error: formError)
                FormField.multiline("Description", name: "body", placeholder: "Markdown")
            } onSubmit: { values in
                try await self.createIssue(values)
            }
            if let created { Banner(created, symbol: "checkmark.circle.fill", theme: .success) }
        }
    }

    func createIssue(_ values: [String: EventValue]) async throws {
        let title = (values.string("title") ?? "").trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { formError = "Give it a title"; return }
        guard let repo = values.string("repo"), repo.split(separator: "/").count == 2 else { formError = "Pick a repository"; return }
        formError = nil
        let body = try JSONSerialization.data(withJSONObject: ["title": title, "body": values.string("body") ?? ""])
        do {
            let data = try await rest("/repos/\(repo)/issues", method: "POST", body: body)
            struct Created: Decodable { let html_url: String; let number: Int }
            let issue = try Self.restDecoder.decode(Created.self, from: data)
            created = "Created \(repo)#\(issue.number)"
            Stackbar.open(issue.html_url)
        } catch {
            formError = "\(error)"
        }
    }

    // MARK: Words

    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 3600 { return "\(max(1, Int(seconds / 60)))m" }
        if seconds < 86400 { return "\(Int(seconds / 3600))h" }
        return "\(Int(seconds / 86400))d"
    }

    /// `place` keeps the window's copy of a row apart from the panel's, so
    /// each one's actions (and their confirmations) have ids of their own.
    func row(_ pr: PullRequest, showAuthor: Bool, palette: Bool = false, place: String = "") -> Row {
        let size = pr.additions.map { "+\($0) −\(pr.deletions ?? 0)" }
        let comments = (pr.comments?.totalCount ?? 0) >= 5 ? "\(pr.comments?.totalCount ?? 0) comments" : nil
        let subtitle = [pr.id, showAuthor ? pr.author.map { "by \($0.login)" } : nil, size, comments, Self.ago(pr.updatedAt)].compactMap { $0 }.joined(separator: " · ")
        var row = Row(pr.title, subtitle: subtitle, symbol: isNew(pr) ? "circle.fill" : pr.isDraft ? "pencil.circle" : "arrow.triangle.pull", key: place + pr.url)
        for badge in badges(pr, mine: !showAuthor).prefix(2) { row = row.badge(badge.text, role: badge.role) }
        if clickShowsChecks && !palette {
            row = row.action(expanded == pr.url ? "Hide checks" : "Show checks") { await self.toggleChecks(pr) }
        }
        row = row.action("Open in browser", shortcut: "cmd+return") { self.open(pr) }
        if !clickShowsChecks && !palette {
            row = row.action(expanded == pr.url ? "Hide checks" : "Show checks", shortcut: "cmd+i") { await self.toggleChecks(pr) }
        }
        if palette {
            row = row.navigate("Checks and deployments", to: "checks", arguments: ["url": pr.url], shortcut: "cmd+i")
        }
        if let summary = details[pr.url]?.summary {
            row = row.preview(text: details[pr.url].map { checksText(pr, $0) }, caption: summary) {
                if let found = self.details[pr.url] { self.checksPreview(pr, found) }
            }
        }
        row = row.action("Open files changed") { self.open(pr, path: "/files") }
            .action(isNew(pr) ? "Mark as seen" : "Mark as new", shortcut: "cmd+u") {
                if self.isNew(pr) { self.markSeen(pr) } else { self.seen[pr.url] = .distantPast }
            }
            .action("Snooze until it changes", shortcut: "cmd+s") { self.snoozed[pr.url] = pr.updatedAt }
            .action("Hide \(pr.repo)") { if !self.hiddenRepos.contains(pr.repo) { self.hiddenRepos.append(pr.repo) } }
            .action("Copy link") { Stackbar.copy(pr.url) }
        row = row.navigate("View Diff", to: "files", arguments: ["url": pr.url], shortcut: "cmd+d")
        if toReview.contains(where: { $0.id == pr.id }) {
            row = row.action("Approve", shortcut: "cmd+shift+a", confirm: "approve \(pr.id)") { await self.approve(pr) }
        }
        if mine.contains(where: { $0.id == pr.id }) && pr.state != "MERGED" && pr.state != "CLOSED" {
            if pr.isDraft {
                row = row.action("Mark Ready for Review", shortcut: "cmd+shift+r", confirm: "mark \(pr.id) ready for review") { await self.markReady(pr) }
            } else if pr.readyToMerge && pr.autoMergeRequest == nil {
                row = row.action(pr.mergeVerb.prefix(1).uppercased() + pr.mergeVerb.dropFirst(), shortcut: "cmd+shift+m", confirm: "\(pr.mergeVerb) \(pr.id)") { await self.merge(pr) }
            } else if pr.autoMergeRequest != nil {
                row = row.action("Disable Auto-Merge") { await self.setAutoMerge(pr, on: false) }
            } else if pr.mergeable != "CONFLICTING" {
                row = row.action("Enable Auto-Merge", shortcut: "cmd+shift+m", confirm: "\(pr.mergeVerb) \(pr.id) by itself once reviews and checks allow it") { await self.setAutoMerge(pr, on: true) }
            }
        }
        if let branch = pr.headRefName {
            row = row.action("Copy branch name") { Stackbar.copy(branch) }
        }
        row = row.action("Copy checkout command") { Stackbar.copy("gh pr checkout \(pr.number) --repo \(pr.repo)") }
        return row.action("Copy as Markdown") { Stackbar.copy("[\(pr.title) (\(pr.id))](\(pr.url))") }
    }

    /// What a pull request needs you to know, most urgent first. Green is
    /// the normal state, so "checks pass" is never said on its own.
    func badges(_ pr: PullRequest, mine: Bool) -> [(text: String, role: Role)] {
        var found: [(String, Role)] = []
        if pr.checksFailed { found.append(("Checks fail", .critical)) }
        if pr.reviewDecision == "CHANGES_REQUESTED" { found.append(("Changes requested", .critical)) }
        if pr.mergeable == "CONFLICTING" { found.append(("Conflicts", .warning)) }
        if mine, pr.readyToMerge { found.append(("Ready to merge", .success)) } else if pr.reviewDecision == "APPROVED" { found.append(("Approved", .success)) }
        if pr.checks == "PENDING" || pr.checks == "EXPECTED" { found.append(("Checks running", .warning)) }
        if pr.autoMergeRequest != nil { found.append(("Auto-merge", .accent)) }
        if pr.isDraft { found.append(("Draft", .secondary)) }
        return found
    }

    var failingMine: Int { shownMine.filter(\.checksFailed).count }


}
