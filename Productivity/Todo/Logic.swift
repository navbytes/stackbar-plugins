import StackbarKit
import Foundation

extension Todo {
    // MARK: - Lists

    var open: [Item] { tasks.filter { $0.done == nil }.sorted(by: Self.order) }
    var done: [Item] { tasks.filter { $0.done != nil }.sorted { ($0.done ?? now) > ($1.done ?? now) } }

    var calendar: Calendar { Calendar.current }
    var startOfToday: Date { calendar.startOfDay(for: now) }
    func days(to date: Date) -> Int {
        calendar.dateComponents([.day], from: startOfToday, to: calendar.startOfDay(for: date)).day ?? 0
    }

    var overdue: [Item] { open.filter { $0.due.map { days(to: $0) < 0 } ?? false } }
    var today: [Item] { open.filter { $0.due.map { days(to: $0) == 0 } ?? false } }
    var tomorrow: [Item] { open.filter { $0.due.map { days(to: $0) == 1 } ?? false } }
    var later: [Item] { open.filter { $0.due.map { days(to: $0) > 1 } ?? false } }
    var someday: [Item] { open.filter { $0.due == nil } }
    var dueToday: [Item] { overdue + today }
    var doneToday: [Item] { done.filter { $0.done.map { days(to: $0) == 0 } ?? false } }
    var todayTotal: Int { dueToday.count + doneToday.count }

    func isOverdue(_ task: Item) -> Bool {
        guard let due = task.due, task.done == nil else { return false }
        return task.hasTime ? due < now : days(to: due) < 0
    }

