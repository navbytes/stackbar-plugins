import Foundation
import StackbarKit

enum SplitDirection: String, Codable, Equatable {
    case horizontal
    case vertical
}

enum PaneSlot: String, Codable, Equatable {
    case primary
    case secondary
}

/// A secondary split pane hosted inside a `TerminalTab`.
struct TerminalPane: Codable, Equatable, Identifiable {
    var id: String
    var title: String?
    var workingDirectory: String?
    var currentDirectory: String?
    var command: [String]?
    var exitCode: Int?
    var hasBell: Bool = false

    var isRunning: Bool { exitCode == nil }

    var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return TerminalTab.compactTitle(title)
        }
        if let dir = currentDirectory ?? workingDirectory, !dir.isEmpty {
            return TerminalTab.shortPath(dir)
        }
        return "Split"
    }
}

/// One interactive terminal tab backed by a host PTY session keyed by `id`,
/// with an optional split pane (`splitPane`) running side-by-side or stacked.
struct TerminalTab: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var title: String?
    var workingDirectory: String?
    var currentDirectory: String?
    var command: [String]?
    var exitCode: Int?
    var hasBell: Bool = false
    var splitDirection: SplitDirection?
    var splitPane: TerminalPane?
    var activePane: PaneSlot?

    var focusedSlot: PaneSlot {
        guard splitPane != nil else { return .primary }
        return activePane ?? .primary
    }

    var focusedSessionID: String {
        if focusedSlot == .secondary, let splitPane { return splitPane.id }
        return id
    }

    var focusedIsRunning: Bool {
        if focusedSlot == .secondary, let splitPane { return splitPane.isRunning }
        return isRunning
    }

    var focusedDisplayTitle: String {
        if focusedSlot == .secondary, let splitPane { return splitPane.displayTitle }
        return displayTitle
    }

    var focusedDirectory: String? {
        if focusedSlot == .secondary, let splitPane { return splitPane.currentDirectory ?? splitPane.workingDirectory }
        return currentDirectory ?? workingDirectory
    }

    var isRunning: Bool { exitCode == nil }
    var anyRunning: Bool { isRunning || (splitPane?.isRunning == true) }
    var anyBell: Bool { hasBell || (splitPane?.hasBell == true) }
    var isSplit: Bool { splitPane != nil }

    /// Short title shown in the tab bar and panel list.
    var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Self.compactTitle(title)
        }
        if let dir = currentDirectory ?? workingDirectory, !dir.isEmpty {
            return Self.shortPath(dir)
        }
        return name
    }

    /// Subtitle for the panel and command palette rows.
    var detailLine: String {
        var parts: [String] = []
        if let command, !command.isEmpty {
            parts.append(command.joined(separator: " "))
        }
        if let dir = currentDirectory ?? workingDirectory, !dir.isEmpty {
            parts.append(Self.shortPath(dir))
        }
        if isSplit {
            parts.append("2 panes")
        }
        if let exitCode {
            parts.append("exited \(exitCode)")
        } else {
            parts.append("running")
        }
        return parts.joined(separator: " · ")
    }

    static func compactTitle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 24 { return trimmed }
        return String(trimmed.prefix(23)) + "…"
    }

    static func shortPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "~" || trimmed == "/" { return trimmed }
        let components = trimmed.split(separator: "/")
        if components.count >= 2 && trimmed.hasPrefix("/Users/") {
            let rest = components.dropFirst(2)
            return rest.isEmpty ? "~" : "~/" + rest.joined(separator: "/")
        }
        return trimmed
    }
}

/// A saved launch profile for quickly opening a project folder, SSH host,
/// tmux session or coding agent in a new tab.
struct TerminalPreset: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var workingDirectory: String?
    var command: [String]?
    var symbol: String?

    var icon: String {
        if let symbol, !symbol.isEmpty { return symbol }
        if command?.first == "ssh" { return "network" }
        return command == nil ? "folder" : "bolt.horizontal.fill"
    }

    var subtitle: String {
        var parts: [String] = []
        if let command, !command.isEmpty { parts.append(command.joined(separator: " ")) }
        if let workingDirectory, !workingDirectory.isEmpty { parts.append(TerminalTab.shortPath(workingDirectory)) }
        return parts.isEmpty ? "Login shell" : parts.joined(separator: " · ")
    }

    /// Built-in coding agent launchers available from the panel and palette.
    static let codingAgents: [TerminalPreset] = [
        TerminalPreset(id: "agent-claude", name: "Claude Code", workingDirectory: nil, command: ["claude"], symbol: "sparkles"),
        TerminalPreset(id: "agent-codex", name: "Codex CLI", workingDirectory: nil, command: ["codex"], symbol: "cpu"),
        TerminalPreset(id: "agent-opencode", name: "opencode", workingDirectory: nil, command: ["opencode"], symbol: "chevron.left.forwardslash.chevron.right"),
    ]

    /// Parses a space-separated command line with simple single/double quotes.
    static func parseCommand(_ text: String) -> [String]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var args: [String] = []
        var current = ""
        var quote: Character?
        for char in trimmed {
            if let active = quote {
                if char == active { quote = nil } else { current.append(char) }
            } else if char == "\"" || char == "'" {
                quote = char
            } else if char.isWhitespace {
                if !current.isEmpty {
                    args.append(current)
                    current = ""
                }
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty { args.append(current) }
        return args.isEmpty ? nil : args
    }
}

/// Extracts concrete `Host` aliases from an OpenSSH config file, skipping
/// wildcard patterns (`*`, `?`) and negated patterns (`!`).
enum SSHConfigParser {
    static func parseHosts(_ text: String) -> [String] {
        var seen = Set<String>()
        var hosts: [String] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first
                .map(String.init)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !line.isEmpty else { continue }
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 2, parts[0].lowercased() == "host" else { continue }
            for alias in parts.dropFirst() {
                guard !alias.contains("*"), !alias.contains("?"), !alias.hasPrefix("!") else { continue }
                if seen.insert(alias).inserted {
                    hosts.append(alias)
                }
            }
        }
        return hosts
    }
}

/// A color theme loaded from `Resources/themes.json` (or `"system"`).
struct ColorScheme: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var chrome: String
    var chromeText: String
    var accent: String
    var background: String
    var foreground: String
    var cursor: String
    var selection: String
    var palette: [String]

    var terminalTheme: TerminalTheme {
        TerminalTheme(
            background: background,
            foreground: foreground,
            cursor: cursor,
            selection: selection,
            palette: palette
        )
    }

    static let systemID = "system"
    static let systemName = "System"

    static let fallback = ColorScheme(
        id: "tokyo-night",
        name: "Tokyo Night",
        chrome: "#16161E",
        chromeText: "#A9B1D6",
        accent: "#7AA2F7",
        background: "#1A1B26",
        foreground: "#C0CAF5",
        cursor: "#7AA2F7",
        selection: "#33467C",
        palette: [
            "#15161E", "#F7768E", "#9ECE6A", "#E0AF68",
            "#7AA2F7", "#BB9AF7", "#7DCFFF", "#A9B1D6",
            "#414868", "#F7768E", "#9ECE6A", "#E0AF68",
            "#7AA2F7", "#BB9AF7", "#7DCFFF", "#C0CAF5",
        ]
    )

    static func loadBundled() -> [ColorScheme] {
        (try? Stackbar.resourceJSON([ColorScheme].self, from: "themes.json")) ?? [fallback]
    }
}
