import StackbarKit
import Foundation

extension GitSync {
    // MARK: Rows

    func repoRow(_ repo: Repository) -> Row {
        let state = state(repo)
        var row = Row(repo.name, subtitle: repo.problem ?? subtitle(repo), symbol: Self.symbol(state), key: repo.commonDir)
        switch state {
        case .behind:
            row = row.badge("Behind", role: .warning).action("Pull", shortcut: "cmd+return") { await self.pullRow(repo) }
        case .ahead:
            row = row.badge("Not pushed", role: .accent).action("Push", shortcut: "cmd+return") { await self.push(repo) }
        case .diverged:
            row = row.badge("Diverged", role: .critical).action("Open", shortcut: "cmd+return") { self.open(repo.path) }
        case .conflicts:
            row = row.badge("Conflicts", role: .critical).action("Open", shortcut: "cmd+return") { self.open(repo.path) }
        case .dirty:
            row = row.badge("Changes", role: .secondary).action("Open", shortcut: "cmd+return") { self.open(repo.path) }
        case .noUpstream:
            row = row.badge(repo.main?.upstreamGone == true ? "Remote gone" : "No upstream", role: .secondary).action("Open", shortcut: "cmd+return") { self.open(repo.path) }
        case .upToDate, .problem:
            row = row.action("Open", shortcut: "cmd+return") { self.open(repo.path) }
        }
        if let main = repo.main, main.isDirty, main.behind > 0, main.ahead == 0, dirtyMode != "stash" {
            row = row.action("Stash, pull and restore") { await self.pullRow(repo, stash: true) }
        }
        if let main = repo.main, main.upstream == nil, main.branch != nil {
            row = row.action("Push and set upstream") { await self.push(repo, setUpstream: true) }
        }
        row = row.action(expanded == repo.commonDir ? "Hide details" : (repo.linked.isEmpty ? "Show incoming commits" : "Show commits and worktrees"), shortcut: "cmd+i") { await self.toggle(repo) }
            .action("Fetch", shortcut: "cmd+r") { await self.fetch([repo]) }
        if state != .behind, state != .diverged, (repo.main?.behind ?? 0) > 0 { row = row.action("Pull") { await self.pullRow(repo) } }
        if state != .ahead, state != .diverged, (repo.main?.ahead ?? 0) > 0, repo.main?.upstream != nil { row = row.action("Push") { await self.push(repo) } }
        if !editor.isEmpty, let name = Self.editors.first(where: { $0.id == editor })?.name {
            row = row.action("Open in \(name)") { self.open(repo.path) }
        }
        row = row.action("Open in \(Self.terminals.first { $0.id == terminal }?.name ?? "Terminal")") { self.open(repo.path, with: self.terminal) }
            .action("Show in Finder") { self.open(repo.path, with: "com.apple.finder") }
        if let page = web(repo, branch: repo.main?.branch) {
            row = row.action("Open on the web") { Stackbar.open(page) }
        }
        row = row.action("Copy path") { Stackbar.copy(repo.path) }
        if let branch = repo.main?.branch { row = row.action("Copy branch name") { Stackbar.copy(branch) } }
        return row.action("Hide \(repo.name)") { self.hidden.append(repo.commonDir) }
    }

