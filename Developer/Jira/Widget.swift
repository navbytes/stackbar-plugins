import StackbarKit
import Foundation

extension Jira {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    private var widgetIssues: [Issue] {
        inProgress + assigned.filter { $0.category != "indeterminate" }
    }

    @ViewBuilder private var setupOrEmpty: ViewContent {
        if needsSetup {
            VStack(alignment: .center, spacing: Space.xs) {
                IconTile("link", theme: theme, size: 30)
                Text("Connect Jira").typography(.headline)
                Text("Set up in Stackbar").role(.secondary).typography(.caption)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .center)
        } else {
            VStack(alignment: .center, spacing: Space.xs) {
                IconTile("checkmark.circle", theme: problem == nil ? .success : .warning, size: 30)
                Text(problem == nil ? "Nothing assigned" : "Can't reach Jira").typography(.headline)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .center)
        }
    }

    @ViewBuilder private var smallWidget: ViewContent {
        if needsSetup || assigned.isEmpty {
            setupOrEmpty
        } else {
            let toDo = assigned.filter { $0.category == "new" }.count
            VStack(spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    IconTile("square.stack.3d.up.fill", theme: theme, size: 18)
                    Text("JIRA").typography(.overline).foreground(theme.textPaint)
                }
                Text("\(inProgress.isEmpty ? assigned.count : inProgress.count)").typography(Typography(size: 34, weight: .bold, design: .rounded, monospacedDigit: true))
                Text(inProgress.isEmpty ? "assigned" : "in progress · \(toDo) to do").role(.secondary).typography(.caption)
                Spacer(minLength: 0)
                if let top = widgetIssues.first {
                    Text(top.key).typography(.captionNumber).foreground(theme.textPaint)
                    Text(top.fields.summary).typography(.caption)
                }
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        if needsSetup || assigned.isEmpty {
            setupOrEmpty
        } else {
            VStack(spacing: Space.xs + 2) {
                HStack(spacing: Space.xs + 2) {
                    IconTile("square.stack.3d.up.fill", theme: theme, size: 22)
                    Text(inProgress.isEmpty ? "\(assigned.count) assigned" : "\(inProgress.count) in progress").typography(.headline)
                    Spacer(minLength: 0)
                    Text("Jira").role(.secondary).typography(.caption)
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
        if needsSetup || assigned.isEmpty {
            setupOrEmpty
        } else {
            let toDo = assigned.filter { $0.category == "new" }.count
            VStack(spacing: Space.s) {
                HStack(spacing: Space.xs + 2) {
                    IconTile("square.stack.3d.up.fill", theme: theme, size: 24)
                    Text("Jira").typography(.title)
                    Spacer(minLength: 0)
                    Text("\(assigned.count) assigned").role(.secondary).typography(.captionNumber)
                }
                HStack(spacing: Space.s) {
                    StatTile("In progress", value: "\(inProgress.count)", theme: theme, emphasized: !inProgress.isEmpty)
                    StatTile("To do", value: "\(toDo)")
                    StatTile("Done", value: "\(done.count)", theme: .success)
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
