import StackbarKit
import Foundation

extension GitSync {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    private var attentionRepos: [Repository] {
        shown.filter { state($0) != .upToDate }.sorted { state($0) < state($1) }
    }

    @ViewBuilder private var smallWidget: ViewContent {
        let count = behindCount > 0 ? behindCount : aheadCount > 0 ? aheadCount : dirtyCount
        let label = behindCount > 0 ? "behind" : aheadCount > 0 ? "not pushed" : dirtyCount > 0 ? "with changes" : "all in sync"
        let dotTheme: Theme = behindCount > 0 ? theme : aheadCount > 0 ? .info : dirtyCount > 0 ? .warning : .success
        VStack(spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                IconTile("arrow.triangle.branch", theme: dotTheme, size: 18)
                Text("GIT SYNC").typography(.overline).foreground(dotTheme.textPaint)
            }
            Text("\(count)").typography(Typography(size: 34, weight: .bold, design: .rounded, monospacedDigit: true))
            Text(label).role(.secondary).typography(.caption)
            Spacer(minLength: 0)
            if !updatePlan.pull.isEmpty {
                ActionButton("Update \(updatePlan.pull.count)", symbol: "arrow.down.circle", theme: theme, prominent: true, fillWidth: true, key: "widget-update") {
                    await self.updateAll()
                }
            } else {
                Text(folders.isEmpty ? "Pick folders" : "\(shown.count) repos").role(.secondary).typography(.caption)
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        VStack(spacing: Space.s) {
            HStack(spacing: Space.s) {
                StatTile("Behind", value: "\(behindCount)", theme: theme, emphasized: behindCount > 0)
                StatTile("Ahead", value: "\(aheadCount)", theme: .info, emphasized: aheadCount > 0)
                StatTile("Changes", value: "\(dirtyCount)", theme: .warning, emphasized: dirtyCount > 0)
            }
            Spacer(minLength: 0)
            HStack(spacing: Space.s) {
                if let first = attentionRepos.first {
                    StatusDot(stateTheme(state(first)), size: 6)
                    Text("\(first.name) · \(state(first).title.lowercased())").role(.secondary).typography(.caption)
                } else {
                    Text(folders.isEmpty ? "Choose your code folders in the panel" : "All \(shown.count) repositories in sync").role(.secondary).typography(.caption)
                }
                Spacer(minLength: 0)
                if !updatePlan.pull.isEmpty {
                    ActionButton("Update \(updatePlan.pull.count)", symbol: "arrow.down.circle", theme: theme, prominent: true, key: "widget-update") {
                        await self.updateAll()
                    }
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    @ViewBuilder private var largeWidget: ViewContent {
        let items = Array(attentionRepos.prefix(5))
        VStack(spacing: Space.s) {
            HStack(spacing: Space.s) {
                StatTile("Behind", value: "\(behindCount)", theme: theme, emphasized: behindCount > 0)
                StatTile("Ahead", value: "\(aheadCount)", theme: .info, emphasized: aheadCount > 0)
                StatTile("Changes", value: "\(dirtyCount)", theme: .warning, emphasized: dirtyCount > 0)
            }
            if !updatePlan.pull.isEmpty {
                ActionButton("Update \(updatePlan.pull.count) Safe", symbol: "arrow.down.circle", theme: theme, prominent: true, fillWidth: true, key: "widget-update") {
                    await self.updateAll()
                }
            }
            Divider()
            CardTitle("Needs attention", detail: "\(attentionRepos.count) of \(shown.count)")
            if items.isEmpty {
                VStack(alignment: .center, spacing: Space.xs) {
                    IconTile("checkmark.circle", theme: .success, size: 28)
                    Text(folders.isEmpty ? "Choose folders in Stackbar" : "All repositories in sync").role(.secondary).typography(.caption)
                }
                .frame(fillWidth: true, fillHeight: true, alignment: .center)
            } else {
                VStack(spacing: Space.xs + 2) {
                    ForEach(items) { repo in
                        let st = state(repo)
                        HStack(spacing: Space.s) {
                            StatusDot(stateTheme(st), size: 7)
                            VStack(spacing: 1) {
                                Text(repo.name).typography(.headline)
                                if let branch = repo.main?.branch {
                                    Text(branch).role(.secondary).typography(.caption)
                                }
                            }
                            Spacer(minLength: 0)
                            Pill(st.title, theme: stateTheme(st))
                        }
                    }
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    private func stateTheme(_ state: State) -> Theme {
        switch state {
        case .conflicts, .diverged, .problem: return .critical
        case .behind: return theme
        case .ahead: return .info
        case .dirty: return .warning
        case .noUpstream: return .neutral
        case .upToDate: return .success
        }
    }
}
