# Changelog

## [0.3.0](https://github.com/eduardoborges/obsidian-swift/compare/v0.2.0...v0.3.0) (2026-12-02)


### Features

* add a command palette on ⌘P that runs any menu bar command ([558e33c](https://github.com/eduardoborges/obsidian-swift/commit/558e33c55a503c623e919a20ee99b0898e80a13e))
* add the rules of the editor's slash menu to VaultKit ([d4baf1b](https://github.com/eduardoborges/obsidian-swift/commit/d4baf1b82c93111713e132d9ac859d5f7a423553))
* **bases:** add a New row that makes a note without leaving the table ([238fc5d](https://github.com/eduardoborges/obsidian-swift/commit/238fc5db9511dde7b4cbf6476f84465a6d745439))
* **bases:** delete notes from a base table's rows ([9a7a897](https://github.com/eduardoborges/obsidian-swift/commit/9a7a897c262ad32a4fe4161c40a1927e6bec79e5))
* **editor:** duplicate a folded block folded ([10f4bfd](https://github.com/eduardoborges/obsidian-swift/commit/10f4bfdbcc861c68b7c2bddd9405047e74bbf547))
* **editor:** move and duplicate lines with ⇧⌘↑, ⇧⌘↓ and ⌘D ([b82cbf9](https://github.com/eduardoborges/obsidian-swift/commit/b82cbf9d6d14b620c55fe1f72a50a6e762a30fcd))
* **editor:** paste a web address over selected text as a link ([0945bd2](https://github.com/eduardoborges/obsidian-swift/commit/0945bd297ceda482874baa9590b9b7704ff0056e))
* **files:** rename the open note in its inline title with F2 ([76e7fcd](https://github.com/eduardoborges/obsidian-swift/commit/76e7fcdc4310cb1f0b475678ab1268a545321ad3))
* hint at the / menu on an empty note, as Notion does ([f1dfa1f](https://github.com/eduardoborges/obsidian-swift/commit/f1dfa1f1aca6bd2fb3919c70b3ed55d4a838617d))
* open a Notion-style slash menu in the note editors ([734fdbb](https://github.com/eduardoborges/obsidian-swift/commit/734fdbbc4c81075bf0501afac1367dd3cb979576))
* rank menu bar commands for a command palette in VaultKit ([2bb5299](https://github.com/eduardoborges/obsidian-swift/commit/2bb5299c36bf44289ffed3b78c721c025add0929))
* show the note's name as an editable inline title, as in Obsidian ([1bb4aa7](https://github.com/eduardoborges/obsidian-swift/commit/1bb4aa734533f8684de78cd63bbf835dc2b97035))
* start a new note in its inline title ([954ceaa](https://github.com/eduardoborges/obsidian-swift/commit/954ceaa6b83c98ed89095e80f091b03b8b1f3e70))
* toggle a task's checkbox with ⌘↩, as in Notion ([a75febf](https://github.com/eduardoborges/obsidian-swift/commit/a75febf41c38352d48b35131013f4b6df6c6801a))
* turn a block into plain text with Backspace at the start of its text, as in Notion ([1e90123](https://github.com/eduardoborges/obsidian-swift/commit/1e90123f3fb1780e4d681e392dc8846d44a7dcbc))
* **vaultkit:** create a note under a given name ([a1c93af](https://github.com/eduardoborges/obsidian-swift/commit/a1c93af5ecaa4138c13d67873fc952d0e02377b3))
* **vaultkit:** keep the rows a table made in it through its filters ([da4956f](https://github.com/eduardoborges/obsidian-swift/commit/da4956f87025db7d177e0a0c2206cfe7311070d7))
* **vaultkit:** link selected text to a pasted web address ([750711d](https://github.com/eduardoborges/obsidian-swift/commit/750711d7632c09e08b21f637b676ba5453646c93))
* **vaultkit:** move and duplicate lines as blocks ([bc78586](https://github.com/eduardoborges/obsidian-swift/commit/bc785862d3041f6f36daaa1e43de29fba2ed4edd))


### Bug Fixes

* **editor:** carry the folds through line moves in the source editor ([0af0a6a](https://github.com/eduardoborges/obsidian-swift/commit/0af0a6ad872fe87f63c02cfa558399f3c2b1e92b))
* **editor:** check a line move can go through before its Undo group ([48c2db4](https://github.com/eduardoborges/obsidian-swift/commit/48c2db444bd33700f5c4069e5e0ed8338e417996))
* **editor:** drop a closed editor's Undo steps ([178c90c](https://github.com/eduardoborges/obsidian-swift/commit/178c90caf0c44d2a59b55ac2bbaa6b8c38621697))
* **editor:** fold again on Undo and Redo of a line move ([8c62113](https://github.com/eduardoborges/obsidian-swift/commit/8c62113f1fcc65695f35fbbb15fa77062203bffa))
* **editor:** ignore line commands while another window is key ([e167b7c](https://github.com/eduardoborges/obsidian-swift/commit/e167b7c28d2b9de5e860821c14b1d4efca4335d7))
* **editor:** keep pasted HTML out of links and code in both editors ([c2ec931](https://github.com/eduardoborges/obsidian-swift/commit/c2ec931a25557b532ddd0661ba3b9058e00dfb79))
* **editor:** keep the slash menu closed after a deletion, a paste, Undo or Redo ([1ad6e8a](https://github.com/eduardoborges/obsidian-swift/commit/1ad6e8ab9dc14cc7bdce24e3a93ee3334e6895e1))
* **editor:** move lines one at a time in the source editor ([36e9b22](https://github.com/eduardoborges/obsidian-swift/commit/36e9b22939903df13449c4f6ce608230f533987f))
* **editor:** open the slash menu for a `/` typed under a table ([8ccab70](https://github.com/eduardoborges/obsidian-swift/commit/8ccab70311034885d46c214ea24115ed590fb407))
* **editor:** scroll the inline title into view when F2 selects its name mid-edit ([281e30b](https://github.com/eduardoborges/obsidian-swift/commit/281e30b3eb6c98ebeabdd034bc5fda59371ab48a))
* **editor:** select the inline title's name without ending its edit ([ca3e906](https://github.com/eduardoborges/obsidian-swift/commit/ca3e906b5afcb53709adc280b470b1a02417902b))
* keep the slash menu shut inside a formula, where a slash divides ([18f6142](https://github.com/eduardoborges/obsidian-swift/commit/18f6142ccb16f60f81503135a5b184fdf99bcc55))
* make Toggle Checklist on several lines work as in Obsidian ([875eab6](https://github.com/eduardoborges/obsidian-swift/commit/875eab6a19ddb30cb90a2dc8062f0357da736a26))
* make Undo and Redo stick in source mode, where TextKit 2 skips textDidChange ([1a5a9d9](https://github.com/eduardoborges/obsidian-swift/commit/1a5a9d930fcfc35dbb0dbde6dd55c920f9cdcda5))
* place bold, links and code right on a lazy line under a list or quote ([274fd37](https://github.com/eduardoborges/obsidian-swift/commit/274fd37c4381f1579d80c4f1802550a06c8e4f68))
* **vaultkit:** count a caret at either end of indented code as inside it ([aecd439](https://github.com/eduardoborges/obsidian-swift/commit/aecd4398d0b29e66bf354a1f82353b60daa03523))
* **vaultkit:** count images in a table as embeds for pastes ([69c1b03](https://github.com/eduardoborges/obsidian-swift/commit/69c1b03c6bcce00e17b6b03276fde8655383cde6))
* **vaultkit:** count wikilinks and web addresses in the properties for pastes ([6c086b2](https://github.com/eduardoborges/obsidian-swift/commit/6c086b2b93fa3e503826ba188860a0d0f3f4408b))
* **vaultkit:** keep a moving child out of a folded list item ([e7e7b8f](https://github.com/eduardoborges/obsidian-swift/commit/e7e7b8f8603d914455eb075219c1bd075b71e226))
* **vaultkit:** keep every fold over its lines through a line move ([d787239](https://github.com/eduardoborges/obsidian-swift/commit/d7872393c8f4f1c4eca32d26f847bf5e4b8d2432))
* **vaultkit:** keep folds that hide less than their section through a line move ([627085e](https://github.com/eduardoborges/obsidian-swift/commit/627085e8929643b2e4dbfc08d8bd95c9063f2b1b))
* **vaultkit:** keep moved lines out of a folded list item in reading view ([4cdaef5](https://github.com/eduardoborges/obsidian-swift/commit/4cdaef50c7b3acca3cd2358bc2b2c0eae906facd))
* **vaultkit:** open the slash menu only for a slash just typed ([659cbc6](https://github.com/eduardoborges/obsidian-swift/commit/659cbc680dc0c6b8e7f917c1b65b16cbec4fe40a))
* **vaultkit:** paste HTML as plain text inside links, embeds and code ([c08f76c](https://github.com/eduardoborges/obsidian-swift/commit/c08f76c339956d3ca5ca8ebf28ab73afdaed4d62))
* **vaultkit:** report where a move's folds were before it ([4d9e9c5](https://github.com/eduardoborges/obsidian-swift/commit/4d9e9c5734eff5ee1a988a04c04c5495400c92a4))
* **vaultkit:** stop a line move early when no place keeps the folds ([cb51489](https://github.com/eduardoborges/obsidian-swift/commit/cb51489725c69ed134ffafc2f301a6b7a7a2893a))


### Performance Improvements

* **editor:** give a paste the editor's own analysis of the note ([4b38ec7](https://github.com/eduardoborges/obsidian-swift/commit/4b38ec74148c7319f15be1dac42c2e90303fa7ab))
* **vaultkit:** check a paste against the editor's analysis instead of parsing the note ([00b0ecb](https://github.com/eduardoborges/obsidian-swift/commit/00b0ecb7e706c67c25ff19484f14c157b7c5ef30))

## [0.2.0](https://github.com/eduardoborges/obsidian-swift/compare/v0.1.0...v0.2.0) (2026-12-02)


### Features

* accept dropped pictures and files promised by other apps in the editor ([d3083f6](https://github.com/eduardoborges/obsidian-swift/commit/d3083f6b71a845c0f064753a2fb9dff97e2ef034))
* add an HTML to Markdown converter that matches Obsidian's paste ([c93cc67](https://github.com/eduardoborges/obsidian-swift/commit/c93cc67de8844bda86e2a8f8bc7605b82ab92b11))
* add Convert pasted HTML to Markdown to the Editor settings ([8353668](https://github.com/eduardoborges/obsidian-swift/commit/83536688988e79334ced5fef3d7b3039b919d576))
* add Edit › Paste and Match Style ([e2b015f](https://github.com/eduardoborges/obsidian-swift/commit/e2b015fc191b8ef8fb3c5149d62d2eb22fcdbef8))
* add find to reading view ([f987359](https://github.com/eduardoborges/obsidian-swift/commit/f9873594e5fb18e4d90ff56717fa7b52c6976b31))
* add Settings › Appearance › Font size, kept for each vault on this Mac ([7af5723](https://github.com/eduardoborges/obsidian-swift/commit/7af57238b41862efe7cad431b61d173312ee102f))
* apply Default file to open when a vault opens ([1eb0537](https://github.com/eduardoborges/obsidian-swift/commit/1eb0537a23bd544dfe0ac5f0598bdd95cd800d07))
* Back and Forward bring a note back to the line and caret you left it at ([d873a82](https://github.com/eduardoborges/obsidian-swift/commit/d873a823c6fbe1ad879a5efbeea558e9afff1be8))
* change a note's font size with View › Zoom In, Zoom Out and Reset Zoom ([f542b96](https://github.com/eduardoborges/obsidian-swift/commit/f542b966f7cbd8345ad3d60351961b054f965e11))
* cut, copy and paste canvas cards as Obsidian does ([b05f7b6](https://github.com/eduardoborges/obsidian-swift/commit/b05f7b6dfeafc5c5ee90e82bb4af2c7d31acb0e8))
* drag text in the note editors and drop text from other apps ([1157d85](https://github.com/eduardoborges/obsidian-swift/commit/1157d85adacc2c45aca0b36f34c3f7209335ae1e))
* edit canvas text cards with the note editor ([92a4cbf](https://github.com/eduardoborges/obsidian-swift/commit/92a4cbff28c7ab97fa5386b9228fbbe6e52073d0))
* enable Edit › Find in a base's source ([a170860](https://github.com/eduardoborges/obsidian-swift/commit/a1708608d0a69231b32decf00f32c71d37d90350))
* find text in embedded notes from reading view's find bar ([25b4083](https://github.com/eduardoborges/obsidian-swift/commit/25b40832ba667dc103bebf8e620fce2852a4f3bb))
* find text in property values from reading view's find bar, as Obsidian does ([c663132](https://github.com/eduardoborges/obsidian-swift/commit/c66313288ff6dc4542f0cf02edb6bf05decde979))
* find the text of canvas text cards in search ([e584837](https://github.com/eduardoborges/obsidian-swift/commit/e584837533dec880f53767041438cc52366ec177))
* follow a link clicked in a table cell in the editor, as Obsidian does, while a click elsewhere in the cell still edits it ([e25585e](https://github.com/eduardoborges/obsidian-swift/commit/e25585e547508441a2178cbe3ad5a88c08131e43))
* give an embedded base the toolbar and let it change its .base file ([fb3c642](https://github.com/eduardoborges/obsidian-swift/commit/fb3c64255aa4bf7e19dbbac71c8e9307d5c4b466))
* let the Format menu reach a canvas text card being edited ([7b033ea](https://github.com/eduardoborges/obsidian-swift/commit/7b033eadd068b5a8d25a481315f42448569232eb))
* list canvases that link to a file in backlinks ([45bb6b0](https://github.com/eduardoborges/obsidian-swift/commit/45bb6b0ca86d66aeabf6911a3ab4ad5ea490c629))
* make Backspace delete one character after a list, heading or quote marker, as in Obsidian ([b7c2773](https://github.com/eduardoborges/obsidian-swift/commit/b7c27736ba15bebe04f6cd15ee246e819f8e0ed5))
* paste HTML as Markdown in the note editors ([979a8fa](https://github.com/eduardoborges/obsidian-swift/commit/979a8fa85622d3cfbb6c41ae975f61a403f3bede))
* pick a specific file for Default file to open in Settings ([5cfc852](https://github.com/eduardoborges/obsidian-swift/commit/5cfc852f653fc00580b73240331007c99782e2a8))
* pick several rows in the file explorer and act on them together ([c94834c](https://github.com/eduardoborges/obsidian-swift/commit/c94834c6af6a166f101139e5ebb6eb2653a85457))
* put the caret where a canvas text card was double-clicked ([b5151d7](https://github.com/eduardoborges/obsidian-swift/commit/b5151d7b4eef56885f57bde30766833a7caf4191))
* read and write canvas cards in Obsidian's clipboard format ([cc2490b](https://github.com/eduardoborges/obsidian-swift/commit/cc2490bd42c3cf6ec3bdbeff4f7fc8d619093f30))
* redraw a cards, list or kanban view while one of its sliders is dragged ([d21ab6b](https://github.com/eduardoborges/obsidian-swift/commit/d21ab6b3f71b568d8f0db9b763f63334771f332e))
* scale the editor's bullets, checkboxes and indents with the font size ([f1b5dc1](https://github.com/eduardoborges/obsidian-swift/commit/f1b5dc1a776d7fae15efc8e93366a8e07c635320))
* scroll wide tables sideways in the editor, as Obsidian does, instead of squeezing their columns until words break mid-word ([bdcae24](https://github.com/eduardoborges/obsidian-swift/commit/bdcae2427b2a35ab0014242b019a72af2c8bf0d9))
* show a cards, list or kanban view's settings in the Views popover ([9047b5e](https://github.com/eduardoborges/obsidian-swift/commit/9047b5e54bad53a948ca77e055dee64e3a52c46a))
* show line numbers in a canvas card's editor ([f310650](https://github.com/eduardoborges/obsidian-swift/commit/f310650069c8e0b73429edebe99db2c3027e86f7))
* show list, heading and quote markers around the caret like Obsidian ([f4b3ad9](https://github.com/eduardoborges/obsidian-swift/commit/f4b3ad9c0da492c64ceb32a99e6c935284c6d59f))
* show only the narrowed heading or block in a canvas note card ([5163cbb](https://github.com/eduardoborges/obsidian-swift/commit/5163cbbef7c745d0e18055cc18206c3a264a9f5c))
* show tables inside callouts as grids in the editor, as Obsidian does ([14029bc](https://github.com/eduardoborges/obsidian-swift/commit/14029bceec7cb0f377735491ea1608bf04baad2a))
* show the Markdown around the caret only while the editor has the keyboard ([254137d](https://github.com/eduardoborges/obsidian-swift/commit/254137d01ad96e503075b2f798038ebcf362e446))
* suggest links and tags in the properties panel ([ace07f2](https://github.com/eduardoborges/obsidian-swift/commit/ace07f24370f4999b58a75b334af179fa604ec42))
* suggest links and tags in the source editor ([abe366b](https://github.com/eduardoborges/obsidian-swift/commit/abe366bdda30cc38f68c318486bb68302b5cdf6c))
* update the links of several files moved together in one pass ([5ea1e2c](https://github.com/eduardoborges/obsidian-swift/commit/5ea1e2cbf90ee41a053b652989b338998d6ccc93))
* work out what the Default file to open setting opens ([a2e9370](https://github.com/eduardoborges/obsidian-swift/commit/a2e93706dfa9700fd588faa076ea17348b0ce4b2))
* write a base code block's toolbar changes into the note ([1add8fe](https://github.com/eduardoborges/obsidian-swift/commit/1add8fe5ad488e509aa39e0d2384f8b584ff1315))
* write the cards, list and kanban settings into a base as Obsidian does ([cfb5dd9](https://github.com/eduardoborges/obsidian-swift/commit/cfb5dd984591ccd743503c2dd7e05ee41f32634d))


### Bug Fixes

* add a row at the end of a callout's table without breaking the callout ([14db23d](https://github.com/eduardoborges/obsidian-swift/commit/14db23d142d74bf03692bb48cbbcba101f02bdc8))
* clean attribute values as DOMPurify does before converting HTML ([6a545ed](https://github.com/eduardoborges/obsidian-swift/commit/6a545ed2ac4ecc5c279d484a57a81cc305bdc913))
* count reading view's find matches as Obsidian does ([6e24950](https://github.com/eduardoborges/obsidian-swift/commit/6e249502b659d4d6a9d3b86fc9f0e9b8e68082cc))
* describe Auto pair Markdown syntax in Settings, since both editors apply it ([78ac754](https://github.com/eduardoborges/obsidian-swift/commit/78ac754ae580dbfcd96dad4263a68057a58b3e94))
* drop a view rename's kept Undo step once its note leaves the screen ([94e1b6f](https://github.com/eduardoborges/obsidian-swift/commit/94e1b6f1c0dccc3b4be96b926e1b7ef093253faf))
* drop a web address as text when the promised file isn't a picture ([b88e88e](https://github.com/eduardoborges/obsidian-swift/commit/b88e88e74d676d85d12ca969dfa796031602db08))
* end a block comment left open in a list item with the item, as Obsidian does ([dd238c5](https://github.com/eduardoborges/obsidian-swift/commit/dd238c5b14a4056791f53edb57af14759ff791d0))
* fit a centered table cell's field to its text instead of AppKit's two-line measure, which covered the row below ([45acd48](https://github.com/eduardoborges/obsidian-swift/commit/45acd48eab989a3564ab296f73fb602472fd17c6))
* give the canvas card editor its VoiceOver label again ([aa31a91](https://github.com/eduardoborges/obsidian-swift/commit/aa31a91a441cc4018e2940ca67ade55b67bc768b))
* grow a table row to fit the Markdown of the cell being edited, so its field stays clear of the row below ([a66cac8](https://github.com/eduardoborges/obsidian-swift/commit/a66cac84c96dff44ceb52745b46ed789843ff63a))
* hang a list item's revealed marker in the bullet column, as Obsidian does, so its text stays put ([5d0361c](https://github.com/eduardoborges/obsidian-swift/commit/5d0361cc089a7a7c9eaa94ea9d3c1b9327623c93))
* have File › Delete and Move To… take the picked rows only while the file list has the keyboard ([57096e1](https://github.com/eduardoborges/obsidian-swift/commit/57096e1d70426ea65c73e7430421cd8496a10713))
* ignore a resign from a card editor that already left the window ([6cdd20a](https://github.com/eduardoborges/obsidian-swift/commit/6cdd20a40e3e8f5b1651686fadc5e0e4042b09b2))
* keep a base block's view and search with that block when another block is deleted or added in the editor ([1bebdcd](https://github.com/eduardoborges/obsidian-swift/commit/1bebdcddc8dc32dbbf52bb5d62ffe0e0a31d9f33))
* keep a card's text in view when the zoom changes mid-edit ([ae2bb8e](https://github.com/eduardoborges/obsidian-swift/commit/ae2bb8e46a6932790da7fabfe5e2308410bed564))
* keep a one-line %% comment in the paragraph above it when adding a block id ([9c24141](https://github.com/eduardoborges/obsidian-swift/commit/9c24141b3c2d001e254db972894e5c281c7c46a7))
* keep a swipe's direction over a wide table only for the events that follow its own start, so a swipe that began elsewhere scrolls the note ([d243c00](https://github.com/eduardoborges/obsidian-swift/commit/d243c009e2589e9f91c606f0cb904616ba5a3c19))
* keep find rings whole inside an open details block ([6f596e2](https://github.com/eduardoborges/obsidian-swift/commit/6f596e24dcba4e2da70ad5fb39b47da1e541c00d))
* keep the line under a callout's table out of the paragraph typed with the table selected ([f883af1](https://github.com/eduardoborges/obsidian-swift/commit/f883af19d651ef0412478a272e3dfe4029b4718d))
* keep the open note's editor when the note is renamed or moved ([305b739](https://github.com/eduardoborges/obsidian-swift/commit/305b739ca91f10b68e8ce257e63b144ec5caf315))
* leave comments out of block suggestions and put a new id before a comment under its paragraph ([6690137](https://github.com/eduardoborges/obsidian-swift/commit/66901371b9fae771c3a88818f01a370a320f2a07))
* leave headings and block ids inside %% comments out of the index and link targets ([6a5cc60](https://github.com/eduardoborges/obsidian-swift/commit/6a5cc603cd805257572aac7fff8a4bf33604a4e5))
* leave text typed before the quote marks under a callout's table where it is, outside the callout ([6ee08c9](https://github.com/eduardoborges/obsidian-swift/commit/6ee08c9170b0e617bf1c55bba1d0e33682f8aa7c))
* measure inline code in a table cell at the body text's size, which is how the grid draws it, so its column isn't too narrow ([3e0716d](https://github.com/eduardoborges/obsidian-swift/commit/3e0716d74281cf3431fd8bdac49a122a7947f18a))
* move files into a folder under a free name, as Obsidian does, instead of failing when the name is taken ([96d3b64](https://github.com/eduardoborges/obsidian-swift/commit/96d3b64f57ed6956af6b3e212c33e77fe1e91fb5))
* open a base's own context menus from its embed in the editor ([e3754e9](https://github.com/eduardoborges/obsidian-swift/commit/e3754e95831d169f7f547e00542ddeed579b68b6))
* open a block comment only on a line with no other %, as Obsidian does ([4fe081c](https://github.com/eduardoborges/obsidian-swift/commit/4fe081c5ddb38627218cc70ffb96fa8b4e5548e7))
* open reading view's find bar with the text selected in the note ([09e289e](https://github.com/eduardoborges/obsidian-swift/commit/09e289e940d0cc349ee7fdea293dc9973b16536c))
* open the find bar with the note's selection even when its text doesn't have the keyboard ([9616d5d](https://github.com/eduardoborges/obsidian-swift/commit/9616d5d8996bcf715c991255959b1477ec42c78a))
* pair and wrap quotes and backticks typed through a dead key ([a9ab4a1](https://github.com/eduardoborges/obsidian-swift/commit/a9ab4a1bfc9beac541109affecfc951f01523790))
* paste a picture on a canvas before the text beside it ([21c2f54](https://github.com/eduardoborges/obsidian-swift/commit/21c2f54cb40dafa74378ec7082694df892985e89))
* read a Default file to open path's extension from the whole path, as Obsidian does ([0bec7a3](https://github.com/eduardoborges/obsidian-swift/commit/0bec7a32b60f26fe28a0bdcf589496414bb5f468))
* remove the new folder when New Folder with Selection moves nothing into it ([b5dbd32](https://github.com/eduardoborges/obsidian-swift/commit/b5dbd3264da795948596c25ed0114cd728701cb9))
* rename a base view in the links that name it, as Obsidian does ([4046b24](https://github.com/eduardoborges/obsidian-swift/commit/4046b24c3e64c2c10d10806f333b25f24b2e7df9))
* save a list's separator into the view it was typed for, even after the views move or one is deleted ([3b24ee8](https://github.com/eduardoborges/obsidian-swift/commit/3b24ee8da6f6df6a4cd078816693b4d68888994e))
* select no row in a property's link list after [[ or [[^, as Obsidian does ([3324c25](https://github.com/eduardoborges/obsidian-swift/commit/3324c252130d24ccf22f2f1b808a43f30766afec))
* shrink an image in a table cell to fit its column, as Obsidian does, instead of scrolling the table sideways ([9c893e4](https://github.com/eduardoborges/obsidian-swift/commit/9c893e40592e4c10ac52011e173d965ee2a0b61f))
* split a paragraph at a block comment inside it, as Obsidian does ([88bb34c](https://github.com/eduardoborges/obsidian-swift/commit/88bb34c20681eba4ca75292dabd2c673c22bf800))
* start a paragraph in the callout, not a table row, when text is typed on the line under its table ([1d8628a](https://github.com/eduardoborges/obsidian-swift/commit/1d8628a483dcbb5c73a818ea684d620d0fac9309))
* start a re-narrowed note card at the top and keep it scrolling ([b59302b](https://github.com/eduardoborges/obsidian-swift/commit/b59302b800bb6cbb37dde2e279c12910b56143b6))
* start the source editor's link list with no row selected after a bare [[, [[# or [[^, so Return can't pick one nobody chose ([ca25e93](https://github.com/eduardoborges/obsidian-swift/commit/ca25e933d529a4a07639665b37741c9af5b15cbe))
* stay on the picked view when the separator typed for the previous one saves ([3aff625](https://github.com/eduardoborges/obsidian-swift/commit/3aff625107419878382cc5aec355b75fe40d2bad))
* stop a canvas paste from crashing on a far-off center ([ad22c71](https://github.com/eduardoborges/obsidian-swift/commit/ad22c710610d004758e1feebeee544899288b152))
* stop reading view crashing when one block has thousands of find matches ([2e84d85](https://github.com/eduardoborges/obsidian-swift/commit/2e84d850906f3f03a7fd3cd3f45d652d8706de99))
* stop reading view's find from matching ß to ss ([377302e](https://github.com/eduardoborges/obsidian-swift/commit/377302edc31e2eea59022387b0084d06f8208c07))
* undo a view rename together with the links it updated ([8efe6da](https://github.com/eduardoborges/obsidian-swift/commit/8efe6da4b87d2bc55a37e74df90215545bbbbb59))
* write a base block's toolbar change into its own block in reading view after lines go in above it ([90df35d](https://github.com/eduardoborges/obsidian-swift/commit/90df35d2f933e6909524589459798bc53e224ba4))
* write Default file to open before taking autorun out of the daily note settings ([6d9459d](https://github.com/eduardoborges/obsidian-swift/commit/6d9459de4ddb2c779630c0094e857fc25b3d9e62))
* zoom a note with ⌘+, ⌘- and ⌘0 instead of changing its font size ([ec39485](https://github.com/eduardoborges/obsidian-swift/commit/ec394850a6594e702240cc4a3d630e9ebf545dd7))


### Performance Improvements

* follow a move of several files with one scan of the vault ([6c2d7aa](https://github.com/eduardoborges/obsidian-swift/commit/6c2d7aacc3c11a8d111903826f81a2d15d2688be))

## 0.1.0 (2026-12-01)


### Features

* add an app icon made in Icon Composer ([689ad75](https://github.com/eduardoborges/obsidian-swift/commit/689ad75ac3cd1a3e08bb4732ff0d4bd083dc5099))


### Bug Fixes

* build the app with Swift 6.2, which mistook a local named frames for the method and timed out on the drag step's expression ([33c2ac9](https://github.com/eduardoborges/obsidian-swift/commit/33c2ac936533ab15299d15917dd6b5566d72cce6))
* build VaultKit with Swift 6.2, where a local named items hid the scan's items(in:) ([d9ee1ad](https://github.com/eduardoborges/obsidian-swift/commit/d9ee1ad12edabc51317cf5930f8f42a6175e0cc2))
* build with the macOS 26 SDK, which takes at most ten commands per block ([14d53cf](https://github.com/eduardoborges/obsidian-swift/commit/14d53cfd583d93eb50fb1fa0bf0e083be407ab8b))
* stop a slow regular expression when the search is cancelled, also while checking whether a note matches ([f3ee6d1](https://github.com/eduardoborges/obsidian-swift/commit/f3ee6d13e118dfc7420f46fbf1b658c2b5d9e9d9))
