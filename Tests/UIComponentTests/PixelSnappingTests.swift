import Testing
import UIKit
@testable import UIComponent

@Suite("Pixel Snapping Tests")
@MainActor
struct PixelSnappingTests {
    @Test func testOriginGoesToNearestPixel() {
        let frame = CGRect(x: 10.2, y: 10.3, width: 38, height: 38).snappedToPixels(scale: 2)
        #expect(frame == CGRect(x: 10, y: 10.5, width: 38, height: 38))
    }

    @Test func testSizeRoundsUpToWholePixels() {
        let frame = CGRect(x: 0, y: 0, width: 20.1, height: 20.29).snappedToPixels(scale: 3)
        #expect(abs(frame.width - 61.0 / 3) < 0.0001)
        #expect(abs(frame.height - 61.0 / 3) < 0.0001)
    }

    @Test func testSizeJustOverAPixelKeepsThatPixel() {
        let frame = CGRect(x: 0, y: 0, width: 38.0000001, height: 38).snappedToPixels(scale: 2)
        #expect(frame.size == CGSize(width: 38, height: 38))
    }

    @Test func testAlignedFrameIsUnchanged() {
        let frame = CGRect(x: 1.5, y: 2, width: 20.5, height: 7)
        #expect(frame.snappedToPixels(scale: 2) == frame)
    }

    @Test func testOffByDefault() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(!ComponentEngine.defaultSnapsToPixels)
        #expect(!view.componentEngine.snapsToPixels)
        view.componentEngine.component = VStack {
            Space(height: 10.3)
            Space(width: 20, height: 20).view().id("square")
        }
        view.layoutIfNeeded()
        #expect(view.componentEngine.visibleView(id: "square")?.frame == CGRect(x: 0, y: 10.3, width: 20, height: 20))
    }

    @Test func testSnapsViewsUnderAFractionalItem() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let view = UIView(frame: window.bounds)
        window.addSubview(view)
        let scale = window.screen.scale
        view.componentEngine.snapsToPixels = true
        view.componentEngine.component = VStack {
            Space(height: 10.3)
            Space(width: 20.1, height: 20).view().id("square")
        }
        view.layoutIfNeeded()
        let frame = try #require(view.componentEngine.visibleView(id: "square")?.frame)
        // A view's frame comes back through its center and bounds, so it can differ in the last bits.
        let expected = CGRect(x: 0, y: 10.3, width: 20.1, height: 20).snappedToPixels(scale: scale)
        #expect(abs(frame.minY - expected.minY) < 0.0001 && abs(frame.width - expected.width) < 0.0001, "\(frame) at \(scale)x")
        #expect(abs((frame.minY * scale).rounded() - frame.minY * scale) < 0.0001)
        #expect(frame.width >= 20.1)
    }
}
