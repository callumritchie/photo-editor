import XCTest
@testable import PhotoEditor

final class ZoomMathTests: XCTestCase {
    let full = CGSize(width: 6000, height: 4000)
    let vp = CGSize(width: 2000, height: 1200)

    func testFitLevelFitsTheLimitingAxis() {
        // 1200 high minus 2 x 32 px margin over 4000 px is the limit.
        XCTAssertEqual(ZoomMath.fitLevel(full: full, viewport: vp, inset: 32), (1200 - 64) / 4000, accuracy: 1e-9)
    }

    func testCentreIsClampedSoTheViewportStaysInsideThePhoto() {
        let c = ZoomMath.clampedCenter(full: full, viewport: vp, level: 1, center: CGPoint(x: 0, y: 1))
        XCTAssertEqual(c.x, 1000.0 / 6000, accuracy: 1e-9)
        XCTAssertEqual(c.y, 1 - 600.0 / 4000, accuracy: 1e-9)
    }

    func testWholePhotoVisibleCentresOnThatAxis() {
        let c = ZoomMath.clampedCenter(full: full, viewport: vp, level: 0.2, center: CGPoint(x: 0.1, y: 0.9))
        XCTAssertEqual(c.x, 0.5); XCTAssertEqual(c.y, 0.5)
    }

    func testZoomingKeepsThePointUnderTheAnchorFixed() {
        let anchor = CGSize(width: 300, height: -200)  // device px from the viewport centre
        let c0 = CGPoint(x: 0.4, y: 0.6)
        let c1 = ZoomMath.zoomedCenter(center: c0, from: 1, to: 2, anchor: anchor, full: full, viewport: vp)
        func pointUnder(_ c: CGPoint, _ level: CGFloat) -> CGPoint {
            CGPoint(x: c.x * full.width + anchor.width / level, y: c.y * full.height + anchor.height / level)
        }
        let a = pointUnder(c0, 1), b = pointUnder(c1, 2)
        XCTAssertEqual(a.x, b.x, accuracy: 1e-6); XCTAssertEqual(a.y, b.y, accuracy: 1e-6)
    }

    func testVisibleRectNeverLeavesThePhoto() {
        let r = ZoomMath.visibleRect(full: full, viewport: vp, level: 4, center: CGPoint(x: 1, y: 0))
        XCTAssertTrue(CGRect(origin: .zero, size: full).contains(r))
        XCTAssertEqual(r.width, 500); XCTAssertEqual(r.height, 300)
    }

    func testStepsMoveThroughTheMenuLevelsAndBackToFit() {
        XCTAssertEqual(ZoomMath.step(from: 0.3, fit: 0.3, direction: 1), 0.5)
        XCTAssertEqual(ZoomMath.step(from: 1, fit: 0.3, direction: 1), 2)
        XCTAssertEqual(ZoomMath.step(from: 8, fit: 0.3, direction: 1), 8)
        XCTAssertEqual(ZoomMath.step(from: 1, fit: 0.3, direction: -1), 0.5)
        XCTAssertNil(ZoomMath.step(from: 0.5, fit: 0.3, direction: -1))
        XCTAssertNil(ZoomMath.step(from: 0.5, fit: 0.6, direction: -1))
    }
}
