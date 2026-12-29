import StackbarKit
import Foundation

// MARK: - Reminders

extension Todo {
    /// What Settings says about where tasks are.
    var storageNote: String {
        guard storage == Storage.reminders.rawValue else {
            return "Tasks stay on this Mac. Choose Reminders to have them on your iPhone, iPad and Watch too."
        }
        switch access {
        case .granted?:
            if let syncProblem { return "Reminders didn't take the last change: \(syncProblem)" }
            let names = lists.map(\.title)
            return "Tasks are in Reminders, so they're on your iPhone, iPad and Watch too. Lists: " + (names.isEmpty ? "none yet" : names.joined(separator: ", ")) + ". Type #listname in a task to file it."
        case .denied?:
            return "Stackbar isn't allowed to use Reminders, so tasks stay on this Mac. Allow it in System Settings › Privacy & Security › Reminders."
        case .unavailable?:
            return "Reminders isn't available here, so tasks stay on this Mac."
        case .notDetermined?, nil:
            return "Stackbar asks macOS for Reminders access the first time it's needed."
        }
    }

    /// Sends this Mac's changes to Reminders, then takes in what changed
    /// there (on any device). Local changes always go first, so nothing
    /// typed here is overwritten by an older copy.
    func sync() async {
        guard storage == Storage.reminders.rawValue else {
            access = nil
            return
        }
        access = (try? await Stackbar.reminderAccess(ask: true)) ?? .unavailable
        guard access == .granted else { return }
        do {
            lists = try await Stackbar.reminderLists()
            // A task Reminders refuses doesn't stop what others sent or
            // changed from arriving.
            var pushFailure: Error?
            do { try await push() } catch { pushFailure = error }
            try await pull()
            syncProblem = pushFailure.map { "\($0)" }
        } catch {
            syncProblem = "\(error)"
        }
    }

    /// After a change made here: send it to Reminders now.
    func save() async {
        guard syncing else { return }
        do {
            try await push()
            syncProblem = nil
        } catch {
            syncProblem = "\(error)"
        }
    }

    /// Adds new tasks to Reminders, writes the fields that changed since the
    /// last sync, and deletes what was deleted here.
    func push() async throws {
        let alarms = reminders
        var current = tasks
        var known = mirror
        var failure: Error?
        unpushed = []
        for index in current.indices {
            let task = current[index]
            let wanted = task.reminder(alarms: alarms)
            do {
                if task.remote == nil {
                    let saved = try await Stackbar.saveReminder(wanted)
                    current[index].attach(saved)
                } else if let before = known[task.id] {
                    let fields = Item.changes(from: before.reminder(alarms: alarms), to: wanted)
                    guard !fields.isEmpty else { continue }
                    do {
                        let saved = try await Stackbar.saveReminder(wanted, fields: fields)
                        current[index].attach(saved)
                    } catch where "\(error)".contains("deleted") {
                        // Gone from Reminders (an Undo after a delete): add it again.
                        var fresh = wanted
                        fresh.id = ""
                        let saved = try await Stackbar.saveReminder(fresh)
                        current[index].attach(saved)
                    }
                } else {
                    // Never seen in Reminders by this copy: the pull decides.
                    continue
                }
                known[task.id] = current[index]
            } catch {
                // Keep going: what was saved so far must be remembered below,
                // or the next sync would add those tasks to Reminders again.
                failure = failure ?? error
                unpushed.insert(task.id)
            }
        }
        let ids = Set(current.map(\.id))
        for (id, before) in known where !ids.contains(id) {
            if let remote = before.remote {
                do {
                    try await Stackbar.deleteReminder(id: remote)
                } catch where !"\(error)".contains("deleted") {
                    // Still in Reminders: stay in the mirror, so the next
                    // sync deletes it again and the pull doesn't bring it back.
                    let count = (deleteFailures[id] ?? 0) + 1
                    if count < Self.deleteAttempts {
                        deleteFailures[id] = count
                        failure = failure ?? error
                        continue
                    }
                    // It can't be deleted: stop retrying, and say so once.
                    deleteFailures[id] = nil
                    notice = Notice(text: "Couldn't delete “\(before.title)” from Reminders after \(Self.deleteAttempts) tries (\(error)); it may reappear.", before: nil, at: Date())
                } catch {}
            }
            deleteFailures[id] = nil
            known[id] = nil
        }
        if current != tasks { tasks = current }
        if known != mirror { mirror = known }
        if let failure { throw failure }
    }

