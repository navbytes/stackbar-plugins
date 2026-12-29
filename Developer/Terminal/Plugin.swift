import Foundation
import StackbarKit

/// A drop-down interactive terminal with tabs, split panes, keyboard shortcuts,
/// bundled themes and coding-agent / SSH / project presets right inside Stackbar.
///
/// Press ⌃⌥T (or click the menu-bar icon) to summon a floating terminal window
/// powered by a real pseudo-terminal. Tabs and split panes stay alive when you
/// hide the window or switch tabs; closing a pane or tab terminates its shell
/// cleanly. Themes are bundled in `Resources/themes.json`.
@main
final class TerminalPlugin: StackbarPlugin {
    static let manifest = Manifest(
        id: "io.navbytes.stackbar.plugins.terminal",
        name: "Terminal",
        version: "1.1.0",
        summary: "Drop-down interactive terminal with tabs, split panes, shortcuts, themes and agent/SSH presets.",
        surfaces: [.menuBar, .panel, .window, .settings],
        triggers: [.launch],
        capabilities: [.terminal],
        hotkey: "ctrl+option+t",
        hotkeyCommand: "toggle",
        minimumStackbar: "0.92.0",
        homepage: "https://github.com/navbytes/stackbar-plugins/tree/main/Developer/Terminal",
        accent: .teal,
        symbol: "terminal.fill"
    )

    let theme = Theme.teal
    let schemes: [ColorScheme] = ColorScheme.loadBundled()

    @Stored("tabs") var tabs: [TerminalTab] = []
    @Stored("activeTabID") var activeTabID: String? = nil
    @Stored("tabCounter") var tabCounter = 1
    @Stored("themeID") var themeID = "tokyo-night"
    @Stored("fontSize") var fontSize: Double = 13
    @Stored("defaultDirectory") var defaultDirectory = "~"
    @Stored("keepOnTop") var keepOnTop = true
    @Stored("presets") var presets: [TerminalPreset] = [
        TerminalPreset(id: "home", name: "Home Shell", workingDirectory: "~", command: nil, symbol: "house"),
        TerminalPreset(id: "tmux", name: "tmux main", workingDirectory: "~", command: ["tmux", "new", "-A", "-s", "main"], symbol: "rectangle.split.2x1"),
    ]

    var presetError: String?

    var menuBarClick: MenuBarAction? {
        MenuBarAction("Toggle Terminal") {
            try await self.toggleWindow()
        }
    }

    func ensureTab() {
        if tabs.isEmpty {
            _ = openTab(name: nil, workingDirectory: defaultDirectory, command: nil)
        } else if activeTabID == nil || !tabs.contains(where: { $0.id == activeTabID }) {
            activeTabID = tabs.first?.id
        }
    }

    var activeTab: TerminalTab? {
        if let activeTabID, let found = tabs.first(where: { $0.id == activeTabID }) {
            return found
        }
        return tabs.first
    }

    var activeScheme: ColorScheme? {
        guard themeID != ColorScheme.systemID else { return nil }
        return schemes.first { $0.id == themeID } ?? schemes.first
    }

    var themeOptions: [String] {
        [ColorScheme.systemName] + schemes.map(\.name)
    }

    var selectedThemeName: String {
        if themeID == ColorScheme.systemID { return ColorScheme.systemName }
        return activeScheme?.name ?? ColorScheme.systemName
    }

    func selectTheme(named name: String) {
        if name == ColorScheme.systemName {
            themeID = ColorScheme.systemID
        } else if let found = schemes.first(where: { $0.name == name }) {
            themeID = found.id
        }
    }

    private func nextSessionID(prefix: String = "tab") -> String {
        let number = tabCounter
        tabCounter += 1
        return "\(prefix)-\(number)"
    }

    @discardableResult
    func openTab(name: String?, workingDirectory: String?, command: [String]?) -> TerminalTab {
        let number = tabCounter
        tabCounter += 1
        let cleanDir = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = (cleanDir?.isEmpty ?? true) ? (defaultDirectory.isEmpty ? "~" : defaultDirectory) : cleanDir
        let tab = TerminalTab(
            id: "tab-\(number)",
            name: name ?? "Shell \(number)",
            title: nil,
            workingDirectory: dir,
            currentDirectory: nil,
            command: command,
            exitCode: nil,
            hasBell: false,
            splitDirection: nil,
            splitPane: nil,
            activePane: .primary
        )
        tabs.append(tab)
        activeTabID = tab.id
        return tab
    }

