import StackbarKit
import Foundation

extension UpNext {
    // MARK: Commands

    @CommandBuilder var commands: [Command] {
        Command("join-next", title: "Join Next Meeting", symbol: "video", keywords: ["meeting", "zoom", "meet", "teams", "call", "join"]) { _ in
            guard let event = self.focus() else { return .message("No more meetings today") }
            guard Self.meetingLink(for: event) != nil || Self.isWebURL(event.url ?? "") else { return .failure("\(event.title) has no call link") }
            self.join(event)
            return .message("Joining \(event.title)")
        }
        Command("copy-next-link", title: "Copy Next Meeting Link", symbol: "link", keywords: ["meeting", "zoom", "meet", "teams", "call", "link"]) { _ in
            guard let event = self.focus() else { return .message("No more meetings today") }
            guard let link = Self.meetingLink(for: event) else { return .failure("\(event.title) has no call link") }
            return .copy(link.url)
        }
        // A view, so the event is shown before it's added: one row per calendar, the default first.
        Command("add-event", title: "Add Calendar Event", subtitle: "Like \"Lunch with Sam tomorrow 1pm for 45m\"", symbol: "calendar.badge.plus", keywords: ["calendar", "event", "meeting", "new", "add", "schedule", "create"])
            .argument("text", placeholder: "Lunch with Sam tomorrow 1pm", required: false)
            .view(search: { invocation in
                self.addDraft = Self.quickAdd(Self.typed(invocation))
                self.addedText = nil
                // The calendars don't change between keystrokes, so they're read at most every 30 seconds.
                if self.addCalendarsRead.map({ Date().timeIntervalSince($0) > 30 }) ?? true {
                    do {
                        self.addCalendars = try await Stackbar.writableCalendars()
                        self.addCalendarsRead = Date()
                        self.addProblem = nil
                    } catch {
                        self.addCalendars = []
                        self.addProblem = error
                    }
                }
            }) { invocation in
                if let addProblem = self.addProblem {
                    ContentUnavailableView(addProblem)
                } else if self.addCalendars.isEmpty {
                    ContentUnavailableView("No calendar to add to", symbol: "calendar.badge.exclamationmark", message: "Turn on a calendar in Calendar.app.")
                } else if let addedText = self.addedText {
                    ContentUnavailableView(addedText, symbol: "checkmark.circle")
                } else if let draft = self.addDraft {
                    let calendars = self.addCalendars.filter(\.isDefault) + self.addCalendars.filter { !$0.isDefault }
                    List(calendars) { calendar in
                        Row("\(draft.title) — \(Self.whenText(draft)) · \(calendar.title)", subtitle: calendar.account, symbol: "calendar.badge.plus", key: calendar.id)
                            .action("Add to \(calendar.title)") { await self.save(draft, to: calendar) }
                    }
                } else {
                    ContentUnavailableView(Self.typed(invocation).isEmpty ? "Add a calendar event" : "Give it a title and a time", symbol: "calendar.badge.plus", message: "Like \"Lunch with Sam tomorrow 1pm for 45m\"")
                }
            }
        // The Join button of a reminder or alert runs this, so the join counts
        // and auto-join won't open the call again. Without a meeting that's on
        // the calendar and has a call link, it opens nothing.
        Command("join-event", title: "Join Meeting", subtitle: "From a reminder or alert", symbol: "video") { invocation in
            guard let id = invocation["event"], let event = self.events.first(where: { $0.id == id }) else {
                return .failure("That meeting is no longer on your calendar")
            }
            guard Self.meetingLink(for: event) != nil else { return .failure("That meeting has no call link") }
            self.join(event)
            return .done
        }
        .argument("event", required: false)
        .stackbarOnly()
        Command("snooze", title: "Snooze Meeting Reminder", subtitle: "Remind again in five minutes", symbol: "zzz", keywords: ["meeting", "remind", "snooze", "later"]) { invocation in
            self.snooze(invocation["event"])
        }
        .argument("event", required: false)
        Command("agenda", title: "Today's Meetings", symbol: "calendar", keywords: ["meeting", "agenda", "calendar", "today", "schedule"])
            .view(search: { _ in
                // Each keystroke runs this, so the calendars are read at most every 30 seconds.
                if self.calendarsAreStale { try await self.refresh() }
            }) { invocation in
                let now = Date()
                let query = invocation.text.trimmingCharacters(in: .whitespaces)
                let today = self.visible
                    .filter { Calendar.current.isDate($0.start, inSameDayAs: now) && (self.showFinished || $0.isAllDay || $0.end > now) }
                    .filter { query.isEmpty || self.matches($0, query) }
                    .sorted { ($0.isAllDay ? 1 : 0, $0.start) < ($1.isAllDay ? 1 : 0, $1.start) }
                if today.isEmpty {
                    if let readProblem = self.readProblem, !self.loaded {
                        EmptyState(readProblem.title, symbol: "calendar.badge.exclamationmark", message: readProblem.message, theme: self.theme)
                    } else {
                        ContentUnavailableView(query.isEmpty ? "Nothing else today" : "No meetings match", symbol: "sun.max")
                    }
                } else {
                    List(today) { event in self.row(event, now: now) }
                }
            }
    }

    // MARK: Agents

    @ToolBuilder var tools: [AgentTool] {
        AgentTool("next_meeting", description: "The meeting on now or next, with its time and call link") { _ in
            guard let event = self.focus() else { return "No more meetings today." }
            return "\(event.title), \(self.subtitle(event)), \(self.countdown(event))" + (Self.meetingLink(for: event).map { "\nJoin: \($0.url)" } ?? "")
        }
        .optIn()
        AgentTool("agenda", description: "Meetings for today or tomorrow, one per line", parameters: [ToolParameter("day", description: "today or tomorrow (default today)", required: false)]) { arguments in
            let tomorrow = arguments.string("day")?.lowercased() == "tomorrow"
            let date = tomorrow ? Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date() : Date()
            let items = self.visible.filter { Calendar.current.isDate($0.start, inSameDayAs: date) }.sorted { $0.start < $1.start }
            return items.isEmpty ? "Nothing on the calendar \(tomorrow ? "tomorrow" : "today")." : items.map { "\($0.isAllDay ? "All day" : Self.time($0.start)) \($0.title)" }.joined(separator: "\n")
        }
        .optIn()
        AgentTool("join_next", description: "Open the call link of the meeting on now or next") { _ in
            guard let event = self.focus(), let link = Self.meetingLink(for: event) else { return "The next meeting has no call link." }
            self.join(event)
            return "Opening \(event.title) on \(link.service)."
        }
        .optIn()
    }
}
