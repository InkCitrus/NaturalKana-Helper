import CoreGraphics
import Testing
import NaturalSuggestUI

struct PanelPlacementTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let pill = CGSize(width: 220, height: 32), card = CGSize(width: 480, height: 340)

    @Test func pillAndCardShareTheEdgeNextToTheSentence() {
        // Near the bottom of the screen the small pill would fit below, but the card would not.
        let low = CGRect(x: 200, y: 60, width: 300, height: 20)
        let placement = PanelPlacement(anchor: low, screen: screen, height: pill.height)
        #expect(placement.above)
        #expect(placement.origin(anchor: low, screen: screen, size: pill).y == placement.origin(anchor: low, screen: screen, size: card).y)
        // Near the top the panel goes below, and its top edge stays put as it grows.
        let high = CGRect(x: 200, y: 800, width: 300, height: 20)
        let below = PanelPlacement(anchor: high, screen: screen, height: pill.height)
        #expect(!below.above)
        let pillTop = below.origin(anchor: high, screen: screen, size: pill).y + pill.height
        #expect(pillTop == below.origin(anchor: high, screen: screen, size: card).y + card.height)
        #expect(pillTop == high.minY - PanelPlacement.gap)
    }
    @Test func aNarrowPillStartsWhereTheCardWill() {
        let nearRightEdge = CGRect(x: 1200, y: 500, width: 200, height: 20)
        let placement = PanelPlacement(anchor: nearRightEdge, screen: screen, height: pill.height)
        let x = placement.origin(anchor: nearRightEdge, screen: screen, size: pill).x
        #expect(x == placement.origin(anchor: nearRightEdge, screen: screen, size: card).x)
        #expect(x == screen.maxX - PanelPlacement.cardWidth)
    }
}
