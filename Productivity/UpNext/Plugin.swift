import StackbarKit
import Foundation

/// Your next meeting in the menu bar, with a one-click join.
///
/// It reads the calendars you have in Calendar.app (through the host, which
/// asks for access once), finds the video link in the location, URL or notes
/// (Zoom, Meet, Teams, Webex and a dozen more), counts down to it, reminds
/// you a few minutes before and again as it starts, and can open the call
/// for you. The panel steps through the week a day at a time, says how long
/// you are free, and flags meetings that clash.
@main
final class UpNext: StackbarPlugin {
    static let manifest = Manifest(
        id: "io.navbytes.stackbar.up-next",
        name: "Up Next",
        version: "1.9.0",
        summary: "Your next meeting in the menu bar, with a countdown and one-click join.",
        surfaces: [.menuBar, .panel, .window, .widget, .settings],
        triggers: [.launch, .every(.seconds(30)), .wake],
        capabilities: [.calendar, .calendarWrite],
        hotkey: "ctrl+option+j",
        hotkeyCommand: "join-next",
        minimumStackbar: "0.90.0",
        homepage: "https://github.com/navbytes/stackbar-plugins/tree/main/Productivity/UpNext",
        accent: .red,
        symbol: "calendar"
    )

    // MARK: Previews

    /// The simulated calendar outside the app is a sample working day.
    static let previews: [PreviewScene<UpNext>] = [
        PreviewScene("hero", "Your next meeting, one click from joining") { try await $0.refresh() },
        PreviewScene("week", "The day and the week's meeting load", surface: .window) { try await $0.refresh() },
        PreviewScene("widget", "What's next, on your desktop", surface: .widget) { try await $0.refresh() },
    ]

    // MARK: Meeting links

    struct Service {
        let name: String
        /// Lowercased fragments a link to this service contains.
        let patterns: [String]
    }

    /// Known video services, most specific first.
    static let services: [Service] = [
        Service(name: "Zoom", patterns: ["zoom.us/j/", "zoom.us/my/", "zoom.us/w/", "zoomgov.com/j/", "zoom.us/s/"]),
        Service(name: "Google Meet", patterns: ["meet.google.com/"]),
        Service(name: "Teams", patterns: ["teams.microsoft.com/l/meetup-join", "teams.live.com/meet", "teams.microsoft.com/meet"]),
        Service(name: "Webex", patterns: [".webex.com/meet", ".webex.com/join", ".webex.com/wbxmjs", ".webex.com/"]),
        Service(name: "Slack huddle", patterns: ["app.slack.com/huddle"]),
        Service(name: "FaceTime", patterns: ["facetime.apple.com/join"]),
        Service(name: "Chime", patterns: ["chime.aws/"]),
        Service(name: "GoTo Meeting", patterns: ["gotomeeting.com/join", "gotomeet.me/", "meet.goto.com/"]),
        Service(name: "Whereby", patterns: ["whereby.com/"]),
        Service(name: "Jitsi", patterns: ["meet.jit.si/"]),
        Service(name: "BlueJeans", patterns: ["bluejeans.com/"]),
        Service(name: "Around", patterns: ["around.co/"]),
        Service(name: "Tuple", patterns: ["tuple.app/c/"]),
        Service(name: "Gather", patterns: ["app.gather.town/"]),
        Service(name: "Skype", patterns: ["join.skype.com/"]),
        Service(name: "Discord", patterns: ["discord.gg/", "discord.com/channels/"]),
        Service(name: "Zoho Meeting", patterns: ["meeting.zoho.com/", "meeting.zoho.eu/"]),
        Service(name: "Livestorm", patterns: ["app.livestorm.co/"]),
    ]

    struct MeetingLink: Equatable {
        let url: String
        let service: String
    }

    /// The first video-call link in the event's location, URL or notes.
    static func meetingLink(for event: CalendarEvent) -> MeetingLink? {
        for text in [event.location, event.url, event.notes].compactMap({ $0 }) {
            for url in links(in: text) {
                if let service = service(for: url) {
                    return MeetingLink(url: url, service: service.name)
                }
            }
        }
        return nil
    }

