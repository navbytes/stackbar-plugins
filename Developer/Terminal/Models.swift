import Foundation
import StackbarKit

/// One interactive terminal tab backed by a host PTY session keyed by `id`.
struct TerminalTab: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var title: String?
    var workingDirectory: String?
    var currentDirectory: String?
    var command: [String]?
    var exitCode: Int?
    var hasBell: Bool = false

    var isRunning: Bool { exitCode == nil }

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
        if let exitCode {
            parts.append("exited \(exitCode)")
        } else {
            parts.append("running")
        }
        return parts.joined(separator: " · ")
    }

    private static func compactTitle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 26 { return trimmed }
        return String(trimmed.prefix(25)) + "…"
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

    var subtitle: String {
        var parts: [String] = []
        if let command, !command.isEmpty { parts.append(command.joined(separator: " ")) }
        if let workingDirectory, !workingDirectory.isEmpty { parts.append(TerminalTab.shortPath(workingDirectory)) }
        return parts.isEmpty ? "Login shell" : parts.joined(separator: " · ")
    }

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
