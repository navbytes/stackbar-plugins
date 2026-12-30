import StackbarKit
import Foundation

extension Pomodoro {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    private var toggleControl: (title: String, symbol: String, prominent: Bool) {
        let running = session?.started != nil
        return (running ? "Pause" : session == nil ? "Start" : "Resume", running ? "pause.fill" : "play.fill", !running)
    }

    @ViewBuilder private var smallWidget: ViewContent {
        let control = toggleControl
        VStack(alignment: .center, spacing: Space.xs) {
            dial(size: 74, lineWidth: 6, timeSize: 16, showTag: false)
            Text(currentTag).role(.secondary).typography(.caption)
            ActionButton(control.title, symbol: control.symbol, theme: theme, prominent: control.prominent, key: "widget-small-toggle") { self.toggle() }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .center)
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        let control = toggleControl
        HStack(spacing: Space.m) {
            dial(size: 96, lineWidth: 8, timeSize: 20, showTag: false)
            VStack(spacing: Space.xxs) {
                Text(mode.rawValue.uppercased()).typography(.overline).foreground(theme.textPaint)
                Text(currentTag).typography(.title)
                Text("\(today.sessions) sessions · \(minutesText(today.minutes)) today").role(.secondary).typography(.caption)
                ActionButton(control.title, symbol: control.symbol, theme: theme, prominent: control.prominent, key: "widget-toggle") { self.toggle() }
                    .padding(EdgeInsets(top: Space.xxs, leading: 0, bottom: 0, trailing: 0))
            }
            .frame(fillWidth: true, alignment: .leading)
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .leading)
    }

    @ViewBuilder private var largeWidget: ViewContent {
        let control = toggleControl
        let week = self.week
        VStack(spacing: Space.s) {
            HStack(spacing: Space.m) {
                dial(size: 86, lineWidth: 7, timeSize: 19, showTag: false)
                VStack(spacing: Space.xxs) {
                    Text(mode.rawValue.uppercased()).typography(.overline).foreground(theme.textPaint)
                    Text(currentTag).typography(.title)
                    cycleDots
                    ActionButton(control.title, symbol: control.symbol, theme: theme, prominent: control.prominent, key: "widget-large-toggle") { self.toggle() }
                        .padding(EdgeInsets(top: Space.xxs, leading: 0, bottom: 0, trailing: 0))
                }
                .frame(fillWidth: true, alignment: .leading)
            }
            HStack(spacing: Space.s) {
                StatTile("Sessions", value: dailyGoal > 0 ? "\(today.sessions)/\(dailyGoal)" : "\(today.sessions)", symbol: "checkmark.circle.fill", theme: theme, emphasized: today.sessions > 0)
                StatTile("Focused", value: minutesText(today.minutes), symbol: "clock.fill", theme: theme)
            }
            if week.contains(where: { $0.minutes > 0 }) {
                VStack(spacing: Space.xs) {
                    CardTitle("This week", detail: minutesText(week.reduce(0) { $0 + $1.minutes }))
                    Chart(values: week.map { Double($0.minutes) }, kind: .bar, labels: week.map(\.label), unit: "m", goal: dailyGoal > 0 ? Double(dailyGoal * focusMinutes) : nil, highlight: week.count - 1)
                        .foreground(theme.solidPaint)
                        .frame(height: 112)
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }
}
