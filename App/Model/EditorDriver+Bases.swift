#if DEBUG
import AppKit
import VaultKit

/// Steps for bases shown inside a note: `bembeds` prints each embedded base that's showing (its file or note, view,
/// row count and problems), `bembed=NAME` points the base steps (`cell`, `check`, `value`, `view`) at the embed whose
/// file or note is named `NAME` until `bembed=` points them back at the open base, and `insertbase` runs
/// Base › Insert New Base with the caret where `after=` left it and prints the line the embed went on.
extension EditorDriver {
    /// The embedded bases on screen. Weak, so an embed that scrolls away or closes drops out.
    static let embeddedBases = NSHashTable<BaseDocument>.weakObjects()
    /// The embed the base steps work on, in place of the open base.
    static weak var baseTarget: BaseDocument?

    static func track(_ document: BaseDocument) {
        embeddedBases.add(document)
    }

    static func driveBases(_ command: String, _ argument: String) async -> Bool {
        // Embeds load in the background once they show.
        try? await Task.sleep(for: .milliseconds(300))
        let documents = embeddedBases.allObjects.sorted { $0.item.path < $1.item.path }
        switch command {
        case "bembeds":
            for document in documents {
                let view = document.base.flatMap { $0.views.indices.contains(document.viewIndex) ? $0.views[document.viewIndex].name : nil }
                let problems = (document.viewProblem.map { [$0] } ?? []) + (document.base?.problems ?? []) + (document.table?.problems ?? [])
                print("drive=bembed \(document.item.path) this=\(document.thisPath) view=\(view ?? "none") rows=\(document.table?.rows.count ?? -1) error=\(document.loadError ?? "none") problems=\(problems)")
            }
            if documents.isEmpty { print("drive=bembed none") }
            return true
        case "bembed":
            guard !argument.isEmpty else {
                baseTarget = nil
                return true
            }
            guard let document = documents.first(where: { $0.item.name == argument }) else {
                print("drive=error no embedded base: \(argument)")
                return false
            }
            baseTarget = document
            return true
        case "insertbase":
            guard let textView else {
                print("drive=error no editor")
                return false
            }
            // snapshot.sh opens the app in the background, where no window is key, so the step hands the command the
            // window's first responder, which `after=` made the editor.
            guard vault?.insertNewBase(into: textView.window?.firstResponder as? NSTextView) == true else {
                print("drive=error insertbase inserted nothing")
                return false
            }
            try? await Task.sleep(for: .milliseconds(200))
            // The embed goes on a line of its own, and the caret ends up on the line under it.
            let text = textView.string as NSString
            let above = max(min(textView.selectedRange().location, text.length) - 1, 0)
            let line = text.substring(with: text.lineRange(for: NSRange(location: above, length: 0)))
            print("drive=insertbase line \(line.trimmingCharacters(in: .newlines))")
            return true
        default:
            return false
        }
    }
}
#endif
