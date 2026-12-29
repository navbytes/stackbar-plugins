# Stackbar Plugins — notes for AI sessions

The curated plugin store for Stackbar (navbytes/stackbar). `CONTRIBUTING.md`
is the bar a plugin must clear and `README.md` explains publishing.

- A plugin is either single-file (`<Category>/<Name>/<Name>.swift`) or a
  multi-file folder plugin (`<Category>/<Name>/Plugin.swift`, additional
  `.swift` files/subfolders, and an optional `Resources/` directory), plus a
  `README.md`. No stray files outside `Resources/` and `README.md`, and never
  name a file `main.swift`.
- Folder plugins ship as `.stackbarplugin` format 2 and require
  `minimumStackbar: "0.90.0"` (or `"0.90.0-beta.2"`) or later.
- Any source or `Resources/` change raises the manifest `version`. Published
  versions are immutable.
- The Stackbar pin is `stackbarRevision` in `Package.swift`. Set
  `STACKBAR_PATH` to build against a local stackbar checkout.
- Stackbar's own authoring reference: `stackbarctl docs`.

Run this before you call a change done:

```sh
scripts/check.sh
```
