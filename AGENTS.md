# Stackbar Plugins — notes for AI sessions

The curated plugin store for Stackbar (`navbytes/stackbar`).
[CONTRIBUTING.md](CONTRIBUTING.md) is the bar a plugin must clear and
[README.md](README.md) explains publishing.

- **Plugin layout:**
  - Single-file: `<Category>/<Name>/<Name>.swift` + `README.md`.
  - Multi-file folder plugin: `<Category>/<Name>/Plugin.swift` (`@main` and
    `static let manifest`), additional `.swift` files/subfolders, optional
    `Resources/`, and `README.md`. No stray files outside `Resources/` and
    `README.md`, and never name a file `main.swift`.
  - Folder plugins ship as `.stackbarplugin` format 2 and require
    `minimumStackbar: "0.90.0"` (or `"0.90.0-beta.2"`) or later.
- **Immutability & versioning:** Any source or `Resources/` change raises the
  manifest `version` and adds a `## What's new in <version>` section to
  `README.md`. Published versions are immutable.
- **Stackbar pin:** `stackbarVersion` in [Package.swift](Package.swift). Set
  `STACKBAR_PATH` to build against a local `stackbar` checkout.
- **Tests:** Every plugin's integration tests live in `Tests/PluginTests/` and
  drive the real plugin process through `StackbarHostCore`'s `PluginSupervisor`
  on a `SimulatedSystem`. Prefer Swift Testing (`import Testing`) for new unit
  tests.
- **Authoring reference:** `stackbarctl docs`.

Run this before you call a change done:

```sh
scripts/check.sh
```
