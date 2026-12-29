import StackbarKit
import Foundation

extension GitSync {
    // MARK: Commands

    @CommandBuilder var commands: [Command] {
        Command("repositories", title: "Search Local Repositories", subtitle: "Behind, ahead or changed, with Pull and Push", symbol: "arrow.triangle.branch", keywords: ["git", "repo", "sync", "pull"])
            .view(search: { _ in
                await self.checkAllIfStale()
            }) { _ in
                if self.folders.isEmpty {
                    ContentUnavailableView("Choose your code folders first", symbol: "folder.badge.plus", message: "Open Git Sync from the menu bar and choose where your repositories are.")
                } else {
                    List(searchable: true) {
                        ForEach(self.shown) { repo in self.repoRow(repo).preview(text: self.previewText(repo), caption: repo.path) }
                    }
                }
            }
            .rootSearch(section: "Repositories")
            .alias("gs")
        Command("update-all", title: "Update All Repositories", subtitle: "Fast-forward every repository that is behind and safe to", symbol: "arrow.down.circle", keywords: ["git", "pull", "sync"]) { _ in
            await self.updateAll()
            return .message(self.lastResult ?? "Done")
        }
        Command("fetch-all", title: "Fetch All Repositories", symbol: "arrow.clockwise", keywords: ["git", "fetch", "sync"]) { _ in
            await self.fetchAll()
            return .message(self.lastResult ?? "Done")
        }
        Command("worktrees", title: "Search Worktrees", subtitle: "Every worktree by branch or folder", symbol: "folder", keywords: ["git", "worktree", "branch"])
            .view(search: { _ in
                await self.checkAllIfStale()
            }) { _ in
                let trees = self.shown.flatMap { repo in repo.linked.map { (repo, $0) } }
                if trees.isEmpty {
                    ContentUnavailableView("No worktrees", symbol: "folder", message: "Repositories with linked worktrees show them here.")
                } else {
                    List(searchable: true) {
                        ForEach(trees) { pair in
                            Row(pair.1.branch ?? pair.1.name, subtitle: "\(pair.0.name) · \(GitSync.tilde(pair.1.path))", symbol: "folder", key: "wt-\(pair.1.path)")
                                .action("Open") { self.open(pair.1.path) }
                                .action("Open in \(Self.terminals.first { $0.id == self.terminal }?.name ?? "Terminal")") { self.open(pair.1.path, with: self.terminal) }
                                .action("Copy path") { Stackbar.copy(pair.1.path) }
                        }
                    }
                }
            }
        Command("clean-up", title: "Clean Up Worktrees", subtitle: "Remove worktrees whose branch is merged", symbol: "trash", keywords: ["git", "worktree", "prune"])
            .view(search: { _ in await self.checkAll() }) { _ in
                let left = self.shown.flatMap { repo in repo.linked.filter { !$0.removable && !$0.isMain }.map { (repo, $0) } }
                if self.removable.isEmpty {
                    ContentUnavailableView("Nothing to clean up", symbol: "checkmark.circle", message: "No worktree is both merged and free of changes.")
                } else {
                    List {
                        Section("Merged and clean") {
                            Row("Remove All \(self.removable.count)", symbol: "trash", key: "clean-all").action("Remove All", confirm: self.cleanUpConfirm) { await self.cleanUp() }
                            ForEach(self.removable) { pair in self.worktreeRow(pair.1, in: pair.0) }
                        }
                        if !left.isEmpty {
                            Section("Kept") {
                                ForEach(left) { pair in
                                    Row(pair.1.name, subtitle: pair.1.isDirty ? "has uncommitted changes" : pair.1.locked ? "locked" : pair.1.changes == nil ? "outside your folders" : "not merged", symbol: "folder", key: "kept-\(pair.1.path)")
                                        .action("Open") { self.open(pair.1.path) }
                                }
                            }
                        }
                    }
                }
            }
        Command("new-worktree", title: "New Git Worktree", symbol: "plus.square.on.square", keywords: ["git", "worktree", "branch"]) { invocation in
            await self.newWorktree(invocation["repo"], branch: invocation["branch"])
        }
        .argument("repo", placeholder: "Repository", options: shown.map(\.name))
        .argument("branch", placeholder: "Branch (new or existing)")
    }

