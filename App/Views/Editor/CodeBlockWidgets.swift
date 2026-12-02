import AppKit
import SwiftUI
import VaultKit

/// The view the editor shows for a code block, by language: the editor's counterpart of `CodeBlockViews`.
/// Every language in `LivePreview.renderedCodeLanguages` needs an entry here, since the editor hides its text. The
/// exception is ```base: `EditorWidgetHost` makes that widget itself, because the base writes its changes back into
/// the block.
enum EditorCodeBlockWidgets {
    static let registered: [String: (_ code: String, _ context: BlockContext) -> any EditorWidgetContent] = [
        "mermaid": { HostedWidgetContent(rootView: MermaidView(source: $0, context: $1)) },
        "query": { HostedWidgetContent(rootView: QueryBlockView(query: $0, context: $1)) },
    ]
}

/// What an editor widget stands in for: an embed, a code block the editor draws, like ```base, a table or a formula.
enum WidgetSpan: Equatable {
    case embed(LivePreview.EmbedSpan)
    case codeBlock(LivePreview.CodeBlockSpan)
    case table(LivePreview.TableSpan)
    case math(LivePreview.MathSpan)

    var range: NSRange {
        switch self {
        case .embed(let span): span.range
        case .codeBlock(let span): span.range
        case .table(let span): span.range
        case .math(let span): span.range
        }
    }

    /// Where the widget's room in the text goes: its first character, or a table's header row past its quote marks.
    var anchor: Int {
        if case .table(let span) = self { span.anchor } else { range.location }
    }

    /// The lines a block takes. `nil` for an embed in the middle of a line.
    var lines: NSRange? {
        switch self {
        case .embed(let span): span.lines
        case .codeBlock(let span): span.range
        case .table(let span): span.range
        case .math(let span): span.lines
        }
    }

    var isAlone: Bool { lines != nil }

    var embed: Embed? {
        if case .embed(let span) = self { span.embed } else { nil }
    }

    /// The Edit menu's name for showing the widget's Markdown, as Return does.
    var editTitle: String {
        switch self {
        case .embed: "Edit Embed Link"
        case .codeBlock: "Edit Code"
        case .table: "Edit Table Markdown"
        case .math: "Edit Formula"
        }
    }

    var editingCaret: Int {
        switch self {
        case .embed(let span): span.editingCaret
        case .codeBlock(let span): span.editingCaret
        case .table(let span): span.editingCaret
        case .math(let span): span.editingCaret
        }
    }

    func offset(by delta: Int) -> WidgetSpan {
        switch self {
        case .embed(let span): .embed(span.offset(by: delta))
        case .codeBlock(let span): .codeBlock(span.offset(by: delta))
        case .table(let span): .table(span.offset(by: delta))
        case .math(let span): .math(span.offset(by: delta))
        }
    }

    func insertion(in text: NSString) -> TextEdit {
        switch self {
        case .embed(let span): span.insertion(in: text)
        case .codeBlock(let span): span.insertion(in: text)
        case .table(let span): span.insertion(in: text)
        case .math(let span): span.insertion(in: text)
        }
    }

    func deletionRange(in text: NSString) -> NSRange {
        switch self {
        case .embed(let span): span.deletionRange(in: text)
        case .codeBlock(let span): span.range
        case .table(let span): span.range
        case .math(let span): span.deletionRange(in: text)
        }
    }