    func worktreeRow(_ tree: Worktree, in repo: Repository) -> Row {
        var labels: [(String, Role)] = []
        if tree.isMain { labels.append(("Main", .secondary)) }
        if tree.missing { labels.append(("Missing", .warning)) }
        if tree.madeByAgent { labels.append(("Agent", .accent)) }
        if tree.locked { labels.append(("Locked", .secondary)) }
        if tree.removable { labels.append(("Merged", .success)) }
        var parts: [String] = [tree.branch ?? "detached HEAD"]
        if let arrows = arrows(tree) { parts.append(arrows) }
        if let changes = tree.changes { if changes > 0 { parts.append("\(changes) changed") } } else if !tree.missing { parts.append("changes unknown: outside your folders") }
        if let date = tree.lastCommit { parts.append("last commit " + Self.ago(date)) }
        var row = Row(tree.isMain ? "\(tree.name) (main)" : tree.name, subtitle: parts.joined(separator: " · "), symbol: tree.missing ? "questionmark.folder" : "folder", key: "tree-\(tree.path)")
        for label in labels.prefix(3) { row = row.badge(label.0, role: label.1) }
        if tree.missing {
            return row.action("Prune") {
                do { try await self.git(["worktree", "prune"], in: repo.path) } catch { Stackbar.hud("\(error)", isError: true) }
                await self.recheck(repo)
            }.hiddenFromPalette()
        }
        row = row.action("Open") { self.open(tree.path) }
            .action("Open in \(Self.terminals.first { $0.id == terminal }?.name ?? "Terminal")") { self.open(tree.path, with: self.terminal) }
        if tree.behind > 0 && tree.ahead == 0 { row = row.action("Pull") { await self.pullRow(repo, tree: tree) } }
        if tree.ahead > 0 && tree.upstream != nil { row = row.action("Push") { await self.push(repo, tree: tree) } }
        if tree.changes == nil && !tree.missing {
            row = row.action("Add its folder…") {
                if try await Stackbar.chooseFolder(prompt: "Choose this worktree's folder (or one that holds it)", startingAt: (tree.path as NSString).deletingLastPathComponent) != nil {
                    self.folders = try await Stackbar.grantedFolders()
                    await self.recheck(repo)
                }
            }
        }
        row = row.action("Copy path") { Stackbar.copy(tree.path) }
        if let branch = tree.branch { row = row.action("Copy branch name") { Stackbar.copy(branch) } }
        if tree.locked { row = row.action("Unlock") { _ = try? await self.git(["worktree", "unlock", tree.path], in: repo.path); await self.recheck(repo) } }
        if !tree.isMain && !tree.locked && tree.changes == 0 && tree.conflicts == 0 {
            row = row.action("Remove worktree") { await self.removeWorktree(tree, in: repo) }
        }
        return row.hiddenFromPalette()
    }

    static func symbol(_ state: State) -> String {
        switch state {
        case .conflicts: return "exclamationmark.triangle.fill"
        case .diverged: return "arrow.triangle.branch"
        case .behind: return "arrow.down.circle.fill"
        case .ahead: return "arrow.up.circle.fill"
        case .dirty: return "pencil.circle"
        case .noUpstream: return "icloud.slash"
        case .upToDate: return "checkmark.circle"
        case .problem: return "questionmark.circle"
        }
    }

    @ViewBuilder func details(_ repo: Repository) -> ViewContent {
        let commits = incoming[repo.commonDir] ?? []
        if !commits.isEmpty {
            ForEach(Array(commits.enumerated())) { pair in
                Row(String(pair.element.drop { $0 != " " }.dropFirst()), subtitle: "incoming · " + String(pair.element.prefix { $0 != " " }), symbol: "arrow.down", key: "commit-\(repo.commonDir)-\(pair.offset)")
                    .action("Copy") { Stackbar.copy(pair.element) }
                    .hiddenFromPalette()
            }
        }
        if showWorktrees, repo.worktrees.count > 1 {
            ForEach(repo.worktrees) { tree in worktreeRow(tree, in: repo) }
        }
    }

    @ViewBuilder func repoList(_ repos: [Repository]) -> ViewContent {
        List(searchable: true) {
            ForEach(State.allCases.filter { state in repos.contains { self.state($0) == state } }) { state in
                Section(state.title) {
                    ForEach(repos.filter { self.state($0) == state }) { repo in
                        repoRow(repo)
                        if expanded == repo.commonDir { details(repo) }
                    }
                }
            }
        }
    }

    // MARK: Surfaces

    @ViewBuilder var menuBar: ViewContent {
        let count = behindCount + (countAhead ? aheadCount : 0)
        if busy != nil {
            Label("", symbol: "arrow.triangle.2.circlepath").role(.secondary)
        } else if menuBarMode == "never" || (menuBarMode == "behind" && count == 0) {
            // Nothing: the item leaves the menu bar until something is behind.
        } else if count > 0 {
            Label("\(count)", symbol: "arrow.down.circle")
        } else {
            Label("", symbol: "arrow.triangle.branch").role(.secondary)
        }
    }

