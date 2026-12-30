import StackbarKit
import Foundation

extension Linear {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    private var widgetIssues: [Issue] {
        inProgress + assigned.filter { $0.state.type != "started" }
    }

    @ViewBuilder private var setupOrEmpty: ViewContent {
        if needsKey {
            VStack(alignment: .center, spacing: Space.xs) {
                IconTile("key.fill", theme: theme, size: 30)
                Text("Connect Linear").typography(.headline)
                Text("Add API key in Stackbar").role(.secondary).typography(.caption)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .center)
        } else {
            VStack(alignment: .center, spacing: Space.xs) {
                IconTile("checkmark.circle", theme: problem == nil ? .success : .warning, size: 30)
                Text(problem == nil ? "Nothing assigned" : "Can't reach Linear").typography(.headline)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .center)
        }
    }

    @ViewBuilder private var smallWidget: ViewContent {
        if needsKey || assigned.isEmpty {
            setupOrEmpty
        } else {
            VStack(spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    IconTile("checklist", theme: theme, size: 18)
                    Text("LINEAR").typography(.overline).foreground(theme.textPaint)
                }
                Text("\(inProgress.isEmpty ? assigned.count : inProgress.count)").typography(Typography(size: 34, weight: .bold, design: .rounded, monospacedDigit: true))
                Text(inProgress.isEmpty ? "assigned" : "in progress" + (urgent > 0 ? " · \(urgent) urgent" : "")).role(.secondary).typography(.caption)
                Spacer(minLength: 0)
                if let top = widgetIssues.first {
                    Text(top.identifier).typography(.captionNumber).foreground(theme.textPaint)
                    Text(top.title).typography(.caption)
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        if needsKey || assigned.isEmpty {
            setupOrEmpty
        } else {
            VStack(spacing: Space.xs + 2) {
                HStack(spacing: Space.xs + 2) {
                    IconTile("checklist", theme: theme, size: 22)
                    Text(inProgress.isEmpty ? "\(assigned.count) assigned" : "\(inProgress.count) in progress").typography(.headline)
                    Spacer(minLength: 0)
                    Text(urgent > 0 ? "\(urgent) urgent" : "Linear").role(urgent > 0 ? .warning : .secondary).typography(.caption)
                }
                VStack(spacing: 2) {
                    ForEach(Array(widgetIssues.prefix(2))) { issue in
                        self.row(issue)
                    }
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var largeWidget: ViewContent {
        if needsKey || assigned.isEmpty {
            setupOrEmpty
        } else {
            VStack(spacing: Space.s) {
                HStack(spacing: Space.xs + 2) {
                    IconTile("checklist", theme: theme, size: 24)
                    Text("Linear").typography(.title)
                    Spacer(minLength: 0)
                    Text("\(assigned.count) assigned").role(.secondary).typography(.captionNumber)
                }
                HStack(spacing: Space.s) {
                    StatTile("In progress", value: "\(inProgress.count)", theme: theme, emphasized: !inProgress.isEmpty)
                    StatTile("Assigned", value: "\(assigned.count)")
                    StatTile("Urgent", value: "\(urgent)", theme: urgent > 0 ? .critical : .neutral, emphasized: urgent > 0)
                }
                Divider()
                VStack(spacing: 2) {
                    ForEach(Array(widgetIssues.prefix(4))) { issue in
                        self.row(issue)
                    }
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }
}
