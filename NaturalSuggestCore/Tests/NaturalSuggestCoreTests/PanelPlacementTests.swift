import Foundation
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
    @Test func growingCardsAndStoredDragOffsetsNeverCoverTheOriginal() {
        for screen in [screen, CGRect(x: -1200, y: -400, width: 1200, height: 800), CGRect(x: 0, y: 0, width: 320, height: 480)] {
            for fraction in [0.08, 0.45, 0.9] {
                let anchor = CGRect(x: screen.midX, y: screen.minY + screen.height * fraction, width: 120, height: 22)
                let placement = PanelPlacement(anchor: anchor, screen: screen, height: 32)
                for offset in [CGSize.zero, CGSize(width: -9999, height: -9999), CGSize(width: 9999, height: 9999)] {
                    for height in [32.0, 340.0, 1600.0] {
                        let frame = placement.frame(anchor: anchor, screen: screen, size: CGSize(width: 480, height: height), offset: offset)
                        #expect(screen.contains(frame))
                        #expect(!frame.intersects(anchor))
                        #expect(frame.height <= placement.availableHeight(anchor: anchor, screen: screen))
                    }
                }
            }
        }
    }

    @Test func fallbackRangesProbeSingleCharactersForSelectionsAndCarets() {
        #expect(PanelPlacement.fallbackRanges(for: NSRange(location: 10, length: 25)) == [
            NSRange(location: 10, length: 1),
            NSRange(location: 34, length: 1),
        ])
        #expect(PanelPlacement.fallbackRanges(for: NSRange(location: 5, length: 0)) == [
            NSRange(location: 5, length: 1),
            NSRange(location: 4, length: 1),
        ])
        #expect(PanelPlacement.fallbackRanges(for: NSRange(location: 0, length: 0)) == [
            NSRange(location: 0, length: 1),
        ])
        #expect(PanelPlacement.fallbackRanges(for: NSRange(location: 4, length: 1)) == [
            NSRange(location: 3, length: 1),
        ])
        #expect(PanelPlacement.fallbackRanges(for: NSRange(location: NSNotFound, length: 0)).isEmpty)
    }

    @Test func textAnchorPlausibilityAcceptsInWindowRectAndRejectsBogusGeometry() {
        let screens = [screen]
        let window = CGRect(x: 100, y: 120, width: 900, height: 680)
        let field = CGRect(x: 140, y: 160, width: 600, height: 400)

        // Valid single-line text rect inside the field.
        #expect(PanelPlacement.isPlausibleTextAnchor(CGRect(x: 160, y: 300, width: 220, height: 22), fieldFrame: field, windowFrame: window, screens: screens))
        // Valid 0-width vertical caret inside the window even if field frame is missing.
        #expect(PanelPlacement.isPlausibleTextAnchor(CGRect(x: 160, y: 300, width: 0, height: 18), fieldFrame: nil, windowFrame: window, screens: screens))
        // Reject oversized multi-line / whole-editor rect.
        #expect(!PanelPlacement.isPlausibleTextAnchor(CGRect(x: 160, y: 200, width: 500, height: 260), fieldFrame: field, windowFrame: window, screens: screens))
        // Reject zero-height empty rect.
        #expect(!PanelPlacement.isPlausibleTextAnchor(CGRect(x: 160, y: 300, width: 100, height: 0), fieldFrame: field, windowFrame: window, screens: screens))
        // Reject bogus (0, 880) origin rect outside both field and window.
        #expect(!PanelPlacement.isPlausibleTextAnchor(CGRect(x: 0, y: 880, width: 40, height: 20), fieldFrame: field, windowFrame: window, screens: screens))
        // Reject off-screen rect.
        #expect(!PanelPlacement.isPlausibleTextAnchor(CGRect(x: 5000, y: 5000, width: 100, height: 20), fieldFrame: nil, windowFrame: nil, screens: screens))
    }

    @Test func bottomComposerAndMouseAnchorsStayDirectlyAboveTheSelection() {
        let screens = [screen]
        let window = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Compact bottom composer (e.g. 104pt tall with an embedded toolbar) must be accepted for anchoring.
        let composer = CGRect(x: 400, y: 28, width: 780, height: 104)
        #expect(PanelPlacement.isPlausibleTextAnchor(composer, fieldFrame: composer, windowFrame: window, screens: screens))

        let textAnchor = CGRect(x: 420, y: 62, width: 56, height: 22)
        let mouseAnchor = CGRect(x: 440, y: 68, width: 0, height: 0)
        let savedOffset = CGSize(width: -27.15, height: 2.86)

        for anchor in [textAnchor, composer, mouseAnchor] {
            let placement = PanelPlacement(anchor: anchor, screen: screen, height: pill.height)
            #expect(placement.above)
            let frame = placement.frame(anchor: anchor, screen: screen, size: pill, offset: savedOffset)
            #expect(screen.contains(frame))
            #expect(!frame.intersects(anchor))
            #expect(frame.minY >= anchor.maxY + PanelPlacement.gap)
            #expect(frame.minY < anchor.maxY + PanelPlacement.gap + 20)
        }
    }
}
