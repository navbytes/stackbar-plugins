import StackbarKit
import Foundation

extension PRCockpit {
    // MARK: Commands


    @CommandBuilder var commands: [Command] {
        Command("search", title: "Search Pull Requests", subtitle: "Yours and to review; type to search GitHub", symbol: "magnifyingglass", keywords: ["github", "pr", "pull request"])
            .alias("pr")
            .debounce(.milliseconds(250))
            .view(search: { invocation in
                try await self.search(invocation.text)
            }) { invocation in
                self.searchView(invocation.text)
            }
        Command("review-queue", title: "Review Queue", subtitle: "Pull requests waiting on your review", symbol: "arrow.triangle.pull", keywords: ["github", "pr"])
            .view { _ in
                if self.shownReview.isEmpty {
                    ContentUnavailableView("Nothing to review", symbol: "checkmark.circle", message: self.lastError ?? "You're all caught up.")
                } else {
                    List(searchable: true) {
                        ForEach(self.shownReview) { pr in self.row(pr, showAuthor: true, palette: true) }
                    }
                }
            }
        Command("open-next-review", title: "Open Next Review", symbol: "arrow.up.forward.square", keywords: ["github", "pr"]) { _ in
            guard let pr = self.shownReview.first else { return .message("Nothing to review") }
            self.markSeen(pr)
            return .open(url: pr.url, app: nil)
        }
        Command("repos", title: "Search GitHub Repositories", symbol: "book.closed", keywords: ["github", "repo", "repository", "gh"])
            .view(search: { invocation in
                await self.loadRepos()
                await self.searchRepos(invocation.text)
            }) { _ in
                if let problem = self.reposError, self.repos.isEmpty {
                    ContentUnavailableView("Can't reach GitHub", symbol: "exclamationmark.triangle", message: problem)
                } else {
                    List(searchable: true) {
                        ForEach(self.orderedRepos) { repo in self.repoRow(repo) }
                        ForEach(self.repoResults.filter { result in !self.repos.contains { $0.id == result.id } }) { repo in self.repoRow(repo) }
                        if let problem = self.repoSearchError {
                            Row("Couldn't search GitHub", subtitle: problem, symbol: "exclamationmark.triangle", key: "repo-search-error")
                        }
                    }
                }
            }
        Command("issues", title: "My GitHub Issues", subtitle: "Open issues assigned to you", symbol: "smallcircle.filled.circle", keywords: ["github", "issue", "assigned", "gh"])
            .view(search: { _ in await self.behindView("issues", loaded: self.issuesFetched != nil) { await self.loadIssues(maxAge: 30) } }) { _ in
                if let problem = self.issuesError {
                    ContentUnavailableView("Can't reach GitHub", symbol: "exclamationmark.triangle", message: problem)
                } else if self.shownIssues.isEmpty {
                    ContentUnavailableView("Nothing assigned to you", symbol: "checkmark.circle")
                } else {
                    List(self.shownIssues, searchable: true) { issue in self.issueRow(issue) }
                }
            }
        Command("inbox", title: "GitHub Inbox", subtitle: "Mentions, review requests and everything GitHub notifies you about", symbol: "tray", keywords: ["github", "notifications", "mentions", "inbox", "gh"])
            .view(search: { _ in await self.behindView("inbox", loaded: self.inboxFetched != nil) { await self.loadInbox(maxAge: 30) } }) { _ in
                if let inboxError = self.inboxError, self.inbox.isEmpty {
                    ContentUnavailableView("Can't read your GitHub inbox", symbol: "exclamationmark.triangle", message: inboxError)
                } else if self.inbox.isEmpty {
                    ContentUnavailableView("Inbox zero", symbol: "tray")
                } else {
                    List(searchable: true) {
                        ForEach(self.inbox) { item in self.inboxRow(item) }
                        Row("Mark All as Read", symbol: "checkmark.circle", key: "inbox-mark-all")
                            .action("Mark All as Read", confirm: self.markAllConfirm) { await self.markAllRead() }
                    }
                }
            }
        Command("create-issue", title: "Create GitHub Issue", symbol: "plus.circle", keywords: ["github", "issue", "new", "bug", "gh"])
            .argument("repo", placeholder: "Repository", required: false)
            .stackbarOnly()
            .view(search: { _ in await self.loadRepos() }) { invocation in self.issueForm(repo: invocation["repo"]) }
        // "owner/repo" or "repo#123" typed at the palette's root: a saved
        // repository, or one of the pull requests already fetched. Nothing
        // is fetched per keystroke.
        Command("jump", title: "Jump to a Repository or Pull Request", symbol: "arrow.triangle.pull", keywords: ["github"])
            .view(search: { _ in }) { invocation in
                List {
                    ForEach(self.rootPulls(invocation.text)) { pr in self.row(pr, showAuthor: true, palette: true) }
                    ForEach(self.rootRepos(invocation.text)) { repo in self.repoRow(repo) }
                }
            }
            .rootSearch(section: "GitHub", matching: #"[\w.-]+/[\w.-]*|[\w./-]*#\d+"#)
            .stackbarOnly()
        // A pull request's checks and deployments, opened from a row with ⌘I.
        Command("checks", title: "Pull Request Checks", symbol: "checklist", keywords: ["github", "ci", "checks"])
            .argument("url", placeholder: "Pull request URL")
            .stackbarOnly()
            .view(search: { invocation in
                if let url = invocation["url"] { await self.loadDetails(url, maxAge: 15) }
            }) { invocation in
                self.checksView(invocation["url"] ?? "")
            }
        // The files a pull request changes, each diff beside the list (⌘D on a row).
        Command("files", title: "Pull Request Files", symbol: "doc.text.magnifyingglass", keywords: ["github", "diff", "files"])
            .argument("url", placeholder: "Pull request URL")
            .stackbarOnly()
            .view(search: { invocation in
                if let url = invocation["url"] { await self.loadFiles(url) }
            }) { invocation in
                self.filesView(invocation["url"] ?? "")
            }
        Command("refresh", title: "Refresh Pull Requests", symbol: "arrow.clockwise", keywords: ["github"]) { _ in
            try await self.refresh(retryGh: true, wait: true)
            return .message(self.lastError ?? "\(self.shownReview.count) to review, \(self.shownMine.count) of yours open")
        }
    }

    /// Searches GitHub for pull requests that involve you. Two characters
    /// or fewer show the lists already fetched instead.
    func search(_ text: String) async throws {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count > 2 else {
            searchResults = []
            searchError = nil
            searchedText = nil
            return
        }
        // The command's debounce folds a burst of keystrokes into one
        // request; the same text again (a reopen, a refresh) keeps its results.
        if text == searchedText, searchError == nil { return }
        searchedText = text
        guard try await loadEnterpriseServer() else {
            searchError = "Enter your GitHub Enterprise server as GITHUB_ENTERPRISE_URL."
            return
        }
        guard let token = await accessToken() else {
            searchError = connectMessage
            return
        }
        noteCredentials(token)
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        // involves:@me leaves out review requests to your teams, so those are
        // asked for beside it.
        let query = "query { found: search(query: \"is:pr archived:false involves:@me \(escaped)\", type: ISSUE, first: 30) { nodes { ...pr } } "
            + "requested: search(query: \"is:pr is:open archived:false review-requested:@me \(escaped)\", type: ISSUE, first: 20) { nodes { ...pr } } } \(Self.fragment)"
        do {
            let response = try await Stackbar.http(HTTPRequest(url: graphqlURL, method: "POST", headers: [
                "Authorization": "Bearer \(token)", "Content-Type": "application/json", "Accept": "application/json",
            ], body: try JSONEncoder().encode(["query": query]), timeout: Self.refreshTimeout))
            guard (200..<300).contains(response.status) else {
                if response.status == 401 { tokenRefused() }
                throw HostError(response.status == 401 ? self.refusedHelp : "GitHub answered \(response.status)")
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let reply = try decoder.decode(SearchReply.self, from: response.body)
            guard let data = reply.data else { throw HostError(reply.errors?.map(\.message).joined(separator: "; ") ?? "GitHub sent no data") }
            searchResults = Self.merged(data.requested?.nodes ?? [], data.found.nodes)
            searchError = nil
        } catch {
            searchResults = []
            searchError = "\(error)"
        }
    }

    /// The fetched pull requests (to review, yours, closed lately) whose
    /// title, repository, number, branch or author has every word typed.
    func localMatches(_ text: String) -> [PullRequest] {
        var seen: Set<String> = []
        return (shownReview + shownMine + recentlyClosed).filter { pr in
            Self.matches(pr, text) && seen.insert(pr.url).inserted
        }
    }

    nonisolated static func matches(_ pr: PullRequest, _ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return false }
        let haystack = [pr.title, pr.repo, "#\(pr.number)", "\(pr.number)", pr.headRefName ?? "", pr.author?.login ?? ""].joined(separator: " ").lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }

    @ViewBuilder func searchView(_ text: String) -> ViewContent {
        if text.trimmingCharacters(in: .whitespaces).count <= 2 {
            // The host filters these as you type.
            List(searchable: true) {
                Section("Waiting on your review") {
                    ForEach(shownReview) { pr in row(pr, showAuthor: true, palette: true) }
                }
                Section("Yours") {
                    ForEach(shownMine) { pr in row(pr, showAuthor: false, palette: true) }
                }
            }
        } else {
            // The pull requests already fetched answer at once, before GitHub
            // does, and stay when GitHub's search can't see them.
            let local = localMatches(text)
            let found = searchResults.filter { pr in !local.contains { $0.url == pr.url } }
            if local.isEmpty, found.isEmpty, let searchError {
                ContentUnavailableView("Search failed", symbol: "exclamationmark.triangle", message: searchError)
            } else if local.isEmpty, found.isEmpty {
                ContentUnavailableView("No pull requests", symbol: "magnifyingglass", message: "Nothing that involves you matches \"\(text)\"." + (coverage.first.map { " " + $0.message } ?? " Missing one from an organization? Settings › Missing pull requests? explains why and lets you add its repository."))
            } else {
                List {
                    if !local.isEmpty {
                        Section("In your lists") {
                            ForEach(local) { pr in row(pr, showAuthor: true, palette: true) }
                        }
                    }
                    if !found.isEmpty {
                        Section("On GitHub") {
                            ForEach(found) { pr in row(pr, showAuthor: true, palette: true) }
                        }
                    }
                    if let searchError { Row("Couldn't search GitHub", subtitle: searchError, symbol: "exclamationmark.triangle", key: "pr-search-error") }
                }
            }
        }
    }

    // MARK: Agents

    @ToolBuilder var tools: [AgentTool] {
        AgentTool("review_queue", description: "Pull requests waiting on my review, one per line") { _ in
            if !self.loaded { try await self.refresh(retryGh: false, wait: true) }
            if self.toReview.isEmpty && self.mine.isEmpty, let problem = self.lastError { return problem }
            return self.toReview.isEmpty ? "No pull requests are waiting on your review." : self.toReview.map { "\($0.id) \($0.title) by \($0.author?.login ?? "?") (\($0.url))" }.joined(separator: "\n")
        }
        AgentTool("my_issues", description: "Open GitHub issues assigned to me, one per line") { _ in
            if !self.loaded { try await self.refresh(retryGh: false, wait: true) }
            if self.issues.isEmpty, !self.issuesLoaded, let problem = self.issuesError ?? self.lastError { return problem }
            return self.issues.isEmpty ? "No open issues are assigned to you." : self.issues.map { "\($0.reference) \($0.title) (\($0.html_url))" }.joined(separator: "\n")
        }
        AgentTool("my_pull_requests", description: "My open pull requests with their checks and review state, one per line") { _ in
            if !self.loaded { try await self.refresh(retryGh: false, wait: true) }
            if self.toReview.isEmpty && self.mine.isEmpty, let problem = self.lastError { return problem }
            return self.mine.isEmpty ? "You have no open pull requests." : self.mine.map { pr in
                "\(pr.id) \(pr.title): checks \(pr.checks?.lowercased() ?? "none"), review \(pr.reviewDecision?.lowercased().replacingOccurrences(of: "_", with: " ") ?? "none")\(pr.mergeable == "CONFLICTING" ? ", has conflicts" : "") (\(pr.url))"
            }.joined(separator: "\n")
        }
    }
}
