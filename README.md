<div align="center">
  <img src=".github/icon.png" width="128" alt="Obsidian Swift app icon">
  <h1>💎 Obsidian Swift</h1>
  <p>A native <strong>macOS</strong> app for Obsidian vaults, written in SwiftUI.<br>
  It opens the same folder of Markdown files Obsidian does and writes plain Markdown back, so <strong>both apps can share a vault</strong>.</p>

  [![release](https://img.shields.io/github/v/release/eduardoborges/obsidian-swift)](https://github.com/eduardoborges/obsidian-swift/releases/latest)
  [![platform](https://img.shields.io/badge/platform-macOS%2026%2B-blue)](#requirements)
  [![swift](https://img.shields.io/badge/Swift-SwiftUI-orange)](App/)
  [![license](https://img.shields.io/badge/license-MIT-lightgrey)](LICENSE)

  <br>

  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/editor-dark.png">
    <img src=".github/editor-light.png" width="800" alt="A note with inline and block TeX formulas and a Mermaid flowchart in the editor, with the vault's files in the sidebar">
  </picture>

  <p><sub>An unofficial client. Not made by or affiliated with Obsidian.</sub></p>
</div>

**[Install](#install)** · **[Everything it does](FEATURES.md)** · **[Development](DEVELOPMENT.md)** · **[Changelog](CHANGELOG.md)**

## What it does

- ✍️ **Live preview editor.** Markdown hides as you type and comes back around the caret. Headings, lists, tasks, tables, callouts, TeX and Mermaid render in place, and the file stays plain Markdown.
- 🔗 **Links that survive renames.** Wikilinks, Markdown links and embeds to notes, headings and blocks. Renaming or moving a file rewrites the links to it, as Obsidian does. Backlinks, outgoing links, the outline and page previews are in the inspector.
- 🗃 **Bases.** `.base` files open as tables, cards, lists and kanban boards, with Obsidian's formulas, filters, sorting, groups and summaries. Editing a cell writes the note's frontmatter.
- 🧭 **Canvas.** `.canvas` boards with text, note, file, web and group cards and the connections between them. Pan, zoom and edit them.
- 🔍 **Search and Quick Open.** Obsidian's search syntax (`tag:`, `path:`, `"a phrase"`, `OR`, `-`), and ⌘O to jump to any note.
- 📎 **Attachments in place.** Images, PDFs, video and audio embed in notes and open on their own. A pasted screenshot is saved into the vault and embedded.

And the rest:

- A properties panel for the frontmatter, with Obsidian's property types.
- Daily notes and templates, following the vault's own settings.
- Opens `obsidian://` and `obsidian-swift://` links.
- Changes made in Obsidian, the Finder or iCloud show up a moment later.
- No plugins: community plugins and themes don't run.
- The interface is in English.

<table>
  <tr>
    <td align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset=".github/callouts-dark.png">
        <img src=".github/callouts-light.png" width="260" alt="A note with nested lists, a task and callouts that fold">
      </picture><br><sub>Callouts and folding</sub>
    </td>
    <td align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset=".github/base-dark.png">
        <img src=".github/base-light.png" width="260" alt="A base of books as a table with a star rating formula and summaries under the columns">
      </picture><br><sub>A base as a table</sub>
    </td>
    <td align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset=".github/canvas-dark.png">
        <img src=".github/canvas-light.png" width="260" alt="A canvas with colored groups, text and note cards and connections between them">
      </picture><br><sub>A canvas</sub>
    </td>
  </tr>
</table>

## Requirements

- macOS 26 or later
- An Obsidian vault, or any folder of Markdown files. It can live in iCloud Drive.

## Install

Install it with Homebrew:

```sh
brew install --cask eduardoborges/tap/obsidian-swift
```

Or grab `ObsidianSwift.dmg` from the [latest release](https://github.com/eduardoborges/obsidian-swift/releases/latest). The release is built for Apple silicon only. On an Intel Mac, build it from source as shown below.

## 🛠 Build

You need Xcode 27 and XcodeGen.

```sh
git clone https://github.com/eduardoborges/obsidian-swift
cd obsidian-swift
brew install xcodegen
xcodegen generate
open ObsidianSwift.xcodeproj
```

`scripts/package-dmg.sh` builds `build/ObsidianSwift.dmg`. With `SIGN_IDENTITY` set it signs for distribution with the hardened runtime, and `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` and `NOTARY_KEY_P8` add notarization. Tests, the screenshot script and the editor driver are in [DEVELOPMENT.md](DEVELOPMENT.md).

## Repository layout

```
App/                the macOS app (SwiftUI and AppKit)
Packages/VaultKit/  vault scanning, saving and Markdown parsing, with no UI code
Fixtures/           the sample vault behind the screenshots and tests
scripts/            snapshot.sh and package-dmg.sh
```

## License

[MIT](LICENSE)
