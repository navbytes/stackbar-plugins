import StackbarKit
import Foundation

extension Docker {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    private func compactStatus(_ status: String) -> String {
        status
            .replacingOccurrences(of: " (healthy)", with: "")
            .replacingOccurrences(of: " (unhealthy)", with: "")
            .replacingOccurrences(of: "hours", with: "h")
            .replacingOccurrences(of: "hour", with: "h")
            .replacingOccurrences(of: "minutes", with: "m")
            .replacingOccurrences(of: "minute", with: "m")
            .replacingOccurrences(of: "seconds", with: "s")
    }

    private var sortedForWidget: [Container] {
        containers.sorted {
            if $0.isUnhealthy != $1.isUnhealthy { return $0.isUnhealthy }
            if $0.isRunning != $1.isRunning { return $0.isRunning }
            return $0.name < $1.name
        }
    }

    @ViewBuilder private var offlineWidget: ViewContent {
        VStack(alignment: .center, spacing: Space.xs) {
            IconTile("shippingbox", theme: .neutral, size: 32)
            Text("Docker isn't running").role(.secondary).typography(.caption)
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .center)
    }

    @ViewBuilder private var smallWidget: ViewContent {
        if problem != nil, containers.isEmpty {
            offlineWidget
        } else {
            let unhealthy = containers.filter(\.isUnhealthy).count
            let stopped = containers.count - running.count
            VStack(spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    IconTile("shippingbox.fill", theme: unhealthy > 0 ? .critical : theme, size: 18)
                    Text("DOCKER").typography(.overline).foreground((unhealthy > 0 ? .critical : theme).textPaint)
                }
                Text("\(running.count)").typography(Typography(size: 34, weight: .bold, design: .rounded, monospacedDigit: true))
                Text("running").role(.secondary).typography(.caption)
                Spacer(minLength: 0)
                if unhealthy > 0 {
                    Pill("\(unhealthy) unhealthy", theme: .critical)
                } else {
                    Text("\(stopped) stopped").role(.secondary).typography(.caption)
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        if problem != nil, containers.isEmpty {
            offlineWidget
        } else {
            let unhealthy = containers.filter(\.isUnhealthy).count
            VStack(spacing: Space.s) {
                HStack(spacing: Space.s) {
                    StatTile("Running", value: "\(running.count)", symbol: "play.fill", theme: theme, emphasized: !running.isEmpty)
                    StatTile("Stopped", value: "\(containers.count - running.count)", symbol: "stop.fill")
                    StatTile("Unhealthy", value: "\(unhealthy)", symbol: "cross.case.fill", theme: unhealthy > 0 ? .critical : .neutral, emphasized: unhealthy > 0)
                }
                Spacer(minLength: 0)
                VStack(spacing: Space.xs) {
                    ForEach(Array(sortedForWidget.prefix(2))) { container in
                        HStack(spacing: Space.xs + 2) {
                            StatusDot(container.isUnhealthy ? .critical : container.isRunning ? .success : .neutral, size: 6)
                            Text(container.name).typography(.caption)
                            Spacer(minLength: 0)
                            Text(compactStatus(container.status)).role(.secondary).typography(.caption)
                        }
                    }
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var largeWidget: ViewContent {
        if problem != nil, containers.isEmpty {
            offlineWidget
        } else {
            let unhealthy = containers.filter(\.isUnhealthy).count
            VStack(spacing: Space.s) {
                HStack(spacing: Space.s) {
                    StatTile("Running", value: "\(running.count)", symbol: "play.fill", theme: theme, emphasized: !running.isEmpty)
                    StatTile("Stopped", value: "\(containers.count - running.count)", symbol: "stop.fill")
                    StatTile("Unhealthy", value: "\(unhealthy)", symbol: "cross.case.fill", theme: unhealthy > 0 ? .critical : .neutral, emphasized: unhealthy > 0)
                }
                Divider()
                CardTitle("Containers", detail: "\(containers.count) total")
                VStack(spacing: Space.xs + 2) {
                    ForEach(Array(sortedForWidget.prefix(6))) { container in
                        HStack(spacing: Space.s) {
                            StatusDot(container.isUnhealthy ? .critical : container.isRunning ? .success : .neutral, size: 7)
                            VStack(spacing: 1) {
                                Text(container.name).typography(.headline)
                                Text(compactStatus(container.status)).role(.secondary).typography(.caption)
                            }
                            Spacer(minLength: 0)
                            if container.isRunning, let numbers = stats[container.id] {
                                Pill(String(format: "%.0f%% · %@", numbers.cpu, Self.size(numbers.memory)), theme: numbers.cpu >= 80 ? .warning : .neutral)
                            } else if container.isUnhealthy {
                                Pill("Unhealthy", theme: .critical)
                            } else if !container.isRunning {
                                Pill("Stopped", theme: .neutral)
                            }
                        }
                    }
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }
}
