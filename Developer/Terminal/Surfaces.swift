import Foundation
import StackbarKit

extension TerminalPlugin {
    @ViewBuilder var menuBar: ViewContent {
        let running = tabs.filter(\.anyRunning).count
        let anyBell = tabs.contains(where: \.anyBell)
        HStack(spacing: 4) {
            Image(systemName: anyBell ? "terminal.fill" : "terminal")
                .foreground(anyBell ? .role(.warning) : .role(.primary))
            if running > 0 {
                Text("\(running)")
            }
        }
    }

    @ViewBuilder var window: ViewContent {
        let scheme = activeScheme
        let chromeBg: Paint = scheme.map { .hex($0.chrome) } ?? .hex("#F2F2F7", dark: "#1C1C1E")
        let chromeFg: Paint = scheme.map { .hex($0.chromeText) } ?? .role(.secondary)
        let activeBg: Paint = scheme.map { .hex($0.background) } ?? .hex("#FFFFFF", dark: "#2C2C2E")
        let activeFg: Paint = scheme.map { .hex($0.foreground) } ?? .role(.primary)
        let accentPaint: Paint = scheme.map { .hex($0.accent) } ?? .role(.accent)

        VStack(spacing: 0) {
            // Compact native-feeling tab, split & shortcut bar
            HStack(spacing: 6) {
                ForEach(Array(tabs.enumerated())) { pair in
                    let index = pair.offset
                    let tab = pair.element
                    let isSelected = tab.id == activeTab?.id
                    let tabShortcut = index < 9 ? "cmd+\(index + 1)" : nil
                    Button(key: "tab-\(tab.id)", shortcut: tabShortcut) {
                        self.selectTab(tab.id)
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(tab.anyBell ? .role(.warning) : (tab.anyRunning ? accentPaint : .role(.secondary)))
                                .frame(width: 6, height: 6)
                            Text(tab.displayTitle)
                                .font(size: 11, weight: isSelected ? .semibold : .regular)
                                .foreground(isSelected ? activeFg : chromeFg)
                            if tab.isSplit {
                                Image(systemName: tab.splitDirection == .vertical ? "rectangle.split.1x2" : "rectangle.split.2x1")
                                    .font(size: 9)
                                    .foreground(chromeFg)
                            }
                        }
                        .padding(horizontal: 8, vertical: 4)
                        .background(isSelected ? activeBg : .clear, in: .roundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityLabel("Switch to \(tab.displayTitle)")
                }

                Button(key: "new-tab", shortcut: "cmd+t") {
                    _ = self.openTab(name: nil, workingDirectory: self.defaultDirectory, command: nil)
                } label: {
                    Image(systemName: "plus")
                        .font(size: 11, weight: .semibold)
                        .foreground(chromeFg)
                        .padding(horizontal: 6, vertical: 4)
                }
                .accessibilityLabel("New Tab (⌘T)")

                Spacer()

                if let active = activeTab {
                    Button(key: "split-horizontal", shortcut: "cmd+d") {
                        self.splitActiveTab(.horizontal)
                    } label: {
                        Image(systemName: "rectangle.split.2x1")
                            .font(size: 11)
                            .foreground(active.splitDirection == .horizontal ? accentPaint : chromeFg)
                            .padding(horizontal: 4, vertical: 3)
                    }
                    .accessibilityLabel("Split Side by Side (⌘D)")

                    Button(key: "split-vertical", shortcut: "cmd+shift+d") {
                        self.splitActiveTab(.vertical)
                    } label: {
                        Image(systemName: "rectangle.split.1x2")
                            .font(size: 11)
                            .foreground(active.splitDirection == .vertical ? accentPaint : chromeFg)
                            .padding(horizontal: 4, vertical: 3)
                    }
                    .accessibilityLabel("Split Top and Bottom (⇧⌘D)")

                    if !active.focusedIsRunning {
                        Button(key: "restart-tab") {
                            await self.restartFocusedInTab(active.id)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.clockwise")
                                Text("Restart")
                            }
                            .font(size: 11, weight: .medium)
                            .foreground(accentPaint)
                            .padding(horizontal: 6, vertical: 3)
                        }
                        .accessibilityLabel("Restart \(active.focusedDisplayTitle)")
                    } else {
                        Button(key: "send-ctrl-c") {
                            await self.sendToFocused("\u{03}")
                        } label: {
                            Text("^C")
                                .font(size: 10, weight: .semibold, design: .monospaced)
                                .foreground(chromeFg)
                                .padding(horizontal: 5, vertical: 3)
                        }
                        .accessibilityLabel("Send Ctrl+C")

                        Button(key: "send-clear", shortcut: "cmd+k") {
                            await self.sendToFocused("\u{0C}")
                        } label: {
                            Text("Clear")
                                .font(size: 10, weight: .medium)
                                .foreground(chromeFg)
                                .padding(horizontal: 5, vertical: 3)
                        }
                        .accessibilityLabel("Clear Screen (⌘K)")
                    }

                    Button(key: "font-down", shortcut: "cmd+-") {
                        self.fontSize = max(10, self.fontSize - 1)
                    } label: {
                        Text("A-")
                            .font(size: 10, weight: .medium)
                            .foreground(chromeFg)
                            .padding(horizontal: 4, vertical: 3)
                    }
                    .accessibilityLabel("Smaller Font (⌘-)")

                    Button(key: "font-reset", shortcut: "cmd+0") {
                        self.fontSize = 13
                    } label: {
                        Text("\(Int(fontSize))")
                            .font(size: 10, weight: .regular, design: .monospaced)
                            .foreground(chromeFg)
                            .padding(horizontal: 3, vertical: 3)
                    }
                    .accessibilityLabel("Reset Font Size (⌘0)")

                    Button(key: "font-up", shortcut: "cmd+=") {
                        self.fontSize = min(22, self.fontSize + 1)
                    } label: {
                        Text("A+")
                            .font(size: 10, weight: .medium)
                            .foreground(chromeFg)
                            .padding(horizontal: 4, vertical: 3)
                    }
                    .accessibilityLabel("Larger Font (⌘+)")

                    // Bind ⌘W to close the focused split pane or tab when more than one
                    // pane/tab is open; omit ⌘W on the last unsplit tab so ⌘W hides the window.
                    if tabs.count > 1 || active.isSplit || !active.isRunning {
                        let closeShortcut: String? = (tabs.count > 1 || active.isSplit) ? "cmd+w" : nil
                        Button(
                            key: "close-tab",
                            shortcut: closeShortcut,
                            confirm: active.focusedIsRunning ? "close \(active.focusedDisplayTitle)" : .none
                        ) {
                            await self.closeFocusedInActiveTab()
                        } label: {
                            Image(systemName: "xmark")
                                .font(size: 10, weight: .semibold)
                                .foreground(chromeFg)
                                .padding(horizontal: 5, vertical: 4)
                        }
                        .accessibilityLabel(active.isSplit ? "Close Pane (⌘W)" : "Close \(active.displayTitle) (⌘W)")
                    }
                }
            }
            .padding(horizontal: 10, vertical: 6)
            .frame(fillWidth: true)
            .background(chromeBg, in: .rectangle)

            if let active = activeTab {
                if let split = active.splitPane {
                    let dividerColor = chromeBg
                    if active.splitDirection == .vertical {
                        VStack(spacing: 1) {
                            paneView(sessionID: active.id, command: active.command, dir: active.workingDirectory, focused: active.focusedSlot == .primary, showFocusBar: true, accent: accentPaint, chrome: dividerColor, theme: scheme?.terminalTheme) {
                                self.focusPane(.primary, in: active.id)
                            }
                            paneView(sessionID: split.id, command: split.command, dir: split.workingDirectory, focused: active.focusedSlot == .secondary, showFocusBar: true, accent: accentPaint, chrome: dividerColor, theme: scheme?.terminalTheme) {
                                self.focusPane(.secondary, in: active.id)
                            }
                        }
                        .background(dividerColor, in: .rectangle)
                    } else {
                        HStack(spacing: 1) {
                            paneView(sessionID: active.id, command: active.command, dir: active.workingDirectory, focused: active.focusedSlot == .primary, showFocusBar: true, accent: accentPaint, chrome: dividerColor, theme: scheme?.terminalTheme) {
                                self.focusPane(.primary, in: active.id)
                            }
                            paneView(sessionID: split.id, command: split.command, dir: split.workingDirectory, focused: active.focusedSlot == .secondary, showFocusBar: true, accent: accentPaint, chrome: dividerColor, theme: scheme?.terminalTheme) {
                                self.focusPane(.secondary, in: active.id)
                            }
                        }
                        .background(dividerColor, in: .rectangle)
                    }
                } else {
                    paneView(sessionID: active.id, command: active.command, dir: active.workingDirectory, focused: true, showFocusBar: false, accent: accentPaint, chrome: chromeBg, theme: scheme?.terminalTheme) {
                        self.focusPane(.primary, in: active.id)
                    }
                }
            } else {
                ContentUnavailableView(
                    "No Open Terminals",
                    symbol: "terminal",
                    message: "Click + or press ⌘T to open a new interactive shell."
                )
            }
        }
    }

