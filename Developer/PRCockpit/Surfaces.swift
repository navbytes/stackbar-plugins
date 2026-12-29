import StackbarKit
import Foundation

extension PRCockpit {
    // MARK: Surfaces

    @ViewBuilder var menuBar: ViewContent {
        if lastError != nil && toReview.isEmpty && mine.isEmpty {
            Label("", symbol: "arrow.triangle.pull").role(.warning)
        } else if failingMine > 0 {
            Label("\(shownReview.count) · \(failingMine)✕", symbol: "arrow.triangle.pull").role(.critical)
        } else if shownReview.isEmpty {
            Label("", symbol: "arrow.triangle.pull").role(.secondary)
        } else {
            Label("\(shownReview.count)", symbol: "arrow.triangle.pull")
        }
    }

    var headline: String {
        if failingMine > 0 { return "\(failingMine) PR\(failingMine == 1 ? "" : "s") failing checks" }
        if !shownReview.isEmpty { return "\(shownReview.count) waiting on you" }
        return "All caught up"
    }

    @ViewBuilder var panel: ViewContent {
        VStack(spacing: Space.m) {
            if !loaded {
                loadingState
            } else if lastError != nil, toReview.isEmpty, mine.isEmpty, updatedAt == nil {
                problemState
            } else {
                PanelHeader(headline, subtitle: "\(shownMine.count) of yours open · " + fetchStatus, symbol: "arrow.triangle.pull", theme: theme) {
                    if (shownReview + shownMine).contains(where: isNew) {
                        IconButton("checkmark.circle", label: "Mark all as seen", theme: theme, prominence: .tinted) { self.markAllSeen() }
                    }
                    refreshButton
                }
                HeroCard(theme: theme, look: .glow) {
                    HStack(spacing: Space.l) {
                        HeroStat("To review", value: "\(shownReview.count)", theme: theme, live: !shownReview.isEmpty)
                        HeroStat("Mine", value: "\(shownMine.count)", theme: .neutral, symbol: "person.fill")
                        if failingMine > 0 {
                            HeroStat("Failing", value: "\(failingMine)", theme: .critical, symbol: "xmark.octagon.fill")
                        } else {
                            HeroStat("Ready", value: "\(shownMine.filter(\.readyToMerge).count)", theme: .success, symbol: "checkmark.seal.fill")
                        }
                        Spacer()
                    }
                }
                Picker("Show", options: tabs.map(label), selection: label(currentTab), style: .segmented) { chosen in
                    self.tab = (Self.tab(for: chosen, in: self.tabs) ?? .review).rawValue
                }
                if let lastError { Banner(lastError) }
                if currentTab != .inbox && currentTab != .issues { coverageBanners }
                if currentTab == .inbox {
                    if let inboxError { Banner(inboxError) }
                    if inbox.isEmpty {
                        if inboxError != nil {
                        } else if !inboxLoaded {
                            EmptyState("Loading your inbox…", symbol: "tray", message: "Asking GitHub for your notifications.", theme: .neutral)
                        } else {
                            EmptyState("Inbox zero", symbol: "tray", message: "No GitHub notifications.", theme: .success)
                        }
                    } else {
                        ActionButton("Mark All as Read", symbol: "checkmark.circle", theme: theme, key: "inbox-mark-all", confirm: markAllConfirm) { await self.markAllRead() }
                        List(inbox, searchable: true) { item in inboxRow(item) }
                    }
                } else if currentTab == .issues {
                    if let issuesError { Banner(issuesError) }
                    if shownIssues.isEmpty {
                        if issuesError != nil {
                        } else if !issuesLoaded {
                            EmptyState("Loading your issues…", symbol: "smallcircle.filled.circle", message: "Asking GitHub for the issues assigned to you.", theme: .neutral)
                        } else {
                            EmptyState("No issues assigned", symbol: "checkmark", message: "Open issues assigned to you show up here.", theme: .success)
                        }
                    } else {
                        List(shownIssues, searchable: true) { issue in issueRow(issue) }
                    }
                } else if currentTab == .mine {
                    list(shownMine, showAuthor: false, empty: ("Nothing of yours open", "Pull requests you open show up here."))
                    if mineTotal > 40 { Text("Showing the 40 most recently updated of \(mineTotal).").style(.caption).role(.secondary) }
                } else {
                    list(shownReview, showAuthor: true, empty: ("No reviews waiting", "Pull requests that ask for your review show up here."))
                    if reviewTotal > 40 { Text("Showing the 40 most recently updated of \(reviewTotal).").style(.caption).role(.secondary) }
                }
                if hiddenCount > 0 || !hiddenRepos.isEmpty {
                    ActionButton("Show \(hiddenCount) hidden", symbol: "eye", theme: theme, key: "unhide") {
                        self.snoozed = [:]
                        self.hiddenRepos = []
                    }
                }
            }
        }
    }

