import StackbarKit
import Foundation

extension PRCockpit {
    // MARK: Previews

    static let previews: [PreviewScene<PRCockpit>] = [
        PreviewScene("hero", "Every pull request waiting on you") { plugin in sample(plugin) },
        PreviewScene("mine", "Your own PRs: checks, reviews and conflicts") { plugin in
            sample(plugin)
            plugin.tab = Tab.mine.rawValue
        },
        PreviewScene("checks", "Why a check failed, and its preview deploy, without leaving the menu bar") { plugin in
            sample(plugin)
            plugin.tab = Tab.mine.rawValue
            let url = "https://github.com/acme/web/pull/1485"
            let now = Date()
            func check(_ name: String, _ state: CheckItem.State, required: Bool = false, step: String? = nil, notes: [String] = [], minutes: Double) -> CheckItem {
                CheckItem(id: name, name: name, group: "CI", state: state, isRequired: required, url: url + "/checks", startedAt: now.addingTimeInterval(-minutes * 60 - 200),
                          completedAt: state == .running ? nil : now.addingTimeInterval(-minutes * 60), failedStep: step, annotations: notes, runID: 4242, note: nil)
            }
            plugin.details[url] = PRDetails(checks: [
                check("test (macos-26)", .failed, required: true, step: "Run swift test", notes: ["Tests/OrderTests.swift:88 XCTAssertEqual failed: (\"dark\") is not equal to (\"light\")"], minutes: 3),
                check("lint", .running, minutes: 0),
                check("build (ubuntu)", .passed, required: true, minutes: 6),
                check("typecheck", .passed, minutes: 7),
            ], deployments: [
                DeployItem(id: "d1", environment: "Preview", state: "SUCCESS", url: "https://web-git-dark-mode-acme.vercel.app", logURL: nil, createdAt: now.addingTimeInterval(-240)),
            ], fetchedAt: now)
            plugin.expanded = url
            plugin.expandedAt = now
        },
        PreviewScene("dashboard", "Both lists, what merged and how long reviews wait", surface: .window) { plugin in sample(plugin) },
        PreviewScene("widget", "Your review queue on the desktop", surface: .widget) { plugin in sample(plugin) },
    ]

    static func sample(_ plugin: PRCockpit) {
        let now = Date()
        func pr(_ repo: String, _ number: Int, _ title: String, by author: String, minutesAgo: Double, review: String?, checks: String?,
                mergeable: String = "MERGEABLE", draft: Bool = false, plus: Int, minus: Int, comments: Int) -> PullRequest {
            PullRequest(number: number, title: title, url: "https://github.com/\(repo)/pull/\(number)", isDraft: draft,
                        updatedAt: now.addingTimeInterval(-minutesAgo * 60), repository: .init(nameWithOwner: repo), author: .init(login: author),
                        reviewDecision: review, mergeable: mergeable, headRefName: "feature/\(number)", additions: plus, deletions: minus,
                        commits: checks.map { .init(nodes: [.init(commit: .init(statusCheckRollup: .init(state: $0)))]) },
                        comments: .init(totalCount: comments), state: "OPEN")
        }
        plugin.toReview = [
            pr("acme/web", 1482, "Add Apple Pay to checkout", by: "priya-dev", minutesAgo: 8, review: "REVIEW_REQUIRED", checks: "SUCCESS", plus: 412, minus: 38, comments: 3),
            pr("acme/api", 977, "Rate-limit the export endpoint", by: "marco-k", minutesAgo: 35, review: "REVIEW_REQUIRED", checks: "PENDING", plus: 96, minus: 12, comments: 1),
            pr("acme/web", 1479, "Fix layout shift on product pages", by: "lena-w", minutesAgo: 120, review: "CHANGES_REQUESTED", checks: "SUCCESS", plus: 28, minus: 41, comments: 6),
            pr("acme/ios", 311, "Push notification when an order ships", by: "tom-b", minutesAgo: 260, review: "REVIEW_REQUIRED", checks: "FAILURE", plus: 233, minus: 17, comments: 0),
        ]
        plugin.mine = [
            pr("acme/api", 981, "Move cron jobs to the queue", by: "you", minutesAgo: 15, review: "APPROVED", checks: "SUCCESS", plus: 188, minus: 140, comments: 4),
            pr("acme/web", 1485, "Dark mode for the order screen", by: "you", minutesAgo: 50, review: "REVIEW_REQUIRED", checks: "PENDING", plus: 77, minus: 9, comments: 0),
            pr("acme/api", 969, "Audit log for admin actions", by: "you", minutesAgo: 1440, review: "REVIEW_REQUIRED", checks: "SUCCESS", mergeable: "CONFLICTING", plus: 520, minus: 61, comments: 2),
        ]
        plugin.recentlyClosed = [
            pr("acme/web", 1474, "Remove the legacy cart endpoint", by: "you", minutesAgo: 300, review: "APPROVED", checks: "SUCCESS", plus: 12, minus: 340, comments: 2),
        ].map { PullRequest(number: $0.number, title: $0.title, url: $0.url, isDraft: false, updatedAt: $0.updatedAt, repository: $0.repository, author: $0.author,
                            reviewDecision: $0.reviewDecision, mergeable: nil, headRefName: $0.headRefName, additions: $0.additions, deletions: $0.deletions,
                            commits: $0.commits, comments: $0.comments, state: "MERGED") }
        plugin.history = [3, 4, 2, 5, 6, 4, 3, 5, 7, 4]
        plugin.updatedAt = now
        plugin.loaded = true
    }

}