    var headline: String {
        if folders.isEmpty { return "Choose where your code is" }
        if behindCount > 0 { return "\(behindCount) behind" }
        if aheadCount > 0 { return "\(aheadCount) not pushed" }
        return "All in sync"
    }

    @ViewBuilder var panel: ViewContent {
        VStack(spacing: Space.m) {
            PanelHeader(headline, subtitle: loaded ? "\(shown.count) repositor\(shown.count == 1 ? "y" : "ies")" + (checkedAt.map { " · checked \(Self.ago($0))" } ?? "") : "Looking…",
                        symbol: "arrow.triangle.branch", theme: theme) {
                if !folders.isEmpty {
                    IconButton("arrow.clockwise", label: "Fetch all", theme: theme, prominence: .tinted, key: "fetch-all") { await self.fetchAll() }
                }
            }
            if folders.isEmpty {
                chooseFolders
            } else {
                HeroCard(theme: behindCount > 0 ? theme : .success, look: .glow) {
                    HStack(spacing: Space.l) {
                        HeroStat("Behind", value: "\(behindCount)", theme: theme, live: behindCount > 0, symbol: "arrow.down")
                        HeroStat("Not pushed", value: "\(aheadCount)", theme: .info, symbol: "arrow.up")
                        HeroStat("Changes", value: "\(dirtyCount)", theme: .neutral, symbol: "pencil")
                        Spacer()
                    }
                }
                let plan = updatePlan
                if !plan.pull.isEmpty {
                    ActionButton("Update \(plan.pull.count) safely", symbol: "arrow.down.circle.fill", theme: theme, prominent: true, fillWidth: true, key: "update-all") { await self.updateAll() }
                }
                if let busy { Banner("\(busy)…", symbol: "arrow.triangle.2.circlepath", theme: .info) }
                if let lastResult { Banner(lastResult, symbol: "info.circle", theme: .info) }
                if let problem { Banner(problem) }
                if shown.isEmpty, loaded {
                    EmptyState("No repositories found", symbol: "magnifyingglass", message: "None in the folders you chose, \(folders.count == 1 ? "" : "each ")up to \(depths.values.max() ?? 2) levels deep. Change how deep to look in Settings, or add another folder.", theme: theme) {
                        ActionButton("Add a Folder…", symbol: "folder.badge.plus", theme: theme) { await self.addFolder() }
                    }
                } else {
                    repoList(shown)
                }
                if showWorktrees, !removable.isEmpty {
                    ActionButton("Clean Up \(removable.count) Merged Worktree\(removable.count == 1 ? "" : "s")", symbol: "trash", theme: .neutral, fillWidth: true, key: "clean-up", confirm: cleanUpConfirm) { await self.cleanUp() }
                }
            }
        }
    }

    @ViewBuilder var chooseFolders: ViewContent {
        EmptyState("Where is your code?", symbol: "folder.badge.plus",
                   message: "Choose the folders your repositories are in. git runs only in the folders you choose, and you can remove them in Settings.", theme: theme) {
            ActionButton("Choose a Folder…", symbol: "folder.badge.plus", theme: theme, prominent: true) { await self.addFolder() }
        }
        Text("Common places: ~/Developer, ~/code, ~/src, ~/Projects, ~/repos, ~/GitHub.").style(.caption).role(.secondary)
    }

    func addFolder(startingAt: String = "~") async {
        do {
            guard let chosen = try await Stackbar.chooseFolder(prompt: "Choose a folder that holds your git repositories", startingAt: startingAt) else { return }
            folders = try await Stackbar.grantedFolders()
            busy = "Looking in \(chosen.name)"
            defer { busy = nil }
            await scan()
            await checkAll()
        } catch {
            problem = "\(error)"
        }
    }

