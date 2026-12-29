import StackbarKit
import Foundation

extension Todo {
    // MARK: - Surfaces

    @ViewBuilder var menuBar: ViewContent {
        switch MenuBarShows(rawValue: menuBarShows) ?? .today {
        case .today:
            Label(dueToday.isEmpty ? "" : "\(dueToday.count)", symbol: dueToday.isEmpty ? "checklist.checked" : "checklist").role(.secondary)
        case .open:
            Label(open.isEmpty ? "" : "\(open.count)", symbol: open.isEmpty ? "checklist.checked" : "checklist").role(.secondary)
        case .next:
            if let next = dueToday.first {
                Label(Self.clip(next.nextStep?.title ?? next.title, 22) + (next.hasTime ? " · " + Self.time(next.due ?? now) : ""), symbol: "checklist").role(.secondary)
            } else {
                Label("", symbol: "checklist.checked").role(.secondary)
            }
        case .icon:
            Label("", symbol: "checklist").role(.secondary)
        }
    }

    @ViewBuilder var panel: ViewContent {
        PanelHeader(headline, subtitle: subtitle, symbol: open.isEmpty ? "leaf.fill" : "checklist", theme: theme) {
            if todayTotal > 0 {
                Gauge(value: Double(doneToday.count), total: Double(todayTotal), theme: theme, size: 30, lineWidth: 4, label: "\(doneToday.count) of \(todayTotal) done today")
            }
            IconButton(showDone ? "eye.slash" : "checkmark.circle", label: showDone ? "Hide done" : "Show done", theme: theme, prominence: showDone ? .tinted : .plain, key: "show-done") {
                self.showDone.toggle()
            }
        }
        TextField("Add a task, like “Call mum tomorrow 6pm”", text: "", key: "add") { text in
            self.add(text)
            await self.save()
        }
        if syncing && lists.count > 1 {
            Picker("List", options: ["All lists"] + lists.map(\.title), selection: lists.first { $0.id == listFilter }?.title ?? "All lists", key: "list-filter") { title in
                self.listFilter = self.lists.first { $0.title == title }?.id ?? ""
            }
        }
        if storage == Storage.reminders.rawValue, let access, access != .granted, access != .notDetermined {
            Banner(access == .unavailable ? "Reminders isn't available here, so tasks stay on this Mac." : "Stackbar can't use Reminders, so tasks stay on this Mac. Allow it in System Settings › Privacy & Security › Reminders.", symbol: "icloud.slash", theme: theme) {
                ActionButton("Keep on this Mac", theme: theme, key: "use-local") { self.storage = Storage.local.rawValue }
            }
        }
        if let notice {
            Banner(notice.text, symbol: "checkmark.circle.fill", theme: theme) {
                if notice.before != nil {
                    ActionButton("Undo", theme: theme, key: "undo") {
                        self.undo()
                        await self.save()
                    }
                }
            }
        }
        if shown(open).isEmpty && !(showDone && !shown(done).isEmpty) {
            EmptyState("Nothing on your plate", symbol: "leaf", message: "Type a task above when something comes up. Dates and times in it are understood.", theme: theme)
        }
        group("Still on your list", overdue)
        group("Today", today)
        group("Tomorrow", tomorrow)
        group("Coming up", later)
        group("Someday", someday)
        if showDone && !shown(done).isEmpty {
            Card("Done", detail: "\(shown(done).count)", spacing: 0, padding: Space.s) {
                ForEach(shown(done).prefix(30)) { task in row(task) }
                Button(key: "clear-done", action: {
                    self.clearDone()
                    await self.save()
                }) {
                    Text("Clear done tasks").typography(.caption).foreground(Theme.critical.textPaint)
                }
                .padding(horizontal: Space.s, vertical: Space.xs)
            }
        }
    }

