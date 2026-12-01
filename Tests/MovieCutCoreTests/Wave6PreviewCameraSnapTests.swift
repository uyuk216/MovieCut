import XCTest
@testable import MovieCutCore

/// 第6波 B-4: カメラ使用時の吸着先(ガイドは画面固定なのでカメラの逆変換で移す。回り込みがあれば外す)。
final class Wave6PreviewCameraSnapTests: XCTestCase {
    let canvas = CGSize(width: 1000, height: 500)

    func testNoCameraIsUnchanged() {
        let a = PreviewSnap.targets(canvas: canvas, guides: [.center], otherBoxes: [])
        XCTAssertEqual(PreviewSnap.targets(canvas: canvas, guides: [.center], otherBoxes: [], camera: nil), a)
    }

    func testPannedCameraMovesGuideLines() {
        // カメラ位置 x = 0.25: 画面の中心線(x = 500)はカメラ前のキャンバスでは x = 250
        let cam = CameraState(x: 0.25, y: 0.5, targetX: 0.5, targetY: 0.5, orbit: 0, fov: CameraSettings.defaultFov)
        let t = PreviewSnap.targets(canvas: canvas, guides: [.center], otherBoxes: [], camera: cam)
        XCTAssertTrue(t.verticals.contains { abs($0 - 250) < 1e-6 }, "\(t.verticals)")
        XCTAssertTrue(t.verticals.contains { abs($0 - 500) < 1e-6 }, "キャンバスの中心は残る")
    }

    func testRotatedCameraDropsGuides() {
        let cam = CameraState(x: 0.25, y: 0.5, targetX: 0.5, targetY: 0.5, orbit: 20, fov: CameraSettings.defaultFov)
        let t = PreviewSnap.targets(canvas: canvas, guides: [.center], otherBoxes: [], camera: cam)
        XCTAssertEqual(t, PreviewSnap.targets(canvas: canvas, guides: [], otherBoxes: []))
    }
}
