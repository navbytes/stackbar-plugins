# Terminal

A drop-down interactive terminal with tabs, split panes, keyboard shortcuts, bundled color themes and coding-agent / SSH / project presets right inside Stackbar.

## Highlights

- **Global hotkey (`⌃⌥T`) & floating window:** Summon a real interactive pseudo-terminal over any app and hide it again without losing your session.
- **Native keyboard shortcuts:** `⌘T` new tab, `⌘W` close pane/tab (hides window on the last tab), `⌘1`–`⌘9` switch tabs, `⌘D` / `⇧⌘D` split side-by-side or top/bottom, `⌘+` / `⌘-` / `⌘0` zoom font, `⌘K` clear screen.
- **Split panes with click-to-focus:** Run two interactive shells side-by-side or stacked in any tab with an active-pane indicator; clicking either pane focuses it and routes `⌘W`, `⌘K`, `^C` and Restart to that pane.
- **Coding agents, folders & SSH config import:** Launch Claude Code, Codex CLI or opencode in one click, open any project folder via the native folder picker, or import hosts directly from `~/.ssh/config` in Settings without extra permissions.
- **Bundled themes (`Resources/themes.json`):** Switch live between System, Tokyo Night, Catppuccin Mocha, Dracula, Rosé Pine, Gruvbox Dark and Solarized Light without restarting your shell.

## Requirements

- Stackbar `0.92.0` or later.
- **Terminal access** (`.terminal`): lets Stackbar run your interactive shell or preset commands in sessions you see.

## Commands

| Command | Alias | What it does |
| --- | --- | --- |
| Toggle Terminal | `term` (`⌃⌥T`) | Show or hide the floating terminal window |
| New Terminal Tab | — | Open a fresh shell tab (optional directory argument) |
| Open Folder in Terminal | — | Pick a project folder and launch a shell there |
| Switch Terminal, Agent or Preset | — | Search open tabs, coding agents, SSH hosts and presets |
| Terminal Theme | — | Switch the terminal color scheme |

## What's new in 1.1.0

- **Keyboard shortcuts:** `⌘T` (new tab), `⌘W` (close pane/tab), `⌘1`–`⌘9` (switch tabs), `⌘D` / `⇧⌘D` (split panes), `⌘+` / `⌘-` / `⌘0` (font zoom), and `⌘K` (clear).
- **Split panes:** Side-by-side and top/bottom split panes inside any tab with click-to-focus tracking.
- **Coding agents, folder picker & SSH config import:** Quick-launch Claude Code, Codex CLI and opencode, open or save project folders via the native folder picker, and import hosts from `~/.ssh/config` in Settings.

## What's new in 1.0.0

- First release: floating multi-tab interactive terminal backed by Stackbar's embedded PTY (`ViewNode.terminal`), bundled color themes (`Resources/themes.json`), saved launch presets, font sizing, bell indicators and quick `^C` / Clear controls.
