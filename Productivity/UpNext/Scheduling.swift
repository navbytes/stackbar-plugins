import StackbarKit
import Foundation

extension UpNext {
    // MARK: Snooze and quick add

    /// The buttons on a reminder: join the call, and snooze for five minutes.
    /// Join runs join-event, so the join is remembered and auto-join won't open the call again.
    func reminderActions(_ event: CalendarEvent) -> [NotificationAction] {
        var actions = Self.meetingLink(for: event).map { [NotificationAction("Join on \($0.service)", command: "join-event", arguments: ["event": event.id])] } ?? []
        actions.append(NotificationAction("Snooze 5 Min", command: "snooze", arguments: ["event": event.id]))
        return actions
    }

    /// Snoozes the meeting with that id, or the one on now or next. An id
    /// that is no longer on the calendar snoozes nothing.
    func snooze(_ id: String?, minutes: Int = 5) -> CommandResult {
        let event: CalendarEvent
        if let id {
            guard let found = events.first(where: { $0.id == id }) else { return .failure("That meeting is no longer on your calendar") }
            event = found
        } else {
            guard let focused = focus() else { return .message("No meeting to snooze") }
            event = focused
        }
        snoozedUntil[event.id] = Date().addingTimeInterval(TimeInterval(minutes * 60))
        return .message("Reminding you about \(event.title) in \(minutes) min")
    }

    /// Reminds again about the events whose snooze has run out and that
    /// haven't ended or been hidden from the countdown.
    func remindSnoozed(now: Date) {
        let hidden = hiddenEvents
        for (id, due) in snoozedUntil where due <= now {
            snoozedUntil[id] = nil
            guard let event = events.first(where: { $0.id == id }), event.end > now, !hidden.contains(id) else { continue }
            let until = event.start.timeIntervalSince(now)
            let title = until > 60 ? "\(event.title) in \(Int((until / 60).rounded())) min" : until > -60 ? "\(event.title) is starting" : "\(event.title) started \(Int((-until / 60).rounded())) min ago"
            Stackbar.notify(title, body: Self.meetingLink(for: event).map { "On \($0.service)" } ?? event.location, actions: reminderActions(event))
        }
    }

