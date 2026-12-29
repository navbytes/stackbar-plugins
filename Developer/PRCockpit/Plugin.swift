import StackbarKit
import Foundation

/// Your pull requests and the ones waiting on your review, with CI and review
/// state, in the menu bar; the issues assigned to you; and your repositories
/// and new issues from the palette. (The separate GitHub plugin is now part
/// of this one.)
///
/// One GraphQL request a refresh fetches both lists with their checks, review
/// decision and merge conflicts, alongside (not after) the issues and inbox
/// requests, so a refresh is as slow as the slowest of them. Clicks wait for a
/// running refresh, so keeping it short keeps switching tabs quick. A setting
/// limits the lists to what changed in the last few days. It tells you when
/// someone asks for your review, and when one of your own PRs is approved, gets changes requested,
/// or its checks fail. It signs in one of two ways, chosen on the Settings
/// page: a `GITHUB_TOKEN` secret pasted in the panel or on the Settings page
/// (the default), or the gh command-line tool (the host runs
/// `gh auth token`, kept for five minutes, not once per request). Only the
/// chosen one is read. Every request goes through the host to the one
/// declared domain. For GitHub Enterprise Server, turn it on in Settings
/// and enter the server as `GITHUB_ENTERPRISE_URL`: requests then go to that
/// server and no other, with a token for that server.
@main
final class PRCockpit: StackbarPlugin {
    static let manifest = Manifest(
        id: "io.navbytes.stackbar.pr-cockpit",
        name: "PR Cockpit",
        version: "1.22.0",
        summary: "Your pull requests, reviews and issues with CI and review state, and your repositories a keystroke away.",
        surfaces: [.menuBar, .panel, .window, .widget, .settings],
        triggers: [.launch, .every(.seconds(20)), .wake],
        capabilities: [.network("api.github.com"), .secret(name: "GITHUB_TOKEN"), .run(commands: ["gh"]), .userServer(secret: "GITHUB_ENTERPRISE_URL")],
        minimumStackbar: "0.90.0-beta.2",
        homepage: "https://github.com/navbytes/stackbar-plugins/tree/main/Developer/PRCockpit",
        accent: .violet,
        symbol: "arrow.triangle.pull"
    )


    var toReview: [PullRequest] = []
    /// The token and server the lists were fetched with. A change means
    /// another account, so what was loaded for the old one is dropped.
    var credentials: String?
    /// Every review request listed since launch, so one that drops out of the
    /// age window and comes back with new activity isn't announced as new.
    var everRequested: Set<String> = []
    var mine: [PullRequest] = []
    /// How many pull requests each list matches on GitHub, which can be more
    /// than the 40 fetched.
    var reviewTotal = 0
    var mineTotal = 0
    var lastError: String?
    var updatedAt: Date?
    var loaded = false
    @Stored("tab") var tab = Tab.review.rawValue
    @Stored("includeTeams") var includeTeams = true
    @Stored("includeDrafts") var includeDrafts = false
    @Stored("notify") var notifyChanges = true
    @Stored("history") var history: [Double] = []
    /// When you last looked at each pull request (by URL), to mark new activity.
    @Stored("seen") var seen: [String: Date] = [:]
    @Stored("seenStarted") var seenStarted = false
    /// The last state each notification announced, by `<id> <topic>`, so a
    /// state GitHub briefly loses and finds again (mergeable going UNKNOWN
    /// after the base branch moves, checks going PENDING, search lagging
    /// behind a merge) is not announced twice.
    @Stored("announced") var announced: [String: String] = [:]
    /// Hidden until they change: URL to the update time they were snoozed at.
    @Stored("snoozed") var snoozed: [String: Date] = [:]
    @Stored("hiddenRepos") var hiddenRepos: [String] = []
    @Stored("showInbox") var showInbox = false
    /// GitHub Enterprise Server instead of github.com.
    @Stored("enterprise") var enterprise = false
    /// How the plugin signs in: a pasted `GITHUB_TOKEN` (the default) or the
    /// gh command-line tool. Only the chosen source is read, so a gh user
    /// isn't asked for a secret and a pasted read-only token is never
    /// swapped for gh's broader one.
    @Stored("useGh") var useGh = false
    /// The Enterprise server, `https://github.example.com`, from GITHUB_ENTERPRISE_URL.
    var enterpriseServer: String?
    /// Only pull requests and issues updated in this many days; 0 for any age.
    @Stored("recentDays") var recentDays = 0
    var inbox: [InboxItem] = []
    var inboxError: String?
    /// Whether the inbox has loaded once, so an empty one still has a
    /// "before" to compare a new mention against.
    var inboxLoaded = false
    /// When the inbox was last fetched for the palette.
    var inboxFetched: Date?
    var recentlyClosed: [PullRequest] = []
    var issues: [Issue] = []
    var issuesError: String?
    var issuesLoaded = false
    @Stored("repos") var repos: [Repo] = []
    @Stored("reposLoaded") var reposLoaded: Date? = nil
    @Stored("recentRepos") var recentRepos: [String] = []
    @Stored("includeArchived") var includeArchived = false
    @Stored("cloneWith") var cloneWith = "SSH"
    var repoResults: [Repo] = []
    var reposError: String?
    /// When the repository list was last requested, success or not.
    var reposAttempted: Date?
    /// GitHub repository searches already made, by query, so typing back over
    /// the same text asks nothing; and why the last one failed.
    var repoSearches: [String: (items: [Repo], at: Date)] = [:]
    /// A cached search answers for this long.
    static let repoSearchTTL: TimeInterval = 300
    /// The token and server the repository list was last requested with: a
    /// change retries at once instead of waiting out the pause.
    var reposCredentials: String?
    var repoSearchError: String?
    var formError: String?
    var created: String?

