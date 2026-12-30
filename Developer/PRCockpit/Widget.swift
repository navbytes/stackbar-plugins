import StackbarKit
import Foundation

extension PRCockpit {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    @ViewBuilder private var statTiles: ViewContent {
        HStack(spacing: Space.s) {
            StatTile("To review", value: "\(shownReview.count)", theme: theme, emphasized: !shownReview.isEmpty)
            StatTile("Mine", value: "\(shownMine.count)")
            if failingMine > 0 {
                StatTile("Failing", value: "\(failingMine)", theme: .critical, emphasized: true)
            } else {
                StatTile("Ready", value: "\(shownMine.filter(\.readyToMerge).count)", theme: .success, emphasized: shownMine.contains(where: \.readyToMerge))
            }
        }
    }

    private func badge(for pr: PullRequest) -> (text: String, role: Role, theme: Theme) {
        if pr.checksFailed { return ("Failing", .critical, .critical) }
        if pr.readyToMerge { return ("Ready", .success, .success) }
        if pr.isDraft { return ("Draft", .secondary, .neutral) }
        return ("Review", .accent, theme)
    }

    @ViewBuilder private var smallWidget: ViewContent {
        VStack(spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                IconTile("arrow.triangle.pull", theme: theme, size: 18)
                Text("TO REVIEW").typography(.overline).foreground(theme.textPaint)
            }
            Text("\(shownReview.count)").typography(Typography(size: 34, weight: .bold, design: .rounded, monospacedDigit: true))
            HStack(spacing: Space.xs) {
                Text("\(shownMine.count) mine").role(.secondary).typography(.caption)
                if failingMine > 0 {
                    Text("· \(failingMine) fail").role(.critical).typography(.caption)
                } else if shownMine.contains(where: \.readyToMerge) {
                    Text("· \(shownMine.filter(\.readyToMerge).count) ready").role(.success).typography(.caption)
                }
            }
            Spacer(minLength: 0)
            if let pr = shownReview.first ?? shownMine.first {
                Text(pr.title).typography(.caption)
            } else {
                Text("All caught up").role(.secondary).typography(.caption)
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        let preview = Array((shownReview + shownMine).prefix(2))
        VStack(spacing: Space.s) {
            statTiles
            Spacer(minLength: 0)
            if preview.isEmpty {
                Text("All caught up").role(.secondary).typography(.caption)
            } else {
                VStack(spacing: Space.xs) {
                    ForEach(preview) { pr in
                        let repo = pr.repo.split(separator: "/").last.map(String.init) ?? pr.repo
                        let state = badge(for: pr)
                        HStack(spacing: Space.s) {
                            Text(pr.title).typography(.caption)
                            Spacer(minLength: 0)
                            Text(repo).role(.secondary).typography(Typography(size: 10))
                            Pill(state.text, theme: state.theme)
                        }
                    }
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    @ViewBuilder private var largeWidget: ViewContent {
        let featured = Array((shownReview + shownMine).prefix(4))
        VStack(spacing: Space.s) {
            statTiles
            Divider()
            CardTitle("Pull requests", detail: "\(shownReview.count + shownMine.count) open")
            if featured.isEmpty {
                VStack(alignment: .center, spacing: Space.xs) {
                    IconTile("checkmark.circle", theme: .success, size: 28)
                    Text("All caught up").role(.secondary).typography(.caption)
                }
                .frame(fillWidth: true, fillHeight: true, alignment: .center)
            } else {
                VStack(spacing: 2) {
                    ForEach(featured) { pr in
                        let repo = pr.repo.split(separator: "/").last.map(String.init) ?? pr.repo
                        let state = badge(for: pr)
                        Row(pr.title, subtitle: "\(repo)\(pr.author.map { " · \($0.login)" } ?? "") · \(Self.ago(pr.updatedAt))", symbol: "arrow.triangle.pull", key: "widget-pr-\(pr.url)")
                            .badge(state.text, role: state.role)
                            .action("Open in browser") { Stackbar.open(pr.url) }
                    }
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }
}