    func launchPreset(_ preset: TerminalPreset) async throws {
        let dir = preset.workingDirectory ?? activeTab?.focusedDirectory ?? defaultDirectory
        _ = openTab(name: preset.name, workingDirectory: dir, command: preset.command)
        try await showWindow()
    }

    func openFolderTab() async throws {
        guard let folder = try await Stackbar.chooseFolder(prompt: "Open folder in Terminal", startingAt: defaultDirectory) else { return }
        _ = openTab(name: folder.name, workingDirectory: folder.path, command: nil)
        try await showWindow()
    }

    func addFolderPreset() async throws {
        guard let folder = try await Stackbar.chooseFolder(prompt: "Choose project folder for preset", startingAt: defaultDirectory) else { return }
        let id = "folder-" + folder.name.lowercased().replacingOccurrences(of: " ", with: "-") + "-\(presets.count + 1)"
        presets.append(TerminalPreset(id: id, name: folder.name, workingDirectory: folder.path, command: nil, symbol: "folder.fill"))
        Stackbar.hud("Added folder preset \(folder.name)")
    }

    func importSSHConfig() async throws {
        guard let file = try await Stackbar.chooseFile(types: []) else { return }
        guard let text = String(data: file.data, encoding: .utf8) else {
            Stackbar.hud("Could not read \(file.name) as UTF-8", isError: true)
            return
        }
        let hosts = SSHConfigParser.parseHosts(text)
        guard !hosts.isEmpty else {
            Stackbar.hud("No Host entries found in \(file.name)", isError: true)
            return
        }
        var added = 0
        for host in hosts {
            let cmd = ["ssh", host]
            guard !presets.contains(where: { $0.command == cmd }) else { continue }
            presets.append(TerminalPreset(id: "ssh-\(host)", name: "SSH: \(host)", workingDirectory: nil, command: cmd, symbol: "network"))
            added += 1
        }
        if added > 0 {
            Stackbar.hud("Imported \(added) SSH host\(added == 1 ? "" : "s")")
        } else {
            Stackbar.hud("All \(hosts.count) SSH hosts already imported")
        }
    }

    func selectTab(_ id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        activeTabID = id
        tabs[index].hasBell = false
        tabs[index].splitPane?.hasBell = false
    }