    /// Dated first, by date; then important first; then oldest first.
    static func order(_ a: Item, _ b: Item) -> Bool {
        switch (a.due, b.due) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default:
            if a.important != b.important { return a.important }
            return a.created < b.created
        }
    }

    // MARK: - Changes

    /// Adds what was typed. Several lines (a brain dump) add a task each;
    /// "Task: step; step" adds a task with steps; #list files it in a
    /// Reminders list.
    @discardableResult
    func add(_ text: String) -> CommandResult {
        now = Date()
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count > 1 else { return addOne(text) }
        let before = tasks
        var added = 0
        for line in lines {
            if case .message = addOne(line) { added += 1 }
        }
        guard added > 0 else { return .failure("Say what to do as well as when") }
        let message = added == 1 ? "Added 1 task" : "Added \(added) tasks"
        notice = Notice(text: message, before: before, at: now)
        return .message(message)
    }

    func addOne(_ text: String) -> CommandResult {
        let (words, list) = takeList(text)
        let (head, stepTitles) = StepText.split(words)
        let parsed = Phrase.parse(head, now: now, calendar: calendar)
        guard !parsed.title.isEmpty else {
            return .failure(text.trimmingCharacters(in: .whitespaces).isEmpty ? "Type a task to add" : "Say what to do as well as when")
        }
        let before = tasks
        var task = Item(id: UUID().uuidString, title: parsed.title, due: parsed.due, hasTime: parsed.hasTime, repeats: parsed.repeats, important: parsed.important, created: now)
        task.list = list ?? (syncing && !listFilter.isEmpty ? listFilter : nil)
        if !stepTitles.isEmpty { task.steps = stepTitles.map { Step(title: $0) } }
        tasks.append(task)
        var message = "Added “\(task.title)”" + (task.due == nil ? "" : " for \(when(task))") + (task.repeats.map { ", repeats \($0.rawValue.lowercased())" } ?? "")
        if !stepTitles.isEmpty { message += stepTitles.count == 1 ? " with 1 step" : " with \(stepTitles.count) steps" }
        if let name = listTitle(task.list), syncing, lists.count > 1 { message += " in \(name)" }
        notice = Notice(text: message, before: before, at: now)
        return .message(message)
    }

    /// Takes a #list word naming a Reminders list (spaces and case don't
    /// matter) out of the text.
    func takeList(_ text: String) -> (String, String?) {
        guard syncing else { return (text, nil) }
        var found: String?
        let words = text.split(separator: " ", omittingEmptySubsequences: false).filter { word in
            guard found == nil, word.hasPrefix("#"), word.count > 1 else { return true }
            let key = Self.listKey(String(word.dropFirst()))
            guard let list = lists.first(where: { Self.listKey($0.title) == key }) else { return true }
            found = list.id
            return false
        }
        return (words.joined(separator: " "), found)
    }

    static func listKey(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    func listTitle(_ id: String?) -> String? {
        lists.first { $0.id == id }?.title
    }

    /// The tasks in the list the panel shows.
    func shown(_ items: [Item]) -> [Item] {
        guard syncing, !listFilter.isEmpty, lists.contains(where: { $0.id == listFilter }) else { return items }
        let defaultList = lists.first { $0.isDefault }?.id
        return items.filter { ($0.list ?? defaultList) == listFilter }
    }

    func toggle(_ id: String) {
        now = Date()
        guard let task = tasks.first(where: { $0.id == id }) else { return }
        if task.done != nil {
            remember("Back on the list: “\(task.title)”")
            update(id) { $0.done = nil }
        } else {
            _ = complete(id)
        }
    }

    /// Ticks a task off. A repeating one leaves a done copy behind and moves
    /// on to its next day.
    func complete(_ id: String) -> String {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return "That task is gone" }
        let before = tasks
        var task = tasks[index]
        var message = "Done: “\(task.title)”"
        if let repeats = task.repeats {
            var record = task
            record.id = UUID().uuidString
            // A reminder of its own: the done one, while the task moves on.
            record.remote = nil
            record.external = nil
            record.repeats = nil
            record.done = now
            tasks.append(record)
            task.due = Phrase.next(after: task.due ?? now, repeats: repeats, hasTime: task.hasTime, now: now, calendar: calendar)
            task.reminded = false
            tasks[index] = task
            message += ". Next: \(when(task))"
        } else {
            tasks[index].done = now
        }
        if editing == id { editing = nil }
        notice = Notice(text: message, before: before, at: now)
        return message
    }

    func snooze(_ id: String, until text: String?) -> CommandResult {
        guard let task = tasks.first(where: { $0.id == id }) else { return .failure("That task is gone") }
        let before = tasks
        let words = text?.trimmingCharacters(in: .whitespaces) ?? ""
        if words.isEmpty {
            if task.hasTime {
                let from = max(task.due ?? now, now)
                update(id) { $0.due = from.addingTimeInterval(3600); $0.reminded = false }
            } else {
                update(id) { $0.due = self.calendar.date(byAdding: .day, value: 1, to: self.startOfToday) }
            }
        } else {
            let parsed = Phrase.parse("x " + words, now: now, calendar: calendar)
            guard let due = parsed.due else { return .failure("Stackbar didn't find a date or time in “\(words)”") }
            update(id) { $0.due = due; $0.hasTime = parsed.hasTime; $0.reminded = false }
        }
        guard let moved = tasks.first(where: { $0.id == id }) else { return .failure("That task is gone") }
        let message = "Snoozed “\(moved.title)” to \(when(moved))"
        notice = Notice(text: message, before: before, at: now)
        return .message(message)
    }

    func edit(_ id: String) {
        editing = editing == id ? nil : id
    }

    /// New text for a task. A date in it reschedules; text without one
    /// keeps the date the task had.
    func rename(_ id: String, to text: String) {
        now = Date()
        let parsed = Phrase.parse(text, now: now, calendar: calendar)
        guard !parsed.title.isEmpty else { return }
        update(id) { task in
            task.title = parsed.title
            if parsed.due != nil {
                task.due = parsed.due
                task.hasTime = parsed.hasTime
                task.reminded = false
            }
            if let repeats = parsed.repeats { task.repeats = repeats }
            if parsed.important { task.important = true }
        }
        editing = nil
    }

    func reschedule(_ id: String, to choice: QuickDate) {
        now = Date()
        let before = tasks
        update(id) { task in
            guard let offset = choice.days(self.now, self.calendar) else {
                task.due = nil
                task.hasTime = false
                task.repeats = nil
                return
            }
            let day = self.calendar.date(byAdding: .day, value: offset, to: self.startOfToday) ?? self.startOfToday
            if task.hasTime, let due = task.due {
                let parts = self.calendar.dateComponents([.hour, .minute], from: due)
                task.due = self.calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0, of: day)
            } else {
                task.due = day
            }
            task.reminded = false
        }
        if let task = tasks.first(where: { $0.id == id }) {
            notice = Notice(text: task.due == nil ? "“\(task.title)” moved to Someday" : "“\(task.title)” moved to \(when(task))", before: before, at: now)
        }
    }

    func delete(_ id: String) {
        guard let task = tasks.first(where: { $0.id == id }) else { return }
        remember("Deleted “\(task.title)”")
        tasks.removeAll { $0.id == id }
        editing = nil
    }

    func clearDone() {
        let count = done.count
        guard count > 0 else { return }
        remember(count == 1 ? "Cleared 1 done task" : "Cleared \(count) done tasks")
        tasks.removeAll { $0.done != nil }
    }

    func undo() {
        guard let before = notice?.before else { return }
        tasks = before
        notice = nil
        editing = nil
    }

    func remember(_ text: String) {
        notice = Notice(text: text, before: tasks, at: now)
    }

    func update(_ id: String, _ change: (inout Item) -> Void) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        var task = tasks[index]
        change(&task)
        tasks[index] = task
    }

    /// What a command says when no open task matches. A notification's button
    /// names its task by id, so an id that matches nothing means the task has
    /// been finished or deleted since the notice went out.
    func notOpen(_ text: String?) -> CommandResult {
        if let text, UUID(uuidString: text) != nil { return .failure("That task is no longer open") }
        return .failure("No open task called \(text ?? "that")")
    }

    /// An open task by id, exact title, or a title that starts with or
    /// contains the words.
    func find(_ words: String) -> Item? {
        let key = words.trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.isEmpty else { return nil }
        let open = open
        return open.first { $0.id.lowercased() == key }
            ?? open.first { $0.title.lowercased() == key }
            ?? open.first { $0.title.lowercased().hasPrefix(key) }
            ?? open.first { $0.title.lowercased().contains(key) }
    }

    // MARK: - Reminders and upkeep

    /// A notification for each timed task that has come due. One the Mac
    /// slept through by more than half a day is let go quietly.
    func remind() {
        var changed = tasks
        for index in changed.indices {
            let task = changed[index]
            guard task.done == nil, task.hasTime, !task.reminded, let due = task.due, due <= now else { continue }
            changed[index].reminded = true
            // Reminders alerts on every device itself, with Done and Snooze.
            guard reminders, !(syncing && task.remote != nil), now.timeIntervalSince(due) < 12 * 3600 else { continue }
            Stackbar.notify(task.title, body: task.repeats.map { "Due now · repeats \($0.rawValue.lowercased())" } ?? "Due now", actions: [
                NotificationAction("Done", command: "complete", arguments: ["task": task.id]),
                NotificationAction("Snooze 1 Hour", command: "snooze", arguments: ["task": task.id]),
            ])
            if sound { Stackbar.play(.glass) }
        }
        if changed != tasks { tasks = changed }
    }

    /// The morning summary, once a day at the hour chosen in Settings.
    func summarize() {
        guard summaryHour >= 0, calendar.component(.hour, from: now) >= summaryHour else { return }
        let key = Self.format(now, fixed: "yyyy-MM-dd")
        guard lastSummary != key else { return }
        lastSummary = key
        // A Mac opened late at night was shut all morning: the day's summary is stale by then.
        guard calendar.component(.hour, from: now) < summaryHour + 3 else { return }
        let list = dueToday
        guard !list.isEmpty else { return }
        let names = list.prefix(3).map(\.title).joined(separator: ", ") + (list.count > 3 ? " and \(list.count - 3) more" : "")
        Stackbar.notify(list.count == 1 ? "1 thing for today" : "\(list.count) things for today", body: names)
    }

    /// Forgets done tasks older than the setting.
    func tidy() {
        guard let cutoff = calendar.date(byAdding: .day, value: -keepDoneDays, to: startOfToday) else { return }
        let old = tasks.filter { ($0.done ?? .distantFuture) < cutoff }.map(\.id)
        guard !old.isEmpty else { return }
        // Forgotten here only: Reminders keeps its completed reminders.
        tasks.removeAll { old.contains($0.id) }
        for id in old { mirror[id] = nil }
    }

    // MARK: - Words

    /// When a task is due, the way a person says it: "Today", "Tomorrow
    /// 6:00 PM", "Friday", "12 Nov".
    func when(_ task: Item) -> String {
        guard let due = task.due else { return "Someday" }
        let offset = days(to: due)
        let day: String
        switch offset {
        case 0: day = "Today"
        case 1: day = "Tomorrow"
        case -1: day = "Yesterday"
        case 2...6: day = Self.format(due, template: "EEEE")
        default: day = Self.format(due, template: calendar.component(.year, from: due) == calendar.component(.year, from: now) ? "dMMM" : "dMMMy")
        }
        return task.hasTime ? "\(day) \(Self.time(due))" : day
    }

    /// The grey line under a task's title.
    func detail(_ task: Item) -> String? {
        var parts: [String] = []
        if let done = task.done {
            parts.append("Done " + (days(to: done) == 0 ? Self.time(done) : Self.format(done, template: "dMMM")))
        } else if let due = task.due {
            // The section already says the day; a row says the rest.
            let offset = days(to: due)
            if offset < 0 || offset > 1 { parts.append(when(task)) } else if task.hasTime { parts.append(Self.time(due)) }
        }
        if task.done == nil, let repeats = task.repeats { parts.append(repeats.rawValue) }
        if syncing, lists.count > 1, listFilter.isEmpty, let name = listTitle(task.list) { parts.append(name) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func describe(_ task: Item) -> String {
        var line = "- \(task.title)"
        var facts: [String] = []
        if let due = task.due { facts.append("due " + Self.format(due, fixed: task.hasTime ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd")) }
        if let repeats = task.repeats { facts.append("repeats " + repeats.rawValue.lowercased()) }
        if task.important { facts.append("important") }
        if isOverdue(task) { facts.append("overdue") }
        if let steps = task.steps, !steps.isEmpty { facts.append("\(steps.filter(\.done).count) of \(steps.count) steps done") }
        if let list = lists.first(where: { $0.id == task.list }), !list.isDefault { facts.append("list \(list.title)") }
        if !facts.isEmpty { line += " (" + facts.joined(separator: ", ") + ")" }
        return line
    }

    static func time(_ date: Date) -> String { format(date, template: "jmm") }

    /// Made once: every date on screen is formatted several times a render,
    /// and building a DateFormatter each time is expensive.
    static let templateFormatters: [String: DateFormatter] = Dictionary(uniqueKeysWithValues: ["EEEEdMMMM", "EEEE", "dMMM", "dMMMy", "jmm"].map { template in
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate(template)
        return (template, formatter)
    })
    static let fixedFormatters: [String: DateFormatter] = Dictionary(uniqueKeysWithValues: ["yyyy-MM-dd", "yyyy-MM-dd HH:mm"].map { pattern in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = pattern
        return (pattern, formatter)
    })

    static func format(_ date: Date, template: String) -> String {
        if let formatter = templateFormatters[template] { return formatter.string(from: date) }
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    static func format(_ date: Date, fixed: String) -> String {
        if let formatter = fixedFormatters[fixed] { return formatter.string(from: date) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = fixed
        return formatter.string(from: date)
    }

    static func clip(_ text: String, _ length: Int) -> String {
        text.count > length ? String(text.prefix(length - 1)) + "…" : text
    }

    // MARK: - Choices

    struct QuickDate: Identifiable {
        var title: String
        /// Days from today, or nil for no date.
        var days: (Date, Calendar) -> Int?
        var id: String { title }
    }

    static let quickDates: [QuickDate] = [
        QuickDate(title: "Today") { _, _ in 0 },
        QuickDate(title: "Tomorrow") { _, _ in 1 },
        QuickDate(title: "Weekend") { now, calendar in
            let weekday = calendar.component(.weekday, from: now)
            return weekday == 7 || weekday == 1 ? 0 : 7 - weekday
        },
        QuickDate(title: "Next week") { now, calendar in
            let weekday = calendar.component(.weekday, from: now)
            return (9 - weekday - 1) % 7 + 1
        },
        QuickDate(title: "Someday") { _, _ in nil },
    ]

    func isOn(_ choice: QuickDate, _ task: Item) -> Bool {
        guard let due = task.due else { return choice.title == "Someday" }
        guard let offset = choice.days(now, calendar) else { return false }
        return days(to: due) == offset
    }

    static let summaryOptions: [(title: String, hour: Int)] = [("Off", -1), ("7 AM", 7), ("8 AM", 8), ("9 AM", 9), ("10 AM", 10)]
    static let keepOptions: [(title: String, days: Int)] = [("1 day", 1), ("7 days", 7), ("30 days", 30)]
    static let nudgeOptions: [(title: String, hour: Int)] = [("Off", -1), ("11 AM", 11), ("1 PM", 13), ("3 PM", 15), ("5 PM", 17)]
}

