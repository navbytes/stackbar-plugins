import StackbarKit
import Foundation

extension PRCockpit {
    struct PullRequest: Decodable, Equatable {
        let number: Int
        let title: String
        let url: String
        let isDraft: Bool
        let updatedAt: Date
        let repository: Repository
        let author: Author?
        let reviewDecision: String?
        let mergeable: String?
        let headRefName: String?
        let additions: Int?
        let deletions: Int?
        let commits: Commits?
        let comments: Count?
        /// OPEN, CLOSED or MERGED.
        let state: String?
        /// The GraphQL id, for merging, auto-merge and ready for review.
        var nodeID: String? = nil
        /// Set while GitHub merges it by itself once it can.
        var autoMergeRequest: AutoMerge? = nil

        struct AutoMerge: Decodable, Equatable { let enabledAt: Date? }

        struct Count: Decodable, Equatable { let totalCount: Int }

        struct Repository: Decodable, Equatable {
            let nameWithOwner: String
            /// MERGE, SQUASH or REBASE: what this repository's merge button does for you.
            var viewerDefaultMergeMethod: String? = nil
        }
        struct Author: Decodable, Equatable { let login: String }
        struct Commits: Decodable, Equatable {
            struct Node: Decodable, Equatable {
                struct Commit: Decodable, Equatable {
                    struct Rollup: Decodable, Equatable { let state: String }
                    let statusCheckRollup: Rollup?
                }
                let commit: Commit
            }
            let nodes: [Node]
        }

        var repo: String { repository.nameWithOwner }
        var id: String { "\(repo)#\(number)" }

        /// SUCCESS, FAILURE, ERROR, PENDING, EXPECTED, or nil without checks.
        var checks: String? { commits?.nodes.last?.commit.statusCheckRollup?.state }
        var checksFailed: Bool { checks == "FAILURE" || checks == "ERROR" }
        /// Approved (or needing no review), checks green, no conflicts.
        var readyToMerge: Bool {
            !isDraft && (reviewDecision == "APPROVED" || reviewDecision == nil) && checks == "SUCCESS" && mergeable == "MERGEABLE"
        }
        /// How this repository merges, as GitHub's merge button does.
        var mergeMethod: String { repository.viewerDefaultMergeMethod ?? "MERGE" }
        /// "squash and merge", "rebase and merge" or "merge", for prompts.
        var mergeVerb: String {
            switch mergeMethod {
            case "SQUASH": "squash and merge"
            case "REBASE": "rebase and merge"
            default: "merge"
            }
        }
    }

    enum Tab: String, CaseIterable {
        case review = "To review"
        case mine = "Mine"
        case issues = "Issues"
        case inbox = "Inbox"

        /// Short, so four tabs and their counts fit the panel's width.
        var title: String { self == .review ? "Review" : rawValue }
    }

    /// One of your repositories (REST).
    struct Repo: Codable, Equatable, Identifiable {
        let id: Int
        let full_name: String
        let html_url: String
        let ssh_url: String
        let clone_url: String
        let description: String?
        let `private`: Bool
        let fork: Bool
        let archived: Bool
        let has_issues: Bool
        let open_issues_count: Int
        let stargazers_count: Int
        let pushed_at: Date?
    }

    /// An issue assigned to you (REST).
    struct Issue: Decodable, Equatable, Identifiable {
        struct Label: Decodable, Equatable { let name: String }
        struct Repository: Decodable, Equatable { let full_name: String }
        let id: Int
        let number: Int
        let title: String
        let html_url: String
        let updated_at: Date
        let labels: [Label]
        let repository: Repository?
        let pull_request: [String: String?]?

        var reference: String { "\(repository?.full_name ?? "")#\(number)" }
    }

    /// One thread from GitHub's notifications inbox (REST).
    struct InboxItem: Decodable, Equatable {
        struct Subject: Decodable, Equatable {
            let title: String
            let url: String?
            let type: String
        }
        struct Repository: Decodable, Equatable {
            let full_name: String
            let html_url: String
        }
        let id: String
        let reason: String
        let unread: Bool
        let updated_at: Date
        let subject: Subject
        let repository: Repository

        /// The page on github.com (or the Enterprise server): the API URL
        /// turned into the web one.
        var webURL: String {
            guard let api = subject.url, let repos = api.range(of: "/repos/") else {
                return subject.type == "Release" ? repository.html_url + "/releases" : repository.html_url
            }
            // html_url is https://host/owner/repo; the web root is what comes before owner/repo.
            let webRoot = repository.html_url.hasSuffix(repository.full_name)
                ? String(repository.html_url.dropLast(repository.full_name.count)) : "https://github.com/"
            return webRoot + api[repos.upperBound...]
                .replacingOccurrences(of: "/pulls/", with: "/pull/")
                .replacingOccurrences(of: "/commits/", with: "/commit/")
        }

        var reasonText: String {
            switch reason {
            case "mention": return "mentioned you"
            case "team_mention": return "mentioned your team"
            case "review_requested": return "review requested"
            case "assign": return "assigned to you"
            case "author": return "you opened it"
            case "comment": return "new comment"
            case "ci_activity": return "CI activity"
            case "state_change": return "state changed"
            case "subscribed", "manual": return "watching"
            default: return reason.replacingOccurrences(of: "_", with: " ")
            }
        }

        var symbol: String {
            switch subject.type {
            case "PullRequest": return "arrow.triangle.pull"
            case "Issue": return "smallcircle.filled.circle"
            case "Release": return "tag"
            case "Discussion": return "bubble.left.and.bubble.right"
            case "CheckSuite": return "checkmark.seal"
            default: return "bell"
            }
        }
    }

    struct Reply: Decodable {
        struct Data: Decodable {
            /// Search results, skipping any node that isn't a pull request.
            struct Search: Decodable {
                let nodes: [PullRequest]
                /// How many pull requests match, however many were sent.
                let issueCount: Int?
                private enum Keys: String, CodingKey { case nodes, issueCount }
                private struct Skip: Decodable {}

                init(from decoder: Decoder) throws {
                    let keys = try decoder.container(keyedBy: Keys.self)
                    issueCount = try keys.decodeIfPresent(Int.self, forKey: .issueCount)
                    var list = try keys.nestedUnkeyedContainer(forKey: .nodes)
                    var found: [PullRequest] = []
                    while !list.isAtEnd {
                        if try list.decodeNil() { continue }
                        if let pr = try? list.decode(PullRequest.self) { found.append(pr) } else { _ = try list.decode(Skip.self) }
                    }
                    nodes = found
                }
            }
            let review: Search
            let mine: Search
            /// Yours closed or merged in the last two days.
            let closed: Search?
        }
        struct Problem: Decodable { let message: String }
        let data: Data?
        let errors: [Problem]?
    }

    /// One search of GitHub, for the Search Pull Requests command.
    struct SearchReply: Decodable {
        struct Data: Decodable {
            let found: Reply.Data.Search
            let requested: Reply.Data.Search?
        }
        let data: Data?
        let errors: [Reply.Problem]?
    }

    nonisolated static let fragment = """
    fragment pr on PullRequest { nodeID: id number title url isDraft updatedAt state repository { nameWithOwner viewerDefaultMergeMethod } author { login } \
    autoMergeRequest { enabledAt } reviewDecision mergeable headRefName additions deletions comments { totalCount } commits(last: 1) { nodes { commit { statusCheckRollup { state } } } } }
    """

}
