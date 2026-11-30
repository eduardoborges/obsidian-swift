# Obsidian Swift

A native macOS client for Obsidian vaults, written in SwiftUI. It needs macOS 26 and sticks to the system's own Liquid Glass components.

## What works

- Opens a vault folder and remembers it across launches
- File tree with search by note name
- Source editor with Markdown highlighting (wikilinks, tags, code, frontmatter)
- Reading view (⌘E) with callouts, tables, tasks, embeds and clickable wikilinks
- Notes save themselves a second after you stop typing. If the file changed on disk in the meantime, the app asks which version to keep instead of overwriting it

## Build

```sh
brew install xcodegen
xcodegen generate
open ObsidianSwift.xcodeproj
```

`VaultKit` (vault scanning, saving, Markdown parsing) has no UI code, and its tests run on their own:

```sh
cd Packages/VaultKit && swift test
```

## Screenshots

`scripts/snapshot.sh out.png "Bem-vindo.md" reading dark` opens the app in the background against `Fixtures/SampleVault` and captures its window at 1240x800, the same size the GPUI client uses.
