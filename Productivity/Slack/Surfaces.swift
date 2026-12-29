import StackbarKit
import Foundation

extension Slack {
    // MARK: Rows

    func row(_ item: Unread) -> Row {
        let conversation = conversation(item.conversation)
        let latest = item.messages[0]
        let who = latest.user.flatMap { personName($0) }
        let subtitle = (conversation?.kind == .dm || who == nil ? "" : who! + ": ") + plain(latest.text)
        let count = item.more ? "\(item.messages.count)+" : "\(item.messages.count)"
        return Row(conversation?.title ?? item.conversation, subtitle: subtitle, symbol: conversation?.symbol ?? "number", key: "unread-" + item.conversation)
            .badge(count + " · " + Self.ago(latest.ts), role: conversation?.kind == .dm ? .accent : .secondary)
            .preview(text: item.messages.reversed().map { message in
                (message.user.flatMap { personName($0) } ?? "Someone") + ": " + plain(message.text)
            }.joined(separator: "\n"), caption: conversation?.title)
            .action("Open in Slack") {
                if let conversation { self.open(self.link(conversation)) }
            }
            .action("Mark as Read", shortcut: "cmd+r") { try await self.markRead(item) }
            .navigate("Reply…", to: "compose", arguments: ["to": item.conversation], shortcut: "cmd+k")
    }

    func row(_ conversation: Conversation) -> Row {
        var row = Row(conversation.title, symbol: conversation.symbol, key: "conversation-" + conversation.id)
        if watched.contains(conversation.id) { row = row.badge("Watching") }
        return row
            .action("Open in Slack") { self.open(self.link(conversation)) }
            .navigate("Send Message…", to: "compose", arguments: ["to": conversation.id], shortcut: "cmd+k")
            .action(watched.contains(conversation.id) ? "Stop Watching" : "Watch for Unread", shortcut: "cmd+w") {
                if self.watched.contains(conversation.id) { self.unwatch(conversation.id) } else { self.watch(conversation.id); try await Stackbar.refresh() }
            }
            .action("Copy Link", shortcut: "cmd+shift+c") { Stackbar.copy("https://app.slack.com/client/\(self.identity?.teamId ?? "")/\(conversation.id)") }
    }

    func row(_ person: Person) -> Row {
        Row(person.name, subtitle: "@" + person.handle, symbol: "person", key: "person-" + person.id)
            .action("Open in Slack") { self.open(self.link(person: person)) }
            .navigate("Send Message…", to: "compose", arguments: ["to": person.id], shortcut: "cmd+k")
    }

    func row(_ match: Found) -> Row {
        Row(match.text.isEmpty ? "(no text)" : match.text, subtitle: [match.channelName, match.user, Self.ago(match.ts)].filter { !$0.isEmpty }.joined(separator: " · "), symbol: "text.bubble", key: "found-" + match.id)
            .preview(text: match.text, caption: match.channelName)
            .action("Open in Slack") { self.open(match.permalink) }
            .action("Copy Link", shortcut: "cmd+shift+c") { Stackbar.copy(match.permalink) }
            .action("Copy Text", shortcut: "cmd+c") { Stackbar.copy(match.text) }
            .navigate("Reply in Channel…", to: "compose", arguments: ["to": match.channelID], shortcut: "cmd+k")
    }

    // MARK: Surfaces

    var unreadCount: Int { unread.reduce(0) { $0 + $1.messages.count } }
    var directCount: Int { unread.filter { conversation($0.conversation)?.kind == .dm || conversation($0.conversation)?.kind == .groupDM }.reduce(0) { $0 + $1.messages.count } }

    @ViewBuilder var menuBar: ViewContent {
        if needsToken || !loaded {
            Label("", symbol: "number").role(.secondary)
        } else if problem != nil {
            Label("", symbol: "number").role(.warning)
        } else if unreadCount > 0 {
            Label("\(unreadCount)", symbol: snoozedUntil == nil ? "bubble.left.fill" : "moon.zzz.fill").role(directCount > 0 ? .warning : .primary)
        } else {
            Label("", symbol: snoozedUntil == nil ? "number" : "moon.zzz").role(.secondary)
        }
    }

