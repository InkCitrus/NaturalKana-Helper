#if os(macOS)
import AppKit
import SwiftUI

/// Size to the card's actual intrinsic height. Scroll only when it cannot fit beside the sentence.
/// A native viewport avoids feeding provisional SwiftUI geometry back into its own height.
@MainActor public final class PanelContentView<Content: View>: NSScrollView {
    private let hosting: NSHostingView<Content>
    private let document = TopAlignedDocument()
    private let maximumHeight: CGFloat

    public init(rootView: Content, maximumHeight: CGFloat) {
        hosting = NSHostingView(rootView: rootView)
        self.maximumHeight = maximumHeight
        super.init(frame: .zero)
        hosting.sizingOptions = [.intrinsicContentSize]
        drawsBackground = false; borderType = .noBorder
        hasVerticalScroller = true; autohidesScrollers = true; scrollerStyle = .overlay
        hasHorizontalScroller = false; horizontalScrollElasticity = .none; verticalScrollElasticity = .none
        document.addSubview(hosting); documentView = document
        wantsLayer = true; layer?.cornerRadius = 12; layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var fittingSize: NSSize {
        let natural = hosting.fittingSize
        return NSSize(width: natural.width, height: min(natural.height, maximumHeight))
    }
    public override func layout() {
        super.layout()
        let natural = hosting.fittingSize
        document.setFrameSize(NSSize(width: max(contentSize.width, natural.width), height: max(contentSize.height, natural.height)))
        hosting.setFrameSize(natural)
    }
}

private final class TopAlignedDocument: NSView {
    override var isFlipped: Bool { true }
}
#endif