    /// Why GitHub refused, in words: an organization with SAML single
    /// sign-on refuses a token until it is authorized for that organization.
    static func refusal(_ status: Int, message: String) -> String {
        if message.localizedCaseInsensitiveContains("SAML") {
            return "Your organization uses single sign-on. On github.com, open Settings › Developer settings › Tokens, choose Configure SSO next to this token and authorize the organization."
        }
        // A GraphQL error comes with a 200 and says what was wrong itself.
        return status == 200 ? message : "GitHub said \(status): \(message). The token may need more access."
    }

    /// The first load: what is being fetched and, once it runs slow, for how
    /// long, instead of a bare "Checking…".
    @ViewBuilder var loadingState: ViewContent {
        PanelHeader("Pull requests", subtitle: fetchStatus, symbol: "arrow.triangle.pull", theme: theme)
        EmptyState("Loading your pull requests…", symbol: "arrow.triangle.2.circlepath",
                   message: fetchStarted.map { Date().timeIntervalSince($0) >= 6 } == true
                       ? "GitHub is slow to answer. PR Cockpit keeps trying for 20 seconds, then says what went wrong."
                       : "Asking GitHub for your reviews, your pull requests and your issues.",
                   theme: .neutral)
    }

    /// Refresh in the header: spins while a fetch runs, and a press starts
    /// one without waiting for it, so the panel stays usable.
    @ViewBuilder var refreshButton: ViewContent {
        if fetchStarted != nil {
            Image(systemName: "arrow.triangle.2.circlepath").symbolEffect(.rotate).foreground(theme.textPaint)
        } else {
            IconButton("arrow.clockwise", label: "Refresh", theme: theme) { try await self.refresh(retryGh: true) }
        }
    }

    /// What to show instead of the lists when none have loaded: the two ways
    /// to sign in, with why gh isn't in use, or why GitHub can't be reached.
    @ViewBuilder var problemState: ViewContent {
        if tokenMissing {
            EmptyState("Connect to GitHub", symbol: "person.badge.key.fill", message: connectMessage, theme: theme) {
                ActionButton("Try Again", symbol: "arrow.clockwise", theme: theme) { try await self.refresh(retryGh: true, wait: true) }
            }
        } else {
            EmptyState("Can't reach GitHub", symbol: "exclamationmark.triangle.fill", message: lastError, theme: .critical) {
                ActionButton("Try Again", symbol: "arrow.clockwise", theme: theme) { try await self.refresh(retryGh: true, wait: true) }
            }
        }
    }

    /// Fetches again after a setting changed what is fetched. Pull requests
    /// the new search brings in were there all along, so they are not
    /// announced as new review requests.
    func refetch() async throws {
        everRequested = []
        updatedAt = nil
        // A fetch already running didn't see the new setting: the one queued
        // after it starts quiet too.
        if fetching != nil { refetchQuiet = true }
        try await refresh()
    }

