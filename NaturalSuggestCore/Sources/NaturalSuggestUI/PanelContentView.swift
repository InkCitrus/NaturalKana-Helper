#if os(macOS)
import AppKit
import SwiftUI

/// Size to the card's actual intrinsic height. Scroll only when it cannot fit beside the sentence.
/// A native viewport avoids feeding provisional SwiftUI geometry back into its own height.
@MainActor public final class PanelContentView<Content: View>: NSScrollView {
    private let hosting: ObservingHostingView<Content>
    private let document = TopAlignedDocument()
    private let maximumHeight: CGFloat
    public var onPreferredSizeChange: (() -> Void)?
    private var pendingSizeCheck = false
    private var lastReportedSize = NSSize.zero

    public init(rootView: Content, maximumHeight: CGFloat, onPreferredSizeChange: (() -> Void)? = nil) {
        hosting = ObservingHostingView(rootView: rootView)
        self.maximumHeight = maximumHeight
        self.onPreferredSizeChange = onPreferredSizeChange
        super.init(frame: .zero)
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.onIntrinsicSizeChange = { [weak self] in self?.scheduleSizeCheck() }
        drawsBackground = false; borderType = .noBorder
        hasVerticalScroller = true; autohidesScrollers = true; scrollerStyle = .overlay
        hasHorizontalScroller = false; horizontalScrollElasticity = .none; verticalScrollElasticity = .none
        document.addSubview(hosting); documentView = document
        wantsLayer = true; layer?.cornerRadius = 14; layer?.masksToBounds = true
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
        scheduleSizeCheck()
    }
    private func scheduleSizeCheck() {
        guard onPreferredSizeChange != nil, !pendingSizeCheck else { return }
        pendingSizeCheck = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingSizeCheck = false
            let desired = self.fittingSize
            let differsFromFrame = abs(desired.width - self.frame.width) > 0.5 || abs(desired.height - self.frame.height) > 0.5
            let differsFromLast = abs(desired.width - self.lastReportedSize.width) > 0.5 || abs(desired.height - self.lastReportedSize.height) > 0.5
            guard differsFromFrame && differsFromLast else {
                if !differsFromFrame { self.lastReportedSize = desired }
                return
            }
            self.lastReportedSize = desired
            self.onPreferredSizeChange?()
        }
    }
}

private final class ObservingHostingView<Content: View>: NSHostingView<Content> {
    var onIntrinsicSizeChange: (() -> Void)?
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onIntrinsicSizeChange?()
    }
    override func layout() {
        super.layout()
        onIntrinsicSizeChange?()
    }
}

private final class TopAlignedDocument: NSView {
    override var isFlipped: Bool { true }
}

/// Drags the panel it sits in; a double click calls `reset`.
public struct PanelDragHandle: NSViewRepresentable {
    let reset: () -> Void
    public init(reset: @escaping () -> Void) { self.reset = reset }
    public final class HandleView: NSView {
        var reset: (() -> Void)?
        public override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { reset?() } else { window?.performDrag(with: event) }
        }
        public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        public override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    public func makeNSView(context: Context) -> HandleView { let view = HandleView(); view.reset = reset; return view }
    public func updateNSView(_ view: HandleView, context: Context) { view.reset = reset }
}
#endif
