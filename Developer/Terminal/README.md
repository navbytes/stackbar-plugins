# Terminal

A drop-down interactive terminal with tabs, split panes, keyboard shortcuts, bundled color themes and coding-agent, SSH and project presets right inside Stackbar. Press `⌃⌥T` or click the menu-bar icon to summon a floating terminal over any app and hide it again without losing your live shell sessions.

- **Needs:** terminal access (`.terminal`), which lets Stackbar run your interactive shell or preset commands in sessions you see.
- **Surfaces:** menu bar, panel, window, settings. Hotkey `⌃⌥T`.
- **Shortcuts:** `⌘T` new tab, `⌘W` close pane or tab (hides the window on the last tab), `⌘1`–`⌘9` switch tabs, `⌘D` / `⇧⌘D` split side-by-side or top/bottom, `⌘+` / `⌘-` / `⌘0` zoom font, `⌘K` clear screen.
- **Settings:** bundled color themes (`System`, `Tokyo Night`, `Catppuccin Mocha`, `Dracula`, `Rosé Pine`, `Gruvbox Dark`, `Solarized Light`), font size, default working directory, keep window on top, saved launch presets, and one-click SSH host import from `~/.ssh/config`.
- **Commands:** Toggle Terminal (`term`, `⌃⌥T`), New Terminal Tab, Open Folder in Terminal, Switch Terminal, Agent or Preset, Terminal Theme.
- **Requires:** Stackbar 0.92.0 or later.

## Highlights

### Floating multi-tab terminal with split panes
Run side-by-side or stacked shells in any tab with click-to-focus tracking and native shortcuts (`⌘T`, `⌘W`, `⌘D`, `⌘1`–`⌘9`, `⌘K`), backed by a real pseudo-terminal that stays alive when hidden.
<!-- preview: hero -->

### Sessions, coding agents and SSH presets from the menu bar
Switch active tabs, launch Claude Code, Codex CLI or opencode in one click, open any project folder via the native folder picker, or import hosts directly from `~/.ssh/config` in Settings.
<!-- preview: panel -->

### Bundled color themes
Switch live between System, Tokyo Night, Catppuccin Mocha, Dracula, Rosé Pine, Gruvbox Dark and Solarized Light without restarting your shell.

## What's new in 1.1.0

- **Keyboard shortcuts:** `⌘T` (new tab), `⌘W` (close pane/tab), `⌘1`–`⌘9` (switch tabs), `⌘D` / `⇧⌘D` (split panes), `⌘+` / `⌘-` / `⌘0` (font zoom), and `⌘K` (clear).
- **Split panes:** Side-by-side and top/bottom split panes inside any tab with click-to-focus tracking.
- **Coding agents, folder picker & SSH config import:** Quick-launch Claude Code, Codex CLI and opencode, open or save project folders via the native folder picker, and import hosts from `~/.ssh/config` in Settings.

## What's new in 1.0.0

- First release: floating multi-tab interactive terminal backed by Stackbar's embedded PTY (`ViewNode.terminal`), bundled color themes (`Resources/themes.json`), saved launch presets, font sizing, bell indicators and quick `^C` / Clear controls.
