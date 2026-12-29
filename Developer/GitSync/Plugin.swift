import StackbarKit
import Foundation

/// Which of your local git repositories are behind their remote, ahead of
/// it, diverged or holding uncommitted changes, with the safe ones updated in
/// one click.
///
/// You choose the folders your code lives in (Stackbar asks with an Open
/// panel, and `git` may then run only there). It finds the repositories in
/// them, groups linked worktrees under their repository, and checks each with
/// `git status --porcelain=v2 --branch`, which reads only local state. Fetches
/// run on their own every so often, a few repositories per minute, and never
/// touch your working tree. Pulls are fast-forward only unless you choose
/// rebase, a repository with uncommitted changes is skipped unless you choose
/// otherwise, and nothing is ever force-pushed.
@main
final class GitSync: StackbarPlugin {
    static let manifest = Manifest(
        id: "io.navbytes.stackbar.plugins.git-sync",
        name: "Git Sync",
        version: "1.4.2",
        summary: "Which local repositories are behind or ahead of their remote, with the safe ones updated in one click.",
        surfaces: [.menuBar, .panel, .window, .widget, .settings],
        triggers: [.launch, .every(.seconds(60)), .wake],
        capabilities: [.run(commands: ["git", "find"]), .sshAgent, .openURLs(schemes: ["*"])],
        minimumStackbar: "0.90.0",
        homepage: "https://github.com/navbytes/stackbar-plugins/tree/main/Developer/GitSync",
        accent: .green,
        symbol: "arrow.triangle.branch"
    )

    // MARK: Model

    /// One working tree: the repository's main checkout or a linked worktree.
    struct Worktree: Equatable, Identifiable, Codable {
        var path: String
        var branch: String?
        var upstream: String?
        var ahead = 0
        var behind = 0
        /// Changed tracked files; nil when the worktree is outside the
        /// folders you chose, so it can't be checked.
        var changes: Int?
        var conflicts = 0
        var isMain = false
        var locked = false
        /// Its folder is gone (`git worktree prune` cleans it up).
        var missing = false
        /// The upstream branch was deleted on the remote.
        var upstreamGone = false
        /// Its branch is merged into the default branch.
        var merged = false
        /// When its branch tip was committed.
        var lastCommit: Date?
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
        var isDirty: Bool { (changes ?? 0) > 0 || conflicts > 0 }
        var madeByAgent: Bool { GitSync.agentMarkers.contains { path.contains($0) } }
        /// A branch that was pushed and is merged, or whose remote branch was
        /// deleted (as after a merged pull request). A branch never pushed
        /// counts as neither, so a worktree just made is never offered.
        var removable: Bool { !isMain && !locked && !missing && changes == 0 && conflicts == 0 && (upstreamGone || (merged && upstream != nil)) && ahead == 0 }
    }

    /// One local branch, for the window's all-branches view.
    struct Branch: Equatable, Identifiable, Codable {
        var name: String
        var upstream: String?
        var ahead = 0
        var behind = 0
        var gone = false
        var merged = false
        var id: String { name }
    }

    struct Repository: Equatable, Identifiable, Codable {
        /// The main checkout's folder (or the first worktree found, for a
        /// repository whose main checkout is elsewhere).
        var path: String
        /// The shared `.git` folder, which identifies the repository.
        var commonDir: String
        var worktrees: [Worktree] = []
        var branches: [Branch] = []
        var remoteURL: String?
        var defaultBranch: String?
        var problem: String?
        var id: String { commonDir }
        var name: String { (path as NSString).lastPathComponent }
        var main: Worktree? { worktrees.first { $0.isMain } ?? worktrees.first }
        var linked: [Worktree] { worktrees.filter { !$0.isMain } }
    }

    enum State: Int, CaseIterable, Comparable {
        case conflicts, diverged, behind, ahead, dirty, noUpstream, upToDate, problem
        static func < (a: State, b: State) -> Bool { a.rawValue < b.rawValue }
        var title: String {
            switch self {
            case .conflicts: return "Conflicts"
            case .diverged: return "Diverged"
            case .behind: return "Behind"
            case .ahead: return "Not pushed"
            case .dirty: return "Uncommitted changes"
            case .noUpstream: return "No upstream"
            case .upToDate: return "Up to date"
            case .problem: return "Can't check"
            }
        }
    }

    static func state(of tree: Worktree?) -> State {
        guard let tree else { return .problem }
        if tree.conflicts > 0 { return .conflicts }
        if tree.ahead > 0 && tree.behind > 0 { return .diverged }
        if tree.behind > 0 { return .behind }
        if tree.ahead > 0 { return .ahead }
        if tree.isDirty { return .dirty }
        if tree.upstream == nil || tree.upstreamGone { return .noUpstream }
        return .upToDate
    }

    func state(_ repo: Repository) -> State {
        repo.problem != nil ? .problem : Self.state(of: repo.main)
    }

    /// Paths that coding agents keep their worktrees under.
    nonisolated static let agentMarkers = ["/.claude/worktrees/", "/.worktrees/", "/conductor/", "/.codex/", "/.cursor/worktrees/"]

    // MARK: State

    var repositories: [Repository] = []
    var scannedAt: Date?
    /// The folders the last scan looked in; a change scans again.
    var scannedFolders: [String] = []
    var checkedAt: Date?
    var loaded = false
    var busy: String?
    var lastResult: String?
    var problem: String?
    /// The folders Stackbar lets git run in, from `grantedFolders()`.
    var folders: [String] = []
    /// The repository whose incoming commits and worktrees are open.
    var expanded: String?
    /// Incoming commits by repository, "abc1234 message", newest first.
    var incoming: [String: [String]] = [:]

    /// How deep to look in each folder, by path; 2 when not set.
    @Stored("depths") var depths: [String: Int] = [:]
    @Stored("hidden") var hidden: [String] = []
    /// When Git Sync last fetched each repository, by its `.git` folder.
    @Stored("fetchedAt") var fetchedAt: [String: Date] = [:]
    /// Minutes between fetches; 0 fetches only when asked.
    @Stored("fetchMinutes") var fetchMinutes = 15
    /// "ff" (fast-forward only) or "rebase".
    @Stored("pullMode") var pullMode = "ff"
    /// "skip", "stash" or "ask".
    @Stored("dirtyMode") var dirtyMode = "skip"
    @Stored("allBranches") var allBranches = false
    /// "behind", "always" or "never".
    @Stored("menuBarMode") var menuBarMode = "behind"
    @Stored("countAhead") var countAhead = false
    /// Bundle ids; "" is Finder.
    @Stored("editor") var editor = ""
    @Stored("terminal") var terminal = "com.apple.Terminal"
    /// "off", "behind" or "diverged".
    @Stored("notifyMode") var notifyMode = "off"
    @Stored("showWorktrees") var showWorktrees = true
    @Stored("updateWorktrees") var updateWorktrees = true
    /// "sibling" (next to the repository), "inside" (a .worktrees folder in
    /// it) or "folder" (`worktreeFolder`).
    @Stored("worktreePlace") var worktreePlace = "sibling"
    @Stored("worktreeFolder") var worktreeFolder = ""
    /// Repositories behind at the last check, for notifications.
    @Stored("wasBehind") var wasBehind: [String] = []

    let theme = Theme.green
    /// A check started behind a view is running.
    var rechecking = false
}