    /// The service a link is for. Its host must be the service's own (or a
    /// subdomain of it) and its path must start with the service's path, so
    /// "evil.com/?r=zoom.us/j/1" and "evilzoom.us/j/1" are not Zoom.
    static func service(for url: String) -> Service? {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http", let host = parts.host?.lowercased() else { return nil }
        // URLComponents decodes the host, so "evil.com%2f.zoom.us" arrives as
        // "evil.com/.zoom.us": only letters, digits, hyphens and dots may remain.
        guard host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }) else { return nil }
        // Nor may the raw address hide a separator, a control character or a
        // dot-dot in its encoded form.
        let raw = url.lowercased()
        guard let schemeEnd = raw.range(of: "://") else { return nil }
        let afterScheme = raw[schemeEnd.upperBound...]
        let authority = afterScheme.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        guard !["%2f", "%5c", "%23", "%3f", "%00"].contains(where: { authority.contains($0) }) else { return nil }
        let rawPath = afterScheme.dropFirst(authority.count).prefix { $0 != "?" && $0 != "#" }
        guard !rawPath.contains("/..") && !rawPath.contains("%2e") else { return nil }
        let path = parts.path.lowercased()
        return services.first { service in
            service.patterns.contains { pattern in
                let slash = pattern.firstIndex(of: "/") ?? pattern.endIndex
                let domain = String(pattern[..<slash])
                let subdomainOnly = domain.hasPrefix(".")
                let name = subdomainOnly ? String(domain.dropFirst()) : domain
                let inDomain = subdomainOnly ? host.hasSuffix("." + name) : (host == name || host.hasSuffix("." + name))
                return inDomain && path.hasPrefix(String(pattern[slash...]))
            }
        }
    }

    /// Every http(s) URL in a piece of text, without trailing punctuation.
    /// A link a mail or security scanner wrapped is unwrapped, and a known
    /// service written without its scheme gets one.
    static func links(in text: String) -> [String] {
        var result: [String] = []
        for token in text.split(whereSeparator: { $0.isWhitespace || "<>\"'()[]{}".contains($0) }) {
            guard var url = linkText(token) else { continue }
            while let last = url.last, ".,;:!?".contains(last) { url.removeLast() }
            if url.count > 10 { result.append(unwrap(url)) }
        }
        return result
    }

    /// The link in a token: from its first http:// or https:// (whichever
    /// comes first, so a plain http link isn't skipped), else a known
    /// service's address without a scheme, as the token or after a label such
    /// as "Join:".
    static func linkText(_ token: Substring) -> String? {
        // Every service address has a slash, and most words don't.
        guard token.contains("/") else { return nil }
        let schemes = ["https://", "http://"].compactMap { token.range(of: $0, options: .caseInsensitive) }
        if let start = schemes.min(by: { $0.lowerBound < $1.lowerBound }) {
            return String(token[start.lowerBound...])
        }
        for candidate in [token, token.split(separator: ":").last ?? token] {
            let url = "https://" + String(candidate)
            if service(for: url) != nil { return url }
        }
        return nil
    }

    /// The address inside a link that a mail or security scanner wrapped it
    /// in, or the link itself. Outlook Safe Links, urldefense (v2 and v3) and
    /// Google's redirect are unwrapped; an address inside may be wrapped too.
    static func unwrap(_ url: String, depth: Int = 0) -> String {
        guard depth < 3, let parts = URLComponents(string: url), let host = parts.host?.lowercased() else { return url }
        var inner: String?
        if host.hasSuffix(".safelinks.protection.outlook.com") {
            inner = parts.queryItems?.first { $0.name == "url" }?.value
        } else if host == "urldefense.com", let start = url.range(of: "/v3/__") {
            // v3 puts the address between "__" and "__;".
            let rest = url[start.upperBound...]
            inner = rest.range(of: "__").map { String(rest[..<$0.lowerBound]) }
        } else if host == "urldefense.proofpoint.com" {
            // v2 writes "_" for "/" and "-" for "%".
            inner = parts.queryItems?.first { $0.name == "u" }?.value?
                .replacingOccurrences(of: "_", with: "/")
                .replacingOccurrences(of: "-", with: "%")
                .removingPercentEncoding
        } else if host == "google.com" || host.hasSuffix(".google.com"), parts.path == "/url" {
            inner = parts.queryItems?.first { $0.name == "q" }?.value
        }
        guard let inner, inner.lowercased().hasPrefix("http") else { return url }
        return unwrap(inner, depth: depth + 1)
    }

    // MARK: State

    @Stored("hiddenCalendars") var hiddenCalendars: [String] = []
    @Stored("showAllDay") var showAllDay = true
    @Stored("showDeclined") var showDeclined = false
    @Stored("onlyWithLinks") var onlyWithLinks = false
    @Stored("remindMinutes") var remindMinutes = 2.0
    @Stored("autoJoin") var autoJoin = false
    /// Cover the screen when a meeting starts, so it can't be missed.
    @Stored("fullScreenAlert") var fullScreenAlert = false
    @Stored("titleLength") var titleLength = 24.0
    @Stored("showTitle") var showTitle = true
    @Stored("openInApps") var openInApps = true
    @Stored("onlyWithPeople") var onlyWithPeople = false
    @Stored("showFinished") var showFinished = false
    /// Show the next meeting in the menu bar only this many hours ahead (0: any time today).
    @Stored("menuBarHours") var menuBarHours = 0.0
    /// Meetings hidden from the countdown, reminders and auto-join, by event id.
    @Stored("hiddenEvents") var hiddenEvents: [String] = []
    /// The last calls joined, by event id, so a restart doesn't open one again.
    @Stored("joinedEvents") var joinedEvents: [String] = []
    /// Whether the menu bar shows a mark as a meeting comes up and as it starts.
    @Stored("flashEnabled") var flashEnabled = false
    /// The coming-up mark shows this many minutes before a meeting (0: off).
    @Stored("flashSoonMinutes") var flashSoonMinutes = 5.0
    /// The starting mark shows from this many minutes before (0: as it starts).
    @Stored("flashNowMinutes") var flashNowMinutes = 0.0
    /// The mark: an emoji or short text of the user's choosing.
    @Stored("flashIcon") var flashIcon = "🔴"
    /// Meetings whose coming-up mark a click muted, by event id.
    @Stored("flashMutedSoon") var flashMutedSoon: [String] = []
    /// Meetings whose starting mark a click muted, by event id.
    @Stored("flashMutedNow") var flashMutedNow: [String] = []

    var events: [CalendarEvent] = [] {
        didSet { eventsVersion += 1 }
    }
    var eventsVersion = 0
    /// What `visible` last computed, and what it was computed from.
    var visibleCache: (key: VisibleKey, events: [CalendarEvent])?
    var calendars: [String] = []
    /// Why the last read failed, until one works.
    var readProblem: ReadProblem?
    var loaded = false
    /// Which day the panel shows: 0 is today (with tomorrow under it).
    var dayOffset = 0
    var reminded: Set<String> = []
    var nudged: Set<String> = []
    var joined: Set<String> = []
    var alerted: Set<String> = []
    var lastJoin: Date?
    var lastAlert: Date?
    var lastFetch: Date?

    /// Why the calendars couldn't be read. Only a permission problem says so;
    /// any other error gets a plain line, not its own text.
    enum ReadProblem {
        case access, other

        var title: String { self == .access ? "Allow calendar access" : "Couldn't read your calendars" }
        var message: String { self == .access ? "Allow Stackbar in System Settings → Privacy & Security → Calendars." : "Try again in a moment." }
        var banner: String { self == .access ? "Calendar access is off, so these may be out of date." : "Couldn't refresh your calendars, so these may be out of date." }
    }

    /// Whether the calendars were last read more than 30 seconds ago, or never.
    var calendarsAreStale: Bool { lastFetch.map { Date().timeIntervalSince($0) > 30 } ?? true }

    func refresh() async throws {
        let now = Date()
        lastFetch = now
        let start = Calendar.current.startOfDay(for: now)
        guard let end = Calendar.current.date(byAdding: .day, value: 7, to: start) else { return }
        do {
            let all = try await Stackbar.calendarEvents(from: start, to: end)
            calendars = Array(Set(all.map(\.calendar))).sorted()
            events = all
            // Hidden meetings that have left the week are forgotten, but only
            // once the list has grown, and never against an empty read.
            if hiddenEvents.count > 100, !all.isEmpty {
                let ids = Set(all.map(\.id))
                hiddenEvents = hiddenEvents.filter(ids.contains)
            }
            // Muted marks for meetings that have left the week go the same way.
            if max(flashMutedSoon.count, flashMutedNow.count) > 100, !all.isEmpty {
                let ids = Set(all.map(\.id))
                flashMutedSoon = flashMutedSoon.filter(ids.contains)
                flashMutedNow = flashMutedNow.filter(ids.contains)
            }
            readProblem = nil
            loaded = true
        } catch {
            readProblem = Self.isAccessProblem("\(error)") ? .access : .other
            return
        }
        remindAndJoin(now: now)
    }

    /// Whether an error's text is about permission, the one problem the panel says how to fix.
    static func isAccessProblem(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains("access") || text.localizedCaseInsensitiveContains("privacy")
    }

    struct VisibleKey: Equatable {
        var version: Int
        var hidden: [String]
        var allDay: Bool
        var declined: Bool
        var links: Bool
        var people: Bool
    }

    /// The events the settings let through. A render asks for this dozens of
    /// times (every row and day chip), and each setting read decodes its JSON,
    /// so the answer is kept until the events or a setting changes.
    var visible: [CalendarEvent] {
        let key = VisibleKey(version: eventsVersion, hidden: hiddenCalendars, allDay: showAllDay, declined: showDeclined, links: onlyWithLinks, people: onlyWithPeople)
        if let visibleCache, visibleCache.key == key { return visibleCache.events }
        let result = events.filter { event in
            !key.hidden.contains(event.calendar)
                && (key.allDay || !event.isAllDay)
                && (key.declined || event.participation != .declined)
                && (!key.links || event.isAllDay || Self.meetingLink(for: event) != nil)
                && (!key.people || event.isAllDay || event.attendees > 1)
        }
        visibleCache = (key, result)
        return result
    }

    /// Timed events that haven't ended and aren't hidden from the countdown, soonest first.
    func upcoming(now: Date = Date()) -> [CalendarEvent] {
        let hidden = hiddenEvents
        return visible.filter { !$0.isAllDay && $0.end > now && $0.participation != .declined && !hidden.contains($0.id) }.sorted { $0.start < $1.start }
    }

    /// What's on now (the latest-started one), else what's next today.
    func focus(now: Date = Date()) -> CalendarEvent? {
        let soon = upcoming(now: now)
        if let current = soon.filter({ $0.start <= now }).max(by: { $0.start < $1.start }) {
            // A meeting about to start beats one that is ending.
            if let next = soon.first(where: { $0.start > now }), next.start.timeIntervalSince(now) <= 5 * 60, current.end.timeIntervalSince(now) <= 5 * 60 { return next }
            return current
        }
        // Today's next one, or one soon after midnight (a late-night call
        // shouldn't vanish because the date changes first).
        return soon.first { Calendar.current.isDate($0.start, inSameDayAs: now) || $0.start.timeIntervalSince(now) <= 3 * 3600 }
    }

    func remindAndJoin(now: Date) {
        remindSnoozed(now: now)
        let due = upcoming(now: now)
        for event in due {
            let until = event.start.timeIntervalSince(now)
            // A nudge as it starts replaces the reminder when both are due at
            // once, as on launch or wake, so the two don't both fire.
            let nudge = remindMinutes > 0 && !fullScreenAlert && until <= 20 && until > -60 && !nudged.contains(event.id)
            if nudge { reminded.insert(event.id) }
            if remindMinutes > 0, until > 0, until <= remindMinutes * 60 + 15, !reminded.contains(event.id) {
                reminded.insert(event.id)
                let link = Self.meetingLink(for: event)
                Stackbar.notify(
                    "\(event.title) in \(max(1, Int((until / 60).rounded()))) min",
                    body: link.map { "On \($0.service)" } ?? event.location,
                    actions: reminderActions(event)
                )
            }
            if nudge {
                nudged.insert(event.id)
                let link = Self.meetingLink(for: event)
                Stackbar.notify("\(event.title) is starting", body: link.map { "On \($0.service)" } ?? event.location, actions: reminderActions(event))
            }
        }
        // Every meeting due for the full-screen alert in this pass shares one.
        // The host allows one alert a minute, so one that comes sooner waits
        // for the next pass, while its meeting is still in the window.
        if fullScreenAlert, lastAlert.map({ Date().timeIntervalSince($0) >= 61 }) ?? true {
            let starting = due.filter { event in
                let until = event.start.timeIntervalSince(now)
                return until <= 60 && until > -60 && !alerted.contains(event.id)
            }
            if !starting.isEmpty {
                postAlert(starting, now: now)
                alerted.formUnion(starting.map(\.id))
                lastAlert = Date()
            }
        }
        // Auto-join opens the meeting you're in, not every one starting together.
        if autoJoin, let event = focus(now: now), event.participation != .tentative, event.participation != .pending, Self.meetingLink(for: event) != nil {
            let until = event.start.timeIntervalSince(now)
            let joinedLately = lastJoin.map { now.timeIntervalSince($0) < 120 } ?? false
            if until <= 30, now < event.start.addingTimeInterval(120), !joined.contains(event.id), !joinedEvents.contains(event.id), !joinedLately {
                join(event)
            }
        }
        // Only events still in the fetched week can come round again, so
        // forget the rest (a Set has no order to keep "the latest" by).
        let current = Set(events.map(\.id))
        if reminded.count > 200 { reminded.formIntersection(current) }
        if joined.count > 200 { joined.formIntersection(current) }
        if alerted.count > 200 { alerted.formIntersection(current) }
        if nudged.count > 200 { nudged.formIntersection(current) }
    }

    /// The full-screen alert for the meetings starting now. One meeting gets
    /// its own; several share one that lists each and offers up to three Join
    /// buttons, then Call in if there's room.
    func postAlert(_ starting: [CalendarEvent], now: Date) {
        var actions: [NotificationAction] = []
        for event in starting where actions.count < 3 {
            guard let link = Self.meetingLink(for: event) else { continue }
            let label = starting.count == 1 ? "Join on \(link.service)" : "Join \(Self.clipped(event.title, 20))"
            actions.append(NotificationAction(label, command: "join-event", arguments: ["event": event.id]))
        }
        if actions.count < 3, let dial = starting.lazy.compactMap({ Self.dialIn(for: $0) }).first {
            actions.append(NotificationAction("Call in", url: dial.tel))
        }
        if starting.count == 1, let only = starting.first {
            Stackbar.alert(only.title, body: Self.alertLine(only, now: now), actions: actions)
        } else {
            let body = starting.map { "\($0.title) · \(Self.alertLine($0, now: now))" }.joined(separator: "\n")
            Stackbar.alert("\(starting.count) meetings starting", body: body, actions: actions)
        }
    }

    /// "Starts at 10:00 · Ada" until the meeting starts, then "Started at 10:00".
    static func alertLine(_ event: CalendarEvent, now: Date) -> String {
        guard event.start > now else { return "Started at \(time(event.start))" }
        return "Starts at \(time(event.start))" + (event.organizer.map { " · \($0)" } ?? "")
    }

    let theme = Theme.red
    /// Reminders the user snoozed, by event id, and when to remind again.
    var snoozedUntil: [String: Date] = [:]
    /// What the add-event view parsed from its text, what it last added, the
    /// calendars it can add to (read at most every 30 seconds), and why it can't.
    var addDraft: CalendarEventDraft?
    var addedText: String?
    var addCalendars: [CalendarInfo] = []
    var addCalendarsRead: Date?
    var addProblem: (any Error)?
}
