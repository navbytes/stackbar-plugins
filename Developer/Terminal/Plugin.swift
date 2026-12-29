import Foundation
import StackbarKit

/// A drop-down interactive terminal with tabs, themes and presets right inside
/// Stackbar.
///
/// Press ⌃⌥T (or click the menu-bar icon) to summon a floating terminal window
/// powered by a real pseudo-terminal. Tabs stay alive when you hide the window
/// or switch tabs; closing a tab terminates its shell cleanly. Themes are
/// bundled in `Resources/themes.json`.
@main
final class TerminalPlugin: StackbarPlugin {
    static let manifest = Manifest(
        id: "io.navbytes.stackbar.plugins.terminal",
        name: "Terminal",
        version: "1.0.0",
        summary: "Drop-down interactive terminal with tabs, themes and launch presets right inside Stackbar.",
        surfaces: [.menuBar, .panel, .window, .settings],
        triggers: [.launch],
        capabilities: [.terminal],
        hotkey: "ctrl+option+t",
        hotkeyCommand: "toggle",
        minimumStackbar: "0.91.0",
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
        TerminalPreset(id: "home", name: "Home Shell", workingDirectory: "~", command: nil),
        TerminalPreset(id: "tmux", name: "tmux main", workingDirectory: "~", command: ["tmux", "new", "-A", "-s", "main"]),
    ]

    var presetError: String?

    var menuBarClick: MenuBarAction? {
        MenuBarAction("Toggle Terminal") {
            try await self.toggleWindow()
        }
    }

    /// Ensures there is always at least one tab ready when the window opens.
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
            hasBell: false
        )
        tabs.append(tab)
        activeTabID = tab.id
        return tab
    }

    func selectTab(_ id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        activeTabID = id
        if tabs[index].hasBell {
            tabs[index].hasBell = false
        }
    }

    func closeTab(_ id: String) async {
        try? await Stackbar.terminalClose(session: id)
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if activeTabID == id {
            if tabs.indices.contains(index) {
                activeTabID = tabs[index].id
            } else {
                activeTabID = tabs.last?.id
            }
        }
    }

    func restartTab(_ id: String) async {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let old = tabs[index]
        try? await Stackbar.terminalClose(session: old.id)
        let number = tabCounter
        tabCounter += 1
        let fresh = TerminalTab(
            id: "tab-\(number)",
            name: old.name,
            title: nil,
            workingDirectory: old.currentDirectory ?? old.workingDirectory,
            currentDirectory: nil,
            command: old.command,
            exitCode: nil,
            hasBell: false
        )
        tabs[index] = fresh
        if activeTabID == old.id { activeTabID = fresh.id }
    }

    func sendToActive(_ text: String) async {
        guard let tab = activeTab else { return }
        do {
            try await Stackbar.terminalSend(session: tab.id, text: text)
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

    func updateTitle(_ title: String, for id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].title = title
    }

    func updateDirectory(_ path: String, for id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].currentDirectory = path
    }

    func markExited(_ code: Int, for id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].exitCode = code
    }

    func markBell(for id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if activeTabID != id {
            tabs[index].hasBell = true
        }
    }

    func refresh() async throws {
        ensureTab()
    }
}