    @ViewBuilder
    private func paneView(
        sessionID: String,
        command: [String]?,
        dir: String?,
        focused: Bool,
        showFocusBar: Bool,
        accent: Paint,
        chrome: Paint,
        theme: TerminalTheme?,
        onFocus: @escaping @MainActor () -> Void
    ) -> ViewContent {
        VStack(spacing: 0) {
            if showFocusBar {
                Rectangle()
                    .fill(focused ? accent : chrome)
                    .frame(height: 2)
            }
            Terminal(
                session: sessionID,
                command: command,
                workingDirectory: dir,
                fontSize: fontSize,
                theme: theme,
                focus: focused,
                onTitle: { title in self.updateTitle(title, for: sessionID) },
                onDirectory: { path in self.updateDirectory(path, for: sessionID) },
                onExit: { code in self.markExited(code, for: sessionID) },
                onBell: { self.markBell(for: sessionID) },
                onFocus: { onFocus() }
            )
        }
    }

    @ViewBuilder var panel: ViewContent {
        VStack(spacing: 10) {
            PanelHeader(
                "Terminal",
                subtitle: tabs.isEmpty ? "Ready" : "\(tabs.filter(\.anyRunning).count) running · \(selectedThemeName)",
                symbol: "terminal.fill",
                theme: theme
            ) {
                ActionButton("Open", symbol: "macwindow", theme: theme) {
                    try await self.showWindow()
                }
                IconButton("folder.badge.plus", label: "Open Folder", theme: theme) {
                    try await self.openFolderTab()
                }
                IconButton("plus", label: "New Shell", theme: theme) {
                    _ = self.openTab(name: nil, workingDirectory: self.defaultDirectory, command: nil)
                    try await self.showWindow()
                }
            }

            if !tabs.isEmpty {
                Section("Sessions") {
                    List {
                        ForEach(tabs) { tab in
                            self.sessionRow(tab)
                        }
                    }
                }
            }

            Section("Coding Agents") {
                List {
                    ForEach(TerminalPreset.codingAgents) { agent in
                        Row(agent.name, subtitle: agent.subtitle, symbol: agent.icon, key: "agent-\(agent.id)")
                            .action("Launch") {
                                try await self.launchPreset(agent)
                            }
                    }
                }
            }

            if !presets.isEmpty {
                Section("Quick Launch") {
                    List {
                        ForEach(presets) { preset in
                            Row(
                                preset.name,
                                subtitle: preset.subtitle,
                                symbol: preset.icon,
                                key: "preset-\(preset.id)"
                            )
                            .action("Open Tab") {
                                try await self.launchPreset(preset)
                            }
                        }
                    }
                }
            }

            Picker("Theme", options: themeOptions, selection: selectedThemeName) { chosen in
                self.selectTheme(named: chosen)
            }
        }
    }

