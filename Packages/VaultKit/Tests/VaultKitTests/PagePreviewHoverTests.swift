import Testing
@testable import VaultKit

@Suite struct PagePreviewHoverTests {
    @Test func opensAfterThePointerRestsOnALink() {
        var hover = PagePreviewHover<String>()
        #expect(hover.pointerMoved(onto: "A") == .open)
        #expect(hover.openDelayEnded() == "A")
        #expect(hover.shown == "A")
    }

    @Test func doesntOpenWhenThePointerMovesOnFirst() {
        var hover = PagePreviewHover<String>()
        #expect(hover.pointerMoved(onto: "A") == .open)
        #expect(hover.pointerMoved(onto: nil) == .nothing)
        #expect(hover.openDelayEnded() == nil)
        #expect(hover.shown == nil)
    }

    @Test func staysOpenWhileThePointerGoesIntoThePreview() {
        var hover = PagePreviewHover<String>()
        _ = hover.pointerMoved(onto: "A")
        _ = hover.openDelayEnded()
        // Off the link, on the way to the preview.
        #expect(hover.pointerMoved(onto: nil) == .close)
        #expect(hover.pointerInPreview(true) == .nothing)
        #expect(hover.closeDelayEnded() == false)
        #expect(hover.shown == "A")
        // Out of the preview and away.
        #expect(hover.pointerInPreview(false) == .close)
        #expect(hover.closeDelayEnded() == true)
        #expect(hover.shown == nil)
    }

    @Test func staysOpenWhenThePointerComesBackToTheLink() {
        var hover = PagePreviewHover<String>()
        _ = hover.pointerMoved(onto: "A")
        _ = hover.openDelayEnded()
        #expect(hover.pointerMoved(onto: nil) == .close)
        #expect(hover.pointerMoved(onto: "A") == .nothing)
        #expect(hover.closeDelayEnded() == false)
        #expect(hover.shown == "A")
    }

    @Test func switchesToAnotherLink() {
        var hover = PagePreviewHover<String>()
        _ = hover.pointerMoved(onto: "A")
        _ = hover.openDelayEnded()
        #expect(hover.pointerMoved(onto: "B") == .open)
        #expect(hover.openDelayEnded() == "B")
        #expect(hover.shown == "B")
        #expect(hover.closeDelayEnded() == false)
    }

    @Test func forgetsEverythingWhenClosed() {
        var hover = PagePreviewHover<String>()
        _ = hover.pointerMoved(onto: "A")
        _ = hover.openDelayEnded()
        hover.close()
        #expect(hover.shown == nil)
        #expect(hover.pointerMoved(onto: "A") == .open)
    }
}
