import StackbarKit
import Foundation

extension UpNext {
    // MARK: Surfaces

    @ViewBuilder var menuBar: ViewContent {
        if readProblem != nil && !loaded {
            Label("", symbol: "calendar.badge.exclamationmark").role(.warning)
        } else if let event = focus(), menuBarHours == 0 || event.start.timeIntervalSinceNow <= menuBarHours * 3600 {
            let symbol = Self.meetingLink(for: event) != nil ? "video" : "calendar"
            let now = Date()
            let until = event.start.timeIntervalSince(now)
            if flashesNow(event, now: now) {
                HStack(spacing: Space.xs) {
                    Text(flashMark)
                    Image(systemName: symbol)
                    if showTitle { Text(shortTitle(event.title) + " ·") }
                    Text(countdown(event, now: now))
                }
                .foreground(.role(.critical))
            } else if flashesSoon(event, now: now) {
                HStack(spacing: Space.xs) {
                    Text(flashMark)
                    Image(systemName: symbol)
                    if showTitle { Text(shortTitle(event.title) + " ·") }
                    if until <= 10 * 60 {
                        TimerText(TimeRange(start: now, end: event.start))
                    } else {
                        Text(countdown(event, now: now))
                    }
                }
                .foreground(.role(.warning))
            } else if until > 0, until <= 10 * 60 {
                // The host counts down, so it never says "in 1m" as the call starts.
                HStack(spacing: Space.xs) {
                    Image(systemName: symbol)
                    if showTitle { Text(shortTitle(event.title) + " ·") }
                    TimerText(TimeRange(start: now, end: event.start))
                }
                .foreground(.role(.warning))
            } else {
                Label(showTitle ? "\(shortTitle(event.title)) · \(countdown(event))" : countdown(event), symbol: symbol).role(.primary)
            }
        } else {
            Label("", symbol: "calendar").role(.secondary)
        }
    }

    /// While a mark shows, a left click mutes it; otherwise the click opens
    /// the panel as usual.
    var menuBarClick: MenuBarAction? {
        let now = Date()
        guard let event = focus(now: now) else { return nil }
        if flashesNow(event, now: now) {
            return MenuBarAction("Mute the mark") { self.muteFlash(event.id, started: true) }
        }
        if flashesSoon(event, now: now) {
            return MenuBarAction("Mute the mark") { self.muteFlash(event.id, started: false) }
        }
        return nil
    }