    // MARK: Checks state

    /// Each pull request's checks and deployments, by URL, once fetched.
    var details: [String: PRDetails] = [:]
    /// Why fetching a pull request's checks failed, by URL.
    var detailErrors: [String: String] = [:]
    /// The pull request whose checks are open in the panel or window, and
    /// when it was opened: running checks are followed for 10 minutes.
    var expanded: String?
    var expandedAt: Date?
    /// Pull requests whose passing checks are all listed, not summed up.
    var showAllPassed: Set<String> = []
    /// When the lists were last fetched; the 20-second timer only follows
    /// open checks in between.
    var listsFetched: Date?
    /// A click on a pull request opens its checks (or the browser, as before).
    @Stored("clickShowsChecks") var clickShowsChecks = true
    /// Fetch the listed pull requests' checks in the background, so the
    /// palette's preview shows them as you move through the list.
    @Stored("previewChecks") var previewChecks = true
    /// What each pull request looked like (updated, rollup) when its checks
    /// were fetched; a change means they're worth fetching again.
    var checksStamp: [String: String] = [:]

    /// github.com's API, or the Enterprise server's (`/api/v3` and `/api/graphql`).
    var apiBase: String { enterprise ? (enterpriseServer ?? "") + "/api/v3" : "https://api.github.com" }
    var graphqlURL: String { enterprise ? (enterpriseServer ?? "") + "/api/graphql" : "https://api.github.com/graphql" }

    /// Reads the Enterprise server once it's turned on. Only then, so people
    /// on github.com are never asked for it.
    func loadEnterpriseServer() async throws -> Bool {
        guard enterprise else { return true }
        if enterpriseServer == nil {
            var text = try await Stackbar.secret("GITHUB_ENTERPRISE_URL")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            while text.hasSuffix("/") { text.removeLast() }
            if text.hasSuffix("/api/v3") { text.removeLast("/api/v3".count) }
            if !text.isEmpty, !text.contains("://") { text = "https://" + text }
            enterpriseServer = text.isEmpty ? nil : text
        }
        return enterpriseServer != nil
    }

    /// Notes which account the next request is for. A token or server change
    /// starts over, so the new account's lists aren't announced as news.
    func noteCredentials(_ token: String) {
        let current = token + "|" + apiBase
        if let credentials, credentials != current { resetForNewAccount() }
        credentials = current
    }

