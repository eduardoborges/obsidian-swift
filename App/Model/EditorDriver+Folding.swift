#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let foldingSteps: Set<String> = ["fold", "foldcmd", "folds", "callouttype", "gutter"]
    /// The open note's folds, shared by the editor and reading view.
    static weak var folding: NoteFolding?
    /// The lines whose chevrons reading view has on screen.
    static weak var foldsOnScreen: FoldLinesOnScreen?

    /// Steps for folding, callouts and the gutter. `fold=TEXT` folds or unfolds the heading, list item or callout on
    /// the line holding `TEXT`, as its chevron does, in the editor or in reading view. `foldcmd=toggle`, `all` and
    /// `unfold` run View › Toggle Fold, Fold All Headings and Lists and Unfold All. Each prints what `folds` does: the
    /// folded lines and callouts the note keeps, and in the editor its folds as `line:kind`, the fold controls
    /// VoiceOver reaches, how many line fragments folded away and the caret, or in reading view the lines whose
    /// chevrons are on screen, the first of which Toggle Fold acts on. `callouttype=NAME>TEXT` makes the callout on the
    /// line holding `TEXT` one of type `NAME`: in the editor through Format › Callout Type with the caret on that line,
    /// in reading view as its context menu does. `gutter=numbers`, `guides`, `both` or `none` turns the editor's line
    /// numbers and indentation guides on or off, without touching the vault's settings, and prints the text's left
    /// inset. `fold` and `folds` work on a canvas text card's editor too, with no note open.
    static func driveFolding(_ command: String, _ argument: String) async -> Bool {
        switch command {
        case "fold":
            guard toggleFold(onLineHolding: argument) else { return false }
        case "foldcmd":
            let action: (() -> Void)?? = switch argument {
            case "toggle": folding?.toggleFold
            case "all": folding?.foldAll
            case "unfold": folding?.unfoldAll
            default: nil
            }
            guard let action else {
                print("drive=error unknown fold command: \(argument)")
                return false
            }
            guard let action else {
                print("drive=foldcmd \(argument) disabled")
                return true
            }
            action()
        case "callouttype":
            let parts = argument.split(separator: ">", maxSplits: 1).map(String.init)
            guard parts.count == 2, let index = CalloutType.menu.firstIndex(of: parts[0]),
                  let note = vault?.openNote, let line = line(holding: parts[1], in: note.text) else {
                print("drive=error callouttype needs a type and a line: \(argument)")
                return false
            }
            if let textView, textView.window != nil {
                let start = NoteLines.location(ofLine: line, in: textView.string as NSString) ?? 0
                textView.window?.makeFirstResponder(textView)
                textView.setSelectedRange(NSRange(location: start, length: 0))
                FormatCommands.send(#selector(MarkdownTextView.setCalloutType(_:)), tag: index)
            } else {
                readingWriter?.setCalloutType(parts[0], onLine: line)
            }
            try? await Task.sleep(for: .milliseconds(150))
            let text = vault?.openNote?.text ?? ""
            let start = NoteLines.location(ofLine: line, in: text as NSString) ?? 0
            let shown = (text as NSString).substring(with: (text as NSString).lineRange(for: NSRange(location: start, length: 0)))
            print("drive=callouttype \(parts[0]) line=\(shown.trimmingCharacters(in: .newlines).debugDescription)")
            return true
        case "gutter":
            guard let textView, let layout = textView.layoutManager as? LiveLayoutManager else {
                print("drive=error no editor")
                return false
            }
            layout.gutter = GutterOptions(
                showsLineNumbers: argument == "numbers" || argument == "both",
                showsIndentGuides: argument == "guides" || argument == "both"
            )
            textView.showsLineNumbers = layout.gutter.showsLineNumbers
            textView.needsDisplay = true
            try? await Task.sleep(for: .milliseconds(100))
            print("drive=gutter \(argument) inset=\(textView.textContainerInset.width)")
            return true
        default:
            break
        }
        // The gutter and reading view catch up a turn after a change.
        try? await Task.sleep(for: .milliseconds(150))
        printFolds(command == "folds" ? "" : " \(command)=\(argument)")
        return true
    }

    private static func toggleFold(onLineHolding text: String) -> Bool {
        if let textView, textView.window != nil, let folds = (textView.delegate as? VisualEditor.Coordinator)?.folds {
            guard let line = line(holding: text, in: textView.string) else {
                print("drive=error no line holds: \(text)")
                return false
            }
            let location = NoteLines.location(ofLine: line, in: textView.string as NSString) ?? 0
            guard let fold = folds.state.fold(withHeaderAt: location) ?? folds.ranges.fold(onLineAt: location) else {
                print("drive=error nothing folds on: \(text)")
                return false
            }
            folds.toggle(fold)
            return true
        }
        guard let folding, let vault, let note = vault.openNote, let line = line(holding: text, in: note.text) else {
            print("drive=error no line holds: \(text)")
            return false
        }
        let foldable = folding.foldableLines(in: note.text, kinds: vault.foldKinds)
        guard foldable[line] != nil else {
            print("drive=error nothing folds on: \(text)")
            return false
        }
        let folded = folding.foldedLines(in: note.text, foldable: foldable)
        folding.setFoldedLines(folded.symmetricDifference([line]), foldable: foldable, in: note.text)
        return true
    }

    /// The zero-based line of the first line of `text` that holds `search`.
    private static func line(holding search: String, in text: String) -> Int? {
        let found = (text as NSString).range(of: search)
        guard found.location != NSNotFound else { return nil }
        return NoteLines.lines(at: [found.location], in: text as NSString).first
    }

    private static func printFolds(_ step: String) {
        // With no note open, the editor on screen is a canvas text card's, which keeps folds of its own.
        let card = vault?.openNote == nil && textView?.window != nil ? textView : nil
        let cardFolding = (card?.delegate as? VisualEditor.Coordinator)?.folds.folding
        guard let folding = card == nil ? folding : cardFolding, let text = card?.string ?? vault?.openNote?.text else {
            print("drive=folds\(step) no note")
            return
        }
        let saved = folding.folded(in: text as NSString)
        var line = "drive=folds\(step) lines=\(saved.lines) callouts=\(saved.callouts.map { "\($0)" } ?? "signs")"
        if let textView, textView.window != nil, let folds = (textView.delegate as? VisualEditor.Coordinator)?.folds,
           let layout = textView.layoutManager, let container = textView.textContainer {
            let text = textView.string as NSString
            let lines = folds.state.headerLines(in: text)
            let editor = zip(lines, folds.state.folds).map { "\($0):\(kindName($1.kind))" }
            layout.ensureLayout(for: container)
            var hidden = 0
            layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { rect, _, _, _, _ in
                if rect.height == 0 { hidden += 1 }
            }
            let shown = folds.gutter.shownButtons.map { $0.accessibilityLabel() ?? "" }
            line += " editor=\(editor) controls=\(shown) hiddenFragments=\(hidden) caret=\(textView.selectedRange().location)"
        } else if let foldsOnScreen {
            line += " onScreen=\(foldsOnScreen.lines.sorted())"
        }
        print(line)
    }

    private static func kindName(_ kind: FoldRanges.Fold.Kind) -> String {
        switch kind {
        case .heading(let level): "h\(level)"
        case .listItem: "item"
        case .callout(let startsFolded): startsFolded ? "callout-" : "callout+"
        }
    }
}
#endif
