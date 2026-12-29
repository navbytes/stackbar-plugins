import StackbarKit
import Foundation

/// Slack in the menu bar and the palette: unread messages in the
/// conversations you watch, message search, a channel and people switcher,
/// sending a message, your status, snooze and presence, and your workspace's
/// custom emoji.
///
/// It talks to Slack's Web API with your own user token (`xoxp-…`), kept in
/// your Keychain as `SLACK_TOKEN`. The README has a Slack app manifest that
/// asks for exactly the scopes this plugin uses: create the app from it,
/// install it to your workspace and paste its User OAuth Token.
@main
final class Slack: StackbarPlugin {
    static let manifest = Manifest(
        id: "io.navbytes.stackbar.plugins.slack",
        name: "Slack",
        version: "1.1.2",
        summary: "Unread Slack conversations in the menu bar; search messages, jump to channels, send messages, set your status and snooze from the palette.",
        surfaces: [.menuBar, .panel, .settings],
        triggers: [.launch, .minutes(2), .wake],
        capabilities: [.network("slack.com"), .secret(name: "SLACK_TOKEN"), .userServer(secret: "SLACK_API_URL"), .openURLs(schemes: ["slack"])],
        minimumStackbar: "0.90.0",
        homepage: "https://github.com/navbytes/stackbar-plugins/tree/main/Productivity/Slack",
        accent: .violet,
        symbol: "number.square.fill"
    )

    // MARK: Previews

    static let previews: [PreviewScene<Slack>] = [
        PreviewScene("hero", "What's new in the conversations you watch") { plugin in
            plugin.sample()
        },
        PreviewScene("snoozed", "Snooze and status a click away") { plugin in
            plugin.sample()
            plugin.snoozedUntil = Date().addingTimeInterval(52 * 60)
            plugin.status = Status(text: "Focus time", emoji: ":headphones:", expiration: Date().addingTimeInterval(90 * 60))
        },
    ]

    func sample() {
        identity = Identity(user: "sam", userId: "U1", team: "Acme", teamId: "T1", url: "https://acme.slack.com/")
        directory = Directory(owner: "T1/U1", conversations: [
            Conversation(id: "D1", name: "Mei Tanaka", kind: .dm, userID: "U2"),
            Conversation(id: "C1", name: "eng-releases", kind: .channel, userID: nil),
            Conversation(id: "G1", name: "design-crit", kind: .group, userID: nil),
            Conversation(id: "C2", name: "general", kind: .channel, userID: nil),
        ], people: [Person(id: "U2", handle: "mei", name: "Mei Tanaka"), Person(id: "U3", handle: "ravi", name: "Ravi Kumar")], fetchedAt: Date())
        watched = ["D1", "C1", "G1", "C2"]
        let now = Date().timeIntervalSince1970
        func ts(_ minutesAgo: Double) -> String { String(format: "%.6f", now - minutesAgo * 60) }
        unread = [
            Unread(conversation: "D1", messages: [
                Message(ts: ts(3), user: "U2", text: "Can you look at the rollout doc before 3?"),
                Message(ts: ts(4), user: "U2", text: "Morning!"),
            ], more: false),
            Unread(conversation: "C1", messages: [
                Message(ts: ts(12), user: "U3", text: "2.14.0 is live on all regions :tada:"),
            ], more: false),
            Unread(conversation: "G1", messages: (0..<6).map { Message(ts: ts(40 + Double($0)), user: "U3", text: "New mocks for the settings page are up") }, more: false),
        ]
        loaded = true
    }

    // MARK: Model

    struct Identity: Codable, Equatable {
        let user: String
        let userId: String
        let team: String
        let teamId: String
        let url: String
    }

    enum Kind: String, Codable { case channel, group, dm, groupDM }

    struct Conversation: Codable, Equatable, Identifiable {
        let id: String
        let name: String
        let kind: Kind
        /// The other person in a direct message.
        let userID: String?

        var title: String {
            switch kind {
            case .channel, .group: return "#" + name
            case .dm, .groupDM: return name
            }
        }

        var symbol: String {
            switch kind {
            case .channel: return "number"
            case .group: return "lock"
            case .dm: return "person"
            case .groupDM: return "person.2"
            }
        }
    }

    struct Person: Codable, Equatable, Identifiable {
        let id: String
        let handle: String
        let name: String
    }

    /// Who the token belongs to, their conversations and the workspace's
    /// people, kept between launches and fetched again every six hours.
    struct Directory: Codable, Equatable {
        var owner = ""
        var conversations: [Conversation] = []
        var people: [Person] = []
        var fetchedAt: Date?
    }

    struct Message: Codable, Equatable, Identifiable {
        var id: String { ts }
        let ts: String
        let user: String?
        let text: String
    }

    /// A watched conversation's messages since you last read it, newest first.
    struct Unread: Equatable, Identifiable {
        var id: String { conversation }
        let conversation: String
        let messages: [Message]
        /// Slack has more than it sent.
        let more: Bool
    }

    struct Found: Equatable, Identifiable {
        var id: String { channelID + "/" + ts }
        let ts: String
        let text: String
        let user: String
        let channelID: String
        let channelName: String
        let permalink: String
    }

    struct Status: Equatable {
        let text: String
        let emoji: String
        let expiration: Date?
    }

    struct Emoji: Equatable, Identifiable {
        var id: String { name }
        let name: String
        let alias: String?
    }

    // MARK: State

    @Stored("directory") var directory = Directory()
    /// The conversations whose unread messages the menu bar counts, by id.
    @Stored("watched") var watched: [String] = []
    /// The newest message already seen in each watched conversation, so only
    /// newer ones notify.
    @Stored("seen") var seen: [String: String] = [:]
    @Stored("openIn") var openIn = "Slack app"
    @Stored("notify") var notifyNew = false
    @Stored("customServer") var customServer = false

    var identity: Identity?
    var unread: [Unread] = []
    var status: Status?
    var snoozedUntil: Date?
    var problem: String?
    var loaded = false
    var refreshedAt: Date?
    var settingsNote: String?

    var found: [Found] = []
    var foundText: String?
    var searchProblem: String?
    var emoji: [Emoji] = []
    var emojiProblem: String?
    var sendProblem: String?
    var sent: String?
    var statusProblem: String?

    let theme = Theme.violet
    static let maxWatched = 30
    static let missingToken = "Add your Slack user token (SLACK_TOKEN)"

}
