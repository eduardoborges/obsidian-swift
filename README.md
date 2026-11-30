# Obsidian Swift

A native macOS client for Obsidian vaults, written in SwiftUI. It needs macOS 26 and sticks to the system's own Liquid Glass components.

## What works

- Opens a vault folder and remembers it across launches
- File tree with search by note name
- A visual editor in the style of Notion. Markdown syntax hides while you write and shows again around the caret, and typing `# `, `- `, `[] ` or `**bold**` formats the text right away. The file stays plain Markdown, so Obsidian opens it unchanged.
  - Enter continues a list, a task list or a quote, and Enter on an empty item ends the list
  - Backspace right after a bullet, checkbox, heading mark or quote mark removes it, so the line turns back into plain text
  - Tab and Shift-Tab nest list items, and a click on a checkbox toggles the task
  - Frontmatter shows as a properties header. Click it to edit the YAML.
  - Markdown tables inside a note still show as source
- View › Show Markdown Source (⇧⌘E) switches to a plain source editor with highlighting
- Reading view (⌘E) with callouts, tables, tasks, embeds and clickable wikilinks
- Bases (`.base` files) open as a table: one row per note that passes the filters, formula columns, and the view's summaries in a row under the columns. Click a property cell to edit it in place. Enter saves, Esc cancels, and a checkbox toggles with one click. The new value goes into the note's frontmatter and only that property's lines change, so Obsidian sees the same edit. Formula and file columns are read-only. Clicking under a column picks its summary, which is saved in the `.base` file. Only the lines that change are rewritten, so the file's comments, quoting, key order, blank lines and CRLF line breaks stay as they were. Views sort rows by their `sort` properties and split them into groups by `groupBy`. Each group shows its row count and its own totals, and its chevron folds it.
  - Formula headers have a function icon. Click one to edit the formula in a popover, or click the + after the last column (or pick Base › New Formula…, ⌥⌘N) to add a formula at the end of the view. Base › Edit Formula lists the view's formulas.
  - The editor suggests properties, formulas (by key or by column name), file fields, functions and methods as you type, says why a formula doesn't parse, and shows what it gives for the first five rows. Return saves and Esc cancels. Clicking outside saves a formula that parses and keeps one that doesn't until you come back to it.
  - A new formula gets a key from its name (`Preço médio` becomes `formula.preco_medio`), and the name is kept as the column's display name. The formula, its name and its column are written into the `.base` file line by line.
  - Delete Formula, in a formula header's context menu or under Base › Delete Formula, removes the formula, its column in every view, and the summaries, sorts and groupings that name it. It doesn't ask first, since Undo brings it back. Formulas and filters that use it, directly or through another formula, stay as written, and the line above the table names them. The Base menu also lists the formulas the view doesn't show, like one that only groups or filters rows, and deleting one switches to the view it changes.
  - Edit › Undo (⌘Z) and Redo (⇧⌘Z) cover every change the app makes to a `.base` file: picking a summary, and adding, editing or deleting a formula. Undo writes back the file's earlier bytes exactly, and if the file changed on disk in the meantime it leaves the file alone, says so, shows the file as it is now and drops the base's other undo steps, which can't run either. When the change shows in another view, or off screen in this one, Undo and Redo switch to that view and scroll to it.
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

`swift test -c release --filter PerformanceTests` prints how long the editor's analysis takes on a 5,000-line note and how long a base takes over 2,000 notes.

## Screenshots

`scripts/snapshot.sh out.png "Bem-vindo.md" reading dark` opens the app in the background against `Fixtures/SampleVault` and captures its window at 1240x800, the same size the GPUI client uses.

To check editing without touching the keyboard, `OS_DRIVE` replays edits inside the app before the capture and prints the diff they left in the note's file. The steps are listed in `App/Model/EditorDriver.swift`.

```sh
OS_DRIVE="after=Quick switcher|newline|type=Sync" scripts/snapshot.sh out.png "Projetos/Roteiro do app.md"
```