    /// Takes in Reminders as it is: changes from other devices win (this
    /// Mac's own went out just before), new reminders join, and deleted ones
    /// leave.
    func pull() async throws {
        let cutoff = calendar.date(byAdding: .day, value: -keepDoneDays, to: startOfToday) ?? startOfToday
        let remote = try await Stackbar.reminders(completedSince: cutoff)
        var byID: [String: Reminder] = [:]
        for reminder in remote where byID[reminder.id] == nil { byID[reminder.id] = reminder }
        var idByExternal: [String: String] = [:]
        for reminder in remote { if let external = reminder.externalID, idByExternal[external] == nil { idByExternal[external] = reminder.id } }

        // Tasks deleted here whose reminder is still there (the delete
        // failed): the pull must neither bring them back nor forget them.
        let localIDs = Set(tasks.map(\.id))
        let pendingDeletes = mirror.filter { !localIDs.contains($0.key) }
        for pending in pendingDeletes.values {
            if let id = pending.remote { byID[id] = nil }
            if let id = pending.external.flatMap({ idByExternal[$0] }) { byID[id] = nil }
        }

        var result: [Item] = []
        for var task in tasks {
            guard let id = task.remote else {
                result.append(task)
                continue
            }
            // The id can change after a full iCloud resync; the external id
            // usually doesn't.
            let match = byID.removeValue(forKey: id) ?? task.external.flatMap { idByExternal[$0] }.flatMap { byID.removeValue(forKey: $0) }
            if let match {
                // A local edit that failed to go out stays; Reminders' copy
                // is older than it.
                if !unpushed.contains(task.id) { task.adopt(match) }
                result.append(task)
            } else if let done = task.done, done < cutoff {
                result.append(task)
            }
            // Otherwise it was deleted in Reminders.
        }
        for reminder in remote where byID[reminder.id] != nil {
            var task = Item(id: UUID().uuidString, title: reminder.title, due: nil, hasTime: false, repeats: nil, important: false, created: reminder.modified ?? now)
            task.adopt(reminder)
            // A timed reminder that's already due has already alerted.
            if let due = task.due, due <= now { task.reminded = true }
            result.append(task)
        }
        if result != tasks { tasks = result }
        var known = Dictionary(result.filter { $0.remote != nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        known.merge(pendingDeletes) { current, _ in current }
        // Keep measuring an unpushed edit against what Reminders last had.
        for id in unpushed { known[id] = mirror[id] }
        if known != mirror { mirror = known }
    }

    // MARK: Steps

    /// The steps under a task in its editor: tick, size, remove, and a field
    /// to add more.
    @ViewBuilder func stepsEditor(_ task: Item) -> ViewContent {
        let steps = task.steps ?? []
        if steps.isEmpty && breaking != task.id {
            ActionButton("Break into steps", symbol: "list.bullet.indent", theme: theme, key: "break-\(task.id)") { self.breaking = task.id }
        } else {
            VStack(alignment: .start, spacing: 2) {
                ForEach(steps) { step in
                    HStack(alignment: .center, spacing: Space.xs) {
                        Button(key: "step-\(task.id)-\(step.id)", action: {
                            self.toggleStep(task.id, step.id)
                            await self.save()
                        }) {
                            Image(systemName: step.done ? "checkmark.circle.fill" : "circle").font(size: 13).foreground(step.done ? theme.textPaint : .role(.secondary))
                        }
                        .accessibilityLabel(step.done ? "Mark step \(step.title) not done" : "Mark step \(step.title) done")
                        if step.done {
                            Text(step.title).role(.secondary).typography(.body)
                        } else {
                            Text(step.title).typography(.body)
                        }
                        Spacer()
                        Chip(step.size.rawValue, theme: theme, selected: step.size != .small, key: "size-\(task.id)-\(step.id)") {
                            self.updateStep(task.id, step.id) { $0.size = $0.size.next }
                            await self.save()
                        }
                        IconButton("xmark", label: "Remove step", theme: theme, size: 22, key: "remove-step-\(task.id)-\(step.id)") {
                            self.update(task.id) { item in
                                item.steps?.removeAll { $0.id == step.id }
                                if item.steps?.isEmpty == true { item.steps = nil }
                            }
                            await self.save()
                        }
                    }
                }
                TextField("Add a step, then Return", text: "", key: "add-step-\(task.id)") { text in
                    self.addStep(task.id, text)
                    await self.save()
                }
                Text("S, M and B are a step's size: tap to change it.").role(.secondary).typography(.caption)
            }
        }
    }

    func addStep(_ id: String, _ text: String) {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        breaking = id
        update(id) { task in
            task.steps = (task.steps ?? []) + title.split(separator: ";").map { Step(title: $0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.title.isEmpty }
        }
    }

    /// Ticks a step (or unticks it). Ticking the last one finishes the task.
    func toggleStep(_ id: String, _ stepID: String) {
        now = Date()
        guard let task = tasks.first(where: { $0.id == id }), let step = task.steps?.first(where: { $0.id == stepID }) else { return }
        let before = tasks
        updateStep(id, stepID) { $0.done.toggle() }
        guard !step.done, let steps = tasks.first(where: { $0.id == id })?.steps, steps.allSatisfy(\.done), task.done == nil else {
            notice = Notice(text: step.done ? "Back on the list: “\(step.title)”" : "Done: “\(step.title)”", before: before, at: now)
            return
        }
        _ = complete(id)
        notice?.before = before
    }

    func updateStep(_ id: String, _ stepID: String, _ change: (inout Step) -> Void) {
        update(id) { task in
            guard let index = task.steps?.firstIndex(where: { $0.id == stepID }) else { return }
            change(&task.steps![index])
        }
    }

    // MARK: Nudge

    /// One gentle nudge at the chosen hour, only on a day nothing has been
    /// ticked off yet, naming the smallest thing to start with.
    func nudge() {
        guard nudgeHour >= 0, calendar.component(.hour, from: now) >= nudgeHour else { return }
        let key = Self.format(now, fixed: "yyyy-MM-dd")
        guard lastNudge != key else { return }
        lastNudge = key
        guard calendar.component(.hour, from: now) < nudgeHour + 4 else { return }
        guard doneToday.isEmpty, let start = smallestStart else { return }
        Stackbar.notify("One small thing?", body: start)
    }

    /// The smallest next step among today's tasks, or the first task.
    var smallestStart: String? {
        let candidates = dueToday.isEmpty ? open : dueToday
        if let task = candidates.first(where: { $0.nextStep?.size == .small }), let step = task.nextStep {
            return "\(step.title) (for “\(task.title)”)"
        }
        return candidates.first.map { task in task.nextStep.map { "\($0.title) (for “\(task.title)”)" } ?? task.title }
    }
}

// MARK: - Tasks as reminders

extension Item {
    /// The task as a reminder: steps go at the end of the notes as a
    /// checklist, so they're visible on the iPhone too.
    func reminder(alarms: Bool) -> Reminder {
        Reminder(
            id: remote ?? "",
            externalID: external,
            list: list ?? "",
            title: title,
            notes: StepText.notes(notes, steps: steps ?? []),
            due: due,
            dueHasTime: due != nil && hasTime,
            priority: important ? .high : .none,
            completed: done,
            recurrence: repeats?.recurrence,
            alarm: alarms && hasTime ? due : nil
        )
    }

    /// Fields that differ between two versions of a reminder.
    static func changes(from old: Reminder, to new: Reminder) -> [Reminder.Field] {
        Reminder.Field.allCases.filter { field in
            switch field {
            case .list: return old.list != new.list
            case .title: return old.title != new.title
            case .notes: return old.notes != new.notes
            case .due: return old.due != new.due || old.dueHasTime != new.dueHasTime
            case .priority: return old.priority != new.priority
            case .completed: return old.completed != new.completed
            case .recurrence: return old.recurrence != new.recurrence
            case .alarm: return old.alarm != new.alarm
            case .url: return false
            }
        }
    }

    /// Remembers which reminder this task is, after a save.
    mutating func attach(_ saved: Reminder) {
        remote = saved.id
        external = saved.externalID
        list = saved.list.isEmpty ? list : saved.list
    }

    /// Takes the reminder's values, as Reminders has them now.
    mutating func adopt(_ reminder: Reminder) {
        attach(reminder)
        if due != reminder.due || hasTime != reminder.dueHasTime { reminded = false }
        title = reminder.title
        due = reminder.due
        hasTime = reminder.due != nil && reminder.dueHasTime
        if reminder.recurrence != repeats?.recurrence { repeats = reminder.recurrence.flatMap(Repeat.init) }
        if (reminder.priority == .high) != important { important = reminder.priority == .high }
        done = reminder.completed
        let parts = StepText.parse(reminder.notes)
        notes = parts.notes
        let old = steps ?? []
        let merged = parts.steps.map { line -> Step in
            var step = old.first { $0.title == line.title } ?? Step(title: line.title)
            step.done = line.done
            return step
        }
        steps = merged.isEmpty ? nil : merged
    }
}

extension Repeat {
    var recurrence: ReminderRecurrence {
        switch self {
        case .daily: return ReminderRecurrence(.daily)
        case .weekdays: return .weekdays
        case .weekly: return ReminderRecurrence(.weekly)
        case .monthly: return ReminderRecurrence(.monthly)
        case .yearly: return ReminderRecurrence(.yearly)
        }
    }

    /// The repeat a reminder's recurrence means, when Todo has one like it.
    init?(_ recurrence: ReminderRecurrence) {
        guard recurrence.interval == 1 else { return nil }
        switch recurrence.frequency {
        case .daily: self = .daily
        case .weekly: self = recurrence.weekdays.sorted() == [2, 3, 4, 5, 6] ? .weekdays : .weekly
        case .monthly: self = .monthly
        case .yearly: self = .yearly
        }
    }
}

/// Steps in words: typed after a colon ("Plan the offsite: book a venue;
/// send invites") and kept at the end of a reminder's notes as a checklist.
enum StepText {
    static let open = "☐ "
    static let done = "☑ "

    /// "Task: a; b" into the task and its steps. Needs a semicolon, so
    /// "Call: mum" stays one task.
    static func split(_ text: String) -> (String, [String]) {
        guard let colon = text.range(of: ": "), text[colon.upperBound...].contains(";") else { return (text, []) }
        let steps = text[colon.upperBound...].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (String(text[..<colon.lowerBound]), steps)
    }

    static func notes(_ notes: String?, steps: [Step]) -> String? {
        let text = notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let list = steps.map { ($0.done ? done : open) + $0.title }.joined(separator: "\n")
        let joined = [text, list].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return joined.isEmpty ? nil : joined
    }

    static func parse(_ notes: String?) -> (notes: String?, steps: [(title: String, done: Bool)]) {
        var text: [String] = []
        var steps: [(String, Bool)] = []
        for line in (notes ?? "").components(separatedBy: "\n") {
            if line.hasPrefix(open) {
                steps.append((String(line.dropFirst(open.count)), false))
            } else if line.hasPrefix(done) {
                steps.append((String(line.dropFirst(done.count)), true))
            } else {
                text.append(line)
            }
        }
        let rest = text.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (rest.isEmpty ? nil : rest, steps)
    }
}
