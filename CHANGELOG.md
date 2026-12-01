# Changelog

## 0.1.0 (2026-12-01)


### Features

* add an app icon made in Icon Composer ([689ad75](https://github.com/eduardoborges/obsidian-swift/commit/689ad75ac3cd1a3e08bb4732ff0d4bd083dc5099))


### Bug Fixes

* build the app with Swift 6.2, which mistook a local named frames for the method and timed out on the drag step's expression ([33c2ac9](https://github.com/eduardoborges/obsidian-swift/commit/33c2ac936533ab15299d15917dd6b5566d72cce6))
* build VaultKit with Swift 6.2, where a local named items hid the scan's items(in:) ([d9ee1ad](https://github.com/eduardoborges/obsidian-swift/commit/d9ee1ad12edabc51317cf5930f8f42a6175e0cc2))
* build with the macOS 26 SDK, which takes at most ten commands per block ([14d53cf](https://github.com/eduardoborges/obsidian-swift/commit/14d53cfd583d93eb50fb1fa0bf0e083be407ab8b))
* stop a slow regular expression when the search is cancelled, also while checking whether a note matches ([f3ee6d1](https://github.com/eduardoborges/obsidian-swift/commit/f3ee6d13e118dfc7420f46fbf1b658c2b5d9e9d9))