    /// Stackbar's Settings window, so the panel stays about the pull requests.
    @ViewBuilder var settings: ViewContent {
        Section("Sign-in") {
            Toggle("Sign in with gh", isOn: useGh) { on in
                self.useGh = on
                self.ghAnswer = nil
                try await self.refetch()
            }
            if useGh {
                Text("Uses the token of the gh command-line tool (gh auth login in Terminal) instead of a pasted GITHUB_TOKEN. gh's token usually has full repo access, more than a fine-grained token needs.").style(.caption).role(.secondary)
                if let tokenProblem { Text("Can't use gh: \(tokenProblem).").style(.caption).role(.warning) }
            } else {
                Text("Uses the GITHUB_TOKEN pasted in the panel or under Secrets below. Turn this on to use the gh command-line tool's sign-in instead, with nothing to paste.").style(.caption).role(.secondary)
            }
        }
        Section("What to show") {
            Toggle("Include requests to my teams", isOn: includeTeams) { on in
                self.includeTeams = on
                try await self.refetch()
            }
            Toggle("Include drafts to review", isOn: includeDrafts) { on in
                self.includeDrafts = on
                try await self.refetch()
            }
            Picker("Updated within", options: Self.ages.map(\.title), selection: (Self.ages.first { $0.days == recentDays } ?? Self.ages[0]).title) { chosen in
                self.recentDays = Self.ages.first { $0.title == chosen }?.days ?? 0
                try await self.refetch()
            }
            Text("Pull requests and issues nobody has touched for longer stay out of the lists, and fewer to fetch makes refreshing quicker.").style(.caption).role(.secondary)
        }
        Section("Missing pull requests?") {
            Text("GitHub's search leaves out pull requests this sign-in isn't let see, without saying so. Add a repository here and its open pull requests are read directly on every refresh: yours, and the ones asking you or your teams to review show up, and if GitHub refuses the repository, it says why.").style(.caption).role(.secondary)
            TextField("Always check a repository (owner/name)", text: "", key: "watch") { text in self.watch(text) }
            if let watchError { Text(watchError).style(.caption).role(.warning) }
            ForEach(watchedRepos) { name in
                Row(name, subtitle: watchedStatus(name), symbol: watchedErrors[name] == nil ? "eye" : "exclamationmark.triangle", key: "watched-\(name)")
                    .action("Stop checking") {
                        self.watchedRepos.removeAll { $0 == name }
                        self.watchedErrors[name] = nil
                        try await self.refetch()
                    }
            }
            ForEach(coverage.map(\.message)) { message in Text(message).style(.caption).role(.warning) }
            Text(signInCoverageHint).style(.caption).role(signInKind == "fine-grained" && !useGh ? .warning : .secondary)
        }
        Section("Clicking a pull request") {
            Picker("Click", options: ["Shows its checks", "Opens it in the browser"], selection: clickShowsChecks ? "Shows its checks" : "Opens it in the browser") { chosen in
                self.clickShowsChecks = chosen == "Shows its checks"
            }
            Text("Checks open under the pull request with why they failed, its deployments, and Re-run. ⌘↩ always opens the browser. Re-running needs Actions write: gh auth refresh -s workflow, or Actions write on a pasted fine-grained token.").style(.caption).role(.secondary)
            Toggle("Show checks in the palette's preview", isOn: previewChecks) { self.previewChecks = $0 }
            Text("Fetches the checks of your listed pull requests in the background, only for those whose checks changed, so the preview beside the palette shows them as you move through the list.").style(.caption).role(.secondary)
        }
        Section("Notifications") {
            Toggle("Notify me about changes", isOn: notifyChanges) { self.notifyChanges = $0 }
            Text("Review requests, approvals, changes requested, failing checks, ready to merge, merged and closed, and mentions in the inbox.").style(.caption).role(.secondary)
        }
        Section("Server") {
            Toggle("Use GitHub Enterprise Server", isOn: enterprise) { on in
                self.enterprise = on
                self.enterpriseServer = nil
                try await self.refetch()
            }
            if enterprise {
                LabeledContent("Server", value: enterpriseServer ?? "Not set: enter GITHUB_ENTERPRISE_URL")
                Text("Enter your server's address (https://github.example.com) as GITHUB_ENTERPRISE_URL, and a token from that server as GITHUB_TOKEN, or with Sign in with gh, gh auth login --hostname <that server>. Requests go to that server and no other.").style(.caption).role(.secondary)
            }
        }
        Section("GitHub inbox") {
            Toggle("Show the notifications inbox", isOn: showInbox) { on in
                self.showInbox = on
                if on { try await self.refresh() } else { self.inbox = [] }
            }
            Text("Mentions, issues and everything else GitHub notifies you about. Needs the notifications scope: gh auth refresh -s notifications; a fine-grained token can't read notifications.").style(.caption).role(.secondary)
            if let inboxError { Text(inboxError).style(.caption).role(.warning) }
        }
        Section("Repositories") {
            LabeledContent("Loaded", value: "\(repos.count)")
            Toggle("Include archived", isOn: includeArchived) { self.includeArchived = $0 }
            Picker("Copy clone URLs as", options: ["SSH", "HTTPS"], selection: cloneWith) { self.cloneWith = $0 }
            Button("Reload", symbol: "arrow.clockwise") { await self.loadRepos(force: true) }
            Text("Search GitHub Repositories in the palette opens any of them, or its pull requests, issues or Actions. Creating issues needs write access to issues (gh's usual repo scope covers it; a fine-grained token needs Issues write).").style(.caption).role(.secondary)
        }
        Section("Hidden repositories") {
            if hiddenRepos.isEmpty { Text("None. Hide one from a pull request's menu.").role(.secondary) }
            ForEach(hiddenRepos) { repo in
                Row(repo, symbol: "eye.slash", key: "hidden-\(repo)").action("Show again") { self.hiddenRepos.removeAll { $0 == repo } }
            }
        }
    }