    func previewText(_ repo: Repository) -> String {
        var lines = [subtitle(repo)]
        let commits = incoming[repo.commonDir] ?? []
        if !commits.isEmpty { lines.append("Incoming:"); lines += commits.prefix(8).map { "  " + $0 } }
        if !repo.linked.isEmpty { lines.append("Worktrees:"); lines += repo.linked.map { "  \($0.name) · \($0.branch ?? "detached")" + (arrows($0).map { " · " + $0 } ?? "") } }
        return lines.joined(separator: "\n")
    }

    // MARK: Agents

    @ToolBuilder var tools: [AgentTool] {
        AgentTool("repo_status", description: "My local git repositories with their branch, how far behind or ahead of the remote, and uncommitted changes, one per line") { _ in
            if !self.loaded { try await Stackbar.refresh() }
            if self.folders.isEmpty { return "No code folders chosen yet: open Git Sync and choose where your repositories are." }
            return self.shown.isEmpty ? "No repositories found." : self.shown.map { repo in
                "\(repo.name) (\(repo.path)): \(self.state(repo).title.lowercased()); \(self.subtitle(repo))"
            }.joined(separator: "\n")
        }
    }

    // MARK: Previews

    static let previews: [PreviewScene<GitSync>] = [
        PreviewScene("hero", "Which repositories are behind, and one click to update them") { plugin in sample(plugin) },
        PreviewScene("worktrees", "Every worktree under its repository, and the merged ones to clean up") { plugin in
            sample(plugin)
            plugin.expanded = plugin.repositories.first { $0.name == "stackbar" }?.commonDir
        },
        PreviewScene("dashboard", "Repositories, worktrees and stale branches", surface: .window) { plugin in sample(plugin) },
        PreviewScene("widget", "Behind and unpushed at a glance", surface: .widget) { plugin in sample(plugin) },
    ]

    static func sample(_ plugin: GitSync) {
        let now = Date()
        let root = "/Users/you/Developer"
        func tree(_ name: String, _ branch: String, behind: Int = 0, ahead: Int = 0, changes: Int = 0, main: Bool = true, path: String? = nil, merged: Bool = false, days: Double = 0) -> Worktree {
            Worktree(path: path ?? "\(root)/\(name)", branch: branch, upstream: "origin/\(branch)", ahead: ahead, behind: behind, changes: changes, isMain: main, merged: merged, lastCommit: now.addingTimeInterval(-days * 86400))
        }
        func repo(_ name: String, _ trees: [Worktree], remote: String) -> Repository {
            Repository(path: "\(root)/\(name)", commonDir: "\(root)/\(name)/.git", worktrees: trees, remoteURL: remote, defaultBranch: "origin/main")
        }
        plugin.folders = [root]
        plugin.repositories = [
            repo("api", [tree("api", "main", behind: 12)], remote: "git@github.com:acme/api.git"),
            repo("web", [tree("web", "main", behind: 3)], remote: "git@github.com:acme/web.git"),
            repo("stackbar", [
                tree("stackbar", "main", behind: 2),
                tree("stackbar", "feature/git-sync", ahead: 4, main: false, path: "\(root)/stackbar/.claude/worktrees/git-sync", days: 0.1),
                tree("stackbar", "fix/palette", main: false, path: "\(root)/stackbar-fix-palette", merged: true, days: 9),
            ], remote: "git@github.com:navbytes/stackbar.git"),
            repo("ios", [tree("ios", "release/2.4", behind: 1, changes: 5)], remote: "git@github.com:acme/ios.git"),
            repo("infra", [tree("infra", "main", ahead: 2)], remote: "git@gitlab.com:acme/infra.git"),
            repo("design-tokens", [tree("design-tokens", "main", behind: 6, ahead: 1)], remote: "https://github.com/acme/design-tokens.git"),
            repo("dotfiles", [tree("dotfiles", "main", changes: 2)], remote: "git@github.com:you/dotfiles.git"),
            repo("blog", [tree("blog", "main")], remote: "git@github.com:you/blog.git"),
        ]
        for repo in plugin.repositories { plugin.fetchedAt[repo.commonDir] = now.addingTimeInterval(-4 * 60) }
        plugin.incoming["\(root)/stackbar/.git"] = ["9905abc Folders the user chooses for a plugin", "b5690a8 Release 0.33.0"]
        plugin.checkedAt = now
        plugin.scannedAt = now
        plugin.loaded = true
    }
}
