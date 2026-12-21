import XCTest
@testable import MovieCutCore

/// カメラアンカー(フェーズ2-B)の焼き込み・可視区間・解除・分割・保存。
/// 合成トラック(既知の姿勢)で投影結果を検証する。
final class CameraAnchorTests: XCTestCase {

    /// 姿勢2つ+点1つのトラック。中心は centers、回転は rotations。
    private func track(centers: [Vec3], rotations: [Mat3]? = nil, point: Vec3 = Vec3(x: 0, y: 0, z: 4), times: [Double]? = nil) -> CameraTrack3D {
        var tr = CameraTrack3D()
        tr.intrinsics = CameraIntrinsics(fx: 1, fy: 1, cx: 0.5, cy: 0.5)
        tr.poses = centers.enumerated().map { i, c in
            CameraPoseSample(time: times?[i] ?? Double(i), pose: CameraPose(rotation: rotations?[i] ?? .identity, center: c))
        }
        tr.points = [CameraTrackPoint(id: "p0", position: point)]
        return tr
    }

    private func target(start: Double = 0, dur: Double = 1) -> Clip {
        var c = Clip()
        c.id = "tgt"; c.type = .text; c.start = start; c.duration = dur
        c.text = "あ"; c.fontSize = 80
        return c
    }

    private func info(_ tr: CameraTrack3D, withScale: Bool = false, withRotation: Bool = false) -> ClipCameraAnchor {
        let p = tr.points[0]
        return ClipCameraAnchor(anchor: [p.position.x, p.position.y, p.position.z],
                                sourcePointId: p.id, sourceClipId: "src",
                                withScale: withScale, withRotation: withRotation,
                                bakedFrom: 0, bakedTo: 0)
    }

