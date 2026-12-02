# Development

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

`swift test -c release -Xswiftc -enable-testing --filter PerformanceTests` prints how long the editor's analysis takes on a 5,000-line note, plain and full of image embeds, for the whole note and per keystroke, and how long a base takes over 2,000 notes. With a copy of a real vault at `~/Library/Containers/dev.obsidianswift.app/Data/Notas-copia`, or wherever `OS_PERF_VAULT` points, it also builds the index for that vault and opens each of its bases, first by reading every file and then through the index. It then finds the backlinks of a hundred of its notes, runs a dozen searches and ranks its files for a few quick switcher queries. The test only reads the vault.

## Screenshots

`scripts/snapshot.sh out.png "Bem-vindo.md" reading dark` opens the app in the background against `Fixtures/SampleVault` and captures its window at 1240x800, the same size the GPUI client uses.

To check editing without touching the keyboard, `OS_DRIVE` replays edits inside the app before the capture and prints the diff they left in the note's file. The steps are listed in `App/Model/EditorDriver.swift`.

```sh
OS_DRIVE="after=Quick switcher|newline|type=Sync" scripts/snapshot.sh out.png "Projetos/Roteiro do app.md"
```

`Navegação.md` links to headings, to a block, to a heading that isn't there, to a note that doesn't exist yet and to a missing image. `OS_DRIVE` takes `follow=TEXT` in either view, which clicks the link on `TEXT`, `back` and `forward`, which each print where the window ended up, and `top`, which prints the line at the top of the editor. To check that Back and Forward bring a note back where you left it, `wheel=DY` scrolls the note in any view, `place` prints the line at the top and the selection as the history keeps them, and `scroll` prints the offsets to compare. `mode=editing`, `mode=source` and `mode=reading` switch the view in between, and `back=quick` goes back without waiting, like a second press right after the first.

`Navegação.md` also has an `obsidian://` link to a heading and an `obsidian-swift://daily` link, and `Modelos/` holds two templates, one of them the daily notes' template. `OS_DRIVE` takes `uri=LINK`, which runs a link as a click in a note does, `incoming=LINK`, which runs it as if another app sent it and refuses one that would go on to Obsidian.app, and `route=LINK`, which prints whether an incoming link would go to Obsidian.app without opening it. `daily` and `unique` run the File menu's items, and `templates`, `template=NAME`, `insertdate` and `inserttime` work the Templates commands at the caret that `after=` placed, or that `caretafter=` placed, which also reaches the source editor.

`Navegação.md` is also a good place to try page previews. In the editor, `preview=TEXT` rests the pointer with ⌘ down on the first link whose text holds `TEXT` and prints the note and the heading or block the popover shows. `previewclose` moves the pointer off the text and prints whether the popover closed.

`Imagens e anexos.md` in the sample vault has one embed of each kind, for checking reading view. There, `OS_DRIVE` takes `embed=NAME`, which clicks an embed, `replace=SOURCE>TARGET`, which copies one vault file over another so you can watch an embedded image reload, and `embeds`, which prints what File › Embedded Files lists.

`Transclusão.md` embeds `Plano de estudos.md` whole, by heading, by a heading under another and by each kind of block. It also has a section that embeds itself, a chain through `Camadas.md` that goes deeper than the limit, a heading, a block and a note that don't exist, and three ```` ```query ```` blocks, one of them empty. In either view, `OS_DRIVE` takes `transclusions`, which prints each embedded note on screen with its header, depth and what it shows, and `queries`, which prints each query block's result count and first files. `replace=SOURCE>TARGET` changes an embedded note on disk, so you can watch its embeds update.