    func focusPane(_ slot: PaneSlot, in tabID: String) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if tabs[index].activePane != slot {
            tabs[index].activePane = slot
        }
        if slot == .primary {
            tabs[index].hasBell = false
        } else {
            tabs[index].splitPane?.hasBell = false
        }
    }

    /// Splits the active tab side-by-side or top/bottom, or rotates an existing split.
    func splitActiveTab(_ direction: SplitDirection) {
        ensureTab()
        guard let active = activeTab, let index = tabs.firstIndex(where: { $0.id == active.id }) else { return }
        if tabs[index].splitPane != nil {
            tabs[index].splitDirection = direction
            return
        }
        let cwd = tabs[index].focusedDirectory ?? defaultDirectory
        let pane = TerminalPane(
            id: nextSessionID(prefix: "pane"),
            title: nil,
            workingDirectory: cwd,
            currentDirectory: nil,
            command: nil,
            exitCode: nil,
            hasBell: false
        )
        tabs[index].splitDirection = direction
        tabs[index].splitPane = pane
        tabs[index].activePane = .secondary
    }

    /// Closes the focused split pane (if split), or closes the whole tab.
    func closeFocusedInActiveTab() async {
        guard let active = activeTab, let index = tabs.firstIndex(where: { $0.id == active.id }) else { return }
        if let split = tabs[index].splitPane {
            if tabs[index].focusedSlot == .secondary {
                try? await Stackbar.terminalClose(session: split.id)
                tabs[index].splitPane = nil
                tabs[index].splitDirection = nil
                tabs[index].activePane = .primary
            } else {
                // Promote the surviving secondary pane into the primary slot without restarting its PTY.
                try? await Stackbar.terminalClose(session: tabs[index].id)
                tabs[index] = TerminalTab(
                    id: split.id,
                    name: tabs[index].name,
                    title: split.title,
                    workingDirectory: split.workingDirectory,
                    currentDirectory: split.currentDirectory,
                    command: split.command,
                    exitCode: split.exitCode,
                    hasBell: split.hasBell,
                    splitDirection: nil,
                    splitPane: nil,
                    activePane: .primary
                )
                activeTabID = split.id
            }
            return
        }
        await closeTab(active.id)
        if tabs.isEmpty { ensureTab() }
    }

    func closeTab(_ id: String) async {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs[index]
        try? await Stackbar.terminalClose(session: tab.id)
        if let split = tab.splitPane {
            try? await Stackbar.terminalClose(session: split.id)
        }
        tabs.remove(at: index)
        if activeTabID == id {
            if tabs.indices.contains(index) {
                activeTabID = tabs[index].id
            } else {
                activeTabID = tabs.last?.id
            }
        }
    }

    func restartFocusedInTab(_ tabID: String) async {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if tabs[index].focusedSlot == .secondary, let old = tabs[index].splitPane {
            try? await Stackbar.terminalClose(session: old.id)
            tabs[index].splitPane = TerminalPane(
                id: nextSessionID(prefix: "pane"),
                title: nil,
                workingDirectory: old.currentDirectory ?? old.workingDirectory,
                currentDirectory: nil,
                command: old.command,
                exitCode: nil,
                hasBell: false
            )
            return
        }
        let old = tabs[index]
        try? await Stackbar.terminalClose(session: old.id)
        let freshID = nextSessionID(prefix: "tab")
        tabs[index] = TerminalTab(
            id: freshID,
            name: old.name,
            title: nil,
            workingDirectory: old.currentDirectory ?? old.workingDirectory,
            currentDirectory: nil,
            command: old.command,
            exitCode: nil,
            hasBell: false,
            splitDirection: old.splitDirection,
            splitPane: old.splitPane,
            activePane: old.activePane
        )
        if activeTabID == old.id { activeTabID = freshID }
    }

    func sendToFocused(_ text: String) async {
        guard let tab = activeTab else { return }
        do {
            try await Stackbar.terminalSend(session: tab.focusedSessionID, text: text)
        } catch {
            Stackbar.hud("\(error)", isError: true)
        }
    }

    func toggleWindow() async throws {
        ensureTab()
        try await Stackbar.toggleWindow(keepOnTop: keepOnTop)
    }

    func showWindow() async throws {
        ensureTab()
        try await Stackbar.showWindow(keepOnTop: keepOnTop)
    }

    func updateTitle(_ title: String, for sessionID: String) {
        if let index = tabs.firstIndex(where: { $0.id == sessionID }) {
            tabs[index].title = title
        } else if let index = tabs.firstIndex(where: { $0.splitPane?.id == sessionID }) {
            tabs[index].splitPane?.title = title
        }
    }

    func updateDirectory(_ path: String, for sessionID: String) {
        if let index = tabs.firstIndex(where: { $0.id == sessionID }) {
            tabs[index].currentDirectory = path
        } else if let index = tabs.firstIndex(where: { $0.splitPane?.id == sessionID }) {
            tabs[index].splitPane?.currentDirectory = path
        }
    }

    func markExited(_ code: Int, for sessionID: String) {
        if let index = tabs.firstIndex(where: { $0.id == sessionID }) {
            tabs[index].exitCode = code
        } else if let index = tabs.firstIndex(where: { $0.splitPane?.id == sessionID }) {
            tabs[index].splitPane?.exitCode = code
        }
    }

    func markBell(for sessionID: String) {
        if let index = tabs.firstIndex(where: { $0.id == sessionID }) {
            if activeTabID != sessionID { tabs[index].hasBell = true }
        } else if let index = tabs.firstIndex(where: { $0.splitPane?.id == sessionID }) {
            if activeTabID != tabs[index].id || tabs[index].focusedSlot != .secondary {
                tabs[index].splitPane?.hasBell = true
            }
        }
    }

    func refresh() async throws {
        ensureTab()
    }
}