    func testApplyBakesProjectedPosition() throws {
        // カメラが +x に 1 動く → 点は画面左へ 0.25 ずれる
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 1, y: 0, z: 0)])
        var c = target()
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr), track: tr, sourceStart: 0, to: &c))
        let a = try XCTUnwrap(c.cameraAnchor)
        XCTAssertEqual(a.bakedFrom, 0, accuracy: 1e-9)
        XCTAssertEqual(a.bakedTo, 1, accuracy: 1e-9)
        let xs = try XCTUnwrap(c.keyframes["x"])
        XCTAssertEqual(xs.first?.v ?? -1, 0.5, accuracy: 1e-6)
        XCTAssertEqual(xs.last?.v ?? -1, 0.25, accuracy: 1e-6)
        let ys = try XCTUnwrap(c.keyframes["y"])
        XCTAssertTrue(ys.allSatisfy { abs($0.v - 0.5) < 1e-6 })
        // 大きさ・回転は指定なしでは焼かない
        XCTAssertNil(c.keyframes["scale"])
        XCTAssertNil(c.keyframes["rotation"])
    }

    func testApplyWithScaleUsesDepthRatio() throws {
        // カメラが点に近づく(奥行き 4 → 2) → 大きさは 2 倍
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 0, y: 0, z: 2)])
        var c = target()
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr, withScale: true), track: tr, sourceStart: 0, to: &c))
        let ss = try XCTUnwrap(c.keyframes["scale"])
        XCTAssertEqual(ss.first?.v ?? -1, 1, accuracy: 1e-6)
        XCTAssertEqual(ss.last?.v ?? -1, 2, accuracy: 1e-6)
    }

    func testApplyWithRotationCancelsCameraRoll() throws {
        // カメラが +30° ロール → 対象は -30° で打ち消す
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 0, y: 0, z: 0)],
                       rotations: [.identity, .rotationZ(30 * .pi / 180)])
        var c = target()
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr, withRotation: true), track: tr, sourceStart: 0, to: &c))
        let rs = try XCTUnwrap(c.keyframes["rotation"])
        XCTAssertEqual(rs.first?.v ?? 999, 0, accuracy: 1e-4)
        XCTAssertEqual(rs.last?.v ?? 999, -30, accuracy: 1e-4)
    }

    func testRotationIsRelativeToReferencePose() throws {
        // 基準(区間の開始)も Rz(30°) で、終わりも同じ → 変化なしが正しい
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 0, y: 0, z: 0)],
                       rotations: [.rotationZ(30 * .pi / 180), .rotationZ(30 * .pi / 180)])
        var c = target()
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr, withRotation: true), track: tr, sourceStart: 0, to: &c))
        let rs = try XCTUnwrap(c.keyframes["rotation"])
        XCTAssertTrue(rs.allSatisfy { abs($0.v) < 1e-4 })
        // 基準 Rz(30°) → 終わり Rz(60°): カメラがさらに時計回り +30° → 対象は -30°
        let tr2 = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 0, y: 0, z: 0)],
                        rotations: [.rotationZ(30 * .pi / 180), .rotationZ(60 * .pi / 180)])
        var c2 = target()
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr2, withRotation: true), track: tr2, sourceStart: 0, to: &c2))
        let rs2 = try XCTUnwrap(c2.keyframes["rotation"])
        XCTAssertEqual(rs2.first?.v ?? 999, 0, accuracy: 1e-4)
        XCTAssertEqual(rs2.last?.v ?? 999, -30, accuracy: 1e-4)
    }

    func testVisibleRangeStopsWherePointLeavesView() throws {
        // カメラが点を通り過ぎる(奥行き 4 → -2): 後半は映らない
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 0, y: 0, z: 6)])
        var c = target()
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr), track: tr, sourceStart: 0, to: &c))
        let a = try XCTUnwrap(c.cameraAnchor)
        XCTAssertEqual(a.bakedFrom, 0, accuracy: 1e-9)
        XCTAssertLessThan(a.bakedTo, 1)
        XCTAssertGreaterThanOrEqual(a.bakedTo, 0.25)
        // 区間の終わりは「奥行きが 0 になる 2/3」付近
        XCTAssertEqual(a.bakedTo, 2.0 / 3.0, accuracy: 0.04)
    }

    func testApplyFailsWhenPointBehindCamera() {
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 1, y: 0, z: 0)], point: Vec3(x: 0, y: 0, z: -4))
        var c = target()
        XCTAssertFalse(CameraAnchorMath.apply(anchor: info(tr), track: tr, sourceStart: 0, to: &c))
        XCTAssertNil(c.cameraAnchor)
        XCTAssertNil(c.keyframes["x"])
    }

    func testApplyFailsWhenVisibleRangeTooShort() {
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 1, y: 0, z: 0)])
        var c = target(dur: 0.2)
        XCTAssertFalse(CameraAnchorMath.apply(anchor: info(tr), track: tr, sourceStart: 0, to: &c))
    }

    func testClearRestoresPreviousState() throws {
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 0, y: 0, z: 2)])
        var c = target()
        c.keyframes = ["x": [Keyframe(t: 0, v: 0.1), Keyframe(t: 1, v: 0.2)], "scale": [Keyframe(t: 0, v: 1.5)]]
        c.scale = 1.5
        c.positionPath = "spline"
        let before = c
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr, withScale: true), track: tr, sourceStart: 0, to: &c))
        XCTAssertNil(c.positionPath)
        XCTAssertTrue(CameraAnchorMath.clearAnchor(from: &c))
        XCTAssertNil(c.cameraAnchor)
        XCTAssertEqual(c.keyframes, before.keyframes)
        XCTAssertEqual(c.scale, before.scale)
        XCTAssertEqual(c.positionPath, "spline")
    }

    func testReapplyReproducesSameKeys() throws {
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 1, y: 0, z: 0)])
        var c = target()
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr), track: tr, sourceStart: 0, to: &c))
        let saved = try XCTUnwrap(c.cameraAnchor)
        let keysAfterFirst = c.keyframes
        _ = CameraAnchorMath.apply(anchor: saved, track: tr, sourceStart: 0, to: &c)
        XCTAssertEqual(c.keyframes, keysAfterFirst)
    }

    func testTimeConversionWithOffsetClips() throws {
        // 出典が 10 秒から、対象が 12 秒から始まる: トラック時刻はプロジェクト時刻 - 10
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 1, y: 0, z: 0)], times: [2, 3])
        var c = target(start: 12, dur: 1)
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr), track: tr, sourceStart: 10, to: &c))
        let xs = try XCTUnwrap(c.keyframes["x"])
        XCTAssertEqual(xs.first?.v ?? -1, 0.5, accuracy: 1e-6)
        XCTAssertEqual(xs.last?.v ?? -1, 0.25, accuracy: 1e-6)
    }

    func testAnchorInfoRoundTrip() throws {
        var a = info(track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 1, y: 0, z: 0)]), withScale: true)
        a.bakedFrom = 0.25; a.bakedTo = 0.75
        a.previousXKeys = [Keyframe(t: 0, v: 0.3)]
        a.previousStaticScale = 1.2
        let data = try JSONEncoder().encode(a)
        let back = try JSONDecoder().decode(ClipCameraAnchor.self, from: data)
        XCTAssertEqual(back, a)
        XCTAssertTrue(back.hasValid)
    }

    func testAnchorInfoValidity() {
        var a = info(track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 1, y: 0, z: 0)]))
        XCTAssertTrue(a.hasValid)
        a.anchor = [0, 0]
        XCTAssertFalse(a.hasValid)
        a.anchor = [0, 0, .nan]
        XCTAssertFalse(a.hasValid)
        a.anchor = [0, 0, 4]
        a.sourceClipId = ""
        XCTAssertFalse(a.hasValid)
    }

    func testSplitClearsRightHalfAnchor() throws {
        let tr = track(centers: [Vec3(x: 0, y: 0, z: 0), Vec3(x: 1, y: 0, z: 0)])
        var c = target(dur: 4)
        XCTAssertTrue(CameraAnchorMath.apply(anchor: info(tr), track: tr, sourceStart: 0, to: &c))
        let (left, right) = try XCTUnwrap(ClipEditing.split(c, at: 2))
        XCTAssertNotNil(left.cameraAnchor)
        XCTAssertNil(right.cameraAnchor)
        // 焼き込み済みキーは右半分にも残る
        XCTAssertNotNil(right.keyframes["x"])
    }
}
