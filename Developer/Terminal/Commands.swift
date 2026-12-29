import Foundation
import StackbarKit

extension TerminalPlugin {
    @CommandBuilder var commands: [Command] {
        Command("toggle", title: "Toggle Terminal", subtitle: "Show or hide the floating terminal window", symbol: "terminal.fill", keywords: ["terminal", "shell", "zsh", "console"]) { _ in
            try await self.toggleWindow()
            return .done
        }
        .alias("term")

        Command("new", title: "New Terminal Tab", subtitle: "Open a new interactive shell tab", symbol: "plus.rectangle.on.rectangle", keywords: ["terminal", "shell", "tab"]) { invocation in
            let dir = invocation["directory"]
            let tab = self.openTab(name: nil, workingDirectory: dir, command: nil)
            try await self.showWindow()
            return .message("Opened \(tab.displayTitle)")
        }
        .argument("directory", placeholder: "Working directory (optional)", required: false)

        Command("sessions", title: "Switch Terminal or Preset", subtitle: "Jump to an open session or launch a preset", symbol: "rectangle.stack", keywords: ["terminal", "shell", "tmux", "ssh", "tab"])
            .view { _ in
                List(searchable: true) {
                    if !self.tabs.isEmpty {
                        Section("Open Tabs") {
                            ForEach(self.tabs) { tab in
                                Row(tab.displayTitle, subtitle: tab.detailLine, symbol: "terminal.fill", key: "cmd-tab-\(tab.id)")
                                    .action("Focus") {
                                        self.selectTab(tab.id)
                                        try await self.showWindow()
                                    }
                                    .action("Close", shortcut: "cmd+backspace", role: .critical, confirm: tab.isRunning ? "close \(tab.displayTitle)" : .none) {
                                        await self.closeTab(tab.id)
                                    }
                            }
                        }
                    }
                    Section("Launch Presets") {
                        ForEach(self.presets) { preset in
                            Row(preset.name, subtitle: preset.subtitle, symbol: "bolt.horizontal.fill", key: "cmd-preset-\(preset.id)")
                                .action("Launch") {
                                    _ = self.openTab(name: preset.name, workingDirectory: preset.workingDirectory, command: preset.command)
                                    try await self.showWindow()
                                }
                        }
                    }
                }
            }

        Command("theme", title: "Terminal Theme", subtitle: "Switch the embedded terminal color scheme", symbol: "paintpalette", keywords: ["terminal", "theme", "colors"])
            .view { _ in
                List(searchable: true) {
                    ForEach(self.themeOptions) { option in
                        Row(option, subtitle: option == self.selectedThemeName ? "Active" : nil, symbol: "paintpalette", key: "theme-\(option)")
                            .action("Use Theme") {
                                self.selectTheme(named: option)
                                Stackbar.hud("Theme: \(option)")
                            }
                    }
                }
            }
    }
}