    @ViewBuilder var widget: ViewContent {
        VStack(alignment: .start, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Text("TODAY").typography(.overline).foreground(theme.textPaint)
                Spacer()
                if todayTotal > 0 {
                    Text("\(doneToday.count)/\(todayTotal)").role(.secondary).typography(.captionNumber)
                }
            }
            if dueToday.isEmpty {
                Label(open.isEmpty ? "A clear list" : "Nothing due today", symbol: "leaf").role(.secondary)
            } else {
                ForEach(dueToday.prefix(4)) { task in
                    HStack(spacing: Space.xs) {
                        Image(systemName: "circle").font(size: 11).foreground(.role(.secondary))
                        Text(Self.clip(task.nextStep.map { "\(task.title): \($0.title)" } ?? task.title, 34)).typography(.body)
                        Spacer()
                        if task.hasTime, let due = task.due { Text(Self.time(due)).role(.secondary).typography(.captionNumber) }
                    }
                }
                if dueToday.count > 4 { Text("and \(dueToday.count - 4) more").role(.secondary).typography(.caption) }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    @ViewBuilder var settings: ViewContent {
        Section("Where tasks live") {
            Picker("Keep tasks in", options: Storage.allCases.map(\.rawValue), selection: storage) { choice in
                guard choice != self.storage else { return }
                self.storage = choice
                // Measure from what Reminders has now, not from an old copy.
                self.mirror = [:]
                self.lastSync = Date()
                await self.sync()
            }
            Text(storageNote).role(.secondary)
        }
        Section("Menu bar") {
            Picker("Show", options: MenuBarShows.allCases.map(\.rawValue), selection: menuBarShows) { self.menuBarShows = $0 }
        }
        Section("Reminders") {
            Toggle("Notify me when a task with a time is due", isOn: reminders) { self.reminders = $0 }
            Toggle("Play a sound with the reminder", isOn: sound) { self.sound = $0 }
            Picker("Nudge me if nothing's done by", options: Self.nudgeOptions.map(\.title), selection: Self.nudgeOptions.first { $0.hour == nudgeHour }?.title ?? "Off") { title in
                self.nudgeHour = Self.nudgeOptions.first { $0.title == title }?.hour ?? -1
            }
            Picker("Morning summary of the day", options: Self.summaryOptions.map(\.title), selection: Self.summaryOptions.first { $0.hour == summaryHour }?.title ?? "Off") { title in
                self.summaryHour = Self.summaryOptions.first { $0.title == title }?.hour ?? -1
            }
        }
        Section("Done tasks") {
            Picker("Keep done tasks for", options: Self.keepOptions.map(\.title), selection: Self.keepOptions.first { $0.days == keepDoneDays }?.title ?? "7 days") { title in
                self.keepDoneDays = Self.keepOptions.first { $0.title == title }?.days ?? 7
            }
            // Undo brings them back, so it asks nothing.
            Button("Clear done tasks now", symbol: "trash", role: .critical, confirm: .none) {
                self.clearDone()
                await self.save()
            }
        }
        Section("Typing dates") {
            Text("Write the when anywhere in the task: today, tonight, tomorrow, friday, next week, this weekend, in 3 days, in 2 hours, Nov 5, the 12th. Add a time with 2pm, 14:30, at 9, noon or this evening, and a repeat with every day, every weekday, every monday or monthly. A ! marks a task as important. Put words in \"quotes\" to keep them as they are. #groceries files it in your Groceries list. “Plan the offsite: book a venue; send invites” adds a task with two steps, and several lines add several tasks.").role(.secondary)
        }
    }

    @ToolBuilder var tools: [AgentTool] {
        AgentTool("tasks", description: "The user's open to-do tasks, one per line, with due date and time, repeat and importance") { _ in
            self.now = Date()
            return self.open.isEmpty ? "No open tasks" : self.open.map(self.describe).joined(separator: "\n")
        }
        .optIn()
        AgentTool("add", description: "Adds a to-do task. Dates, times and repeats in the text are understood, like 'Call mum tomorrow 6pm' or 'Pay rent every month'", parameters: [ToolParameter("task", description: "The task as the user would type it")]) { arguments in
            let result = self.add(arguments.string("task") ?? "")
            await self.save()
            switch result {
            case .message(let text): return text ?? "Added"
            case .failure(let text): return text
            default: return "Added"
            }
        }
    }

    @CommandBuilder var commands: [Command] {
        Command("add", title: "Add a Todo", subtitle: "Dates and times in the text are understood", symbol: "plus.circle", keywords: ["todo", "task", "remind", "add", "new"]) { invocation in
            let result = self.add(invocation["task"] ?? "")
            await self.save()
            return result
        }
        .argument("task", placeholder: "Call mum tomorrow 6pm")
        // Offered under the palette's results for any text: "call mum
        // tomorrow 6pm" becomes a todo without finding the command first.
        .fallback()
        Command("complete", title: "Mark a Todo Done", symbol: "checkmark.circle", keywords: ["todo", "task", "done", "complete", "tick"]) { invocation in
            self.now = Date()
            guard let task = self.find(invocation["task"] ?? "") else { return self.notOpen(invocation["task"]) }
            let message = self.complete(task.id)
            await self.save()
            return .message(message)
        }
        .argument("task", placeholder: "Item", options: open.prefix(20).map(\.title))
        Command("snooze", title: "Snooze a Todo", subtitle: "To a time you type, or an hour or a day later", symbol: "moon.zzz", keywords: ["todo", "task", "snooze", "later", "postpone"]) { invocation in
            self.now = Date()
            guard let task = self.find(invocation["task"] ?? "") else { return self.notOpen(invocation["task"]) }
            let result = self.snooze(task.id, until: invocation["until"])
            await self.save()
            return result
        }
        .argument("task", placeholder: "Item", options: open.prefix(20).map(\.title))
        .argument("until", placeholder: "tomorrow 9am", required: false)
        Command("today", title: "Today's Todos", symbol: "checklist", keywords: ["todo", "task", "today", "list"])
            .view { _ in
                if self.dueToday.isEmpty {
                    ContentUnavailableView("Nothing due today", symbol: "leaf", message: "Add one with Add a Todo.")
                } else {
                    List(self.dueToday) { task in
                        Row(task.title, subtitle: self.when(task), symbol: "circle", key: task.id)
                            .action("Done") {
                                _ = self.complete(task.id)
                                await self.save()
                            }
                    }
                }
            }
        Command("search", title: "Search Todos", subtitle: "Every open task", symbol: "magnifyingglass", keywords: ["todo", "task", "find", "search"])
            .view(search: { _ in self.now = Date() }) { _ in
                if self.open.isEmpty {
                    ContentUnavailableView("No open tasks", symbol: "leaf", message: "Add one with Add a Todo.")
                } else {
                    List(self.open, searchable: true) { task in
                        Row(task.title, subtitle: self.when(task), symbol: task.important ? "star" : "circle", key: task.id)
                            .action("Done") {
                                _ = self.complete(task.id)
                                await self.save()
                            }
                            .action("Snooze to Tomorrow") {
                                _ = self.snooze(task.id, until: "tomorrow")
                                await self.save()
                            }
                            .action("Move to Today") {
                                if let choice = Self.quickDates.first(where: { $0.title == "Today" }) { self.reschedule(task.id, to: choice) }
                                await self.save()
                            }
                    }
                }
            }
    }

    // MARK: - Panel parts

    var headline: String {
        if !dueToday.isEmpty { return dueToday.count == 1 ? "1 thing for today" : "\(dueToday.count) things for today" }
        if !doneToday.isEmpty { return "All done for today" }
        return open.isEmpty ? "A clear list" : "Nothing due today"
    }

    var subtitle: String {
        var parts = [Self.format(now, template: "EEEEdMMMM")]
        if !overdue.isEmpty { parts.append("\(overdue.count) still on your list") }
        if dueToday.isEmpty, let next = (tomorrow + later).first { parts.append("next: \(when(next))") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func group(_ title: String, _ all: [Item]) -> ViewContent {
        let list = shown(all)
        if !list.isEmpty {
            Card(title, detail: "\(list.count)", spacing: 0, padding: Space.s) {
                ForEach(list) { task in row(task) }
            }
        }
    }

    @ViewBuilder private func row(_ task: Item) -> ViewContent {
        if editing == task.id {
            editor(task)
        } else {
            let finished = task.done != nil
            HStack(alignment: .center, spacing: Space.s) {
                Button(key: "check-\(task.id)", action: {
                    self.toggle(task.id)
                    await self.save()
                }) {
                    Image(systemName: finished ? "checkmark.circle.fill" : "circle")
                        .font(size: 17)
                        .foreground(finished ? theme.textPaint : (task.important ? theme.textPaint : .role(.secondary)))
                        .frame(width: 22, height: 22)
                }
                .hover(scale: 1.12, lift: false)
                .accessibilityLabel(finished ? "Mark \(task.title) not done" : "Mark \(task.title) done")
                Button(key: "edit-\(task.id)", action: { self.edit(task.id) }) {
                    VStack(alignment: .start, spacing: 1) {
                        if finished {
                            Text(task.title).role(.secondary).typography(.body)
                        } else {
                            Text(task.title).typography(.body)
                        }
                        if let detail = detail(task) {
                            HStack(spacing: 3) {
                                if task.repeats != nil { Image(systemName: "repeat").font(size: 9, weight: .semibold) }
                                Text(detail).typography(.caption)
                            }
                            .foreground(.role(.secondary))
                        }
                    }
                    .frame(fillWidth: true, alignment: .leading)
                }
                .accessibilityLabel(([task.title] + (detail(task).map { [$0] } ?? [])).joined(separator: ", "))
                if task.important && !finished {
                    Image(systemName: "star.fill").font(size: 10).foreground(theme.textPaint).accessibilityLabel("Important")
                }
            }
            .padding(horizontal: Space.xs, vertical: 5)
            .hover(scale: nil, highlight: .hoverWash, lift: false)
            .opacity(finished ? 0.7 : 1)
            if !finished, let step = task.nextStep {
                nextStepRow(task, step)
            }
        }
    }

    /// The step to do next, under its task, ticked right there.
    @ViewBuilder private func nextStepRow(_ task: Item, _ step: Step) -> ViewContent {
        let steps = task.steps ?? []
        HStack(alignment: .center, spacing: Space.s) {
            Button(key: "next-step-\(task.id)", action: {
                self.toggleStep(task.id, step.id)
                await self.save()
            }) {
                Image(systemName: "circle").font(size: 12).foreground(.role(.secondary)).frame(width: 22, height: 16)
            }
            .accessibilityLabel("Mark step \(step.title) done")
            Text("Next: \(step.title)").typography(.caption)
            Text(step.size.rawValue).role(.secondary).typography(.captionNumber)
            Spacer()
            Text("\(steps.filter(\.done).count) of \(steps.count)").role(.secondary).typography(.captionNumber)
        }
        .padding(EdgeInsets(top: 0, leading: 26, bottom: 4, trailing: Space.xs))
    }

    /// The task opened in place: rename (dates in the new text count),
    /// quick reschedule chips, repeat, importance and delete.
    @ViewBuilder private func editor(_ task: Item) -> ViewContent {
        VStack(alignment: .start, spacing: Space.s) {
            TextField("Item", text: task.title, key: "rename-\(task.id)") { text in
                self.rename(task.id, to: text)
                await self.save()
            }
            HStack(spacing: Space.xs) {
                ForEach(Self.quickDates) { choice in
                    Chip(choice.title, theme: theme, selected: isOn(choice, task), key: "date-\(choice.title)-\(task.id)") {
                        self.reschedule(task.id, to: choice)
                        await self.save()
                    }
                }
            }
            stepsEditor(task)
            if syncing && lists.count > 1 {
                Picker("List", options: lists.map(\.title), selection: listTitle(task.list) ?? lists.first { $0.isDefault }?.title, key: "list-\(task.id)") { title in
                    guard let list = self.lists.first(where: { $0.title == title }) else { return }
                    self.update(task.id) { $0.list = list.id }
                    await self.save()
                }
            }
            HStack(alignment: .center, spacing: Space.xs) {
                Picker("Repeat", options: ["Never"] + Repeat.allCases.map(\.rawValue), selection: task.repeats?.rawValue ?? "Never", key: "repeat-\(task.id)") { choice in
                    self.update(task.id) { $0.repeats = Repeat(rawValue: choice) }
                    await self.save()
                }
                Spacer()
                IconButton(task.important ? "star.fill" : "star", label: task.important ? "Not important" : "Important", theme: theme, prominence: task.important ? .tinted : .plain, key: "star-\(task.id)") {
                    self.update(task.id) { $0.important.toggle() }
                    await self.save()
                }
                IconButton("trash", label: "Delete", theme: .critical, key: "delete-\(task.id)") {
                    self.delete(task.id)
                    await self.save()
                }
                ActionButton("Done", theme: theme, prominent: true, key: "close-\(task.id)") {
                    self.editing = nil
                    self.breaking = nil
                }
            }
        }
        .padding(Space.s)
        .background(theme.tintPaint, in: .roundedRectangle(cornerRadius: Radius.medium))
    }

}
