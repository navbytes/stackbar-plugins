import StackbarKit
import Foundation

extension Todo {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    private func widgetRow(_ task: Item, maxChars: Int, showTime: Bool, fontSize: Double = 13) -> some StackbarView {
        Button(key: "widget-done-\(task.id)") {
            self.toggle(task.id)
            await self.save()
        } label: {
            HStack(spacing: Space.xs + 2) {
                Image(systemName: "circle").font(size: 12).foreground(theme.textPaint)
                Text(Self.clip(task.nextStep.map { "\(task.title): \($0.title)" } ?? task.title, maxChars)).typography(Typography(size: fontSize))
                Spacer(minLength: 0)
                if showTime, task.hasTime, let due = task.due {
                    Text(Self.time(due)).role(.secondary).typography(.captionNumber)
                }
            }
            .frame(fillWidth: true, alignment: .leading)
        }
        .accessibilityLabel("Complete \(task.title)")
    }

    @ViewBuilder private var headerRow: ViewContent {
        HStack(spacing: Space.xs) {
            Text("TODAY").typography(.overline).foreground(theme.textPaint)
            Spacer(minLength: 0)
            if todayTotal > 0 {
                Text("\(doneToday.count)/\(todayTotal)").role(.secondary).typography(.captionNumber)
            }
        }
    }

    @ViewBuilder private var smallWidget: ViewContent {
        VStack(alignment: .start, spacing: Space.xs + 2) {
            headerRow
            if dueToday.isEmpty {
                Spacer(minLength: 0)
                Label(open.isEmpty ? "All clear" : "Nothing today", symbol: "leaf").role(.secondary).typography(.caption)
                Spacer(minLength: 0)
            } else {
                ForEach(Array(dueToday.prefix(3))) { task in
                    widgetRow(task, maxChars: 15, showTime: false, fontSize: 12)
                }
                Spacer(minLength: 0)
                if dueToday.count > 3 {
                    Text("+\(dueToday.count - 3) more").role(.secondary).typography(.caption)
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        VStack(alignment: .start, spacing: Space.xs + 2) {
            headerRow
            if dueToday.isEmpty {
                Spacer(minLength: 0)
                Label(open.isEmpty ? "A clear list" : "Nothing due today", symbol: "leaf").role(.secondary)
                Spacer(minLength: 0)
            } else {
                ForEach(Array(dueToday.prefix(4))) { task in
                    widgetRow(task, maxChars: 34, showTime: true)
                }
                if dueToday.count > 4 {
                    Spacer(minLength: 0)
                    Text("and \(dueToday.count - 4) more").role(.secondary).typography(.caption)
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    @ViewBuilder private var largeWidget: ViewContent {
        let rest = open.filter { item in !dueToday.contains(where: { $0.id == item.id }) }
        let combined = Array((dueToday + rest).prefix(8))
        let dueShown = Array(dueToday.prefix(8))
        let upcomingShown = Array(combined.dropFirst(dueShown.count))
        VStack(alignment: .start, spacing: Space.s) {
            VStack(spacing: Space.xs) {
                headerRow
                if todayTotal > 0 {
                    ProgressBar(value: Double(doneToday.count), total: Double(todayTotal)).foreground(theme.solidPaint)
                }
            }
            if dueShown.isEmpty && upcomingShown.isEmpty {
                VStack(alignment: .center, spacing: Space.xs) {
                    IconTile("leaf", theme: .success, size: 28)
                    Text("A clear list").role(.secondary).typography(.caption)
                }
                .frame(fillWidth: true, fillHeight: true, alignment: .center)
            } else {
                VStack(spacing: Space.xs + 2) {
                    ForEach(dueShown) { task in
                        widgetRow(task, maxChars: 36, showTime: true)
                    }
                }
                if !upcomingShown.isEmpty {
                    Divider()
                    CardTitle("Coming up")
                    VStack(spacing: Space.xs + 2) {
                        ForEach(upcomingShown) { task in
                            widgetRow(task, maxChars: 36, showTime: true)
                        }
                    }
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }
}