    var subtitle: String {
        var parts = [identity?.team ?? "Slack"]
        if let status { parts.append("\(Self.emojiGlyph(status.emoji)) \(status.text)".trimmingCharacters(in: .whitespaces)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder var panel: ViewContent {
        VStack(spacing: Space.m) {
            if !loaded {
                PanelHeader("Slack", subtitle: "Checking…", symbol: "number", theme: theme)
            } else if needsToken {
                EmptyState("Connect Slack", symbol: "key.fill", message: "Create a Slack app from the manifest in this plugin's README, install it to your workspace and paste its User OAuth Token (xoxp-…). Stackbar keeps it in your Keychain.", theme: theme) {
                    ActionButton("Add Token", symbol: "key.fill", theme: theme, prominent: true) { try await Stackbar.refresh() }
                    ActionButton("Open Setup Guide", symbol: "book", theme: theme) { Stackbar.open(Self.manifest.homepage ?? "") }
                }
            } else if let problem, identity == nil {
                EmptyState("Can't reach Slack", symbol: "exclamationmark.triangle.fill", message: problem, theme: .critical) {
                    ActionButton("Try Again", symbol: "arrow.clockwise", theme: theme) { try await Stackbar.refresh() }
                }
            } else {
                PanelHeader(unreadCount == 0 ? "All caught up" : "\(unreadCount) unread", subtitle: subtitle, symbol: "number", theme: theme) {
                    IconButton("arrow.clockwise", label: "Refresh", theme: theme) { try await Stackbar.refresh() }
                }
                if let problem { Banner(problem) }
                if let until = snoozedUntil {
                    Banner("Notifications snoozed until \(Self.clock(until))", symbol: "moon.zzz.fill", theme: .info) {
                        ActionButton("Turn On", theme: theme, key: "end-snooze") { try await self.snooze(minutes: nil) }
                    }
                }
                if watched.isEmpty {
                    EmptyState("Watch a few conversations", symbol: "eye", message: "Pick up to \(Self.maxWatched) channels and people in Settings, or use Open Slack Channel and press ⌘W. Their unread messages show here and in the menu bar.", theme: theme)
                } else if unread.isEmpty {
                    EmptyState("Nothing unread", symbol: "checkmark.circle", message: "In the \(watched.count) conversations you watch.", theme: .success)
                } else {
                    Section("Unread") {
                        ForEach(unread) { item in self.row(item) }
                        if unread.count > 1 {
                            ActionButton("Mark All as Read", symbol: "checkmark.circle", theme: theme, key: "mark-all", confirm: markAllConfirm) { await self.markAllRead() }
                        }
                    }
                }
                HStack(spacing: Space.s) {
                    if snoozedUntil == nil {
                        ActionButton("Snooze 1 Hour", symbol: "moon.zzz", theme: theme, key: "snooze-hour") { try await self.snooze(minutes: 60) }
                    }
                    if status != nil {
                        ActionButton("Clear Status", symbol: "xmark.circle", theme: theme, key: "clear-status") { try await self.setStatus(text: "", emoji: "", minutes: nil) }
                    }
                    Spacer()
                }
            }
        }
    }

    @ViewBuilder var settings: ViewContent {
        Section("Watched conversations") {
            Text("Their unread messages show in the menu bar and the panel. At most \(Self.maxWatched); each takes two requests every two minutes.").style(.caption)
            ForEach(watched.map { id in (id: id, title: conversation(id)?.title ?? id) }.map(WatchedRow.init)) { item in
                Row(item.title, symbol: self.conversation(item.id)?.symbol ?? "number", key: "watched-" + item.id)
                    .action("Remove") { self.unwatch(item.id) }
            }
            TextField("Add #channel or @person", key: "add-watched") { text in
                if let match = self.resolve(text) {
                    self.watch(match.id)
                    self.settingsNote = nil
                    try await Stackbar.refresh()
                } else {
                    self.settingsNote = self.directory.conversations.isEmpty ? "Add your token first" : "No channel or direct message called \(text)"
                }
            }
            if let settingsNote { Text(settingsNote).role(.warning).style(.caption) }
        }
        Section("Open links in") {
            Picker("Open links in", options: ["Slack app", "Browser"], selection: openIn, style: .segmented) { self.openIn = $0 }
        }
        Section("Notifications") {
            Toggle("Notify about new messages in watched conversations", isOn: notifyNew) { self.notifyNew = $0 }
            Text("Off by default, since Slack's own app notifies too. Checked every two minutes.").style(.caption)
        }
        Section("Server") {
            Picker("Server", options: ["slack.com", "Other"], selection: customServer ? "Other" : "slack.com", style: .segmented) { choice in
                self.customServer = choice == "Other"
                try await Stackbar.refresh()
            }
            if customServer {
                Text("Stackbar asks for the server's address once (SLACK_API_URL), such as slack-gov.com for GovSlack or your company's Slack API gateway.").style(.caption)
            }
        }
        Section("Token") {
            Text("Create a Slack app from the manifest in this plugin's README, install it to your workspace and paste the User OAuth Token (xoxp-…). Stackbar keeps it in your Keychain as SLACK_TOKEN; change or clear it below.").style(.caption)
            if let problem { Text(problem).role(.warning).style(.caption) }
        }
    }

    struct WatchedRow: Identifiable { let id: String; let title: String }

    // MARK: Commands

    @CommandBuilder var commands: [Command] {
        Command("search", title: "Search Slack Messages", symbol: "magnifyingglass", keywords: ["slack", "message", "find"])
            .debounce(.milliseconds(250))
            .view(search: { invocation in await self.search(invocation.text) }) { invocation in
                if invocation.text.trimmingCharacters(in: .whitespaces).count < 2 {
                    ContentUnavailableView("Search your Slack messages", symbol: "magnifyingglass", message: "Slack's own search: in:#channel, from:@person, after:2026-01-01 and quotes work.")
                } else if let problem = self.searchProblem, self.found.isEmpty {
                    ContentUnavailableView("Can't search Slack", symbol: "exclamationmark.triangle", message: problem)
                } else if self.found.isEmpty {
                    ContentUnavailableView("No messages match", symbol: "magnifyingglass")
                } else {
                    List(self.found) { match in self.row(match) }
                }
            }
            .alias("sl")
        Command("open", title: "Open Slack Channel", symbol: "number", keywords: ["slack", "channel", "dm", "person", "switch"])
            .view(search: { _ in try await self.ensureDirectory() }) { _ in
                if let problem = self.problem, self.directory.conversations.isEmpty {
                    ContentUnavailableView("Can't reach Slack", symbol: "exclamationmark.triangle", message: problem)
                } else {
                    List(searchable: true) {
                        ForEach(self.directory.conversations) { conversation in self.row(conversation) }
                        ForEach(self.directory.people.filter { person in !self.directory.conversations.contains { $0.userID == person.id } && person.id != self.identity?.userId }) { person in self.row(person) }
                    }
                }
            }
        Command("open-conversation", title: "Open Slack Conversation") { invocation in
            guard let conversation = self.conversation(invocation["id"] ?? "") else { return .failure("Slack doesn't list that conversation") }
            return .open(url: self.link(conversation), app: nil)
        }
        .argument("id", placeholder: "Conversation ID")
        .stackbarOnly()
        Command("unread", title: "Slack Unread Messages", symbol: "bubble.left", keywords: ["slack", "unread", "new"])
            .view(search: { _ in try await self.refresh(maxAge: 15) }) { _ in
                if let problem = self.problem, self.unread.isEmpty {
                    ContentUnavailableView("Can't reach Slack", symbol: "exclamationmark.triangle", message: problem)
                } else if self.watched.isEmpty {
                    ContentUnavailableView("No watched conversations", symbol: "eye", message: "Open Slack Channel, then ⌘W on the ones you want here.")
                } else if self.unread.isEmpty {
                    ContentUnavailableView("Nothing unread", symbol: "checkmark.circle")
                } else {
                    List(searchable: true) {
                        ForEach(self.unread) { item in self.row(item) }
                        if self.unread.count > 1 {
                            Row("Mark All as Read", symbol: "checkmark.circle", key: "mark-all")
                                .action("Mark All as Read", confirm: self.markAllConfirm) { await self.markAllRead() }
                        }
                    }
                }
            }
        Command("send", title: "Send Slack Message", symbol: "paperplane", keywords: ["slack", "message", "dm", "post", "write"])
            .view(search: { _ in try await self.ensureDirectory() }) { _ in
                if let problem = self.problem, self.directory.conversations.isEmpty {
                    ContentUnavailableView("Can't reach Slack", symbol: "exclamationmark.triangle", message: problem)
                } else {
                    List(self.destinations.map { Destination(id: $0.id, title: $0.title, symbol: $0.symbol) }, searchable: true) { destination in
                        Row(destination.title, symbol: destination.symbol, key: "to-" + destination.id)
                            .navigate("Write Message", to: "compose", arguments: ["to": destination.id])
                    }
                }
            }
        Command("compose", title: "Slack Message").argument("to", placeholder: "Channel or person ID")
            .view { invocation in
                let target = invocation["to"] ?? ""
                Form(submit: "Send", key: "compose-" + target) {
                    FormField.multiline("Message to \(self.destinationName(target))", name: "text", placeholder: "Slack formatting works: *bold*, _italic_, `code`")
                } onSubmit: { values in
                    try await self.send(values.string("text") ?? "", to: target)
                }
                if let problem = self.sendProblem { Banner(problem) }
                if let sent = self.sent { Banner(sent, symbol: "checkmark.circle.fill", theme: .success) }
            }
            .stackbarOnly()
        Command("status", title: "Set Slack Status", symbol: "face.smiling", keywords: ["slack", "status", "away", "meeting"])
            .view(search: { _ in if self.identity == nil { try await Stackbar.refresh() } }) { _ in
                List {
                    ForEach(Self.presets) { preset in
                        Row("\(Self.emojiGlyph(preset.emoji)) \(preset.text)", subtitle: preset.until, key: "preset-" + preset.text)
                            .action("Set Status") { try await self.setStatus(text: preset.text, emoji: preset.emoji, minutes: preset.minutes) }
                    }
                    if let status = self.status {
                        Row("Clear Status", subtitle: "Now: \(Self.emojiGlyph(status.emoji)) \(status.text)", symbol: "xmark.circle", key: "clear")
                            .action("Clear Status") { try await self.setStatus(text: "", emoji: "", minutes: nil) }
                    }
                }
                Form(submit: "Set Custom Status", key: "custom-status") {
                    FormField.text("Status", name: "text", value: self.status?.text ?? "")
                    FormField.text("Emoji", name: "emoji", value: self.status?.emoji ?? ":speech_balloon:")
                    FormField.picker("Clear after", name: "expiry", options: Self.expiryChoices, selection: "Don't clear")
                } onSubmit: { values in
                    var emoji = (values.string("emoji") ?? "").trimmingCharacters(in: .whitespaces)
                    if !emoji.isEmpty, !emoji.hasPrefix(":") { emoji = ":" + emoji + ":" }
                    try await self.setStatus(text: values.string("text") ?? "", emoji: emoji, minutes: Self.expiryMinutes(values.string("expiry") ?? ""))
                }
                if let problem = self.statusProblem { Banner(problem) }
            }
        Command("clear-status", title: "Clear Slack Status", symbol: "xmark.circle", keywords: ["slack", "status"]) { _ in
            try await self.setStatus(text: "", emoji: "", minutes: nil)
            return .message("Slack status cleared")
        }
        Command("snooze", title: "Snooze Slack Notifications", symbol: "moon.zzz", keywords: ["slack", "dnd", "do not disturb", "pause"]) { invocation in
            let choice = invocation["for"] ?? "1 hour"
            try await self.snooze(minutes: Self.snoozeMinutes(choice))
            if let until = self.snoozedUntil { return .message("Slack snoozed until \(Self.clock(until))") }
            return .message("Slack notifications on")
        }
        .argument("for", required: false, default: "1 hour", options: Self.snoozeChoices)
        Command("presence", title: "Set Slack Presence", symbol: "circle.lefthalf.filled", keywords: ["slack", "away", "active", "online"]) { invocation in
            let away = invocation["presence"] == "Away"
            _ = try await self.call("users.setPresence", ["presence": away ? "away" : "auto"], as: Done.self)
            return .message(away ? "You show as away in Slack" : "Slack sets your presence automatically")
        }
        .argument("presence", required: false, default: "Away", options: ["Away", "Automatic"])
        Command("emoji", title: "Search Slack Emoji", symbol: "face.smiling.inverse", keywords: ["slack", "emoji", "custom", "reaction"])
            .view(search: { _ in await self.loadEmoji() }) { _ in
                if let problem = self.emojiProblem, self.emoji.isEmpty {
                    ContentUnavailableView("Can't load emoji", symbol: "exclamationmark.triangle", message: problem)
                } else if self.emoji.isEmpty {
                    ContentUnavailableView("No custom emoji", symbol: "face.smiling", message: "Your workspace hasn't added any yet.")
                } else {
                    List(Array(self.emoji.prefix(5000)), searchable: true) { item in
                        Row(":\(item.name):", subtitle: item.alias.map { "Alias of :\($0):" }, key: "emoji-" + item.name)
                            .action("Copy") { Stackbar.copy(":\(item.name):") }
                    }
                }
            }
    }

    struct Destination: Identifiable { let id: String; let title: String; let symbol: String }
}
