import StackbarKit
import Foundation

extension GitSync {
    // MARK: Running git

    /// Every git run: no prompts (a password prompt would hang until the
    /// timeout), SSH that gives up instead of asking, no lock on the index
    /// while you work, and no colour.
    static let gitEnvironment = [
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_SSH_COMMAND": "ssh -o BatchMode=yes -o ConnectTimeout=15",
        "GIT_OPTIONAL_LOCKS": "0",
        "LC_ALL": "C",
    ]

    struct GitFailure: Error, CustomStringConvertible {
        let description: String
    }

    /// Runs git in `folder` and returns its output, or throws its error.
    @discardableResult
    func git(_ arguments: [String], in folder: String, timeout: Int = 30) async throws -> String {
        let result = try await Stackbar.run("git", ["-c", "color.ui=false"] + arguments, workingDirectory: folder, environment: Self.gitEnvironment, timeout: .seconds(timeout))
        if result.timedOut { throw GitFailure(description: "git \(arguments.first ?? "") took longer than \(timeout) s") }
        guard result.succeeded else {
            let text = (result.errorText.isEmpty ? result.text : result.errorText).trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitFailure(description: Self.explain(text))
        }
        return result.text
    }

    /// git's error in fewer words, and what to do about the common ones.
    static func explain(_ text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("permission denied (publickey)") || lower.contains("could not read from remote") {
            return "The remote refused your SSH key. Check that your SSH agent has it (ssh-add -l)."
        }
        if lower.contains("terminal prompts disabled") || lower.contains("could not read username") || lower.contains("authentication failed") {
            return "The remote asked for a password. Sign in once with git in a terminal so the Keychain remembers it."
        }
        if lower.contains("could not resolve host") || lower.contains("connection timed out") || lower.contains("network is unreachable") {
            return "Can't reach the remote. Are you offline?"
        }
        if lower.contains("not possible to fast-forward") || lower.contains("diverging") { return "Your branch and its remote have both moved on. Merge or rebase it yourself." }
        if lower.contains("would be overwritten") { return "Your uncommitted changes would be overwritten. Commit or stash them first." }
        if lower.contains("xcode-select") || lower.contains("command line tools") { return "git needs the Xcode Command Line Tools: run xcode-select --install." }
        let first = text.split(separator: "\n").first { !$0.hasPrefix("hint:") }.map(String.init) ?? text
        return first.isEmpty ? "git failed" : String(first.prefix(300))
    }

    /// Runs `body` for every item, at most `width` at a time (the host runs
    /// four commands at once; one is left for clicks).
    func each<Item: Sendable, Result: Sendable>(_ items: [Item], width: Int = 3, _ body: @escaping @Sendable @MainActor (Item) async -> Result) async -> [Result] {
        var results: [(Int, Result)] = []
        await withTaskGroup(of: (Int, Result).self) { group in
            var next = 0
            func add() {
                guard next < items.count else { return }
                let index = next, item = items[index]
                next += 1
                group.addTask { (index, await body(item)) }
            }
            for _ in 0..<min(width, items.count) { add() }
            for await result in group {
                results.append(result)
                add()
            }
        }
        return results.sorted { $0.0 < $1.0 }.map(\.1)
    }

    // MARK: Parsing (static, so tests and previews don't need git)

    struct Status: Equatable {
        var branch: String?
        var upstream: String?
        var ahead = 0
        var behind = 0
        var changes = 0
        var conflicts = 0
    }

    /// `git status --porcelain=v2 --branch`.
    static func parseStatus(_ text: String) -> Status {
        var status = Status()
        for line in text.split(separator: "\n") {
            if line.hasPrefix("# branch.head ") {
                let head = String(line.dropFirst("# branch.head ".count))
                status.branch = head == "(detached)" ? nil : head
            } else if line.hasPrefix("# branch.upstream ") {
                status.upstream = String(line.dropFirst("# branch.upstream ".count))
            } else if line.hasPrefix("# branch.ab ") {
                for part in line.dropFirst("# branch.ab ".count).split(separator: " ") {
                    if part.hasPrefix("+") { status.ahead = Int(part.dropFirst()) ?? 0 }
                    if part.hasPrefix("-") { status.behind = Int(part.dropFirst()) ?? 0 }
                }
            } else if line.hasPrefix("u ") {
                status.conflicts += 1
            } else if line.hasPrefix("1 ") || line.hasPrefix("2 ") {
                status.changes += 1
            }
        }
        return status
    }

