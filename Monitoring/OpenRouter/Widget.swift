import StackbarKit
import Foundation

extension OpenRouter {
    var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    @ViewBuilder private var disconnectedWidget: ViewContent {
        VStack(alignment: .center, spacing: Space.xs) {
            IconTile("point.3.connected.trianglepath.dotted", theme: theme)
            Text("Not connected").role(.secondary).typography(.caption)
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .center)
    }

    @ViewBuilder private var smallWidget: ViewContent {
        if !connected || (key == nil && credits == nil) {
            disconnectedWidget
        } else {
            VStack(spacing: Space.xs) {
                Text("OPENROUTER").typography(.overline).foreground(theme.textPaint)
                Text(Self.money(todaySpend)).typography(Typography(size: 28, weight: .bold, design: .rounded, monospacedDigit: true))
                if let key {
                    Text("\(Self.money(key.month)) month").role(.secondary).typography(.caption)
                } else {
                    Text("today").role(.secondary).typography(.caption)
                }
                Spacer(minLength: 0)
                if let credits, credits.total > 0 {
                    Meter("Credits", reading: Self.money(credits.remaining), value: min(max(credits.used / credits.total, 0), 1), theme: lowOnCredits ? .critical : theme)
                } else if let limit = key?.limit, limit.max > 0 {
                    let used = limit.spend / limit.max
                    Meter(Self.limitTitle(limit), reading: "\(Int((used * 100).rounded()))%", value: min(used, 1), theme: used >= 0.9 ? .critical : used >= 0.75 ? .warning : theme)
                } else if !days.isEmpty {
                    Sparkline(series(7, measure: .spend), theme: theme, height: 26)
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        if !connected || (key == nil && credits == nil) {
            disconnectedWidget
        } else {
            VStack(spacing: Space.s) {
                HStack(alignment: .center, spacing: Space.m) {
                    VStack(spacing: Space.xxs) {
                        Text("OPENROUTER · TODAY").typography(.overline).foreground(theme.textPaint)
                        Text(Self.money(todaySpend)).typography(.metric)
                        Text(key.map { "\(Self.money($0.month)) this month" } ?? "today").role(.secondary).typography(.caption)
                    }
                    Spacer(minLength: 0)
                    if !days.isEmpty {
                        Sparkline(series(14, measure: .spend), theme: theme, height: 42).frame(width: 118)
                    }
                }
                Spacer(minLength: 0)
                if let credits, credits.total > 0 {
                    Meter("Credits", reading: "\(Self.money(credits.remaining)) left", value: min(max(credits.used / credits.total, 0), 1), theme: lowOnCredits ? .critical : theme)
                } else if let limit = key?.limit, limit.max > 0 {
                    let used = limit.spend / limit.max
                    Meter(Self.limitTitle(limit), reading: "\(Int((used * 100).rounded()))%", value: min(used, 1), theme: used >= 0.9 ? .critical : used >= 0.75 ? .warning : theme)
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    private func tileMoney(_ value: Double) -> String {
        Self.money(value, cents: value < 100)
    }

    @ViewBuilder private var largeWidget: ViewContent {
        if !connected || (key == nil && credits == nil) {
            disconnectedWidget
        } else {
            let weekSpend = key?.week ?? total(1...7).spend
            let monthSpend = key?.month ?? total(1...30).spend
            let topModels = Array(models.prefix(3))
            let totalModelSpend = topModels.reduce(0) { $0 + $1.spend }
            VStack(spacing: Space.s) {
                HStack(alignment: .center) {
                    VStack(spacing: 2) {
                        Text("OPENROUTER · TODAY").typography(.overline).foreground(theme.textPaint)
                        Text(Self.money(todaySpend)).typography(.metric)
                    }
                    Spacer(minLength: 0)
                    if let credits {
                        Text("\(Self.money(credits.remaining)) left").role(lowOnCredits ? .critical : .secondary).typography(.captionNumber)
                    }
                }
                HStack(spacing: Space.s) {
                    StatTile("Today", value: tileMoney(todaySpend), theme: theme, emphasized: true)
                    StatTile("Week", value: tileMoney(weekSpend))
                    StatTile("Month", value: tileMoney(monthSpend))
                }
                if let credits, credits.total > 0 {
                    Meter("Credits", reading: "\(Self.money(credits.remaining)) left of \(Self.money(credits.total))", value: min(max(credits.used / credits.total, 0), 1), theme: lowOnCredits ? .critical : theme)
                } else if let limit = key?.limit, limit.max > 0 {
                    let used = limit.spend / limit.max
                    Meter(Self.limitTitle(limit), reading: "\(Self.money(limit.spend)) of \(Self.money(limit.max))", value: min(used, 1), theme: used >= 0.9 ? .critical : used >= 0.75 ? .warning : theme)
                }
                if !days.isEmpty {
                    Sparkline(series(14, measure: .spend), theme: theme, height: 34)
                }
                if !topModels.isEmpty {
                    CardTitle("Top models (30d)")
                    VStack(spacing: Space.xs) {
                        ForEach(topModels) { model in
                            Meter(model.name, reading: Self.money(model.spend, cents: true), value: totalModelSpend > 0 ? model.spend / totalModelSpend : 0, theme: theme)
                        }
                    }
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }
}
