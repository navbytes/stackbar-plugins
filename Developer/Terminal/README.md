# Terminal

A drop-down interactive terminal with tabs, bundled color themes and launch presets right inside Stackbar.

## Highlights

- **Global hotkey (`⌃⌥T`) & floating window:** Summon a real interactive pseudo-terminal over any app and hide it again without losing your session.
- **Persistent multi-tab sessions:** Closing the window, hiding Stackbar or switching tabs keeps running shells, `vim`, `tmux`, SSH and coding agents alive in the background.
- **Bundled themes (`Resources/themes.json`):** Switch live between System, Tokyo Night, Catppuccin Mocha, Dracula, Rosé Pine, Gruvbox Dark and Solarized Light without restarting your shell.
- **Launch presets & palette commands:** Jump to any open tab, spawn a shell in a directory, or launch saved presets (`tmux`, `ssh`, project folders) from the menu bar or Command Palette.

## Requirements

- Stackbar `0.91.0` or later.
- **Terminal access** (`.terminal`): lets Stackbar run your interactive shell or preset commands in sessions you see.

## Commands

| Command | Alias | What it does |
| --- | --- | --- |
| Toggle Terminal | `term` (`⌃⌥T`) | Show or hide the floating terminal window |
| New Terminal Tab | — | Open a fresh shell tab (optional directory argument) |
| Switch Terminal or Preset | — | Search open tabs and launch presets |
| Terminal Theme | — | Switch the terminal color scheme |

## What's new in 1.0.0

- First release: floating multi-tab interactive terminal backed by Stackbar's embedded PTY (`ViewNode.terminal`), bundled color themes (`Resources/themes.json`), saved launch presets, font sizing, bell indicators and quick `^C` / Clear controls.