    @ViewBuilder var window: ViewContent {
        VStack(spacing: Space.m) {
            if folders.isEmpty {
                chooseFolders
            } else {
                repoList(shown)
                if showWorktrees {
                    let trees = shown.flatMap { repo in repo.linked.map { (repo, $0) } }.sorted { ($0.1.lastCommit ?? .distantPast) < ($1.1.lastCommit ?? .distantPast) }
                    if !trees.isEmpty {
                        List {
                            Section("Worktrees, oldest first (\(trees.count))") {
                                ForEach(trees) { pair in worktreeRow(pair.1, in: pair.0) }
                            }
                        }
                    }
                }
                let branches = shown.flatMap { repo in repo.branches.filter { allBranches || $0.gone }.map { (repo, $0) } }
                if !branches.isEmpty {
                    List(searchable: true) {
                        Section(allBranches ? "Every local branch" : "Branches whose remote is gone") {
                            ForEach(branches) { pair in branchRow(pair.1, in: pair.0) }
                        }
                    }
                }
            }
        }
    }

    func branchRow(_ branch: Branch, in repo: Repository) -> Row {
        let arrows = [branch.behind > 0 ? "↓\(branch.behind)" : nil, branch.ahead > 0 ? "↑\(branch.ahead)" : nil].compactMap { $0 }.joined(separator: " ")
        var row = Row(branch.name, subtitle: [repo.name, branch.upstream ?? "no upstream", arrows.isEmpty ? nil : arrows].compactMap { $0 }.joined(separator: " · "), symbol: "arrow.triangle.branch", key: "branch-\(repo.commonDir)-\(branch.name)")
        if branch.gone { row = row.badge("Remote gone", role: .warning) }
        if branch.merged { row = row.badge("Merged", role: .success) }
        row = row.action("Copy branch name") { Stackbar.copy(branch.name) }
        let checkedOut = repo.worktrees.contains { $0.branch == branch.name }
        if (branch.gone || branch.merged) && !checkedOut {
            // -d, never -D: git refuses a branch that isn't merged.
            row = row.action("Delete branch") {
                do { try await self.git(["branch", "-d", branch.name], in: repo.path); Stackbar.hud("Deleted \(branch.name)") } catch { Stackbar.hud("\(error)", isError: true) }
                await self.recheck(repo)
            }
        }
        return row.hiddenFromPalette()
    }

    @ViewBuilder var widget: ViewContent {
        VStack(spacing: Space.s) {
            HStack(spacing: Space.s) {
                StatTile("Behind", value: "\(behindCount)", theme: theme, emphasized: behindCount > 0)
                StatTile("Not pushed", value: "\(aheadCount)", theme: .info)
                StatTile("Changes", value: "\(dirtyCount)")
            }
            if !updatePlan.pull.isEmpty {
                Button("Update \(updatePlan.pull.count)", symbol: "arrow.down.circle", key: "widget-update") { await self.updateAll() }
            } else {
                Text(folders.isEmpty ? "Choose your code folders in the panel" : "All in sync").role(.secondary).typography(.caption)
            }
        }
        .frame(fillWidth: true, fillHeight: true)
    }

    static let fetchChoices: [(String, Int)] = [("Every 5 minutes", 5), ("Every 15 minutes", 15), ("Every 30 minutes", 30), ("Every hour", 60), ("Only when I ask", 0)]