    /// Both lists side by side in sections, since a window has the room.
    @ViewBuilder var window: ViewContent {
        if !loaded {
            loadingState
        } else if lastError != nil, toReview.isEmpty, mine.isEmpty, updatedAt == nil {
            problemState
        } else {
            windowContent
        }
    }

    @ViewBuilder var windowContent: ViewContent {
        if let lastError { Banner(lastError) }
        coverageBanners
        List(searchable: true) {
            Section("Waiting on your review (\(shownReview.count))") {
                ForEach(shownReview) { pr in rowWithChecks(pr, showAuthor: true, place: "window-") }
            }
            Section("Yours (\(shownMine.count))") {
                ForEach(shownMine) { pr in rowWithChecks(pr, showAuthor: false, place: "window-") }
            }
        }
        if !recentlyClosed.isEmpty {
            Section("Closed in the last two days") {
                ForEach(recentlyClosed) { pr in
                    Row(pr.title, subtitle: "\(pr.id) · \(Self.ago(pr.updatedAt))", symbol: pr.state == "MERGED" ? "arrow.triangle.merge" : "xmark.circle", key: "closed-\(pr.url)")
                        .badge(pr.state == "MERGED" ? "Merged" : "Closed", role: pr.state == "MERGED" ? .success : .secondary)
                        .action("Open in browser") { Stackbar.open(pr.url) }
                }
            }
        }
        if !(shownReview + shownMine).isEmpty {
            Section("Overview") {
                let states = mineByState
                if !states.isEmpty {
                    Chart("Your pull requests", values: states.map { Double($0.count) }, kind: .donut, role: .success, labels: states.map(\.name))
                }
                let ages = reviewAges
                if ages.contains(where: { $0 > 0 }) {
                    Chart("How long reviews have waited", values: ages, kind: .bar, role: ages.last ?? 0 > 0 ? .warning : .accent, labels: ["< 1 day", "1–3 days", "3–7 days", "> 1 week"])
                }
                let repos = Dictionary(grouping: shownReview, by: \.repo).map { (name: $0.key, count: $0.value.count) }.sorted { $0.count > $1.count }.prefix(6)
                if repos.count > 1 {
                    Chart("To review, by repository", values: repos.map { Double($0.count) }, kind: .donut, labels: repos.map { $0.name.split(separator: "/").last.map(String.init) ?? $0.name })
                }
                if history.count > 1 {
                    Chart("Review queue over time", values: history, kind: .area)
                }
            }
        }
    }

    /// Your open pull requests by where they stand, for the overview donut.
    var mineByState: [(name: String, count: Int)] {
        func state(_ pr: PullRequest) -> String {
            if pr.isDraft { return "Draft" }
            if pr.readyToMerge { return "Ready to merge" }
            if pr.checksFailed { return "Checks failing" }
            if pr.reviewDecision == "CHANGES_REQUESTED" { return "Changes requested" }
            if pr.reviewDecision == "APPROVED" { return "Approved" }
            return "Waiting for review"
        }
        let order = ["Ready to merge", "Approved", "Waiting for review", "Changes requested", "Checks failing", "Draft"]
        let counts = Dictionary(grouping: shownMine, by: state).mapValues(\.count)
        return order.compactMap { name in counts[name].map { (name, $0) } }
    }

    /// Review requests by how long since they last changed: under a day,
    /// 1–3 days, 3–7 days, over a week.
    var reviewAges: [Double] {
        var buckets = [0.0, 0, 0, 0]
        for pr in shownReview {
            let days = Date().timeIntervalSince(pr.updatedAt) / 86400
            buckets[days < 1 ? 0 : days < 3 ? 1 : days < 7 ? 2 : 3] += 1
        }
        return buckets
    }

