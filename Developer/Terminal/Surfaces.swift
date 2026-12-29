import Foundation
import StackbarKit

extension TerminalPlugin {
    @ViewBuilder var menuBar: ViewContent {
        let running = tabs.filter(\.isRunning).count
        let anyBell = tabs.contains(where: \.hasBell)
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
            // Compact native-feeling tab & action bar
            HStack(spacing: 6) {
                ForEach(tabs) { tab in
                    let isSelected = tab.id == activeTab?.id
                    Button(key: "tab-\(tab.id)") {
                        self.selectTab(tab.id)
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(tab.hasBell ? .role(.warning) : (tab.isRunning ? accentPaint : .role(.secondary)))
                                .frame(width: 6, height: 6)
                            Text(tab.displayTitle)
                                .font(size: 11, weight: isSelected ? .semibold : .regular)
                                .foreground(isSelected ? activeFg : chromeFg)
                        }
                        .padding(horizontal: 8, vertical: 4)
                        .background(isSelected ? activeBg : .clear, in: .roundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityLabel("Switch to \(tab.displayTitle)")
                }

                Button(key: "new-tab") {
                    _ = self.openTab(name: nil, workingDirectory: self.defaultDirectory, command: nil)
                } label: {
                    Image(systemName: "plus")
                        .font(size: 11, weight: .semibold)
                        .foreground(chromeFg)
                        .padding(horizontal: 6, vertical: 4)
                }
                .accessibilityLabel("New Tab")

                Spacer()

                if let active = activeTab {
                    if !active.isRunning {
                        Button(key: "restart-tab") {
                            await self.restartTab(active.id)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.clockwise")
                                Text("Restart")
                            }
                            .font(size: 11, weight: .medium)
                            .foreground(accentPaint)
                            .padding(horizontal: 6, vertical: 3)
                        }
                        .accessibilityLabel("Restart \(active.displayTitle)")
                    } else {
                        Button(key: "send-ctrl-c") {
                            await self.sendToActive("\u{03}")
                        } label: {
                            Text("^C")
                                .font(size: 10, weight: .semibold, design: .monospaced)
                                .foreground(chromeFg)
                                .padding(horizontal: 5, vertical: 3)
                        }
                        .accessibilityLabel("Send Ctrl+C")

                        Button(key: "send-clear") {
                            await self.sendToActive("\u{0C}")
                        } label: {
                            Text("Clear")
                                .font(size: 10, weight: .medium)
                                .foreground(chromeFg)
                                .padding(horizontal: 5, vertical: 3)
                        }
                        .accessibilityLabel("Clear Screen")
                    }

                    Button(key: "font-down") {
                        self.fontSize = max(10, self.fontSize - 1)
                    } label: {
                        Text("A-")
                            .font(size: 10, weight: .medium)
                            .foreground(chromeFg)
                            .padding(horizontal: 4, vertical: 3)
                    }
                    .accessibilityLabel("Smaller Font")

                    Button(key: "font-up") {
                        self.fontSize = min(22, self.fontSize + 1)
                    } label: {
                        Text("A+")
                            .font(size: 10, weight: .medium)
                            .foreground(chromeFg)
                            .padding(horizontal: 4, vertical: 3)
                    }
                    .accessibilityLabel("Larger Font")

                    if tabs.count > 1 || !active.isRunning {
                        Button(key: "close-tab", confirm: active.isRunning ? "close \(active.displayTitle)" : .none) {
                            await self.closeTab(active.id)
                            if self.tabs.isEmpty { self.ensureTab() }
                        } label: {
                            Image(systemName: "xmark")
                                .font(size: 10, weight: .semibold)
                                .foreground(chromeFg)
                                .padding(horizontal: 5, vertical: 4)
                        }
                        .accessibilityLabel("Close \(active.displayTitle)")
                    }
                }
            }
            .padding(horizontal: 10, vertical: 6)
            .frame(fillWidth: true)
            .background(chromeBg, in: .rectangle)

            if let active = activeTab {
                Terminal(
                    session: active.id,
                    command: active.command,
                    workingDirectory: active.workingDirectory,
                    fontSize: fontSize,
                    theme: scheme?.terminalTheme,
                    focus: true,
                    onTitle: { title in self.updateTitle(title, for: active.id) },
                    onDirectory: { path in self.updateDirectory(path, for: active.id) },
                    onExit: { code in self.markExited(code, for: active.id) },
                    onBell: { self.markBell(for: active.id) }
                )
            } else {
                ContentUnavailableView(
                    "No Open Terminals",
                    symbol: "terminal",
                    message: "Click + to open a new interactive shell."
                )
            }
        }
    }

    @ViewBuilder var panel: ViewContent {
        VStack(spacing: 10) {
            PanelHeader(
                "Terminal",
                subtitle: tabs.isEmpty ? "Ready" : "\(tabs.filter(\.isRunning).count) running · \(selectedThemeName)",
                symbol: "terminal.fill",
                theme: theme
            ) {
                ActionButton("Open", symbol: "macwindow", theme: theme) {
                    try await self.showWindow()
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

            if !presets.isEmpty {
                Section("Quick Launch") {
                    List {
                        ForEach(presets) { preset in
                            Row(
                                preset.name,
                                subtitle: preset.subtitle,
                                symbol: preset.command == nil ? "folder" : "bolt.horizontal.fill",
                                key: "preset-\(preset.id)"
                            )
                            .action("Open Tab") {
                                _ = self.openTab(name: preset.name, workingDirectory: preset.workingDirectory, command: preset.command)
                                try await self.showWindow()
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
                if !presets.isEmpty {
                    List {
                        ForEach(presets) { preset in
                            Row(preset.name, subtitle: preset.subtitle, symbol: "terminal", key: "settings-preset-\(preset.id)")
                                .action("Launch") {
                                    _ = self.openTab(name: preset.name, workingDirectory: preset.workingDirectory, command: preset.command)
                                    try await self.showWindow()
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
                    self.presets.append(TerminalPreset(id: id, name: name, workingDirectory: dir.isEmpty ? nil : dir, command: cmd))
                    Stackbar.hud("Added preset \(name)")
                }
            }
        }
    }

    private func sessionRow(_ tab: TerminalTab) -> Row {
        var row = Row(
            tab.displayTitle,
            subtitle: tab.detailLine,
            symbol: tab.isRunning ? "terminal.fill" : "terminal",
            key: "session-\(tab.id)"
        )
        if tab.hasBell {
            row = row.badge("Bell", role: .warning)
        } else if tab.id == activeTab?.id {
            row = row.badge("Active", role: .accent)
        } else if !tab.isRunning {
            row = row.badge("Exited", role: .secondary)
        }
        return row
            .action("Focus") {
                self.selectTab(tab.id)
                try await self.showWindow()
            }
            .action("Restart", shortcut: "cmd+r") {
                await self.restartTab(tab.id)
                try await self.showWindow()
            }
            .action("Close", shortcut: "cmd+backspace", role: .critical, confirm: tab.isRunning ? "close \(tab.displayTitle)" : .none) {
                await self.closeTab(tab.id)
            }
    }
}
