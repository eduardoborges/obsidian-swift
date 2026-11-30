# Obsidian Swift

A native macOS client for Obsidian vaults, written in SwiftUI. It needs macOS 26 and sticks to the system's own Liquid Glass components.

## What works

- Opens a vault folder and remembers it across launches
- Notes and folders created, renamed or deleted in Finder, Obsidian or iCloud show up in the sidebar a moment later. The app watches the vault folder with FSEvents, and checks every file's date and size again when it comes back to the front, in case it missed a change.
- When a vault opens, the app indexes every note's links, embeds, tags, headings, block ids, aliases and text in the background. It reads a file again only when the file's date or size changes, so opening a base or coming back to the app doesn't read the whole vault, and an open base updates when one of its notes changes on disk.
- File tree, and a search field above it that works like Obsidian's search pane. Every word has to be in the note's path or its text, `"a phrase"` matches as written, `OR` takes either side, `-` leaves files out and parentheses group. `file:`, `path:`, `content:`, `tag:`, `line:(…)`, `block:(…)`, `section:(…)`, `task:`, `task-todo:`, `task-done:`, `match-case:`, `ignore-case:`, `[property]`, `[property:value]` and `/regular expressions/` work as they do in Obsidian, and `tag:#idea` also finds `#idea/visual`. Files whose name or folder matches come first, then the notes whose text matches, each with the lines it matched on and the matches in bold. A click on a line opens the note there. Edit › Find › Search in Vault (⇧⌘F) shows the sidebar and puts the caret in the field. The search runs through the index, off the main thread, once you stop typing.
- A visual editor in the style of Notion. Markdown syntax hides while you write and shows again around the caret, and typing `# `, `- `, `[] ` or `**bold**` formats the text right away. The file stays plain Markdown, so Obsidian opens it unchanged.
  - Enter continues a list, a task list or a quote, and Enter on an empty item ends the list
  - Backspace right after a bullet, checkbox, heading mark or quote mark removes it, so the line turns back into plain text
  - Tab and Shift-Tab nest list items, and a click on a checkbox toggles the task
  - Frontmatter shows as a properties header. Click it to edit the YAML.
  - Markdown tables inside a note still show as source
  - Typing stays fast in long notes, because a keystroke restyles only the blocks around it
- View › Show Markdown Source (⇧⌘E) switches to a plain source editor with highlighting
- Reading view (⌘E) with callouts, tables, tasks, embeds and clickable wikilinks. A link to a heading shows as `Note › Heading`, and one to a nested heading as `Note › Plan › Week 1`.
- Bases (`.base` files) open as a table: one row per note that passes the filters, formula columns, and the view's summaries in a row under the columns. Click a property cell to edit it in place. Enter saves, Esc cancels, and a checkbox toggles with one click. The new value goes into the note's frontmatter and only that property's lines change, so Obsidian sees the same edit. Formula and file columns are read-only. Clicking under a column picks its summary, which is saved in the `.base` file. Only the lines that change are rewritten, so the file's comments, quoting, key order, blank lines and CRLF line breaks stay as they were. Views sort rows by their `sort` properties and split them into groups by `groupBy`. Each group shows its row count and its own totals, and its chevron folds it.
  - Formula headers have a function icon. Click one to edit the formula in a popover, or click the + after the last column (or pick Base › New Formula…, ⌥⌘N) to add a formula at the end of the view. Base › Edit Formula lists the view's formulas.
  - The editor suggests properties, formulas (by key or by column name), file fields, functions and methods as you type, says why a formula doesn't parse, and shows what it gives for the first five rows. Return saves and Esc cancels. Clicking outside saves a formula that parses and keeps one that doesn't until you come back to it.
  - A new formula gets a key from its name (`Preço médio` becomes `formula.preco_medio`), and the name is kept as the column's display name. The formula, its name and its column are written into the `.base` file line by line.
  - Delete Formula, in a formula header's context menu or under Base › Delete Formula, removes the formula, its column in every view, and the summaries, sorts and groupings that name it. It doesn't ask first, since Undo brings it back. Formulas and filters that use it, directly or through another formula, stay as written, and the line above the table names them. The Base menu also lists the formulas the view doesn't show, like one that only groups or filters rows, and deleting one switches to the view it changes.
  - Edit › Undo (⌘Z) and Redo (⇧⌘Z) cover every change the app makes to a `.base` file: picking a summary, and adding, editing or deleting a formula. Undo writes back the file's earlier bytes exactly, and if the file changed on disk in the meantime it leaves the file alone, says so, shows the file as it is now and drops the base's other undo steps, which can't run either. When the change shows in another view, or off screen in this one, Undo and Redo switch to that view and scroll to it.
  - Formulas read dates in the Mac's time zone, as Obsidian does: a date property is local midnight, and `today()`, `now()`, `format()` and the date fields follow the local clock. `format()` takes Moment.js format strings, with month and weekday names in the Mac's language. `date()` reads ISO 8601 text with or without a time zone, and leaves the cell empty for a missing value or for text that isn't a date. Text shaped like a date, such as `'2026-11-01'` or `2026-11-01T14:30`, reads as a date in any property. Adding a duration moves a date the way Obsidian does, so 31 January plus `"1M"` is 3 March. Subtracting one date from another gives a duration with `years`, `months`, `weeks`, `days`, `hours`, `minutes`, `seconds` and `milliseconds`, so `(date(due) - today()).days` counts the days left and `(today() - birthday).years.floor()` is an age. A duration prints in Moment's English words, like "3 years" or "a day", and `relative()` reads like "in 24 days". Text compared with a date or a duration reads as one, so `due < "2026-12-01"` and `(now() - file.mtime) < "30d"` work. `timestamp` gives a date's milliseconds. Arithmetic with a missing value leaves the cell empty. `number()` reads text as JavaScript's `Number()` does, so blank text is 0, and a formula that can't give a number shows an error instead of NaN. `random()` keeps one number per note until you switch views, and a formula's preview shows the same numbers the table will. A property typed as a date, number or checkbox in `.obsidian/types.json` reads its quoted values as that type.
