import StackbarKit
import Foundation

extension Homebrew {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    private var shortChecked: String {
        guard let checked else { return "Not checked" }
        return "Checked " + checked.formatted(date: .omitted, time: .shortened)
    }

    @ViewBuilder private var smallWidget: ViewContent {
        VStack(spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                IconTile("mug.fill", theme: theme, size: 18)
                Text("HOMEBREW").typography(.overline).foreground(theme.textPaint)
            }
            Text("\(shown.count)").typography(Typography(size: 34, weight: .bold, design: .rounded, monospacedDigit: true))
            Text(shown.count == 1 ? "update" : "updates").role(.secondary).typography(.caption)
            Spacer(minLength: 0)
            if upgradable.isEmpty {
                ActionButton("Check", symbol: "arrow.clockwise", theme: theme, fillWidth: true, key: "widget-check") { await self.check() }
            } else {
                ActionButton("Upgrade", symbol: "arrow.up.circle", theme: theme, prominent: true, fillWidth: true, key: "widget-upgrade") {
                    try await self.upgrade(self.upgradable, label: "Upgrading everything")
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        HStack(alignment: .center, spacing: Space.m) {
            VStack(spacing: Space.xs) {
                Text("HOMEBREW").typography(.overline).foreground(theme.textPaint)
                Text("\(shown.count)").typography(Typography(size: 32, weight: .bold, design: .rounded, monospacedDigit: true))
                Text(shortChecked).role(.secondary).typography(.caption)
                Spacer(minLength: 0)
                if upgradable.isEmpty {
                    ActionButton("Check", symbol: "arrow.clockwise", theme: theme, key: "widget-check") { await self.check() }
                } else {
                    ActionButton("Upgrade All", symbol: "arrow.up.circle", theme: theme, prominent: true, key: "widget-upgrade") {
                        try await self.upgrade(self.upgradable, label: "Upgrading everything")
                    }
                }
            }
            .frame(width: 124, alignment: .leading)
            Rectangle().fill(.hairline).frame(width: 1)
            VStack(spacing: Space.xs + 2) {
                if shown.isEmpty {
                    Text("Everything is up to date").role(.secondary).typography(.caption)
                } else {
                    ForEach(Array(shown.prefix(4))) { package in
                        HStack(spacing: Space.xs) {
                            Image(systemName: package.isCask ? "macwindow" : "terminal").font(size: 10).foreground(.role(.secondary))
                            Text(package.name.count > 15 ? String(package.name.prefix(14)) + "…" : package.name).typography(.caption)
                            Spacer(minLength: 0)
                            Text(Self.display(package.current)).role(.secondary).typography(Typography(size: 10, monospacedDigit: true))
                        }
                    }
                    if shown.count > 4 {
                        Text("+\(shown.count - 4) more").role(.secondary).typography(Typography(size: 10))
                    }
                }
            }
            .frame(fillWidth: true, alignment: .topLeading)
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }

    @ViewBuilder private var largeWidget: ViewContent {
        VStack(spacing: Space.s) {
            HStack(alignment: .center, spacing: Space.m) {
                VStack(spacing: 2) {
                    Text("HOMEBREW").typography(.overline).foreground(theme.textPaint)
                    HStack(alignment: .end, spacing: Space.xs) {
                        Text("\(shown.count)").typography(.metric)
                        Text(shown.count == 1 ? "update" : "updates").role(.secondary).typography(.caption).padding(EdgeInsets(top: 0, leading: 0, bottom: 5, trailing: 0))
                    }
                    Text(shortChecked).role(.secondary).typography(.caption)
                }
                Spacer(minLength: 0)
                if upgradable.isEmpty {
                    ActionButton("Check", symbol: "arrow.clockwise", theme: theme, key: "widget-check") { await self.check() }
                } else {
                    ActionButton("Upgrade All", symbol: "arrow.up.circle", theme: theme, prominent: true, key: "widget-upgrade") {
                        try await self.upgrade(self.upgradable, label: "Upgrading everything")
                    }
                }
            }
            Divider()
            CardTitle("Outdated", detail: "\(upgradable.count) upgradable")
            if shown.isEmpty {
                VStack(alignment: .center, spacing: Space.xs) {
                    IconTile("checkmark.circle", theme: .success, size: 28)
                    Text("Everything is up to date").role(.secondary).typography(.caption)
                }
                .frame(fillWidth: true, fillHeight: true, alignment: .center)
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(shown.prefix(5))) { package in
                        self.row(package)
                    }
                }
            }
        }
        .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
    }
}