    @ViewBuilder var panel: ViewContent {
        let now = Date()
        if let readProblem, !loaded {
            EmptyState(readProblem.title, symbol: "calendar.badge.exclamationmark", message: readProblem.message, theme: theme) {
                ActionButton("Try Again", symbol: "arrow.clockwise", theme: theme, prominent: true) { try await self.refresh() }
            }
        } else {
            header(now: now)
            if let readProblem { Banner(readProblem.banner) }
            hero(now: now)
            if loaded { dayPicker(now: now) }
            let shown = date(offset: dayOffset, from: now)
            if loaded, !meetings(on: shown).isEmpty { dayCard(now: now, on: shown) }
            List(searchable: true) {
                if dayOffset == 0 {
                    day("Today", now, now: now)
                    if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) {
                        day("Tomorrow", tomorrow, now: now, startingOnly: true)
                    }
                } else {
                    day(shown.formatted(.dateTime.weekday(.wide).day().month(.wide)), shown, now: now)
                }
            }
            if dayOffset > 0, meetings(on: shown).isEmpty, visible.filter({ $0.isAllDay && Calendar.current.isDate($0.start, inSameDayAs: shown) }).isEmpty {
                EmptyState("Nothing on \(shown.formatted(.dateTime.weekday(.wide)))", symbol: "sun.max", theme: theme)
            }
        }
    }

    @ViewBuilder func header(now: Date) -> ViewContent {
        let count = meetings(on: now).count
        let hours = meetingHours(on: now)
        let free = freeUntil(now: now).map { " · Free until \(Self.time($0))" } ?? ""
        PanelHeader(now.formatted(.dateTime.weekday(.wide).day().month(.wide)),
                    subtitle: !loaded ? "Reading your calendars…" : count == 0 ? "No meetings today" : "\(count) meeting\(count == 1 ? "" : "s") today · \(Self.hours(hours))" + free,
                    symbol: "calendar", theme: theme)
    }

    /// When the next meeting starts, while you're between meetings today.
    func freeUntil(now: Date) -> Date? {
        let soon = upcoming(now: now)
        guard !soon.contains(where: { $0.start <= now }) else { return nil }
        return soon.first { Calendar.current.isDate($0.start, inSameDayAs: now) }?.start
    }

    func date(offset: Int, from now: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: now) ?? now
    }

    /// Today and the next six days as chips, each day's meeting count under
    /// its name's tooltip.
    @ViewBuilder func dayPicker(now: Date) -> ViewContent {
        HStack(spacing: Space.xs) {
            ForEach(Array(0..<7)) { offset in
                let date = self.date(offset: offset, from: now)
                let count = self.meetings(on: date).count
                Chip(offset == 0 ? "Today" : date.formatted(.dateTime.weekday(.abbreviated)), theme: theme, selected: offset == dayOffset, key: "day-\(offset)") { self.dayOffset = offset }
                    .accessibilityLabel("\(offset == 0 ? "Today" : date.formatted(.dateTime.weekday(.wide))): \(count) meeting\(count == 1 ? "" : "s")")
            }
            Spacer(minLength: 0)
        }
    }

    /// Other meetings you go to that share some of this one's time.
    func clashes(with event: CalendarEvent) -> [CalendarEvent] {
        guard !event.isAllDay, event.participation != .declined else { return [] }
        return meetings(on: event.start).filter { $0.id != event.id && $0.start < event.end && $0.end > event.start }
    }

    /// What's on now or next, as big as the panel gets.
    @ViewBuilder func hero(now: Date) -> ViewContent {
        if let event = focus(now: now) {
            let link = Self.meetingLink(for: event)
            let dial = Self.dialIn(for: event)
            let started = event.start <= now
            // Sized by its content, unlike a Backdrop, so there's no empty band.
            VStack(spacing: Space.m) {
                HStack(alignment: .end, spacing: Space.m) {
                    VStack(spacing: Space.xxs) {
                        HStack(spacing: Space.xs) {
                            Image(systemName: started ? "record.circle.fill" : "clock.fill").font(size: 10, weight: .bold).symbolEffect(started ? .pulse : .breathe)
                            Text(started ? "NOW" : "NEXT").typography(.overline)
                        }
                        Text(Self.clipped(event.title, 30)).typography(Typography(size: 18, weight: .bold))
                        Text(heroDetail(event)).typography(.caption).opacity(0.85)
                    }
                    .frame(fillWidth: true, alignment: .leading)
                    clock(event, now: now)
                }
                if link != nil || dial != nil {
                    HStack(spacing: Space.s) {
                        if let link {
                            ActionButton("Join \(link.service)", symbol: "video.fill", theme: theme, prominent: true, fillWidth: true, key: "join-focus") { self.join(event) }
                        }
                        if let dial {
                            Button(key: "call-focus", action: { Stackbar.open(dial.tel) }) {
                                HStack(spacing: Space.xs) {
                                    Image(systemName: "phone.fill").font(size: 12, weight: .semibold)
                                    Text("Call in").typography(.headline)
                                }
                                .padding(horizontal: Space.m, vertical: Space.s)
                                .frame(fillWidth: link == nil)
                                .background(.material(.glass), in: .capsule)
                            }
                        }
                    }
                }
            }
            .foreground(.onMedia)
            .padding(Space.l)
            .frame(fillWidth: true, alignment: .leading)
            .background(.scrim, in: .roundedRectangle(cornerRadius: Radius.large + 2))
            .background(stage(for: event), in: .roundedRectangle(cornerRadius: Radius.large + 2))
        } else if loaded {
            HeroCard(theme: theme, spacing: Space.s) {
                HStack(spacing: Space.m) {
                    IconTile("sun.max.fill", theme: .amber, size: 40)
                    VStack(spacing: Space.xxs) {
                        Text("Nothing else today").typography(.title)
                        Text("Enjoy the focus time").role(.secondary).typography(.caption)
                    }
                    .frame(fillWidth: true, alignment: .leading)
                }
                startChips
            }
        }
        if focus(now: now) != nil || !loaded {
            startChips
        }
    }

    /// Start an instant call: chips, so picking the same one twice works.
    @ViewBuilder var startChips: ViewContent {
        HStack(spacing: Space.xs + 2) {
            Text("Start a call").role(.secondary).typography(.caption)
            ForEach(Self.instantMeetings) { meeting in
                Chip(meeting.name == "Google Meet" ? "Meet" : meeting.name,
                     theme: theme, key: "start-\(meeting.name)") { Stackbar.open(meeting.url) }
            }
            Spacer()
        }
    }

    /// The stage behind the next meeting: its calendar's color, deepening
    /// to night, so the hero says which calendar at a glance.
    func stage(for event: CalendarEvent) -> Paint {
        guard let color = event.calendarColor, HexColor.components(color) != nil else { return theme.vivid }
        return .gradient([color, "#1B1530"], angle: 45)
    }

    /// Time left as a ring once it has started, else a countdown.
    @ViewBuilder func clock(_ event: CalendarEvent, now: Date) -> ViewContent {
        if event.start <= now {
            ZStack {
                Circle().stroke(.hex("#FFFFFF40"), lineWidth: 5)
                ProgressBar(timing: TimeRange(start: event.start, end: event.end), style: .ring(lineWidth: 5)).foreground(.onMedia)
                VStack(alignment: .center, spacing: 0) {
                    Text(Self.span(event.end.timeIntervalSince(now))).typography(Typography(size: 14, weight: .bold, design: .rounded, monospacedDigit: true)).numericTransition()
                    Text("left").typography(.caption).opacity(0.8)
                }
            }
            .frame(width: 62, height: 62)
        } else if event.start.timeIntervalSince(now) < 3600 {
            VStack(alignment: .end, spacing: 0) {
                TimerText(TimeRange(start: now, end: event.start)).typography(Typography(size: 26, weight: .heavy, design: .rounded, monospacedDigit: true))
                Text("until it starts").typography(.caption).opacity(0.8)
            }
        } else {
            Text(countdown(event, now: now)).typography(Typography(size: 26, weight: .heavy, design: .rounded, monospacedDigit: true)).numericTransition()
        }
    }

    static func clipped(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }

    func heroDetail(_ event: CalendarEvent) -> String {
        var parts = ["\(Self.time(event.start))–\(Self.time(event.end))"]
        if let link = Self.meetingLink(for: event) {
            parts.append(link.service)
        } else if let location = event.location, !location.isEmpty {
            parts.append(location.count > 30 ? String(location.prefix(29)) + "…" : location)
        }
        if event.attendees > 1 { parts.append("\(event.attendees) people") }
        return parts.joined(separator: " · ")
    }

    /// Today's meetings on a bar from the morning to the evening, with now marked.
    @ViewBuilder func dayCard(now: Date, on date: Date? = nil) -> ViewContent {
        let start = Calendar.current.startOfDay(for: date ?? now)
        let todays = meetings(on: date ?? now)
        let first = min(8, todays.map { Int($0.start.timeIntervalSince(start) / 3600) }.min() ?? 8)
        let last = max(20, todays.map { Int(($0.end.timeIntervalSince(start) / 3600).rounded(.up)) }.max() ?? 20)
        let from = start.addingTimeInterval(Double(max(0, first)) * 3600)
        let span = Double(min(24, last) - max(0, first)) * 3600
        let fraction = { (date: Date) in date.timeIntervalSince(from) / span }
        Card(spacing: Space.xs + 2) {
            DayBar(todays.map { fraction($0.start)...max(fraction($0.start), fraction($0.end)) }, now: (0...1).contains(fraction(now)) ? fraction(now) : nil, theme: theme)
            HStack {
                ForEach(Array(stride(from: max(0, first), through: min(24, last), by: max(1, (min(24, last) - max(0, first)) / 3)).enumerated())) { index, hour in
                    if index > 0 { Spacer() }
                    Text("\(hour)").role(.secondary).typography(.captionNumber)
                }
            }
            .frame(width: 332)
        }
    }

    /// The window adds the week's meeting load.
    @ViewBuilder var window: ViewContent {
        panel
        if loaded {
            let calendar = Calendar.current
            let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: Date()) }
            let load = days.map { (meetingHours(on: $0) * 10).rounded() / 10 }
            Card("Meeting load", detail: "\(Self.hours(load.reduce(0, +))) in the next 7 days", spacing: Space.s) {
                Chart(values: load, kind: .bar, labels: days.map { calendar.shortWeekdaySymbols[calendar.component(.weekday, from: $0) - 1] }, unit: "h", goal: 4, highlight: 0)
                    .foreground(theme.solidPaint)
            }
            let today = byCalendar(on: Date())
            if today.count > 1 {
                Card("Today by calendar", spacing: Space.s) {
                    Chart(values: today.map(\.hours), kind: .donut, labels: today.map(\.name), unit: "h")
                }
            }
        }
    }

    /// A working day, for the "in meetings today" gauge.
    static let workday = 8.0

    static func hours(_ value: Double) -> String {
        let minutes = Int((value * 60).rounded())
        return minutes >= 60 ? "\(minutes / 60)h" + (minutes % 60 > 0 ? " \(minutes % 60)m" : "") : "\(minutes)m"
    }

    /// Timed events you go to (not declined) that overlap the day.
    func meetings(on date: Date) -> [CalendarEvent] {
        let start = Calendar.current.startOfDay(for: date)
        let end = Self.dayEnd(start)
        return visible.filter { !$0.isAllDay && $0.participation != .declined && $0.start < end && $0.end > start }
    }

    /// Hours of the day in meetings, overlaps counted once.
    func meetingHours(on date: Date) -> Double {
        let start = Calendar.current.startOfDay(for: date)
        let end = Self.dayEnd(start)
        let spans = meetings(on: date).map { (max($0.start, start), min($0.end, end)) }.sorted { $0.0 < $1.0 }
        var total = 0.0
        var cursor = start
        for (from, to) in spans where to > cursor {
            total += to.timeIntervalSince(max(from, cursor))
            cursor = to
        }
        return total / 3600
    }

    /// Midnight that ends the day starting at `start` (23 or 25 hours on a daylight-saving day).
    static func dayEnd(_ start: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
    }

    func byCalendar(on date: Date) -> [(name: String, hours: Double)] {
        let start = Calendar.current.startOfDay(for: date)
        let end = Self.dayEnd(start)
        let grouped = Dictionary(grouping: meetings(on: date), by: \.calendar).mapValues { events in
            events.reduce(0.0) { $0 + min($1.end, end).timeIntervalSince(max($1.start, start)) / 3600 }
        }
        return grouped.map { (name: $0.key, hours: ($0.value * 10).rounded() / 10) }.sorted { $0.hours > $1.hours }
    }

    /// A day's events. `startingOnly` lists those that start that day, so one
    /// that runs past midnight isn't listed under both days.
    @ViewBuilder func day(_ title: String, _ date: Date, now: Date, startingOnly: Bool = false) -> ViewContent {
        let dayStart = Calendar.current.startOfDay(for: date)
        let dayEnd = Self.dayEnd(dayStart)
        // Timed events first (soonest on top, so Return joins it), all-day ones after.
        let items = visible.filter { event in
            let inDay = startingOnly ? event.start >= dayStart && event.start < dayEnd : event.start < dayEnd && event.end > dayStart
            return inDay && (showFinished || event.isAllDay || event.end > now)
        }
        .sorted { ($0.isAllDay ? 1 : 0, $0.start) < ($1.isAllDay ? 1 : 0, $1.start) }
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { event in row(event, now: now) }
            }
        }
    }

    func row(_ event: CalendarEvent, now: Date) -> Row {
        let link = Self.meetingLink(for: event)
        let past = !event.isAllDay && event.end <= now
        let hidden = hiddenEvents.contains(event.id)
        var row = Row(event.title, subtitle: subtitle(event), symbol: event.isAllDay ? "sun.max" : link != nil ? "video" : "calendar", key: event.id)
        switch event.participation {
        case .declined: row = row.badge("Declined", role: .critical)
        case .tentative: row = row.badge("Maybe", role: .warning)
        case .pending: row = row.badge("Invited", role: .warning)
        default:
            if past {
                break
            } else if !event.isAllDay, event.start <= now {
                row = row.badge("Now", role: .accent)
            } else if !event.isAllDay, event.start.timeIntervalSince(now) < 3600 {
                row = row.badge(countdown(event, now: now), role: .primary)
            }
        }
        if hidden { row = row.badge("Hidden", role: .secondary) }
        if !past, let other = clashes(with: event).first {
            row = row.badge("Clashes", role: .warning)
                .preview(text: "Overlaps \(other.title), \(Self.time(other.start))–\(Self.time(other.end))")
        }
        if let link {
            row = row.action("Join on \(link.service)", shortcut: "cmd+return") { self.join(event) }
                .action("Copy meeting link") { Stackbar.copy(link.url) }
        }
        if let url = event.url, url != link?.url {
            row = row.action("Open event link") { Stackbar.open(url) }
        }
        if let dial = Self.dialIn(for: event) {
            row = row.action("Call in (\(dial.display))") { Stackbar.open(dial.tel) }
                .action("Copy dial-in number") { Stackbar.copy(dial.display) }
        }
        row = row.action("Copy details") {
            Stackbar.copy([event.title, self.subtitle(event), link?.url].compactMap { $0 }.joined(separator: "\n"))
        }
        if hidden || (!event.isAllDay && !past) {
            row = row.action(hidden ? "Show Again" : "Hide from Countdown") { self.setHidden(event.id, !hidden) }
        }
        return row
    }

    /// Hides a meeting from the countdown, reminders and auto-join, or shows it again.
    func setHidden(_ id: String, _ hidden: Bool) {
        hiddenEvents = hiddenEvents.filter { $0 != id } + (hidden ? [id] : [])
    }

    /// Whether the title, calendar, place or call service contains the text,
    /// ignoring case and accents.
    func matches(_ event: CalendarEvent, _ query: String) -> Bool {
        [event.title, event.calendar, event.location ?? "", Self.meetingLink(for: event)?.service ?? ""]
            .contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    static let remindChoices: [(title: String, minutes: Double)] = [("Off", 0), ("1 min before", 1), ("2 min before", 2), ("5 min before", 5), ("10 min before", 10)]
    static let titleChoices: [(title: String, length: Double)] = [("Hidden", 0), ("Short", 16), ("Medium", 24), ("Long", 32)]

    /// Stackbar's Settings window, so the panel stays about the day.
    @ViewBuilder var settings: ViewContent {
        Section("Reminders and joining") {
            Picker("Remind me", options: Self.remindChoices.map(\.title), selection: Self.remindChoices.first { $0.minutes == remindMinutes }?.title ?? "\(Int(remindMinutes)) min before", key: "remind") { title in
                self.remindMinutes = Self.remindChoices.first { $0.title == title }?.minutes ?? self.remindMinutes
            }
            Toggle("Open the call when it starts", isOn: autoJoin) { self.autoJoin = $0 }
            Toggle("Open Zoom and Teams in their apps", isOn: openInApps) { self.openInApps = $0 }
            Toggle("Cover the screen when a meeting starts", isOn: fullScreenAlert) { self.fullScreenAlert = $0 }
        }
        Section("Menu bar") {
            Picker("Title", options: Self.titleChoices.map(\.title), selection: showTitle ? Self.titleChoices.first { $0.length == titleLength }?.title ?? "\(Int(titleLength))" : "Hidden", style: .segmented, key: "title-length") { title in
                guard let choice = Self.titleChoices.first(where: { $0.title == title }) else { return }
                self.showTitle = choice.length > 0
                if choice.length > 0 { self.titleLength = choice.length }
            }
            Slider(menuBarHours == 0 ? "Menu bar: any meeting today" : "Menu bar: meetings within \(Int(menuBarHours))h", value: menuBarHours, in: 0...8, step: 1, key: "menu-hours") { self.menuBarHours = $0 }
        }
        Section("Mark in the menu bar") {
            Toggle("Show a mark as a meeting comes up and starts", isOn: flashEnabled, key: "flash-enabled") { self.flashEnabled = $0 }
            if flashEnabled {
                TextField("Mark: emoji or text", text: flashMark) { self.setFlashIcon($0) }
                Picker("Coming up", options: Self.flashSoonChoices.map(\.title), selection: Self.flashSoonChoices.first { $0.minutes == flashSoonMinutes }?.title ?? "5 min before", key: "flash-soon") { title in
                    self.flashSoonMinutes = Self.flashSoonChoices.first { $0.title == title }?.minutes ?? self.flashSoonMinutes
                }
                Picker("Starting", options: Self.flashNowChoices.map(\.title), selection: Self.flashNowChoices.first { $0.minutes == flashNowMinutes }?.title ?? "As it starts", key: "flash-now") { title in
                    self.flashNowMinutes = Self.flashNowChoices.first { $0.title == title }?.minutes ?? self.flashNowMinutes
                }
                Text("A click on the menu bar while the mark shows mutes it for that meeting.").role(.secondary).typography(.caption)
            }
        }
        Section("Which events") {
            Toggle("Show all-day events", isOn: showAllDay) { self.showAllDay = $0 }
            Toggle("Show declined events", isOn: showDeclined) { self.showDeclined = $0 }
            Toggle("Only meetings with a call link", isOn: onlyWithLinks) { self.onlyWithLinks = $0 }
            Toggle("Only events with other people", isOn: onlyWithPeople) { self.onlyWithPeople = $0 }
            Toggle("Show finished events", isOn: showFinished) { self.showFinished = $0 }
        }
        Section("Calendars") {
            if calendars.isEmpty { Text("No calendars yet.").role(.secondary) }
            ForEach(calendars) { name in
                Toggle(name, isOn: !hiddenCalendars.contains(name), key: "calendar-\(name)") { on in
                    if on { self.hiddenCalendars.removeAll { $0 == name } } else if !self.hiddenCalendars.contains(name) { self.hiddenCalendars.append(name) }
                }
            }
        }
    }

    @ViewBuilder var widget: ViewContent {
        let now = Date()
        if let event = focus(now: now) {
            Backdrop(paint: stage(for: event), theme: theme, height: 131) {
                HStack(alignment: .end, spacing: Space.m) {
                    VStack(spacing: Space.xxs) {
                        Text("\(event.start <= now ? "NOW" : "NEXT") · \(Self.time(event.start))").typography(.overline)
                        Text(Self.clipped(event.title, 32)).typography(.title)
                        if let next = upcoming(now: now).first(where: { $0.id != event.id }) {
                            Text("Then \(Self.time(next.start))  \(Self.clipped(next.title, 24))").typography(.caption).opacity(0.8)
                        }
                        if let link = Self.meetingLink(for: event) {
                            ActionButton("Join on \(link.service)", symbol: "video.fill", theme: theme, prominent: true, key: "join-widget") { self.join(event) }
                        }
                    }
                    .frame(fillWidth: true, alignment: .leading)
                    clock(event, now: now)
                }
            }
        } else {
            HStack(spacing: Space.m) {
                IconTile("sun.max.fill", theme: .amber, size: 36)
                VStack(spacing: Space.xxs) {
                    Text("Nothing else today").typography(.headline)
                    Text("Enjoy the focus time").role(.secondary).typography(.caption)
                }
                .frame(fillWidth: true, alignment: .leading)
            }
        }
    }

}
