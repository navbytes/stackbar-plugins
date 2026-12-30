import StackbarKit
import Foundation

extension StayAwake {
    var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    @ViewBuilder private var smallWidget: ViewContent {
        let awake = held != nil
        if awake {
            ZStack {
                Rectangle().fill(theme.vivid)
                VStack(spacing: Space.xs) {
                    HStack(alignment: .center) {
                        dial(size: 42, lineWidth: 4)
                        Spacer(minLength: 0)
                        Button(key: "widget-stop") { await self.stop() } label: {
                            Image(systemName: "stop.fill")
                                .font(size: 12, weight: .bold)
                                .foreground(theme.onSolidPaint)
                                .frame(width: 30, height: 30)
                                .background(.hex("#00000029", dark: "#0000001F"), in: .circle)
                        }
                        .accessibilityLabel("Stop keeping awake")
                    }
                    Spacer(minLength: 0)
                    Text("Awake").typography(.overline).opacity(0.85)
                    if let range {
                        TimerText(range).typography(Typography(size: 24, weight: .heavy, design: .rounded, monospacedDigit: true))
                    } else {
                        Text("Until stopped").typography(.headline)
                    }
                    Text(keepDisplayOn ? "Display stays on" : "Display may sleep").typography(.caption).opacity(0.8)
                }
                .foreground(theme.onSolidPaint)
                .padding(Space.m + 2)
                .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
            }
        } else {
            VStack(spacing: Space.xs) {
                HStack(alignment: .center) {
                    dial(size: 42, lineWidth: 4)
                    Spacer(minLength: 0)
                    IconButton("play.fill", label: "Keep awake", theme: theme, prominence: .filled, size: 30, key: "widget-start") {
                        await self.start(.indefinitely)
                    }
                }
                Spacer(minLength: 0)
                Text("SLEEPS NORMALLY").role(.secondary).typography(.overline)
                Text(Self.clock(awakeTotals[Self.day(Date())] ?? 0)).typography(Typography(size: 24, weight: .heavy, design: .rounded, monospacedDigit: true))
                Text("awake today").role(.secondary).typography(.caption)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        let awake = held != nil
        if awake {
            ZStack {
                Rectangle().fill(theme.vivid)
                HStack(spacing: Space.m) {
                    dial(size: 76, lineWidth: 6)
                    VStack(spacing: Space.xxs) {
                        Text("AWAKE").typography(.overline).opacity(0.85)
                        if let range {
                            TimerText(range).typography(Typography(size: 30, weight: .heavy, design: .rounded, monospacedDigit: true))
                        } else {
                            Text("Until stopped").typography(Typography(size: 22, weight: .bold, design: .rounded))
                        }
                        if let reason { Text(reason).typography(.caption).opacity(0.85) }
                        Spacer(minLength: Space.xxs)
                        HStack(spacing: Space.xs) {
                            heroButton("Stop", symbol: "stop.fill", key: "widget-stop") { await self.stop() }
                            if let remaining {
                                heroButton("30m", symbol: "plus", key: "widget-extend") { await self.start(.until(Date().addingTimeInterval(remaining + 1800))) }
                            }
                        }
                    }
                    .frame(fillWidth: true, alignment: .leading)
                }
                .foreground(theme.onSolidPaint)
                .padding(Space.l)
                .frame(fillWidth: true, fillHeight: true, alignment: .leading)
            }
        } else {
            HStack(spacing: Space.m) {
                dial(size: 76, lineWidth: 6)
                VStack(spacing: Space.xs) {
                    Text("SLEEPS NORMALLY").role(.secondary).typography(.overline)
                    Text(Self.clock(awakeTotals[Self.day(Date())] ?? 0) + " today").typography(Typography(size: 22, weight: .bold, design: .rounded))
                    Text(lastEnded.map { "Last: \($0)" } ?? "Ready to stay awake").role(.secondary).typography(.caption)
                    Spacer(minLength: Space.xxs)
                    ActionButton("Keep Awake", symbol: "cup.and.saucer.fill", theme: theme, prominent: true, key: "widget-start") {
                        await self.start(.indefinitely)
                    }
                }
                .frame(fillWidth: true, alignment: .leading)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .leading)
        }
    }

    @ViewBuilder private var largeWidget: ViewContent {
        let awake = held != nil
        let week = hoursAwake(days: 7)
        let today = awakeTotals[Self.day(Date())] ?? 0
        let presets: [(String, Double)] = [("∞", 0), ("30m", 30), ("1h", 60), ("2h", 120)]
        if awake {
            ZStack {
                Rectangle().fill(theme.vivid)
                VStack(spacing: Space.m) {
                    HStack(spacing: Space.m) {
                        dial(size: 62, lineWidth: 5)
                        VStack(spacing: Space.xxs) {
                            Text("AWAKE").typography(.overline).opacity(0.85)
                            if let range {
                                TimerText(range).typography(Typography(size: 28, weight: .heavy, design: .rounded, monospacedDigit: true))
                            } else {
                                Text("Until stopped").typography(Typography(size: 20, weight: .bold, design: .rounded))
                            }
                            Text(reason ?? "").typography(.caption).opacity(0.85)
                        }
                        .frame(fillWidth: true, alignment: .leading)
                        heroButton("Stop", symbol: "stop.fill", key: "widget-stop") { await self.stop() }
                    }
                    HStack(spacing: Space.xs) {
                        ForEach(presets) { option in
                            let selected = activeChip == option.1
                            Button(key: "widget-for-\(Int(option.1))") {
                                await self.start(option.1 == 0 ? .indefinitely : .until(Date().addingTimeInterval(option.1 * 60)))
                            } label: {
                                Text(option.0)
                                    .font(size: 12, weight: .semibold)
                                    .foreground(theme.onSolidPaint)
                                    .frame(fillWidth: true)
                                    .padding(vertical: Space.xs + 2)
                                    .background(selected ? .hex("#00000042", dark: "#00000033") : .hex("#00000024", dark: "#00000018"), in: .capsule)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: Space.xs) {
                        HStack {
                            Text("THIS WEEK").typography(.overline).opacity(0.85)
                            Spacer()
                            Text("Today \(Self.clock(today))").typography(.captionNumber).opacity(0.85)
                        }
                        Chart(values: week.values, kind: .bar, compact: true)
                            .foreground(theme.onSolidPaint)
                            .frame(height: 82)
                        HStack(spacing: 0) {
                            ForEach(Array(week.labels.enumerated())) { _, label in
                                Text(label).typography(Typography(size: 10, weight: .medium)).opacity(0.85).frame(fillWidth: true, alignment: .center)
                            }
                        }
                    }
                }
                .foreground(theme.onSolidPaint)
                .padding(Space.l)
                .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
            }
        } else {
            VStack(spacing: Space.m) {
                HStack(spacing: Space.m) {
                    dial(size: 62, lineWidth: 5)
                    VStack(spacing: Space.xxs) {
                        Text("SLEEPS NORMALLY").role(.secondary).typography(.overline)
                        Text(Self.clock(today) + " today").typography(Typography(size: 20, weight: .bold, design: .rounded))
                        Text(lastEnded.map { "Last: \($0)" } ?? "Pick a duration").role(.secondary).typography(.caption)
                    }
                    .frame(fillWidth: true, alignment: .leading)
                    ActionButton("Start", symbol: "play.fill", theme: theme, prominent: true, key: "widget-start") {
                        await self.start(.indefinitely)
                    }
                }
                HStack(spacing: Space.xs) {
                    ForEach(presets) { option in
                        Button(key: "widget-for-\(Int(option.1))") {
                            await self.start(option.1 == 0 ? .indefinitely : .until(Date().addingTimeInterval(option.1 * 60)))
                        } label: {
                            Text(option.0)
                                .font(size: 12, weight: .semibold)
                                .foreground(theme.textPaint)
                                .frame(fillWidth: true)
                                .padding(vertical: Space.xs + 2)
                                .background(theme.tintPaint, in: .capsule)
                        }
                    }
                }
                Spacer(minLength: 0)
                VStack(spacing: Space.xs) {
                    CardTitle("This week", detail: "avg \(Self.clock(week.values.reduce(0, +) / 7 * 3600))")
                    Chart(values: week.values, kind: .bar, labels: week.labels, unit: "h", highlight: 6)
                        .foreground(theme.solidPaint)
                        .frame(height: 120)
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }
}