    @ViewBuilder var widget: ViewContent {
        VStack(spacing: Space.s) {
            HStack(spacing: Space.s) {
                StatTile("To review", value: "\(shownReview.count)", theme: theme, emphasized: !shownReview.isEmpty)
                StatTile("Mine", value: "\(shownMine.count)")
                if failingMine > 0 {
                    StatTile("Failing", value: "\(failingMine)", theme: .critical, emphasized: true)
                } else {
                    StatTile("Ready", value: "\(shownMine.filter(\.readyToMerge).count)", theme: .success, emphasized: shownMine.contains(where: \.readyToMerge))
                }
            }
            if let pr = shownReview.first {
                VStack(spacing: 0) {
                    Text(pr.title).typography(.headline)
                    Text("\(pr.repo.split(separator: "/").last.map(String.init) ?? pr.repo)\(pr.author.map { " · by \($0.login)" } ?? "") · \(Self.ago(pr.updatedAt))").role(.secondary).typography(.caption)
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true)
    }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small:
            VStack(spacing: Space.xs) {
                Text("TO REVIEW").typography(.overline).foreground(theme.textPaint)
                Text("\(shownReview.count)").typography(Typography(size: 36, weight: .bold, design: .rounded, monospacedDigit: true))
                HStack(spacing: Space.xs) {
                    Text("\(shownMine.count) mine").role(.secondary).typography(.caption)
                    if failingMine > 0 {
                        Text("· \(failingMine) failing").role(.critical).typography(.caption)
                    } else if shownMine.contains(where: \.readyToMerge) {
                        Text("· \(shownMine.filter(\.readyToMerge).count) ready").role(.success).typography(.caption)
                    }
                }
                Spacer(minLength: 0)
                if let pr = shownReview.first ?? shownMine.first {
                    Text(pr.title).typography(.caption)
                } else {
                    Text("All caught up").role(.secondary).typography(.caption)
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .leading)
        case .medium:
            widget
        case .large:
            let featured = Array((shownReview + shownMine).prefix(5))
            VStack(spacing: Space.s) {
                HStack(spacing: Space.s) {
                    StatTile("To review", value: "\(shownReview.count)", theme: theme, emphasized: !shownReview.isEmpty)
                    StatTile("Mine", value: "\(shownMine.count)")
                    if failingMine > 0 {
                        StatTile("Failing", value: "\(failingMine)", theme: .critical, emphasized: true)
                    } else {
                        StatTile("Ready", value: "\(shownMine.filter(\.readyToMerge).count)", theme: .success, emphasized: shownMine.contains(where: \.readyToMerge))
                    }
                }
                if featured.isEmpty {
                    EmptyState("All caught up", symbol: "checkmark", message: "No open pull requests waiting.", theme: .success)
                } else {
                    VStack(spacing: Space.xs) {
                        ForEach(featured) { pr in
                            let repo = pr.repo.split(separator: "/").last.map(String.init) ?? pr.repo
                            let badge: (String, Role) = pr.checksFailed ? ("Failing", .critical) : pr.readyToMerge ? ("Ready", .success) : pr.isDraft ? ("Draft", .secondary) : ("Review", .accent)
                            Row(pr.title, subtitle: "\(repo)\(pr.author.map { " · \($0.login)" } ?? "") · \(Self.ago(pr.updatedAt))", symbol: "arrow.triangle.pull", key: "widget-pr-\(pr.url)")
                                .badge(badge.0, role: badge.1)
                                .action("Open in browser") { Stackbar.open(pr.url) }
                        }
                    }
                }
            }
            .frame(fillWidth: true, fillHeight: true)
        }
    }

    var tabs: [Tab] { showInbox ? Tab.allCases : [.review, .mine, .issues] }

    var currentTab: Tab {
        let chosen = Tab(rawValue: tab) ?? .review
        return tabs.contains(chosen) ? chosen : .review
    }

    /// The tab a picker label names.
    nonisolated static func tab(for label: String, in tabs: [Tab]) -> Tab? {
        tabs.first { label == $0.title }
    }

    /// The tab's name. No count: StackbarKit drops a choice that isn't one
    /// of the options last drawn, so a count that changed between the
    /// drawing and the click ("Mine 3" became "Mine 4") lost the click. The
    /// counts are on the hero card and in each list instead.
    func label(_ tab: Tab) -> String { tab.title }

    @ViewBuilder func list(_ prs: [PullRequest], showAuthor: Bool, empty: (String, String)) -> ViewContent {
        if prs.isEmpty {
            if lastError == nil { EmptyState(empty.0, symbol: "checkmark", message: empty.1, theme: .success) }
        } else {
            List(prs, searchable: true) { pr in rowWithChecks(pr, showAuthor: showAuthor) }
        }
    }

}