`Projetos/Painel de leituras.md` embeds a view of `Leituras.base` and holds a ```` ```base ```` block that reads the note's `autor` through `this`. There, `OS_DRIVE` takes `bembeds`, which prints each embedded base that shows with its view, row count and problems, and `bembed=NAME`, which points `cell=`, `check=`, `value=`, `view=` and the toolbar steps below at the embed of that file or note (`bembed=` points them back at the open base). `insertbase` runs Base › Insert New Base at the caret that `after=` placed and prints the line the embed went on.

Any open base also takes toolbar steps in `OS_DRIVE`, which go through the same code as the popovers: `bview=`, `bsort=`, `bgroup=`, `bfilter=`, `bcol=`, `blimit=`, `bsearch=`, `bcopyresults`, `bcsv`, `bnew`, `bpanel=NAME`, which opens a popover for a screenshot, `bsource=on|off`, which shows the YAML source or the table, `bsource=append:TEXT`, which types into the source (`\n` for a new line), `bcsv=sheet`, which opens the CSV export sheet, prints the window it's attached to and cancels it, `bfile` and `bstate` (see `EditorDriver+BaseToolbar.swift`).

`Projetos/Revisão de PRs.md` has bare URLs, `%%` comments and block ids. There, `link=TEXT` prints the link and color on `TEXT` without clicking it, so checking a web link doesn't open the browser.

On a note with properties, such as `Leituras/Duna.md`, `OS_DRIVE` takes the panel's steps. `props` prints each row's type and field. `prop=KEY/TEXT`, `propadd=KEY`, `propremove=KEY`, `proprename=KEY>NEW` and `proptype=KEY/TYPE` edit through the panel, `propfocus=KEY` gives a row's field the keyboard for the Edit menu's property commands, and `menukey=;` prints the menu items ⌘; reaches. Each of these steps runs as its own event, as a click or a key press does, so Edit › Undo takes them back one at a time. `Rascunho vazio.md` is empty, for `type=---`.

`PDF e mídia.md` embeds a PDF alone, at a page and a height, under a list item, after a label and as a Markdown image, plus a video, an MKV that can't play, an audio file and a CSV. `Anexos/manual.pdf` has five pages of text and an outline. In either view, or with the PDF or video open on its own, `OS_DRIVE` takes `pdf=state`, `pdf=page:3`, `pdf=find:café`, `pdf=layout:even`, `pdf=sidebar:outline` and the other `pdf=` steps, and `media=state`, `media=play` and `media=pause` (see `App/Model/EditorDriver+Media.swift`).

`Diário/2026-11-30.md` is shaped like a daily note, with images under list items, an icon inside a sentence, a PDF, an embed of a missing file and Markdown images, for checking the editor. There, `OS_DRIVE` takes `widgets`, which prints where each embed's widget sits and whether it shows, `pick=NAME` and `pickopen=NAME`, which click and double-click one, `key=return`, `key=left`, `key=escape` and `key=delete` for the one selected, and `wmenu=NAME@X,Y`, which prints the menu a right-click at that point of a widget opens and, with `>TITLE`, chooses an item from it.

In the inspector, `OS_PANE=NAME` and the `OS_DRIVE` step `pane=NAME` show a pane: `backlinks`, `outgoingLinks`, `outline`, `tags` or `properties`. The step also prints the name VoiceOver reads for each segment of the pane picker. `outline` prints the open note's headings. `outlinego=TEXT` picks one, `outlinemove=FROM>TO` drags one and `outlinestep=TEXT>up` moves its section, and each move prints the outline afterwards. `outgoing` prints the Outgoing Links pane, and `outgoinglink=NAME` links the first plain mention of NAME. `tags` and `allprops` print those two panes, and `tagsearch=TAG` and `allpropsearch=NAME` click a row. `OS_PANE_SORT` and `OS_PANE_FLAT` pin the options of Tags and All Properties.

In either editor and in a canvas text card, `type=/` at the start of a line opens the `/` menu, and `suggest`, `suggestpick=N`, `suggesthover=N` and `key=down`, `key=return` or `key=escape` work it as they work the link suggestions.

`palette=open` opens the command palette as View › Command Palette… does, for whatever has the keyboard. It prints that view, how many commands the menu bar has and how many are enabled. `palette=type:TEXT` types into the palette's field. `palette=rows` prints the first 12 rows (`palette=rows:N` prints N) with their shortcuts, marking a dimmed row `(off)` and one run lately `(recent)`. `palette=down`, `palette=up`, `palette=return` and `palette=escape` act as those keys, and `palette=run:N` clicks row N, counted from 0. After a command runs, the step prints what has the keyboard, the view mode, and whether the inspector and Quick Open show. Copy, Cut, Paste, AutoFill, Help, Settings, Delete and the items that open other apps or the obsidian:// handler don't run in a test. Under scripts/snapshot.sh the window never becomes key, so a Format command run from the palette beeps, as it does through `cmdkey=`.

In the editor, `OS_DRIVE` takes `paste=PATH`, which pastes a file the way the Finder's Copy leaves it, `pasteimage=PATH`, which pastes only its picture, as a screenshot does, and `dropin=PATH`, which drags the file onto the caret. A vault path links the file where it is, and an absolute path, such as a file put next to the vault copy in the app's container, copies it in. `dropimage=PATH` drags only the file's picture, `dropwebimage=PATH` drags it with a web address, as a browser drags an image, and `droppromise=PATH` drags another app's promise of the file, as Photos and Mail do. AppKit calls in a promise only during a drag the pointer makes, so that step writes the file into a folder of its own after the editor accepts the drag and adds it from there. `setting=attachmentFolderPath>FOLDER` sends new attachments to FOLDER. Each step prints what went into the note and the line the caret is on. `Ideias soltas.md` has list items and a code block, where a paste stays text.

`returnmenu` prints the menu bar items ⌘↩ reaches and whether each is enabled. Under `scripts/snapshot.sh` no window is key, so the item's action can't reach the editor, and `format=checklist` checks what it does. `hint` prints the hint the visual editor shows on an empty note, or `none`.

The inline title takes `title`, which prints its text, what has the keyboard, its selection and why a typed name can't be used. `titlefocus` gives it the keyboard with the name selected, `titletype=TEXT` types over its selection, `titlekey=return`, `escape`, `tab` or `down` presses that key in it, and `inlinetitle=true` or `false` changes Show inline title. They work in all three views of a note, and `newnote` followed by `title` checks that a new note starts in its title.

In either editor, or in a canvas text card being edited, `OS_DRIVE` takes `block=up`, `block=down` and `block=duplicate`, which run Edit › Move Line Up, Move Line Down and Duplicate Line on whatever has the keyboard and print the caret's line, the selection and the Undo name. `blockkey=up` and `blockkey=down` run the menu bar items ⇧⌘↑ and ⇧⌘↓ reach (`cmdkey=` can't name arrows), and `cmdkey=d` shows which item owns ⌘D. `pastestring=TEXT` runs Edit › Paste with only TEXT on a private pasteboard. `pastelink=URL` puts URL there the way a browser's Copy Link does, as text, URL and HTML, and `pastelinkplain=URL` runs Paste and Match Style on it, so `select=TEXT|pastelink=URL` checks the link a paste over selected text makes. None of these steps touches the clipboard. Each step ends its event, as a key press does, so Edit › Undo takes the steps back one at a time.

In the sidebar, `OS_DRIVE` takes `cmdclick=PATH`, which ⌘-clicks a row, the only click that reaches the list while the window isn't key, and `rowpick=PATH`, which picks a row through the list as a plain click ends up doing (`rowpick=PATH>opt` as a ⌥-click does). After a `cmdclick`, `key=shift+down` adds the next row and `key=escape` lets go of the picked rows. `rows` prints the open file, the picked rows and what the list shows selected. `rowmenu=PATH` prints the context menu a right click on the row builds, and `rowmenu=PATH>TITLE` runs an item. `dragrows=PATH>FOLDER` drops on a folder what dragging the row carries, every picked row when it's one of them. `filemenu` prints the File menu with its shortcuts and the items that are off, and `filemenu=TITLE` runs one, such as `filemenu=Delete`, which takes the picked rows only while the list has the keyboard. `deletepicked`, `movepicked=FOLDER` and `groupselection` run Delete, Move To… and New Folder with Selection on the picked rows, and `confirmdelete` and `links=update` answer their questions. The sample vault always updates links and sends deleted files to the system Trash, so to see the questions, copy it into the app's container with an `app.json` that has `"trashOption": "local"` and no `alwaysUpdateLinks`, and open that copy with `OS_VAULT`.
