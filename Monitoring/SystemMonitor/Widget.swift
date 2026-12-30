import StackbarKit
import Foundation

extension SystemMonitor {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    @ViewBuilder private var smallWidget: ViewContent {
        if let sample {
            VStack(alignment: .center, spacing: Space.s) {
                RingCluster(rings(sample), size: 76, lineWidth: 8, gap: 2)
                HStack(spacing: Space.s) {
                    miniStat("CPU", value: Self.percent(sample.cpu.map { $0 / 100 }), theme: tone(sample.cpu.map { $0 / 100 }))
                    miniStat("Mem", value: Self.percent(sample.memoryFraction), theme: tone(sample.memoryFraction, calm: .cyan))
                    if let disk {
                        miniStat("Disk", value: Self.percent(disk.fraction), theme: tone(disk.fraction, calm: .violet))
                    }
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .center)
        } else {
            Text("Measuring…").role(.secondary).typography(.caption)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        if let sample {
            HStack(spacing: Space.m) {
                RingCluster(rings(sample), size: 90, lineWidth: 9, gap: 2)
                VStack(spacing: Space.xs) {
                    compactLegend("CPU", value: Self.percent(sample.cpu.map { $0 / 100 }), detail: "", theme: tone(sample.cpu.map { $0 / 100 }))
                    if cpuHistory.count >= 3 {
                        Sparkline(cpuHistory.map(\.value), theme: tone(sample.cpu.map { $0 / 100 }), height: 26)
                    }
                    HStack(spacing: Space.s) {
                        dotStat("Mem", value: Self.percent(sample.memoryFraction), theme: tone(sample.memoryFraction, calm: .cyan))
                        if let disk {
                            dotStat("Disk", value: Self.percent(disk.fraction), theme: tone(disk.fraction, calm: .violet))
                        }
                        if let network {
                            Text("↓\(Self.speed(network.down))").role(.secondary).typography(.captionNumber)
                        }
                    }
                }
                .frame(fillWidth: true, alignment: .leading)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .leading)
        } else {
            Text("Measuring…").role(.secondary).typography(.caption)
        }
    }

    @ViewBuilder private var largeWidget: ViewContent {
        if let sample {
            VStack(spacing: Space.s) {
                HStack(spacing: Space.m) {
                    RingCluster(rings(sample), size: 80, lineWidth: 8, gap: 2)
                    VStack(spacing: Space.xs) {
                        compactLegend("CPU", value: Self.percent(sample.cpu.map { $0 / 100 }), detail: sample.load.first.map { String(format: "load %.2f", $0) } ?? "", theme: tone(sample.cpu.map { $0 / 100 }))
                        compactLegend("Memory", value: Self.percent(sample.memoryFraction), detail: memoryDetail(sample), theme: tone(sample.memoryFraction, calm: .cyan))
                        if let disk {
                            compactLegend("Disk", value: Self.percent(disk.fraction), detail: "\(Self.diskSize(disk.total - disk.used)) free", theme: tone(disk.fraction, calm: .violet))
                        }
                    }
                    .frame(fillWidth: true, alignment: .leading)
                }
                if cpuHistory.count >= 3 {
                    Sparkline(cpuHistory.map(\.value), theme: tone(sample.cpu.map { $0 / 100 }), height: 24, label: "CPU over time")
                }
                HStack(spacing: Space.m) {
                    if let pressure = sample.pressure {
                        HStack(spacing: Space.xs) {
                            StatusDot(pressure.theme, size: 6)
                            Text("Pressure \(pressure.name)").role(.secondary).typography(.caption)
                        }
                    }
                    Spacer(minLength: 0)
                    if let network {
                        Text("↓\(Self.speed(network.down))  ↑\(Self.speed(network.up))").role(.secondary).typography(.captionNumber)
                    }
                }
                Divider()
                CardTitle("Top processes", detail: sortBy)
                VStack(spacing: 2) {
                    ForEach(sample.processes.prefix(3)) { process in
                        Row(process.command, subtitle: sortBy == "Memory" ? String(format: "%.1f%% CPU", process.cpu) : Self.memory(process.rss), symbol: "gearshape", key: "widget-proc-\(process.pid)")
                            .badge(sortBy == "Memory" ? Self.memory(process.rss) : String(format: "%.1f%%", process.cpu), role: process.cpu > 80 ? .warning : .secondary)
                    }
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        } else {
            Text("Measuring…").role(.secondary).typography(.caption)
        }
    }

    private func miniStat(_ label: String, value: String, theme: Theme) -> some StackbarView {
        VStack(alignment: .center, spacing: 1) {
            HStack(spacing: 3) {
                StatusDot(theme, size: 5)
                Text(label).role(.secondary).typography(Typography(size: 10))
            }
            Text(value).typography(Typography(size: 12, weight: .semibold, design: .rounded, monospacedDigit: true))
        }
    }

    private func dotStat(_ label: String, value: String, theme: Theme) -> some StackbarView {
        HStack(spacing: 3) {
            StatusDot(theme, size: 5)
            Text("\(label) \(value)").typography(.captionNumber)
        }
    }

    private func compactLegend(_ name: String, value: String, detail: String, theme: Theme) -> some StackbarView {
        HStack(spacing: Space.xs + 2) {
            Capsule().fill(theme.sweep).frame(width: 3, height: 18)
            Text(name).role(.secondary).typography(.caption)
            Text(value).typography(Typography(size: 15, weight: .bold, design: .rounded, monospacedDigit: true))
            if !detail.isEmpty {
                Text(detail).role(.secondary).typography(Typography(size: 10))
            }
            Spacer(minLength: 0)
        }
    }
}
