import AppKit
import SwiftUI

/// Hosts the properties panel above the editor's first line. The panel grows and shrinks as rows come and go
/// and list items wrap, and the text below has to move with it.
final class PropertiesHeaderHost: NSHostingView<PropertiesHeaderContent> {
    var onResize: (() -> Void)?

    init(model: PropertiesPanelModel) {
        super.init(rootView: PropertiesHeaderContent(model: model, width: nil))
    }

    @MainActor required init(rootView: PropertiesHeaderContent) {
        super.init(rootView: rootView)
    }

    @MainActor @preconcurrency required dynamic init?(coder: NSCoder) {
        fatalError("init(coder:) isn't used")
    }

    /// The panel's height at `width`, where pills wrap onto more lines when the window is narrow.
    func height(forWidth width: CGFloat) -> CGFloat {
        if rootView.width != width {
            rootView = PropertiesHeaderContent(model: rootView.model, width: width)
        }
        return fittingSize.height
    }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onResize?()
    }

    /// Rows added or removed in place get a new layout pass but no intrinsic size invalidation. Without this check
    /// the editor keeps the old height and the rows spill over the text.
    override func layout() {
        super.layout()
        if abs(fittingSize.height - frame.height) > 0.5 {
            onResize?()
        }
    }
}

/// The panel at the width the editor gives it, so its height accounts for wrapping.
struct PropertiesHeaderContent: View {
    let model: PropertiesPanelModel
    let width: CGFloat?

    var body: some View {
        PropertiesPanel(model: model)
            .frame(width: width, alignment: .leading)
    }
}
