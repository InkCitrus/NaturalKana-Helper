import CoreGraphics

/// Where the menu-bar helper's panel goes next to a sentence, in Cocoa screen coordinates.
/// The side is chosen once per popup with room for a typical card, so the waiting pill and the
/// card that replaces it never jump from below the sentence to above it.
public struct PanelPlacement: Equatable, Sendable {
    public static let reservedHeight: CGFloat = 300, cardWidth: CGFloat = 480, gap: CGFloat = 6
    public let above: Bool
    public init(anchor: CGRect, screen: CGRect, height: CGFloat) {
        let needed = max(height, Self.reservedHeight) + Self.gap
        let roomBelow = anchor.minY - screen.minY, roomAbove = screen.maxY - anchor.maxY
        above = roomBelow < needed && roomAbove > roomBelow
    }
    /// The panel's origin before the user's drag offset. The edge next to the sentence stays fixed as the
    /// content grows, and the left edge is clamped with the card's width so a narrow pill starts where the card will.
    public func origin(anchor: CGRect, screen: CGRect, size: CGSize) -> CGPoint {
        let x = max(screen.minX, min(anchor.minX, screen.maxX - min(screen.width, max(size.width, Self.cardWidth))))
        return CGPoint(x: x, y: above ? anchor.maxY + Self.gap : anchor.minY - size.height - Self.gap)
    }
    /// Scrolling must keep a large card on its chosen side of the original text.
    public func availableHeight(anchor: CGRect, screen: CGRect) -> CGFloat {
        max(0, above ? screen.maxY - anchor.maxY - Self.gap : anchor.minY - screen.minY - Self.gap)
    }
    public func frame(anchor: CGRect, screen: CGRect, size: CGSize, offset: CGSize = .zero) -> CGRect {
        let size = CGSize(width: min(size.width, screen.width), height: min(size.height, availableHeight(anchor: anchor, screen: screen)))
        let automatic = origin(anchor: anchor, screen: screen, size: size)
        let lower = above ? anchor.maxY + Self.gap : screen.minY
        let upper = above ? screen.maxY - size.height : anchor.minY - Self.gap - size.height
        let x = max(screen.minX, min(automatic.x + offset.width, screen.maxX - size.width))
        let y = max(lower, min(automatic.y + offset.height, max(lower, upper)))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
