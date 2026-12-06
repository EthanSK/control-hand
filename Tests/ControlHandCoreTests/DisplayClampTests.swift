// Unit tests for keeping the pointer on real displays, in CoreGraphics global coordinates
// (top-left origin, y down). Run with scripts/test.sh. — Claude Opus 5.5
import CoreGraphics
import Testing
@testable import ControlHandCore

struct DisplayClampTests {
    private let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
    /// An external display to the right, taller and raised above the main display's top edge. — Claude Opus 5.5
    private let external = CGRect(x: 1512, y: -400, width: 2560, height: 1440)
    /// A display to the left, which has negative x. — Claude Opus 5.5
    private let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)

    @Test func pointOnADisplayIsUnchanged() {
        let point = CGPoint(x: 2000, y: -300)
        #expect(DisplayClamp.clamp(point, toDisplays: [main, external]) == point)
    }

    @Test func pointPastTheEdgeStopsAtTheLastPixel() {
        #expect(DisplayClamp.clamp(CGPoint(x: 1600, y: 500), toDisplays: [main]) == CGPoint(x: 1511, y: 500))
        #expect(DisplayClamp.clamp(CGPoint(x: 500, y: 1200), toDisplays: [main]) == CGPoint(x: 500, y: 981))
    }

    @Test func gapBetweenDisplaysClampsToNearestDisplay() {
        // Above the main display, left of the raised external one: nearest is the main top edge.
        #expect(DisplayClamp.clamp(CGPoint(x: 100, y: -50), toDisplays: [main, external]) == CGPoint(x: 100, y: 0))
        // Just left of the external display's raised part: nearest is its left edge.
        #expect(DisplayClamp.clamp(CGPoint(x: 1500, y: -300), toDisplays: [main, external]) == CGPoint(x: 1512, y: -300))
    }

    @Test func negativeCoordinatesWork() {
        #expect(DisplayClamp.clamp(CGPoint(x: -100, y: 500), toDisplays: [main, left]) == CGPoint(x: -100, y: 500))
        #expect(DisplayClamp.clamp(CGPoint(x: -2000, y: 500), toDisplays: [main, left]) == CGPoint(x: -1920, y: 500))
    }

    @Test func noDisplaysLeavesPointAlone() {
        #expect(DisplayClamp.clamp(CGPoint(x: 5, y: 5), toDisplays: []) == CGPoint(x: 5, y: 5))
    }
}
