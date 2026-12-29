import Foundation
import StackbarKit

extension TerminalPlugin {
    static let previews: [PreviewScene<TerminalPlugin>] = [
        PreviewScene("hero", "Drop-down interactive terminal with tabs and themes", surface: .window) { plugin in
            plugin.themeID = "tokyo-night"
            plugin.tabs = [
                TerminalTab(id: "tab-1", name: "stackbar", title: "zsh — ~/repos/stackbar", workingDirectory: "~/repos/stackbar", currentDirectory: "~/repos/stackbar", command: nil, exitCode: nil),
                TerminalTab(id: "tab-2", name: "tmux main", title: "tmux · main", workingDirectory: "~", currentDirectory: "~/repos", command: ["tmux", "new", "-A", "-s", "main"], exitCode: nil),
                TerminalTab(id: "tab-3", name: "tests", title: "swift test", workingDirectory: "~/repos/stackbar", currentDirectory: "~/repos/stackbar", command: ["swift", "test"], exitCode: 0),
            ]
            plugin.activeTabID = "tab-1"
        },
        PreviewScene("panel", "Switch sessions and launch presets from the menu bar") { plugin in
            plugin.themeID = "tokyo-night"
            plugin.tabs = [
                TerminalTab(id: "tab-1", name: "stackbar", title: "zsh — ~/repos/stackbar", workingDirectory: "~/repos/stackbar", currentDirectory: "~/repos/stackbar", command: nil, exitCode: nil),
                TerminalTab(id: "tab-2", name: "tmux main", title: "tmux · main", workingDirectory: "~", currentDirectory: "~/repos", command: ["tmux", "new", "-A", "-s", "main"], exitCode: nil, hasBell: true),
            ]
            plugin.activeTabID = "tab-1"
        },
    ]
}