    func resetForNewAccount() {
        everRequested = []; updatedAt = nil; toReview = []; mine = []; recentlyClosed = []; reviewTotal = 0; mineTotal = 0
        issues = []; issuesLoaded = false; issuesFetched = nil; inbox = []; inboxLoaded = false; inboxFetched = nil
        searchResults = []; searchedText = nil; repoSearches = [:]; repoResults = []
        repos = []; reposLoaded = nil; history = []; seenStarted = false; seen = [:]; snoozed = [:]; announced = [:]
        details = [:]; detailErrors = [:]; checksStamp = [:]; expanded = nil
        ghAnswer = nil; myTeams = nil; coverage = []; coverageChecked = nil; watchedErrors = [:]; watchedCounts = [:]
    }


    // MARK: Sign-in, fetch, watched repos & search state

    /// The gh command-line tool's answer for one host, and when it was
    /// asked: the token it printed, or why it couldn't. Kept five minutes,
    /// a failure too, so a refresh with its parallel requests, and a
    /// search's typing, run gh once per stretch of requests instead of once
    /// per request. An explicit refresh (Try Again, the Refresh command)
    /// forgets it, so signing in takes effect at once.
    var ghAnswer: (token: String?, problem: String?, host: String, at: Date)?
    static let tokenTTL: TimeInterval = 300

    /// Why gh can't serve a token (it isn't installed, or isn't signed in),
    /// while gh is the chosen sign-in. Nil otherwise.
    var tokenProblem: String?

    /// True when the chosen sign-in has no token, so the problem state says
    /// how to connect instead of showing empty lists.
    var tokenMissing = false

    /// The fetch running in the background. The plugin handles one message
    /// at a time, so a refresh that waited for GitHub held up every click
    /// behind it (a tab switch could hang for as long as GitHub took). Now a
    /// refresh starts the fetch and waits at most `clickWait` for it; what
    /// arrives later shows on the next render (the 20-second timer, a click,
    /// or opening the panel).
    var fetching: Task<Void, Never>?
    /// A lists fetch asked for while one ran, maybe with settings it didn't
    /// see: it runs once the current one ends, forgetting gh's answer first
    /// when `refetchRetriesGh`.
    var refetchQueued = false
    var refetchRetriesGh = false
    var refetchQuiet = false
    /// When the running lists fetch started, and the parts still on their
    /// way, in the order they're named: what the panel says it's waiting for.
    var fetchStarted: Date?
    var waitingOn: [String] = []

    /// Repositories whose open pull requests are read straight from GitHub on
    /// every refresh, beside the searches, as `owner/name`. GitHub's search
    /// leaves out, without a word, pull requests the token isn't let see (an
    /// organization's single sign-on, an OAuth app such as gh's it hasn't
    /// approved); a repository asked for by name says why instead, and a
    /// pull request search hasn't caught up with yet still shows.
    @Stored("watchedRepos") var watchedRepos: [String] = []
    /// Why each watched repository couldn't be read, by name.
    var watchedErrors: [String: String] = [:]
    /// How many open pull requests each watched repository had, by name.
    var watchedCounts: [String: Int] = [:]
    /// Your teams as `org/slug`, lowercased, for review requests to a team in
    /// a watched repository; and when they were read.
    var myTeams: (slugs: Set<String>, at: Date)?
    /// Why the coverage check thinks pull requests are missing, with the page
    /// that fixes each, shown above the lists. Empty when nothing is known.
    var coverage: [CoverageNote] = []
    /// When the coverage check last ran: it runs every half hour, on Try
    /// Again or Refresh, and after a sign-in change.
    var coverageChecked: Date?
    /// The kind of token in use (fine-grained, classic, oauth…), from the last coverage check.
    var signInKind: String?
    /// Organization names by id, for the single sign-on header's ids.
    var orgNames: [Int: String] = [:]

    /// Why the last repository typed in Settings wasn't added.
    var watchError: String?

    /// Lists a view is reading again behind what it shows.
    var reloadingViews: Set<String> = []

    /// Files changed, by pull request URL, and when they were fetched.
    var changedFiles: [String: (files: [ChangedFile], at: Date)] = [:]
    var filesProblem: [String: String] = [:]

    /// When the assigned issues were last fetched, for `loadIssues(maxAge:)`.
    var issuesFetched: Date?

    let theme = Theme.violet

    var searchResults: [PullRequest] = []
    var searchError: String?
    /// The text `searchResults` answers, so the same text isn't asked twice.
    var searchedText: String?
}