    /// `git worktree list --porcelain`: each worktree's path, branch and flags.
    static func parseWorktrees(_ text: String) -> [Worktree] {
        var trees: [Worktree] = []
        var current: Worktree?
        var bare = false
        func finish() {
            if let tree = current, !bare { trees.append(tree) }
            current = nil
            bare = false
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("worktree ") {
                finish()
                current = Worktree(path: String(line.dropFirst("worktree ".count)))
            } else if line.hasPrefix("branch ") {
                let ref = String(line.dropFirst("branch ".count))
                current?.branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
            } else if line == "bare" {
                bare = true
            } else if line.hasPrefix("locked") {
                current?.locked = true
            } else if line.hasPrefix("prunable") {
                current?.missing = true
            } else if line.isEmpty {
                finish()
            }
        }
        finish()
        if !trees.isEmpty { trees[0].isMain = true }
        return trees
    }

    /// `git for-each-ref` with name, upstream, track and tip date, tab-separated.
    static func parseBranches(_ text: String) -> [(branch: Branch, date: Date?)] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let name = fields.first, !name.isEmpty else { return nil }
            var branch = Branch(name: name)
            if fields.count > 1, !fields[1].isEmpty { branch.upstream = fields[1] }
            if fields.count > 2 {
                let track = fields[2].trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                if track.contains("gone") { branch.gone = true }
                for part in track.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                    if part.hasPrefix("ahead ") { branch.ahead = Int(part.dropFirst(6)) ?? 0 }
                    if part.hasPrefix("behind ") { branch.behind = Int(part.dropFirst(7)) ?? 0 }
                }
            }
            let date = fields.count > 3 ? Double(fields[3]).map { Date(timeIntervalSince1970: $0) } : nil
            return (branch, date)
        }
    }

    /// The web page for a remote URL: git@github.com:o/r.git and
    /// https://github.com/o/r.git both give https://github.com/o/r.
    static func webURL(_ remote: String) -> String? {
        var text = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix(".git") { text.removeLast(4) }
        if text.hasPrefix("git@"), let colon = text.firstIndex(of: ":") {
            return "https://" + text[text.index(text.startIndex, offsetBy: 4)..<colon] + "/" + text[text.index(after: colon)...]
        }
        if text.hasPrefix("ssh://") {
            text.removeFirst(6)
            if let at = text.firstIndex(of: "@") { text = String(text[text.index(after: at)...]) }
            if let colon = text.firstIndex(of: ":"), let slash = text.firstIndex(of: "/"), colon < slash { text.removeSubrange(colon..<slash) }
            return "https://" + text
        }
        if text.hasPrefix("https://") || text.hasPrefix("http://") {
            if let at = text.firstIndex(of: "@"), let scheme = text.range(of: "://"), at > scheme.upperBound { text.removeSubrange(scheme.upperBound...at) }
            return text
        }
        return nil
    }

    // MARK: Refresh

    func refresh() async throws {
        defer { loaded = true }
        let reason = Stackbar.refreshReason
        if reason != .interval { lastResult = nil }
        folders = (try? await Stackbar.grantedFolders()) ?? folders
        let stale = scannedAt.map { Date().timeIntervalSince($0) > 3600 } ?? true
        if reason != .interval || stale || folders != scannedFolders {
            await scan()
        }
        if reason == .interval, let checkedAt, Date().timeIntervalSince(checkedAt) < 110 {
            await fetchDue(limit: 4)
            return
        }
        await checkAll()
        if reason != .launch { await fetchDue(limit: reason == .wake ? 6 : 4) }
    }

    /// Finds the repositories in every chosen folder and groups worktrees.
    func scan() async {
        problem = nil
        scannedFolders = folders
        guard !folders.isEmpty else { repositories = []; scannedAt = Date(); return }
        let skip = ["node_modules", ".build", "Pods", "vendor", "DerivedData", "Carthage", ".venv"]
        var pruned: [String] = ["("]
        for (index, name) in skip.enumerated() { pruned += (index == 0 ? [] : ["-o"]) + ["-name", name] }
        pruned += [")", "-prune", "-o", "-name", ".git", "-print", "-prune"]
        let found: [[String]] = await each(folders) { folder in
            let depth = max(1, min(4, self.depths[folder] ?? 2))
            guard let result = try? await Stackbar.run("find", [".", "-maxdepth", "\(depth + 1)"] + pruned, workingDirectory: folder, timeout: .seconds(30)) else { return [] }
            return result.text.split(separator: "\n").map { line in
                let relative = String(line.dropFirst(2).dropLast(5))   // "./a/b/.git" → "a/b"
                return line == "./.git" ? folder : folder + "/" + relative
            }
        }
        let candidates = Array(Set(found.flatMap { $0 })).sorted()
        // Each candidate's shared .git folder: worktrees of one repository
        // share it. Submodules (whose .git lives under .git/modules) are left
        // to their parent.
        let identified: [(String, String)?] = await each(candidates) { path in
            guard let text = try? await self.git(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: path, timeout: 10) else { return nil }
            let common = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !common.contains("/.git/modules/") else { return nil }
            return (path, common)
        }
        var byCommon: [String: [String]] = [:]
        for case let (path, common)? in identified { byCommon[common, default: []].append(path) }
        let old = Dictionary(repositories.map { ($0.commonDir, $0) }, uniquingKeysWith: { first, _ in first })
        repositories = byCommon.map { common, paths in
            let mainPath = common.hasSuffix("/.git") ? String(common.dropLast(5)) : paths[0]
            var repo = old[common] ?? Repository(path: paths.contains(mainPath) ? mainPath : paths[0], commonDir: common)
            repo.path = paths.contains(mainPath) ? mainPath : paths.sorted()[0]
            return repo
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        scannedAt = Date()
    }

    /// Is `path` inside a folder git may run in?
    func isGranted(_ path: String) -> Bool {
        let normalized = Self.canonicalPath(path)
        return folders.contains { folder in
            let root = Self.canonicalPath(folder)
            return normalized == root || normalized.hasPrefix(root.hasSuffix("/") ? root : root + "/")
        }
    }

    static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Reads every repository's local state. Nothing here uses the network.
    /// For a view: only the first check keeps it waiting. After that it
    /// answers from the repositories in hand and, when they were checked over
    /// a minute ago, checks them again behind the list (stale-while-
    /// revalidate); the view redraws when that lands. With many repositories
    /// a check takes seconds.
    func checkAllIfStale() async {
        guard let checkedAt else { return await checkAll() }
        guard !rechecking, Date().timeIntervalSince(checkedAt) > 60 else { return }
        rechecking = true
        Task {
            await Stackbar.updating { await self.checkAll() }
            self.rechecking = false
            Stackbar.redraw()
        }
    }

    func checkAll() async {
        let list = repositories
        let checked: [Repository] = await each(list) { repo in await self.check(repo) }
        repositories = checked
        checkedAt = Date()
        announce()
    }

    func check(_ repo: Repository) async -> Repository {
        var repo = repo
        do {
            let here = repo.path
            // One command at a time per repository: checkAll runs three
            // repositories side by side, and the host allows four commands.
            var trees = Self.parseWorktrees(try await git(["worktree", "list", "--porcelain"], in: here))
            let refs = Self.parseBranches(try await git(["for-each-ref", "--format=%(refname:short)%09%(upstream:short)%09%(upstream:track)%09%(committerdate:unix)", "refs/heads"], in: here))
            if repo.defaultBranch == nil {
                var found = (try? await git(["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"], in: here))?.trimmingCharacters(in: .whitespacesAndNewlines)
                // A clone of an empty repository has no origin/HEAD.
                for guess in ["origin/main", "origin/master"] where found == nil || found?.isEmpty == true {
                    if (try? await git(["rev-parse", "--verify", "--quiet", guess], in: here)) != nil { found = guess }
                }
                repo.defaultBranch = found
            }
            if repo.remoteURL == nil {
                repo.remoteURL = (try? await git(["remote", "get-url", "origin"], in: here))?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var merged: Set<String> = []
            if let base = repo.defaultBranch, !base.isEmpty, trees.count > 1 || allBranches {
                let text = (try? await git(["for-each-ref", "--merged=\(base)", "--format=%(refname:short)", "refs/heads"], in: here)) ?? ""
                merged = Set(text.split(separator: "\n").map(String.init))
            }
            let defaultName = repo.defaultBranch.map { $0.split(separator: "/").dropFirst().joined(separator: "/") }
            var branches: [Branch] = []
            var dates: [String: Date] = [:]
            for (branch, date) in refs {
                var branch = branch
                branch.merged = merged.contains(branch.name) && branch.name != defaultName
                branches.append(branch)
                dates[branch.name] = date
            }
            // Ahead/behind from the shared refs; changes need git in the worktree.
            var statuses: [Status?] = []
            for tree in trees {
                guard !tree.missing, isGranted(tree.path) else { statuses.append(nil); continue }
                statuses.append((try? await git(["status", "--porcelain=v2", "--branch", "--untracked-files=no"], in: tree.path, timeout: 20)).map(Self.parseStatus))
            }
            for index in trees.indices {
                let ref = branches.first { $0.name == trees[index].branch }
                trees[index].upstream = ref?.upstream
                trees[index].ahead = ref?.ahead ?? 0
                trees[index].behind = ref?.behind ?? 0
                trees[index].upstreamGone = ref?.gone ?? false
                trees[index].merged = ref?.merged ?? false
                trees[index].lastCommit = trees[index].branch.flatMap { dates[$0] }
                if let status = statuses[index] {
                    trees[index].changes = status.changes
                    trees[index].conflicts = status.conflicts
                    trees[index].ahead = status.ahead
                    trees[index].behind = status.behind
                    if trees[index].upstream == nil { trees[index].upstream = status.upstream }
                }
            }
            repo.worktrees = trees
            repo.branches = branches
            repo.problem = trees.isEmpty ? "No working tree" : nil
        } catch {
            repo.problem = "\(error)"
        }
        return repo
    }

    /// Fetches the repositories whose turn has come, a few at a time, so a
    /// tick never holds up clicks for long.
    func fetchDue(limit: Int) async {
        guard fetchMinutes > 0, busy == nil else { return }
        let interval = Double(fetchMinutes) * 60
        let due = shown.filter { repo in
            repo.problem == nil && repo.main?.upstream != nil && (fetchedAt[repo.commonDir].map { Date().timeIntervalSince($0) >= interval } ?? true)
        }.sorted { (fetchedAt[$0.commonDir] ?? .distantPast) < (fetchedAt[$1.commonDir] ?? .distantPast) }
        guard !due.isEmpty else { return }
        await fetch(Array(due.prefix(limit)))
    }

    /// Fetches these repositories, then reads them again.
    func fetch(_ list: [Repository]) async {
        let outcomes: [(String, String?)] = await each(list) { repo in
            do {
                try await self.git(["fetch", "--prune", "--no-tags", "--quiet"], in: repo.path, timeout: 120)
                return (repo.commonDir, nil)
            } catch {
                return (repo.commonDir, "\(error)")
            }
        }
        for (common, failure) in outcomes {
            if failure == nil { fetchedAt[common] = Date() }
            if let index = repositories.firstIndex(where: { $0.commonDir == common }) {
                repositories[index] = await check(repositories[index])
                if let failure { repositories[index].problem = failure }
            }
        }
        announce()
    }

    /// Tells you about repositories that just fell behind, as one note.
    func announce() {
        let behind = repositories.filter { repo in
            guard let main = repo.main else { return false }
            return notifyMode == "diverged" ? main.behind > 0 && (main.ahead > 0 || main.isDirty) : main.behind > 0
        }.map(\.commonDir)
        let new = behind.filter { !wasBehind.contains($0) }
        if notifyMode != "off", !new.isEmpty, checkedAt != nil, !wasBehind.isEmpty || scannedAt.map({ Date().timeIntervalSince($0) > 120 }) == true {
            let names = repositories.filter { new.contains($0.commonDir) }.map(\.name)
            Stackbar.notify(names.count == 1 ? "\(names[0]) is behind its remote" : "\(names.count) repositories are behind",
                            body: names.prefix(6).joined(separator: ", "))
        }
        if behind != wasBehind { wasBehind = behind }
    }

    // MARK: Updating

    /// Pulls one working tree the way the settings say. Returns what
    /// happened in a few words, or throws why it couldn't.
    @discardableResult
    func pull(_ tree: Worktree, in repo: Repository, stash: Bool? = nil) async throws -> String {
        guard isGranted(tree.path) else { throw GitFailure(description: "\(tree.name) is outside the folders you chose") }
        guard tree.upstream != nil, !tree.upstreamGone else { throw GitFailure(description: "\(tree.branch ?? tree.name) has no remote branch to pull from") }
        guard tree.conflicts == 0 else { throw GitFailure(description: "Finish the merge or rebase in \(tree.name) first") }
        let useStash = stash ?? (dirtyMode == "stash")
        if tree.isDirty && !useStash { throw GitFailure(description: "\(tree.name) has uncommitted changes") }
        if fetchedAt[repo.commonDir].map({ Date().timeIntervalSince($0) > 60 }) ?? true {
            try await git(["fetch", "--prune", "--no-tags", "--quiet"], in: tree.path, timeout: 120)
            fetchedAt[repo.commonDir] = Date()
        }
        var stashed = false
        if tree.isDirty {
            let before = try await git(["stash", "list"], in: tree.path)
            try await git(["stash", "push", "--include-untracked", "-m", "Git Sync \(Date().formatted(date: .abbreviated, time: .shortened))"], in: tree.path)
            stashed = try await git(["stash", "list"], in: tree.path) != before
        }
        do {
            if pullMode == "rebase" {
                do {
                    try await git(["rebase", "@{u}"], in: tree.path, timeout: 120)
                } catch {
                    _ = try? await git(["rebase", "--abort"], in: tree.path)
                    throw error
                }
            } else {
                try await git(["merge", "--ff-only", "@{u}"], in: tree.path, timeout: 120)
            }
        } catch {
            if stashed { _ = try? await git(["stash", "pop"], in: tree.path) }
            throw error
        }
        if stashed {
            do {
                try await git(["stash", "pop"], in: tree.path)
            } catch {
                throw GitFailure(description: "Updated, but your changes didn't apply cleanly. They are still in the stash (git stash list).")
            }
        }
        return "Updated \(tree.branch ?? tree.name)"
    }

    /// One repository's pull, from its row.
    func pullRow(_ repo: Repository, tree: Worktree? = nil, stash: Bool? = nil) async {
        guard let tree = tree ?? repo.main else { return }
        guard busy == nil else { Stackbar.hud("\(busy!) is still running", isError: true); return }
        busy = "Updating \(repo.name)"
        defer { busy = nil }
        do {
            Stackbar.hud(try await pull(tree, in: repo, stash: stash))
        } catch {
            Stackbar.hud("\(repo.name): \(error)", isError: true)
        }
        await recheck(repo)
    }

    func push(_ repo: Repository, tree: Worktree? = nil, setUpstream: Bool = false) async {
        guard let tree = tree ?? repo.main else { return }
        guard busy == nil else { Stackbar.hud("\(busy!) is still running", isError: true); return }
        busy = "Pushing \(repo.name)"
        defer { busy = nil }
        do {
            try await git(setUpstream ? ["push", "--set-upstream", "origin", "HEAD"] : ["push"], in: tree.path, timeout: 180)
            Stackbar.hud("Pushed \(tree.branch ?? repo.name)")
        } catch {
            Stackbar.hud("\(repo.name): \(error)", isError: true)
        }
        await recheck(repo)
    }

    func recheck(_ repo: Repository) async {
        guard let index = repositories.firstIndex(where: { $0.commonDir == repo.commonDir }) else { return }
        repositories[index] = await check(repositories[index])
        if expanded == repo.commonDir { await loadIncoming(repositories[index]) }
    }

    /// Working trees Update All would pull, and the ones it leaves (with why).
    var updatePlan: (pull: [(Repository, Worktree)], skip: [(Repository, Worktree, String)]) {
        var pull: [(Repository, Worktree)] = []
        var skip: [(Repository, Worktree, String)] = []
        for repo in shown where repo.problem == nil {
            for tree in repo.worktrees where tree.isMain || (showWorktrees && updateWorktrees) {
                guard tree.behind > 0, !tree.missing else { continue }
                if tree.ahead > 0 { skip.append((repo, tree, "diverged")); continue }
                if tree.conflicts > 0 { skip.append((repo, tree, "merge in progress")); continue }
                if !isGranted(tree.path) { skip.append((repo, tree, "outside your folders")); continue }
                if tree.isDirty && dirtyMode != "stash" { skip.append((repo, tree, "uncommitted changes")); continue }
                pull.append((repo, tree))
            }
        }
        return (pull, skip)
    }

    /// Fast-forwards (or rebases) everything that is safe to, three at a time.
    func updateAll() async {
        guard busy == nil else { return }
        let plan = updatePlan
        guard !plan.pull.isEmpty else {
            lastResult = plan.skip.isEmpty ? "Everything is up to date." : "Nothing safe to update: " + Self.skipped(plan.skip)
            return
        }
        busy = "Updating \(plan.pull.count)"
        defer { busy = nil }
        let outcomes: [String?] = await each(plan.pull.map { ($0.0.commonDir, $0.1.path) }) { pair in
            guard let repo = self.repositories.first(where: { $0.commonDir == pair.0 }), let tree = repo.worktrees.first(where: { $0.path == pair.1 }) else { return "gone" }
            do { try await self.pull(tree, in: repo); return nil } catch { return "\(repo.name): \(error)" }
        }
        let failed = outcomes.compactMap { $0 }
        let updated = outcomes.count - failed.count
        var parts = ["Updated \(updated)"]
        if !plan.skip.isEmpty { parts.append("skipped \(plan.skip.count) (\(Self.skipped(plan.skip)))") }
        if !failed.isEmpty { parts.append("\(failed.count) failed") }
        lastResult = parts.joined(separator: ", ") + (failed.isEmpty ? "" : ": " + failed.joined(separator: "; "))
        Stackbar.hud(parts.joined(separator: ", "), isError: !failed.isEmpty)
        await checkAll()
    }

    static func skipped(_ skip: [(Repository, Worktree, String)]) -> String {
        Dictionary(grouping: skip, by: \.2).map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")
    }

    func fetchAll() async {
        guard busy == nil else { return }
        busy = "Fetching \(shown.count)"
        defer { busy = nil }
        await fetch(shown.filter { $0.problem == nil || $0.main != nil })
        lastResult = "Fetched \(shown.count) repositor\(shown.count == 1 ? "y" : "ies")"
    }

    func loadIncoming(_ repo: Repository) async {
        guard let main = repo.main, main.behind > 0, isGranted(main.path) else { incoming[repo.commonDir] = []; return }
        let text = (try? await git(["log", "--no-decorate", "--format=%h %s", "-20", "HEAD..@{u}"], in: main.path)) ?? ""
        incoming[repo.commonDir] = text.split(separator: "\n").map(String.init)
    }

    func toggle(_ repo: Repository) async {
        if expanded == repo.commonDir { expanded = nil; return }
        expanded = repo.commonDir
        await loadIncoming(repo)
    }

    // MARK: Worktrees

    func removeWorktree(_ tree: Worktree, in repo: Repository) async {
        do {
            try await git(["worktree", "remove", tree.path], in: repo.path)
            Stackbar.hud("Removed \(tree.name)")
        } catch {
            Stackbar.hud("\(tree.name): \(error)", isError: true)
        }
        await recheck(repo)
    }

    var removable: [(Repository, Worktree)] {
        shown.flatMap { repo in repo.linked.filter(\.removable).map { (repo, $0) } }
    }

    /// What a clean-up asks before it runs: Stackbar holds the first press.
    var cleanUpConfirm: Confirm {
        "remove \(removable.count) merged worktree\(removable.count == 1 ? "" : "s")"
    }

    func cleanUp() async {
        let list = removable
        var removed = 0
        for (repo, tree) in list {
            if (try? await git(["worktree", "remove", tree.path], in: repo.path)) != nil { removed += 1 }
        }
        Stackbar.hud("Removed \(removed) of \(list.count) worktrees", isError: removed < list.count)
        await checkAll()
    }

    /// Where a new worktree for `branch` goes, by the setting.
    func worktreePath(for branch: String, in repo: Repository) -> String {
        let safe = branch.replacingOccurrences(of: "/", with: "-")
        switch worktreePlace {
        case "inside": return repo.path + "/.worktrees/" + safe
        case "folder" where !worktreeFolder.isEmpty: return worktreeFolder + "/" + repo.name + "-" + safe
        default: return (repo.path as NSString).deletingLastPathComponent + "/" + repo.name + "-" + safe
        }
    }

    func newWorktree(_ repoName: String?, branch: String?) async -> CommandResult {
        guard let repo = shown.first(where: { $0.name == repoName }) else { return .failure("Pick a repository") }
        let branch = (branch ?? "").trimmingCharacters(in: .whitespaces)
        guard !branch.isEmpty, !branch.contains(" "), !branch.hasPrefix("-") else { return .failure("Type a branch name") }
        let path = worktreePath(for: branch, in: repo)
        let exists = repo.branches.contains { $0.name == branch }
        do {
            try await git(exists ? ["worktree", "add", path, branch] : ["worktree", "add", "-b", branch, path], in: repo.path, timeout: 120)
            await recheck(repo)
            open(path)
            return .message("Made \(GitSync.tilde(path))")
        } catch {
            return .failure("\(error)")
        }
    }

    // MARK: Opening

    static let editors: [(name: String, id: String)] = [
        ("Finder", ""), ("Visual Studio Code", "com.microsoft.VSCode"), ("Cursor", "com.todesktop.230313mzl4w4u92"), ("Zed", "dev.zed.Zed"),
        ("Windsurf", "com.exafunction.windsurf"), ("Xcode", "com.apple.dt.Xcode"), ("Sublime Text", "com.sublimetext.4"), ("Nova", "com.panic.Nova"),
        ("IntelliJ IDEA", "com.jetbrains.intellij"), ("Fork", "com.DanPristupov.Fork"), ("Tower", "com.fournova.Tower3"), ("GitHub Desktop", "com.github.GitHubClient"),
    ]
    static let terminals: [(name: String, id: String)] = [
        ("Terminal", "com.apple.Terminal"), ("iTerm", "com.googlecode.iterm2"), ("Ghostty", "com.mitchellh.ghostty"), ("Warp", "dev.warp.Warp-Stable"), ("WezTerm", "com.github.wez.wezterm"),
    ]

    func open(_ path: String, with app: String? = nil) {
        let bundle = app ?? editor
        Task { @MainActor in
            do {
                try await Stackbar.open(path, with: bundle.isEmpty ? "com.apple.finder" : bundle)
            } catch {
                Stackbar.hud("Couldn't open it: \(error)", isError: true)
            }
        }
    }

    func web(_ repo: Repository, branch: String? = nil) -> String? {
        guard let base = repo.remoteURL.flatMap(Self.webURL) else { return nil }
        guard let branch, branch != repo.defaultBranch?.split(separator: "/").dropFirst().joined(separator: "/") else { return base }
        let encoded = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
        return base.contains("gitlab") ? base + "/-/compare/" + encoded : base + "/compare/" + encoded
    }

    // MARK: Words

    var shown: [Repository] { repositories.filter { !hidden.contains($0.commonDir) } }

    var behindCount: Int { shown.filter { ($0.main?.behind ?? 0) > 0 }.count }
    var aheadCount: Int { shown.filter { ($0.main?.ahead ?? 0) > 0 }.count }
    var dirtyCount: Int { shown.filter { $0.main?.isDirty == true }.count }

    /// A path with the home folder shown as ~.
    static func tilde(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static func ago(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "never" }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600))h ago" }
        return "\(Int(seconds / 86400))d ago"
    }

    func arrows(_ tree: Worktree) -> String? {
        let parts = [tree.behind > 0 ? "↓\(tree.behind)" : nil, tree.ahead > 0 ? "↑\(tree.ahead)" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    func subtitle(_ repo: Repository) -> String {
        guard let main = repo.main else { return repo.problem ?? "" }
        var parts: [String] = [main.branch ?? "detached HEAD"]
        if let arrows = arrows(main) { parts.append(arrows) }
        if let changes = main.changes, changes > 0 { parts.append("\(changes) changed") }
        if main.conflicts > 0 { parts.append("\(main.conflicts) in conflict") }
        if showWorktrees, !repo.linked.isEmpty {
            let clean = repo.linked.filter(\.removable).count
            parts.append("\(repo.linked.count) worktree\(repo.linked.count == 1 ? "" : "s")" + (clean > 0 ? " · \(clean) to clean up" : ""))
        }
        parts.append("fetched " + Self.ago(fetchedAt[repo.commonDir]))
        return parts.joined(separator: " · ")
    }

}