    @ViewBuilder var settings: ViewContent {
        VStack(spacing: 12) {
            Section("Appearance") {
                Picker("Theme", options: themeOptions, selection: selectedThemeName) { chosen in
                    self.selectTheme(named: chosen)
                }
                Slider("Font size (\(Int(fontSize)) pt)", value: fontSize, in: 10...22, step: 1) { value in
                    self.fontSize = value
                }
                Toggle("Float terminal window on top", isOn: keepOnTop) { value in
                    self.keepOnTop = value
                }
            }

            Section("Default Shell") {
                TextField("Starting directory (e.g. ~/repos)", text: defaultDirectory, key: "default-dir") { value in
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.defaultDirectory = trimmed.isEmpty ? "~" : trimmed
                    Stackbar.hud("Default directory set to \(self.defaultDirectory)")
                }
            }

            Section("Launch Presets") {
                HStack(spacing: 8) {
                    Button("Add Folder Preset…", symbol: "folder.badge.plus") {
                        try await self.addFolderPreset()
                    }
                    Button("Import ~/.ssh/config…", symbol: "network") {
                        try await self.importSSHConfig()
                    }
                }

                if !presets.isEmpty {
                    List {
                        ForEach(presets) { preset in
                            Row(preset.name, subtitle: preset.subtitle, symbol: preset.icon, key: "settings-preset-\(preset.id)")
                                .action("Launch") {
                                    try await self.launchPreset(preset)
                                }
                                .action("Remove", role: .critical, confirm: "remove preset \(preset.name)") {
                                    self.presets.removeAll { $0.id == preset.id }
                                }
                        }
                    }
                }

                Form(submit: "Add Preset", key: "add-preset") {
                    FormField.text("Name", name: "name", placeholder: "e.g. Dev Server or SSH Prod", error: presetError)
                    FormField.text("Directory", name: "directory", placeholder: "~/repos (optional)")
                    FormField.text("Command", name: "command", placeholder: "tmux attach or ssh prod (optional)")
                } onSubmit: { values in
                    let name = (values.string("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else {
                        self.presetError = "Enter a preset name"
                        return
                    }
                    self.presetError = nil
                    let dir = (values.string("directory") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let cmd = TerminalPreset.parseCommand(values.string("command") ?? "")
                    let id = name.lowercased().replacingOccurrences(of: " ", with: "-") + "-\(self.presets.count + 1)"
                    self.presets.append(TerminalPreset(id: id, name: name, workingDirectory: dir.isEmpty ? nil : dir, command: cmd, symbol: nil))
                    Stackbar.hud("Added preset \(name)")
                }
            }
        }
    }

    private func sessionRow(_ tab: TerminalTab) -> Row {
        var row = Row(
            tab.displayTitle,
            subtitle: tab.detailLine,
            symbol: tab.anyRunning ? "terminal.fill" : "terminal",
            key: "session-\(tab.id)"
        )
        if tab.anyBell {
            row = row.badge("Bell", role: .warning)
        } else if tab.id == activeTab?.id {
            row = row.badge("Active", role: .accent)
        } else if !tab.anyRunning {
            row = row.badge("Exited", role: .secondary)
        }
        return row
            .action("Focus") {
                self.selectTab(tab.id)
                try await self.showWindow()
            }
            .action("Split Side by Side") {
                self.selectTab(tab.id)
                self.splitActiveTab(.horizontal)
                try await self.showWindow()
            }
            .action("Restart", shortcut: "cmd+r") {
                await self.restartFocusedInTab(tab.id)
                try await self.showWindow()
            }
            .action("Close", shortcut: "cmd+backspace", role: .critical, confirm: tab.anyRunning ? "close \(tab.displayTitle)" : .none) {
                await self.closeTab(tab.id)
            }
    }
}
