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

        Command("open-folder", title: "Open Folder in Terminal", subtitle: "Pick a project folder and launch a shell there", symbol: "folder.badge.plus", keywords: ["terminal", "folder", "project", "directory"]) { _ in
            try await self.openFolderTab()
            return .done
        }

        Command("sessions", title: "Switch Terminal, Agent or Preset", subtitle: "Jump to an open tab, coding agent, SSH host or preset", symbol: "rectangle.stack", keywords: ["terminal", "shell", "tmux", "ssh", "claude", "codex", "opencode", "tab"])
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
                                    .action("Close", shortcut: "cmd+backspace", role: .critical, confirm: tab.anyRunning ? "close \(tab.displayTitle)" : .none) {
                                        await self.closeTab(tab.id)
                                    }
                            }
                        }
                    }
                    Section("Coding Agents") {
                        ForEach(TerminalPreset.codingAgents) { agent in
                            Row(agent.name, subtitle: agent.subtitle, symbol: agent.icon, key: "cmd-agent-\(agent.id)")
                                .action("Launch") {
                                    try await self.launchPreset(agent)
                                }
                        }
                    }
                    Section("Launch Presets") {
                        ForEach(self.presets) { preset in
                            Row(preset.name, subtitle: preset.subtitle, symbol: preset.icon, key: "cmd-preset-\(preset.id)")
                                .action("Launch") {
                                    try await self.launchPreset(preset)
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
