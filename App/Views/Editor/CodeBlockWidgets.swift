import AppKit
import SwiftUI
import VaultKit

/// The view the editor shows for a code block, by language: the editor's counterpart of `CodeBlockViews`.
/// Every language in `LivePreview.renderedCodeLanguages` needs an entry here, since the editor hides its text.
enum EditorCodeBlockWidgets {
    static let registered: [String: (_ code: String, _ context: BlockContext) -> any EditorWidgetContent] = [
        "base": { HostedWidgetContent(rootView: BaseEmbedView.view(forCodeBlock: $0, context: $1)) },
    ]
}

/// What an editor widget stands in for: an embed, or a code block the editor draws, like ```base.
enum WidgetSpan: Equatable {
    case embed(LivePreview.EmbedSpan)
    case codeBlock(LivePreview.CodeBlockSpan)

    var range: NSRange {
        switch self {
        case .embed(let span): span.range
        case .codeBlock(let span): span.range
        }
    }

    /// The lines a block takes. `nil` for an embed in the middle of a line.
    var lines: NSRange? {
        switch self {
        case .embed(let span): span.lines
        case .codeBlock(let span): span.range
        }
    }

    var isAlone: Bool { lines != nil }

    var embed: Embed? {
        if case .embed(let span) = self { span.embed } else { nil }
    }

    var isCodeBlock: Bool {
        if case .codeBlock = self { true } else { false }
    }

    var editingCaret: Int {
        switch self {
        case .embed(let span): span.editingCaret
        case .codeBlock(let span): span.editingCaret
        }
    }

    func offset(by delta: Int) -> WidgetSpan {
        switch self {
        case .embed(let span): .embed(span.offset(by: delta))
        case .codeBlock(let span): .codeBlock(span.offset(by: delta))
        }
    }

    func insertion(in text: NSString) -> TextEdit {
        switch self {
        case .embed(let span): span.insertion(in: text)
        case .codeBlock(let span): span.insertion(in: text)
        }
    }

    func deletionRange(in text: NSString) -> NSRange {
        switch self {
        case .embed(let span): span.deletionRange(in: text)
        case .codeBlock(let span): span.range
        }
    }

    /// Where the keyboard goes from the widget. When the caret would land on another block's lines, which would show
    /// its text, that block gets selected instead.
    func exit(forward: Bool, in text: NSString, blocks: [WidgetSpan]) -> LivePreview.EmbedSpan.Exit {
        let exit = switch self {
        case .embed(let span): span.exit(forward: forward, in: text, blocks: blocks.compactMap { if case .embed(let span) = $0 { span } else { nil } })
        case .codeBlock(let span): span.exit(forward: forward, in: text)
        }
        guard case .caret(let caret) = exit,
              let next = blocks.first(where: { $0.range != range && $0.lines.map { NSLocationInRange(caret, $0) } == true }) else { return exit }
        return .block(next.range)
    }
}

extension EditorWidgetHost {
    private struct CodeBlockIdentity: Hashable {
        let language: String
        let code: String
    }

    /// A code block shows what its language draws, as a block over its lines. A double-click or Return shows its text.
    func plan(for block: LivePreview.CodeBlockSpan, in storage: NSTextStorage) -> EmbedWidgetPlan {
        let code = block.code(in: storage.mutableString)
        let context = context
        let language = block.language
        // Code blocks are indented, so the drawing starts where the code would.
        let paragraph = block.range.location < storage.length
            ? storage.attribute(.paragraphStyle, at: block.range.location, effectiveRange: nil) as? NSParagraphStyle
            : nil
        return EmbedWidgetPlan(
            identity: CodeBlockIdentity(language: language, code: code),
            placement: .block,
            indent: paragraph?.firstLineHeadIndent ?? 0,
            label: "\(language) code block",
            help: "Press Return to edit the block's text",
            isImage: false,
            open: nil,
            menu: [WidgetMenuItem("Edit Code", action: nil)],
            makeContent: {
                EditorCodeBlockWidgets.registered[language]?(code, context)
                    ?? EmbedChipWidget(symbol: "curlybraces", title: language, placement: .block)
            }
        )
    }
}