- Backlinks in an inspector on the right, like Obsidian's backlinks pane. View › Show Backlinks (⌥⌘I) or the link button in the toolbar opens it. It lists the notes whose links resolve to the selected file, including links to its headings and blocks and links in properties. A link resolves from the note that holds it, in Obsidian's order: `[[#Heading]]` is that note, `./` and `../` start from its folder, and a vault path wins over a bare name. When several files have the link's name, the ones under the linking note's folder come first, then the shortest path. Below that come the notes that write the note's name or one of its aliases as plain text, and then the open note's own links, with the ones that match no file dimmed. Each mention shows its line, and a click opens its note with the mention selected. The arrow keys move through the list, and Return or the File menu opens the selected row. The lists update as notes change. An unlinked mention's Link button turns that text into `[[Note]]`, or `[[Note|text]]` when it's written another way, and saves the note unless it changed on disk in the meantime. When another file has the same name, the link gives the note's whole path, as in `[[Áreas/Saúde/Treino|Treino]]`. Edit › Link Mention (⌥⌘L) does the same for the selected mention.
- File › Quick Open… (⌘O) finds a file from a few letters of its name, its folders or an alias, like Obsidian's quick switcher and Xcode's Open Quickly. The letters can skip ahead (`rda` finds `Roteiro do app`), and case and accents don't count. Matches at the start of words, letters in a row and shorter names rank first. Up and Down move through the list, Home and End jump to its ends, Return opens the file, and Esc or a click outside closes the panel. With nothing typed, it lists the files opened last in that vault, the open one first, so Down and Return go back to the one before. When no file has the name typed, the last row creates the note where Obsidian's settings put new notes, or in the folders the name gives, as in `Projetos/Nova ideia`. Shift-Return creates that note even when other files match, as in Obsidian. The file it opens takes the keyboard: typing goes on in a note's editor, and a note in reading view, a base or an image scrolls with the keys.
- Reading view, bases and images scroll with the arrow keys, Page Up and Page Down, Space (Shift-Space goes back), Home and End once they have the keyboard, after a click or after Quick Open opens them.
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

`swift test -c release -Xswiftc -enable-testing --filter PerformanceTests` prints how long the editor's analysis takes on a 5,000-line note, for the whole note and per keystroke, and how long a base takes over 2,000 notes. With a copy of a real vault at `~/Library/Containers/dev.obsidianswift.app/Data/Notas-copia`, or wherever `OS_PERF_VAULT` points, it also builds the index for that vault and opens each of its bases, first by reading every file and then through the index. It then finds the backlinks of a hundred of its notes, runs a dozen searches and ranks its files for a few quick switcher queries. The test only reads the vault.

## Screenshots

`scripts/snapshot.sh out.png "Bem-vindo.md" reading dark` opens the app in the background against `Fixtures/SampleVault` and captures its window at 1240x800, the same size the GPUI client uses.

To check editing without touching the keyboard, `OS_DRIVE` replays edits inside the app before the capture and prints the diff they left in the note's file. The steps are listed in `App/Model/EditorDriver.swift`.

```sh
OS_DRIVE="after=Quick switcher|newline|type=Sync" scripts/snapshot.sh out.png "Projetos/Roteiro do app.md"
```