    @ViewBuilder var settings: ViewContent {
        Section("Where your code is") {
            if folders.isEmpty { Text("No folders yet.").role(.secondary) }
            ForEach(folders) { folder in
                Picker(GitSync.tilde(folder), options: ["1 level deep", "2 levels deep", "3 levels deep", "4 levels deep"],
                       selection: "\(depths[folder] ?? 2) level\((depths[folder] ?? 2) == 1 ? "" : "s") deep") { chosen in
                    self.depths[folder] = Int(chosen.prefix(1)) ?? 2
                    await self.scan()
                    await self.checkAll()
                }
            }
            Button("Add a Folder…", symbol: "folder.badge.plus") { await self.addFolder() }
            Text("Git Sync looks for repositories this many folders down. A folder that is itself a repository works too. To stop git running in a folder, remove it under Folders you chose.").style(.caption).role(.secondary)
        }
        Section("Updating") {
            Picker("Check the remote", options: Self.fetchChoices.map(\.0), selection: Self.fetchChoices.first { $0.1 == fetchMinutes }?.0 ?? "Every 15 minutes") { chosen in
                self.fetchMinutes = Self.fetchChoices.first { $0.0 == chosen }?.1 ?? 15
            }
            Picker("Pull by", options: ["Fast-forward only", "Rebasing my commits"], selection: pullMode == "rebase" ? "Rebasing my commits" : "Fast-forward only") { chosen in
                self.pullMode = chosen == "Rebasing my commits" ? "rebase" : "ff"
            }
            Picker("Uncommitted changes", options: ["Skip the repository", "Stash, pull, then restore", "Ask me on the row"],
                   selection: dirtyMode == "stash" ? "Stash, pull, then restore" : dirtyMode == "ask" ? "Ask me on the row" : "Skip the repository") { chosen in
                self.dirtyMode = chosen.hasPrefix("Stash") ? "stash" : chosen.hasPrefix("Ask") ? "ask" : "skip"
            }
            Text("Checking the remote (git fetch) never changes your files. Pulls never make a merge commit, diverged repositories always wait for you, and nothing is force-pushed. If restoring stashed changes conflicts, they stay in the stash.").style(.caption).role(.secondary)
        }
        Section("Worktrees") {
            Toggle("Show worktrees under their repository", isOn: showWorktrees) { self.showWorktrees = $0 }
            Toggle("Update All includes worktrees", isOn: updateWorktrees) { self.updateWorktrees = $0 }
            Picker("New worktrees go", options: ["Next to the repository", "In a .worktrees folder inside it", "In a folder I choose"],
                   selection: worktreePlace == "inside" ? "In a .worktrees folder inside it" : worktreePlace == "folder" ? "In a folder I choose" : "Next to the repository") { chosen in
                if chosen.hasPrefix("In a folder") {
                    if let picked = try await Stackbar.chooseFolder(prompt: "Choose where new worktrees go") {
                        self.worktreeFolder = picked.path
                        self.worktreePlace = "folder"
                        self.folders = try await Stackbar.grantedFolders()
                    }
                } else {
                    self.worktreePlace = chosen.hasPrefix("In a .worktrees") ? "inside" : "sibling"
                }
            }
            if worktreePlace == "folder", !worktreeFolder.isEmpty { LabeledContent("Folder", value: GitSync.tilde(worktreeFolder)) }
        }
        Section("Showing") {
            Toggle("List every local branch in the window", isOn: allBranches) { on in
                self.allBranches = on
                await self.checkAll()
            }
            Picker("Menu bar", options: ["When something is behind", "Always", "Never"],
                   selection: menuBarMode == "always" ? "Always" : menuBarMode == "never" ? "Never" : "When something is behind") { chosen in
                self.menuBarMode = chosen == "Always" ? "always" : chosen == "Never" ? "never" : "behind"
            }
            Toggle("Count unpushed repositories in the menu bar", isOn: countAhead) { self.countAhead = $0 }
            Picker("Open repositories in", options: Self.editors.map(\.name), selection: Self.editors.first { $0.id == editor }?.name ?? "Finder") { chosen in
                self.editor = Self.editors.first { $0.name == chosen }?.id ?? ""
            }
            Picker("Terminal", options: Self.terminals.map(\.name), selection: Self.terminals.first { $0.id == terminal }?.name ?? "Terminal") { chosen in
                self.terminal = Self.terminals.first { $0.name == chosen }?.id ?? "com.apple.Terminal"
            }
        }
        Section("Notifications") {
            Picker("Notify me", options: ["Never", "When a repository falls behind", "Only when I have unpushed work too"],
                   selection: notifyMode == "behind" ? "When a repository falls behind" : notifyMode == "diverged" ? "Only when I have unpushed work too" : "Never") { chosen in
                self.notifyMode = chosen.hasPrefix("When") ? "behind" : chosen.hasPrefix("Only") ? "diverged" : "off"
            }
        }
        Section("Hidden repositories") {
            if hidden.isEmpty { Text("None. Hide one from its menu in the panel.").role(.secondary) }
            ForEach(hidden) { common in
                Row(((common as NSString).deletingLastPathComponent as NSString).lastPathComponent, subtitle: GitSync.tilde(common), symbol: "eye.slash", key: "hidden-\(common)")
                    .action("Show again") { self.hidden.removeAll { $0 == common } }
            }
        }
    }

}