    /// "Lunch with Sam tomorrow 1pm for 45m", "Call Ana at 5 pm", "Standup
    /// 10.30am", "Dentist fri 9:30", "Offsite next monday" (all day), "Offsite
    /// fri for 3 days" (all day, three days long). The day, the time and the
    /// length are taken out, with the "at" or "for" in front of them; the rest,
    /// as typed, is the title. A time already past today means tomorrow, and an
    /// explicit weekday whose time has passed means the week after.
    static func quickAdd(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> CalendarEventDraft? {
        // Matching ignores a trailing comma or dot; the title keeps the words as typed.
        let raw = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let cleaned = raw.map { word -> String in
            var word = word
            while let last = word.last, ",.".contains(last) { word.removeLast() }
            return word
        }
        let matchable = raw.indices.filter { !cleaned[$0].isEmpty }
        let words = matchable.map { cleaned[$0] }
        var phrases: [Phrase] = []
        var index = 0
        while index < words.count {
            if let phrase = timePhrase(words, at: index) ?? lengthPhrase(words, at: index) ?? dayPhrase(words, at: index) {
                phrases.append(phrase)
                index = phrase.words.upperBound
            } else {
                index += 1
            }
        }
        // The first time, length and day count are taken; a later one stays in the title.
        var taken = Set<Int>()
        var time: (hour: Int, minute: Int, guess: Bool)?
        var minutes: Int?
        var days: Int?
        for phrase in phrases {
            switch phrase.kind {
            case .time(let hour, let minute, let guess) where time == nil:
                time = (hour, minute, guess)
                taken.formUnion(phrase.words)
            case .length(let parsed) where minutes == nil:
                minutes = parsed
                taken.formUnion(phrase.words)
            case .days(let count) where days == nil:
                days = count
                taken.formUnion(phrase.words)
            default: break
            }
        }
        // "Tomorrow" beats "today" when both are written, and both leave the
        // title. An explicit day beats a weekday. A weekday written in full counts
        // anywhere; an abbreviation only when time, length or day words follow it,
        // so "Review sat scores" keeps "sat".
        let timeWords = Set(phrases.filter(\.isTimeLengthOrDays).flatMap(\.words))
        var day: Date?
        var weekdayPicked = false
        let explicit = phrases.filter(\.isTodayOrTomorrow)
        if !explicit.isEmpty {
            for phrase in explicit { taken.formUnion(phrase.words) }
            day = explicit.contains(where: \.isTomorrow) ? calendar.date(byAdding: .day, value: 1, to: now) : now
        } else if let weekday = phrases.first(where: { phrase in
            phrase.isWeekday && (phrase.isFullWeekday || (phrase.words.upperBound..<words.count).allSatisfy { timeWords.contains($0) })
        }), case .weekday(let number, let next, _) = weekday.kind {
            taken.formUnion(weekday.words)
            weekdayPicked = true
            day = next
                ? Self.next(weekday: number, after: calendar.date(byAdding: .day, value: 1, to: now) ?? now, calendar: calendar)
                : Self.next(weekday: number, after: now, calendar: calendar)
        }
        let title = matchable.indices.filter { !taken.contains($0) }.map { raw[matchable[$0]] }.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ",").union(.whitespaces))
        guard !title.isEmpty else { return nil }
        if let time {
            var hour = time.hour
            let base = day ?? now
            // A plain hour from 1 to 11 is the afternoon or evening: 1 to 6 always,
            // and 7 to 11 when the morning reading has passed and the evening one hasn't.
            if time.guess {
                let morning = calendar.date(bySettingHour: hour, minute: time.minute, second: 0, of: base)
                let evening = calendar.date(bySettingHour: hour + 12, minute: time.minute, second: 0, of: base)
                let isToday = calendar.isDate(base, inSameDayAs: now)
                if hour <= 6 || (isToday && (morning ?? .distantFuture) < now && (evening ?? .distantPast) >= now) {
                    hour += 12
                }
            }
            var start = calendar.date(bySettingHour: hour, minute: time.minute, second: 0, of: base) ?? now
            if start < now {
                if weekdayPicked {
                    start = calendar.date(byAdding: .day, value: 7, to: start) ?? start
                } else if day == nil {
                    start = calendar.date(byAdding: .day, value: 1, to: start) ?? start
                }
            }
            let end = days.flatMap { calendar.date(byAdding: .day, value: $0, to: start) } ?? start.addingTimeInterval(TimeInterval((minutes ?? 60) * 60))
            return CalendarEventDraft(title: title, start: start, end: end)
        }
        let start = calendar.startOfDay(for: day ?? now)
        let end = calendar.date(byAdding: .day, value: days ?? 1, to: start) ?? start
        return CalendarEventDraft(title: title, start: start, end: end, isAllDay: true)
    }

    /// A run of words the quick add takes out of the title.
    struct Phrase {
        enum Kind {
            /// `guess`: a plain hour from 1 to 11, which may be the afternoon or evening.
            case time(hour: Int, minute: Int, guess: Bool)
            case length(Int)
            case days(Int)
            case today, tomorrow
            /// `full`: the weekday is written in full, so it counts anywhere.
            case weekday(Int, next: Bool, full: Bool)
        }
        var words: Range<Int>
        var kind: Kind

        /// Time, length and day counts; a weekday abbreviation may be followed by these.
        var isTimeLengthOrDays: Bool {
            switch kind {
            case .time, .length, .days: return true
            default: return false
            }
        }

        var isTodayOrTomorrow: Bool {
            switch kind {
            case .today, .tomorrow: return true
            default: return false
            }
        }

        var isTomorrow: Bool {
            if case .tomorrow = kind { return true }
            return false
        }

        var isWeekday: Bool {
            if case .weekday = kind { return true }
            return false
        }

        var isFullWeekday: Bool {
            if case .weekday(_, _, let full) = kind { return full }
            return false
        }
    }

    /// "5 pm", "at 5pm", "at 12", "at 1" (a plain hour after "at"), "10.30am", "15:30", "noon".
    static func timePhrase(_ words: [String], at index: Int) -> Phrase? {
        func word(_ offset: Int) -> String? { index + offset < words.count ? words[index + offset] : nil }
        if word(0)?.lowercased() == "at", let next = word(1) {
            if let period = word(2).flatMap(meridiem), let parsed = clock(next + period) {
                return Phrase(words: index..<index + 3, kind: .time(hour: parsed.hour, minute: parsed.minute, guess: false))
            }
            if let parsed = timeAfterAt(next) {
                return Phrase(words: index..<index + 2, kind: .time(hour: parsed.hour, minute: parsed.minute, guess: parsed.guess))
            }
            return nil
        }
        if let period = word(1).flatMap(meridiem), let parsed = clock(words[index] + period) {
            return Phrase(words: index..<index + 2, kind: .time(hour: parsed.hour, minute: parsed.minute, guess: false))
        }
        if let parsed = clock(words[index]) {
            return Phrase(words: index..<index + 1, kind: .time(hour: parsed.hour, minute: parsed.minute, guess: false))
        }
        return nil
    }

    /// "for 3 days" (an all-day span), "30 minutes", "1 hour", "45m", "30min",
    /// "1h30", "1.5h", each minute or hour length optionally after "for".
    static func lengthPhrase(_ words: [String], at index: Int) -> Phrase? {
        if words[index].lowercased() == "for", index + 2 < words.count, let count = Int(words[index + 1]), (1...366).contains(count), ["day", "days"].contains(words[index + 2].lowercased()) {
            return Phrase(words: index..<index + 3, kind: .days(count))
        }
        if words[index].lowercased() == "for", index + 1 < words.count, let inner = lengthPhrase(words, at: index + 1) {
            return Phrase(words: index..<inner.words.upperBound, kind: inner.kind)
        }
        let word = words[index].lowercased()
        if let minutes = length(word) {
            return Phrase(words: index..<index + 1, kind: .length(minutes))
        }
        if index + 1 < words.count, lengthUnits.contains(words[index + 1].lowercased()), let minutes = length(word + words[index + 1].lowercased()) {
            return Phrase(words: index..<index + 2, kind: .length(minutes))
        }
        return nil
    }

    /// "today", "tomorrow" (or "tmr"), a weekday, or "next" and a weekday.
    static func dayPhrase(_ words: [String], at index: Int) -> Phrase? {
        let word = words[index].lowercased()
        switch word {
        case "today":
            return Phrase(words: index..<index + 1, kind: .today)
        case "tomorrow", "tmr", "tmrw":
            return Phrase(words: index..<index + 1, kind: .tomorrow)
        case "next":
            guard index + 1 < words.count, let weekday = weekdays[words[index + 1].lowercased()] else { return nil }
            return Phrase(words: index..<index + 2, kind: .weekday(weekday, next: true, full: fullWeekdays.contains(words[index + 1].lowercased())))
        default:
            guard let weekday = weekdays[word] else { return nil }
            return Phrase(words: index..<index + 1, kind: .weekday(weekday, next: false, full: fullWeekdays.contains(word)))
        }
    }

    static let lengthUnits = ["minute", "minutes", "min", "mins", "hour", "hours", "hr", "hrs"]

    static let fullWeekdays: Set<String> = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    static let weekdays: [String: Int] = [
        "sun": 1, "sunday": 1, "mon": 2, "monday": 2, "tue": 3, "tues": 3, "tuesday": 3, "wed": 4, "wednesday": 4,
        "thu": 5, "thur": 5, "thurs": 5, "thursday": 5, "fri": 6, "friday": 6, "sat": 7, "saturday": 7,
    ]

    /// The first day on or after `date` that is `weekday` (1 is Sunday).
    static func next(weekday: Int, after date: Date, calendar: Calendar) -> Date? {
        let ahead = (weekday - calendar.component(.weekday, from: date) + 7) % 7
        return calendar.date(byAdding: .day, value: ahead, to: date)
    }

    /// "3pm", "3:30pm", "15:30", "9:30", "10.30am", "noon", "midnight". A bare
    /// hour is a time only after "at" (see `timeAfterAt`).
    static func clock(_ word: String) -> (hour: Int, minute: Int)? {
        let text = word.lowercased()
        if text == "noon" { return (12, 0) }
        if text == "midnight" { return (0, 0) }
        var digits = text
        var period: String?
        for ending in ["am", "pm", "a", "p"] where digits.hasSuffix(ending) {
            period = ending.hasPrefix("a") ? "am" : "pm"
            digits = String(digits.dropLast(ending.count))
            break
        }
        let parts = digits.split(omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "." })
        guard (1...2).contains(parts.count), let hour = Int(parts[0]), parts[0].count <= 2 else { return nil }
        let minute = parts.count == 2 ? Int(parts[1]) : 0
        guard let minute, (0..<60).contains(minute), parts.count == 1 || parts[1].count == 2 else { return nil }
        // A bare number is only a time with am/pm or a colon, never a dotted one like "3.14".
        let usesDot = digits.contains(".")
        guard period != nil || (parts.count == 2 && !usesDot) else { return nil }
        switch period {
        case "am": return (1...12).contains(hour) ? (hour % 12, minute) : nil
        case "pm": return (1...12).contains(hour) ? (hour % 12 + 12, minute) : nil
        default: return (0..<24).contains(hour) ? (hour, minute) : nil
        }
    }

    /// "am" or "pm" when a word is one, as in "5 pm" or "a.m.".
    static func meridiem(_ word: String) -> String? {
        let text = word.lowercased().replacingOccurrences(of: ".", with: "")
        return text == "am" || text == "pm" ? text : nil
    }

    /// The time after "at": a time, a dotted "10.30" read as "10:30", or a bare
    /// hour from 0 to 23, so "at 12" is noon and "at 0" midnight. A plain 1 to 11
    /// is a `guess`: quickAdd decides whether it means the afternoon or morning.
    static func timeAfterAt(_ word: String) -> (hour: Int, minute: Int, guess: Bool)? {
        if let parsed = clock(word) ?? clock(word.replacingOccurrences(of: ".", with: ":")) {
            return (parsed.hour, parsed.minute, false)
        }
        guard !word.isEmpty, word.allSatisfy(\.isNumber), let hour = Int(word), (0...23).contains(hour) else { return nil }
        return (hour, 0, (1...11).contains(hour) && !word.hasPrefix("0"))
    }

    /// "45m", "45min", "1h", "1h30", "1h30m", "1.5h" in minutes. Days aren't a
    /// length: "3D printing" is a title.
    static func length(_ word: String) -> Int? {
        let units: [String: Double] = ["m": 1, "min": 1, "mins": 1, "minute": 1, "minutes": 1, "h": 60, "hr": 60, "hrs": 60, "hour": 60, "hours": 60]
        var total = 0.0
        var rest = Substring(word.lowercased())
        var afterHours = false
        while !rest.isEmpty {
            let number = rest.prefix { $0.isNumber || $0 == "." }
            rest = rest.dropFirst(number.count)
            let unit = rest.prefix { $0.isLetter }
            rest = rest.dropFirst(unit.count)
            guard let value = Double(number) else { return nil }
            // "1h30": a bare number after hours is minutes, and it ends the word.
            let scale: Double? = unit.isEmpty && afterHours && rest.isEmpty ? 1 : units[String(unit)]
            guard let scale else { return nil }
            total += value * scale
            afterHours = scale == 60
        }
        guard total > 0, total <= 31 * 1440 else { return nil }
        return Int(total.rounded())
    }

    /// The text the add-event view parses: what was typed, or the `text` a
    /// link or Shortcut passed.
    static func typed(_ invocation: CommandInvocation) -> String {
        let text = invocation.text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? (invocation["text"] ?? "").trimmingCharacters(in: .whitespaces) : text
    }

    /// "Today 1:00 PM–1:45 PM", "Fri, Nov 13 3:00 PM – Sun, Nov 15 3:00 PM" when a
    /// timed event ends on another day, "Tomorrow, all day", "Fri, Nov 13 – Sun, Nov 15, all day".
    static func whenText(_ draft: CalendarEventDraft) -> String {
        if draft.isAllDay {
            let last = Calendar.current.date(byAdding: .day, value: -1, to: draft.end) ?? draft.end
            let span = Calendar.current.isDate(last, inSameDayAs: draft.start) ? "" : " – \(dayName(last))"
            return "\(dayName(draft.start))\(span), all day"
        }
        if !Calendar.current.isDate(draft.end, inSameDayAs: draft.start) {
            return "\(dayName(draft.start)) \(time(draft.start)) – \(dayName(draft.end)) \(time(draft.end))"
        }
        return "\(dayName(draft.start)) \(time(draft.start))–\(time(draft.end))"
    }

    static func dayName(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// Adds the event to `calendar`, then says what was added and reads the
    /// calendars again. A second press, or a row from an earlier query, finds
    /// no draft and adds nothing.
    func save(_ draft: CalendarEventDraft, to calendar: CalendarInfo) async {
        guard addDraft == draft else { return }
        addDraft = nil
        var request = draft
        request.calendarID = calendar.id
        do {
            let saved = try await Stackbar.saveCalendarEvent(request)
            let message = "Added \(saved.title) to \(calendar.title)"
            addedText = message
            Stackbar.hud(message)
            try? await refresh()
        } catch {
            addDraft = addDraft ?? draft
            Stackbar.hud(Self.isAccessProblem("\(error)") ? "Up Next can't add to your calendar: allow Calendar access in System Settings" : "Couldn't add \(draft.title)", isError: true)
        }
    }

    func join(_ event: CalendarEvent) {
        if let link = Self.meetingLink(for: event) {
            markJoined(event.id)
            lastJoin = Date()
            Stackbar.open(openInApps ? Self.appURL(for: link) : link.url)
        } else if let url = event.url, Self.isWebURL(url) {
            markJoined(event.id)
            lastJoin = Date()
            Stackbar.open(url)
        }
    }

    /// Whether a link is one a browser opens: http or https, nothing else.
    static func isWebURL(_ url: String) -> Bool {
        guard let scheme = URLComponents(string: url)?.scheme?.lowercased() else { return false }
        return scheme == "https" || scheme == "http"
    }

    /// Remembers a join, in memory and on disk, so no later pass or restart opens the same call again.
    func markJoined(_ id: String) {
        joined.insert(id)
        joinedEvents = Array((joinedEvents.filter { $0 != id } + [id]).suffix(50))
    }

    /// A phone dial-in from the event: a `tel:` link, or a number starting
    /// with + (Zoom's "+16465588656,,123456789#" included). `tel` keeps the
    /// pauses and PIN so the call dials straight in.
    static func dialIn(for event: CalendarEvent) -> (display: String, tel: String)? {
        for text in [event.location, event.notes].compactMap({ $0 }) {
            if let match = text.firstMatch(of: /tel:(\+?[0-9,;#*]{7,})/) {
                let number = String(match.1)
                return (number.replacingOccurrences(of: ",", with: " ").trimmingCharacters(in: .whitespaces), "tel:" + number.replacingOccurrences(of: "#", with: "%23"))
            }
            if let match = text.firstMatch(of: /\+\d[\d \-().]{6,}\d(?:,,\d+#?)?/) {
                let raw = String(match.0)
                let digits = raw.filter { $0.isNumber || $0 == "+" || $0 == "," || $0 == "#" }
                guard digits.filter(\.isNumber).count >= 8 else { continue }
                return (raw.components(separatedBy: ",,").first ?? raw, "tel:" + digits.replacingOccurrences(of: "#", with: "%23"))
            }
        }
        return nil
    }

    /// The meeting app's own URL for Zoom and Teams links, so joining opens
    /// the app without leaving a browser tab behind. Other links stay https.
    static func appURL(for link: MeetingLink) -> String {
        guard let url = URLComponents(string: link.url), let host = url.host?.lowercased() else { return link.url }
        if link.service == "Zoom", url.path.hasPrefix("/j/") {
            let number = url.path.dropFirst(3).prefix { $0.isNumber }
            guard !number.isEmpty else { return link.url }
            var app = URLComponents()
            app.scheme = "zoommtg"
            app.host = host
            app.path = "/join"
            app.queryItems = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: String(number))]
                + (url.queryItems ?? []).filter { $0.name == "pwd" }
            return app.string ?? link.url
        }
        if link.service == "Teams", link.url.lowercased().hasPrefix("https://teams.microsoft.com/") {
            return "msteams:" + link.url.dropFirst("https://teams.microsoft.com".count)
        }
        return link.url
    }

    static let instantMeetings: [(name: String, url: String)] = [
        ("Google Meet", "https://meet.google.com/new"),
        ("Zoom", "https://zoom.us/start/videomeeting"),
        ("Teams", "https://teams.microsoft.com/l/meeting/new"),
    ]

    // MARK: Words

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func span(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 60 { return "\(max(1, minutes))m" }
        let hours = minutes / 60
        return minutes % 60 == 0 ? "\(hours)h" : "\(hours)h \(minutes % 60)m"
    }

    func countdown(_ event: CalendarEvent, now: Date = Date()) -> String {
        if event.start <= now { return "\(Self.span(event.end.timeIntervalSince(now))) left" }
        return "in \(Self.span(event.start.timeIntervalSince(now)))"
    }

    func shortTitle(_ title: String) -> String {
        let limit = max(4, Int(titleLength))
        return title.count > limit ? String(title.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…" : title
    }

    func subtitle(_ event: CalendarEvent) -> String {
        var parts: [String] = []
        parts.append(event.isAllDay ? "All day" : "\(Self.time(event.start))–\(Self.time(event.end))")
        if let link = Self.meetingLink(for: event) {
            parts.append(link.service)
        } else if let location = event.location, !location.isEmpty {
            parts.append(location.count > 40 ? String(location.prefix(39)) + "…" : location)
        }
        if event.attendees > 1 { parts.append("\(event.attendees) people") }
        parts.append(event.calendar)
        return parts.joined(separator: " · ")
    }

    // MARK: Flash marks

    /// When the coming-up mark can show; 0 turns it off.
    static let flashSoonChoices: [(title: String, minutes: Double)] = [
        ("60 min before", 60), ("30 min before", 30), ("15 min before", 15), ("10 min before", 10),
        ("5 min before", 5), ("1 min before", 1), ("Off", 0),
    ]
    /// When the starting mark can show; it lasts until two minutes in.
    static let flashNowChoices: [(title: String, minutes: Double)] = [
        ("5 min before", 5), ("1 min before", 1), ("As it starts", 0),
    ]

    /// Whether the coming-up mark shows for `event`: on, inside its window
    /// and not muted.
    func flashesSoon(_ event: CalendarEvent, now: Date) -> Bool {
        let until = event.start.timeIntervalSince(now)
        return flashEnabled && flashSoonMinutes > 0 && until > 0 && until <= flashSoonMinutes * 60 && !flashMutedSoon.contains(event.id)
    }

    /// Whether the starting mark shows for `event`: on, from its moment until
    /// two minutes after the start, and not muted.
    func flashesNow(_ event: CalendarEvent, now: Date) -> Bool {
        let until = event.start.timeIntervalSince(now)
        return flashEnabled && until <= flashNowMinutes * 60 && now < min(event.end, event.start.addingTimeInterval(2 * 60)) && !flashMutedNow.contains(event.id)
    }

    /// The mark, as text: the menu bar draws emoji and text as given but
    /// strips colors and symbol effects.
    var flashMark: String {
        let trimmed = flashIcon.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "🔴" : trimmed
    }

    /// Sets the mark from what was typed: trimmed, at most ten characters
    /// (so an emoji is never cut in half), the red circle when empty.
    func setFlashIcon(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        flashIcon = trimmed.isEmpty ? "🔴" : String(trimmed.prefix(10))
    }

    /// Mutes the mark a click stopped. Muting the coming-up mark leaves the
    /// starting one; muting the starting one mutes both, so a starting mark
    /// set before the start doesn't hand over to the coming-up one.
    func muteFlash(_ id: String, started: Bool) {
        flashMutedSoon = flashMutedSoon.filter { $0 != id } + [id]
        if started {
            flashMutedNow = flashMutedNow.filter { $0 != id } + [id]
            Stackbar.hud("Mark muted")
        } else {
            Stackbar.hud("Mark muted until the meeting starts")
        }
    }

}
