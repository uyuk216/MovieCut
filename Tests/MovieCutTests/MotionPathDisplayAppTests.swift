import XCTest
import MovieCutCore
@testable import MovieCut

/// モーションパス第2段・第2歩（経路表示）と第3歩（制御点ドラッグ）の配線。
/// 表示データは overlayTarget が作り、ドラッグは Core の MotionPathEditing へ
/// 委譲されること、Undo が 1 回分になることを確かめる。見た目（色・配置）の
/// 目視確認は対話セッション側の滞留分。
@MainActor
final class MotionPathDisplayAppTests: XCTestCase {

    private func writeSolid() throws -> String {
        let n = 64
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0.9, green: 0.3, blue: 0.2, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: n, height: n))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mp-\(UUID().uuidString).png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, c.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url.path
    }

    /// 1280×720。経路モードの画像 1 つ。制御点は t=0 (0.2, 0.3) と t=2 (0.6, 0.7)。
    private func model(duration: Double = 4, path: Bool = true, start: Double = 0) throws -> ProjectModel {
        var p = Project.new()
        p.width = 1280; p.height = 720; p.characters = []
        var c = Clip(); c.id = "p"; c.type = .image; c.src = try writeSolid()
        c.start = start; c.duration = duration; c.x = 0.5; c.y = 0.5; c.scale = 0.5
        if path { c.positionPath = "spline" }
        c.keyframes = [
            "x": [Keyframe(t: 0, v: 0.2), Keyframe(t: 2, v: 0.6)],
            "y": [Keyframe(t: 0, v: 0.3), Keyframe(t: 2, v: 0.7)],
        ]
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.selectedClipId = "p"
        m.currentTime = 1
        return m
    }

    private func overlay(_ m: ProjectModel, time: Double) -> PreviewOverlayTarget? {
        PreviewView.overlayTarget(model: m, project: m.project, time: time, assets: m.assets)
    }

    // MARK: 表示データ

    func testOverlayIncludesPathThroughControlPoints() throws {
        let m = try model()
        let o = try XCTUnwrap(overlay(m, time: 1))
        XCTAssertEqual(o.motionPathPoints.count, 2)
        XCTAssertEqual(o.motionPathPoints.map { $0.t }, [0, 2])
        XCTAssertGreaterThanOrEqual(o.motionPathLine.count, 2)
        // 折れ線は制御点を必ず通る（制御点の中心と一致する点を含む）
        for ref in o.motionPathPoints {
            XCTAssertTrue(o.motionPathLine.contains {
                abs($0.x - ref.point.x) < 1e-6 && abs($0.y - ref.point.y) < 1e-6
            }, "折れ線が制御点 t=\(ref.t) を通っていない")
        }
        // 制御点の中心は位置値 × キャンバス寸法
        XCTAssertEqual(o.motionPathPoints[0].point.x, 0.2 * 1280, accuracy: 1e-6)
        XCTAssertEqual(o.motionPathPoints[0].point.y, 0.3 * 720, accuracy: 1e-6)
        XCTAssertEqual(o.motionPathPoints[1].point.x, 0.6 * 1280, accuracy: 1e-6)
        // 再生ヘッド（t=1）はどの制御点にも一致しない
        XCTAssertNil(o.motionPathCurrentIndex)
    }

    func testCurrentIndexMatchesPlayhead() throws {
        let m = try model()
        m.currentTime = 2
        let o = try XCTUnwrap(overlay(m, time: 2))
        XCTAssertEqual(o.motionPathCurrentIndex, 1)
    }

    func testNoPathDataWhenNotPathMode() throws {
        let m = try model(path: false)
        let o = try XCTUnwrap(overlay(m, time: 1))
        XCTAssertTrue(o.motionPathLine.isEmpty)
        XCTAssertTrue(o.motionPathPoints.isEmpty)
        XCTAssertNil(o.motionPathCurrentIndex)
    }

    /// 区間外の制御点は描画・ドラッグの対象外（トリムで duration が短いケース）。
    func testOutOfRangeControlPointsExcluded() throws {
        let m = try model(duration: 1)   // 制御点 t=2 は区間外
        let o = try XCTUnwrap(overlay(m, time: 0.5))
        XCTAssertTrue(o.motionPathPoints.isEmpty)   // 区間内が 1 点だけでは出さない
        XCTAssertTrue(o.motionPathLine.isEmpty)
    }

    // MARK: ドラッグ

    private func makePreview(_ m: ProjectModel) -> PreviewCanvasView {
        let v = PreviewCanvasView()
        v.frame = NSRect(x: 0, y: 0, width: 640, height: 400)
        v.model = m
        v.setPlaceholder(project: m.project)
        v.layoutSubtreeIfNeeded(); v.layout()
        v.updateOverlay(overlay(m, time: m.currentTime))
        return v
    }

    func testDragMovesControlPointAsSingleUndo() throws {
        PreviewSnapStore.set(false)
        let m = try model()
        let v = makePreview(m)
        let o = try XCTUnwrap(v.overlay)
        let ref = o.motionPathPoints[1]   // t=2 (0.6, 0.7)
        let startView = v.viewPoint(ref.point, canvas: o.canvas)
        XCTAssertTrue(v.beginManipulation(atViewPoint: startView))
        // キャンバスで (+128, +72) = 位置値で (+0.1, +0.1) へ
        let target = CGPoint(x: ref.point.x + 128, y: ref.point.y + 72)
        v.dragManipulation(toViewPoint: v.viewPoint(target, canvas: o.canvas))
        v.endManipulation()
        let c = try XCTUnwrap(m.clip("p"))
        XCTAssertEqual(c.keyframes["x"]?.first(where: { $0.t == 2 })?.v ?? .nan, 0.7, accuracy: 1e-6)
        XCTAssertEqual(c.keyframes["y"]?.first(where: { $0.t == 2 })?.v ?? .nan, 0.8, accuracy: 1e-6)
        XCTAssertEqual(c.positionPath, "spline")
        // キー時刻は増えない・減らない（制御点の時刻列は不変）
        XCTAssertEqual(c.keyframes["x"]?.map { $0.t }, [0, 2])
        XCTAssertEqual(c.keyframes["y"]?.map { $0.t }, [0, 2])
        // Undo は 1 回でドラッグ前に戻る
        m.effectiveUndoManager.undo()
        let back = try XCTUnwrap(m.clip("p"))
        XCTAssertEqual(back.keyframes["x"]?.first(where: { $0.t == 2 })?.v, 0.6)
        XCTAssertEqual(back.keyframes["y"]?.first(where: { $0.t == 2 })?.v, 0.7)
    }

    /// クリップの開始が 0 でなくても、制御点の位置と現在制御点の一致は
    /// クリップ相対の時刻で揃う（絶対時刻との取り違え防止）。
    func testNonZeroStartUsesClipRelativeTimes() throws {
        let m = try model(start: 2)
        m.currentTime = 4   // 相対 2 = 制御点 t=2
        let o = try XCTUnwrap(overlay(m, time: 4))
        XCTAssertEqual(o.motionPathPoints.map { $0.t }, [0, 2])
        XCTAssertEqual(o.motionPathPoints[1].point.x, 0.6 * 1280, accuracy: 1e-6)
        XCTAssertEqual(o.motionPathPoints[1].point.y, 0.7 * 720, accuracy: 1e-6)
        XCTAssertEqual(o.motionPathCurrentIndex, 1)
    }

    /// カメラ拡大（zoom ≠ 1）でも制御点はポインタに追従する: 画面で 64pt の
    /// 移動は、キャンバスでは拡大のぶんだけ小さい移動になる（枠ドラッグと同じ）。
    func testDragUnderZoomFollowsPointer() throws {
        PreviewSnapStore.set(false)
        let m = try model()
        var cam = CameraSettings(); cam.x = 0.5; cam.targetX = 0.5; cam.y = 0.5; cam.targetY = 0.5; cam.fov = 30
        m.project.camera = cam
        let v = makePreview(m)
        let zoom = try XCTUnwrap(m.project.camera).state(at: 1).zoom
        XCTAssertGreaterThan(zoom, 1)
        let o = try XCTUnwrap(v.overlay)
        let ref = o.motionPathPoints[1]   // t=2 (0.6, 0.7)
        let startView = v.viewPoint(ref.point, canvas: o.canvas)
        XCTAssertTrue(v.beginManipulation(atViewPoint: startView))
        v.dragManipulation(toViewPoint: CGPoint(x: startView.x + 64, y: startView.y))
        v.endManipulation()
        let f = v.frameForTest
        let c = try XCTUnwrap(m.clip("p"))
        XCTAssertEqual(c.keyframes["x"]?.first(where: { $0.t == 2 })?.v ?? .nan,
                       0.6 + 64 / Double(f.width) / zoom, accuracy: 1e-6)
        XCTAssertEqual(c.keyframes["y"]?.first(where: { $0.t == 2 })?.v, 0.7)
    }

    /// 制御点の無い場所を押しても経路ドラッグは始まらない（通常の枠ドラッグ側）。
    func testDragAwayFromControlPointsDoesNotStartPathDrag() throws {
        PreviewSnapStore.set(false)
        let m = try model()
        let v = makePreview(m)
        let o = try XCTUnwrap(v.overlay)
        // 枠の外・制御点からも遠い場所（キャンバス左上）
        let far = v.viewPoint(CGPoint(x: 30, y: 30), canvas: o.canvas)
        XCTAssertFalse(v.beginManipulation(atViewPoint: far))
        XCTAssertNil(v.manipulation?.motionPath)
    }
}
