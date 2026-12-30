import StackbarKit
import Foundation

extension LiteLLM {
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
            IconTile("server.rack", theme: theme)
            Text("Not connected").role(.secondary).typography(.caption)
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .center)
    }

    @ViewBuilder private var smallWidget: ViewContent {
        if proxy == nil || days.isEmpty {
            disconnectedWidget
        } else {
            let today = total(0...0)
            VStack(spacing: Space.xs) {
                Text("LITELLM").typography(.overline).foreground(theme.textPaint)
                Text(Self.money(today.spend)).typography(Typography(size: 28, weight: .bold, design: .rounded, monospacedDigit: true))
                Text("\(Self.compact(today.tokens)) tokens").role(.secondary).typography(.caption)
                Spacer(minLength: 0)
                if let budget, let max = budget.max, max > 0 {
                    let used = budget.spend / max
                    Meter("Budget", reading: "\(Int((used * 100).rounded()))%", value: min(used, 1), theme: used >= 0.9 ? .critical : used >= 0.75 ? .warning : theme)
                } else {
                    Sparkline(series(days: 7, measure: .tokens), theme: theme, height: 26)
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        if proxy == nil || days.isEmpty {
            disconnectedWidget
        } else {
            let today = total(0...0)
            let week = total(0...6)
            VStack(spacing: Space.s) {
                HStack(alignment: .center, spacing: Space.m) {
                    VStack(spacing: Space.xxs) {
                        Text("LITELLM · TODAY").typography(.overline).foreground(theme.textPaint)
                        Text(Self.money(today.spend)).typography(.metric)
                        Text("\(Self.compact(today.tokens)) tokens").role(.secondary).typography(.caption)
                    }
                    Spacer(minLength: 0)
                    Sparkline(series(days: 14, measure: .tokens), theme: theme, height: 42).frame(width: 118)
                }
                Spacer(minLength: 0)
                if let budget, let max = budget.max, max > 0 {
                    let used = budget.spend / max
                    Meter("Budget", reading: "\(Self.money(budget.spend)) / \(Self.money(max))", value: min(used, 1), theme: used >= 0.9 ? .critical : used >= 0.75 ? .warning : theme)
                } else {
                    Text("\(Self.money(week.spend)) last 7 days · \(Self.compact(week.tokens)) tokens").role(.secondary).typography(.captionNumber)
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    private func tileMoney(_ value: Double) -> String {
        Self.money(value, cents: value < 100)
    }

    @ViewBuilder private var largeWidget: ViewContent {
        if proxy == nil || days.isEmpty {
            disconnectedWidget
        } else {
            let today = total(0...0)
            let week = total(0...6)
            let month = total(0...29)
            let models = todayModels.isEmpty ? modelSlices.prefix(3).map { Model(name: $0.name, tokens: 0, spend: $0.value) } : Array(todayModels.prefix(3))
            let totalModelSpend = models.reduce(0) { $0 + $1.spend }
            VStack(spacing: Space.s) {
                HStack(alignment: .center) {
                    VStack(spacing: 2) {
                        Text("LITELLM · TODAY").typography(.overline).foreground(theme.textPaint)
                        Text(Self.money(today.spend)).typography(.metric)
                    }
                    Spacer(minLength: 0)
                    Text("\(Self.compact(today.tokens)) tokens").role(.secondary).typography(.captionNumber)
                }
                HStack(spacing: Space.s) {
                    StatTile("Today", value: tileMoney(today.spend), theme: theme, emphasized: true)
                    StatTile("7 days", value: tileMoney(week.spend))
                    StatTile("30 days", value: tileMoney(month.spend))
                }
                if let budget, let max = budget.max, max > 0 {
                    let used = budget.spend / max
                    Meter("Budget", reading: "\(Self.money(budget.spend)) of \(Self.money(max))", value: min(used, 1), theme: used >= 0.9 ? .critical : used >= 0.75 ? .warning : theme)
                }
                Sparkline(series(days: 14, measure: .tokens), theme: theme, height: 34)
                if !models.isEmpty {
                    CardTitle(todayModels.isEmpty ? "Top models (30d)" : "Today by model")
                    VStack(spacing: Space.xs) {
                        ForEach(models) { model in
                            Meter(model.name, reading: Self.money(model.spend, cents: true), value: totalModelSpend > 0 ? model.spend / totalModelSpend : 0, theme: theme)
                        }
                    }
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }
}