    /// Where the keyboard goes from the widget. When the caret would land on another block's lines, which would show
    /// its text, that block gets selected instead.
    func exit(forward: Bool, in text: NSString, blocks: [WidgetSpan]) -> LivePreview.EmbedSpan.Exit {
        let exit = switch self {
        case .embed(let span): span.exit(forward: forward, in: text, blocks: blocks.compactMap { if case .embed(let span) = $0 { span } else { nil } })
        case .codeBlock(let span): span.exit(forward: forward, in: text)
        case .table(let span): span.exit(forward: forward, in: text)
        case .math(let span): span.exit(forward: forward, in: text)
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

    /// All ```base blocks share one identity, so a block keeps its view when its code changes. When the base's toolbar
    /// writes into the block, the toolbar's popover stays open and the view stays on screen, and Undo reloads the base in
    /// place. The view stays with its own block, so another block never takes its view, search or open popover.
    private struct BaseBlockIdentity: Hashable {
        /// The note around the base, which it reads as `this`. A rename or move of the note then draws the base again.
        let notePath: String?
    }

    /// A code block shows what its language draws, as a block over its lines. A double-click or Return shows its text.
    func plan(for block: LivePreview.CodeBlockSpan, in storage: NSTextStorage) -> EmbedWidgetPlan {
        let code = block.code(in: storage.mutableString)
        let context = context
        let language = block.language
        // Code blocks are indented, so the drawing starts where the code would. A base draws its own box, so it starts
        // at the text's margin, as a `![[x.base]]` embed does.
        let paragraph = block.range.location < storage.length
            ? storage.attribute(.paragraphStyle, at: block.range.location, effectiveRange: nil) as? NSParagraphStyle
            : nil
        let indent = language == "base" ? 0 : paragraph?.firstLineHeadIndent ?? 0
        var menu = [WidgetMenuItem("Edit Code", action: nil)]
        if language == "query", let vault = context.vault, !SearchQuery(parsing: code).isEmpty {
            let search = QueryBlockView.searchText(for: code)
            menu.append(WidgetMenuItem("Show in Search") { vault.searchRequest = search })
        }
        let isBase = language == "base"
        return EmbedWidgetPlan(
            identity: isBase ? AnyHashable(BaseBlockIdentity(notePath: context.notePath)) : AnyHashable(CodeBlockIdentity(language: language, code: code)),
            placement: .block,
            indent: indent,
            label: "\(language) code block",
            help: "Press Return to edit the block's text",
            isImage: false,
            open: nil,
            menu: menu,
            makeContent: { [weak self] in
                if isBase, let self {
                    let content = HostedWidgetContent(rootView: AnyView(EmptyView()), hasContextMenus: true)
                    showBase(code, in: content)
                    return content
                }
                return EditorCodeBlockWidgets.registered[language]?(code, context)
                    ?? EmbedChipWidget(symbol: "curlybraces", title: language, placement: .block)
            },
            update: isBase ? { [weak self] content in
                if let content = content as? HostedWidgetContent<AnyView> { self?.showBase(code, in: content) }
            } : nil,
            staysInPlace: isBase
        )
    }

    /// Shows the base that a ```base block holds in its widget. The base writes its changes back through the widget,
    /// which keeps track of where its block is as the note changes.
    private func showBase(_ code: String, in content: HostedWidgetContent<AnyView>) {
        var context = context
        context.codeBlockWriter = CodeBlockWriter(id: ObjectIdentifier(content)) { [weak self, weak content] old, new, actionName in
            guard let self, let content else { return false }
            return replaceCode(drawnBy: content, from: old, to: new, actionName: actionName)
        }
        content.update(rootView: AnyView(BaseEmbedView.view(forCodeBlock: code, context: context)))
    }

    /// Puts `new` in place of the code of the block `content` draws, if it still holds `old`, as one Edit › Undo step.
    /// The selection stays with the text around the block, now and after Undo and Redo, so it never lands inside the
    /// block, which would show its YAML.
    private func replaceCode(drawnBy content: HostedWidgetContent<AnyView>, from old: String, to new: String, actionName: String) -> Bool {
        guard pendingEdit() == nil, let textView, let storage = textView.textStorage,
              let widget = widgets.first(where: { $0.view.content === content }), case .codeBlock(let span) = widget.span,
              span.code(in: storage.mutableString).trimmingTrailingLineBreaks == old.trimmingTrailingLineBreaks else { return false }
        guard let edit = span.replacingCode(with: new, in: storage.mutableString) else { return true }
        isApplyingWidgetEdit = true
        defer { isApplyingWidgetEdit = false }
        return textView.applyEdits([edit], to: textView.string, actionName: actionName)
    }
}
