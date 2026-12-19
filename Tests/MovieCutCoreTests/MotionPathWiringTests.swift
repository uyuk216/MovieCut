import Foundation
import XCTest
@testable import MovieCutCore

/// 空間モーションパス第1段の残り: 形式キー(positionPath)の往復と、描画評価への配線、
/// 焼き込み適用時の経路モード解除を確かめる。経路サンプリングそのものは MotionPathTests。
final class MotionPathWiringTests: XCTestCase {
    private func lShapedClip() -> Clip {
        var c = Clip()
        c.id = "path"
        c.type = .image
        c.start = 0
        c.duration = 3
        c.keyframes = [
            "x": [Keyframe(t: 0, v: 0), Keyframe(t: 1, v: 1), Keyframe(t: 2, v: 1), Keyframe(t: 3, v: 2)],
            "y": [Keyframe(t: 0, v: 0), Keyframe(t: 1, v: 0), Keyframe(t: 2, v: 1), Keyframe(t: 3, v: 1)],
        ]
        return c
    }

    // MARK: 形式キー

    func testPositionPathSplineRoundTrips() throws {
        var c = lShapedClip()
        c.positionPath = "spline"
        let data = try JSONEncoder().encode(c)
        let json = String(data: data, encoding: .utf8)!
        XCTAssertTrue(json.contains("\"positionPath\":\"spline\""), json)
        let back = try JSONDecoder().decode(Clip.self, from: data)
        XCTAssertEqual(back.positionPath, "spline")
        XCTAssertEqual(back, c)
    }

    func testPositionPathAbsentByDefault() throws {
        let data = try JSONEncoder().encode(lShapedClip())
        let json = String(data: data, encoding: .utf8)!
        XCTAssertFalse(json.contains("positionPath"), json)
    }

    func testUnknownPositionPathIsPreservedVerbatim() throws {
        let src = #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":"bezier"}"#
        let c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        XCTAssertNil(c.positionPath, "未知の値は経路モードとして読まない")
        let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        XCTAssertTrue(written.contains("\"positionPath\":\"bezier\""), written)
    }

    func testWrongTypedPositionPathIsPreservedVerbatim() throws {
        let src = #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":42}"#
        let c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        XCTAssertNil(c.positionPath)
        let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        XCTAssertTrue(written.contains("\"positionPath\":42"), written)
    }

    // MARK: 評価の配線

    func testSplineModeLeavesTheChord() {
        var c = lShapedClip()
        c.positionPath = "spline"
        // MotionPathTests.testCurveLeavesTheChord と同じ形: 角の区間では弦(x = 1)から外へ膨らむ
        let p = Animation.position(in: c, at: 1.25)
        XCTAssertGreaterThan(p.x, 1.02)
        XCTAssertLessThan(p.x, 1.1)
        // value(of:) も対評価と同じ値を返す
        XCTAssertEqual(Animation.value(of: "x", in: c, at: 1.25), p.x, accuracy: 1e-12)
        XCTAssertEqual(Animation.value(of: "y", in: c, at: 1.25), p.y, accuracy: 1e-12)
    }

    func testNoModeMatchesAxisEvaluation() {
        let c = lShapedClip()
        let p = Animation.position(in: c, at: 1.25)
        XCTAssertEqual(p.x, 1.0, accuracy: 1e-12, "従来の軸別線形補間")
        XCTAssertEqual(p.y, 0.25, accuracy: 1e-12)
    }

    func testSplineModePassesThroughControlPoints() {
        var c = lShapedClip()
        c.positionPath = "spline"
        for (t, x, y) in [(0.0, 0.0, 0.0), (1.0, 1.0, 0.0), (2.0, 1.0, 1.0), (3.0, 2.0, 1.0)] {
            let p = Animation.position(in: c, at: t)
            XCTAssertEqual(p.x, x, accuracy: 1e-9, "t=\(t)")
            XCTAssertEqual(p.y, y, accuracy: 1e-9, "t=\(t)")
        }
    }

    func testSplineModeWithSingleAxisKeys() {
        var c = Clip()
        c.type = .image
        c.x = 0.5
        c.y = 0.25
        c.keyframes = ["x": [Keyframe(t: 0, v: 0), Keyframe(t: 2, v: 2)]]
        c.positionPath = "spline"
        let p = Animation.position(in: c, at: 1)
        XCTAssertEqual(p.x, 1, accuracy: 1e-9, "1軸だけでも経路として引ける(直線)")
        XCTAssertEqual(p.y, 0.25, accuracy: 1e-12, "キー無しの軸は設定値のまま")
    }

    // MARK: 焼き込みで経路モード解除

    func testOtioRoundTripsPositionPath() throws {
        var c = Clip(); c.type = .video; c.src = "/m/a.mp4"; c.start = 0; c.duration = 3
        c.positionPath = "spline"
        var t = Track(name: "V"); t.clips = [c]
        var p = Project(); p.tracks = [t]
        let out = OtioExporter.export(project: p)
        let back = try OtioImporter.parse(data: out.data).project.tracks[0].clips[0]
        XCTAssertEqual(back.positionPath, "spline")
    }

    // null は「キー無し」と同じ扱いで、書き戻さない(Windows の presentNonNull と一致)
    func testNullPositionPathIsTreatedAsAbsent() throws {
        let src = #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":null}"#
        let c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        XCTAssertNil(c.positionPath)
        let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        XCTAssertFalse(written.contains("positionPath"), written)
    }

    func testSplineModeWithDifferentAxisTimes() {
        var c = Clip()
        c.type = .image
        c.start = 0
        c.duration = 3
        c.keyframes = [
            "x": [Keyframe(t: 0, v: 0), Keyframe(t: 2, v: 2)],
            "y": [Keyframe(t: 1, v: 10), Keyframe(t: 3, v: 30)],
        ]
        c.positionPath = "spline"
        // 制御点は和集合の時刻に立つ: (0,(0,10)) (1,(1,10)) (2,(2,20)) (3,(2,30))
        let p1 = Animation.position(in: c, at: 1)
        XCTAssertEqual(p1.y, 10, accuracy: 1e-9, "y のキー時刻では y がその値")
        XCTAssertEqual(p1.x, 1, accuracy: 1e-9, "x は軸別評価で 1")
        let p2 = Animation.position(in: c, at: 2)
        XCTAssertEqual(p2.x, 2, accuracy: 1e-9)
        XCTAssertEqual(p2.y, 20, accuracy: 1e-9, "y は軸別評価で 20")
    }

    func testAutoReframeApplyClearsPositionPath() throws {
        let samples = (0...10).map { SubjectSample(t: Double($0) / 5, rects: [CGRect(x: 0.6, y: 0.4, width: 0.1, height: 0.2)]) }
        let plan = try XCTUnwrap(AutoReframe.plan(samples: samples, sourceWidth: 1920, sourceHeight: 1080))
        var c = lShapedClip()
        c.positionPath = "spline"
        AutoReframe.apply(plan, to: &c)
        XCTAssertNil(c.positionPath, "リフレーム結果は軸別キーなので経路モードを解除")
        XCTAssertEqual(c.keyframes["x"]?.count, plan.keys.count, "x キー列は計画で置き換わっている")
    }

    func testAutoReframeClearedPositionPathIsNotWritten() throws {
        let samples = (0...10).map { SubjectSample(t: Double($0) / 5, rects: [CGRect(x: 0.6, y: 0.4, width: 0.1, height: 0.2)]) }
        let plan = try XCTUnwrap(AutoReframe.plan(samples: samples, sourceWidth: 1920, sourceHeight: 1080))
        var c = lShapedClip()
        c.positionPath = "spline"
        AutoReframe.apply(plan, to: &c)
        let json = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        XCTAssertFalse(json.contains("positionPath"), json)
    }

    func testAutoReframePreservesUnknownPositionPathInExtra() throws {
        // 未知値は typed ではなく extra に保持される。typed の解除では消さない(焼き込み系の既存方針 (v) と同じ)
        let src = #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":"bezier"}"#
        var c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        XCTAssertNil(c.positionPath)
        let samples = (0...10).map { SubjectSample(t: Double($0) / 5, rects: [CGRect(x: 0.6, y: 0.4, width: 0.1, height: 0.2)]) }
        let plan = try XCTUnwrap(AutoReframe.plan(samples: samples, sourceWidth: 1920, sourceHeight: 1080))
        AutoReframe.apply(plan, to: &c)
        let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        XCTAssertTrue(written.contains("\"positionPath\":\"bezier\""), written)
    }

    func testClipFollowBakeClearsPositionPath() {
        var parent = Clip()
        parent.id = "parent"; parent.type = .image; parent.start = 0; parent.duration = 4
        parent.x = 0.8; parent.y = 0.7; parent.scale = 1; parent.rotation = 0
        var child = Clip()
        child.id = "child"; child.type = .image; child.start = 0; child.duration = 4
        child.x = 0.25; child.y = 0.4; child.scale = 1; child.rotation = 0
        child.positionPath = "spline"
        let f = ClipFollowMath.makeFollow(follower: child, source: parent, followScale: false, followRotation: false)
        XCTAssertTrue(ClipFollowMath.apply(follow: f, source: parent, to: &child))
        XCTAssertNil(child.positionPath, "焼き込み後は軸別キーになるので経路モードを解除")
        XCTAssertNotNil(child.follow)
    }

    func testObjectTrackingApplyClearsPositionPath() {
        let rects = (0...10).map { i -> CGRect? in
            CGRect(x: 0.4 + 0.01 * Double(i), y: 0.4, width: 0.2, height: 0.2)
        }
        let startRect = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        let track = ObjectTracking.makeTrack(sourceClipId: "src", startRect: startRect, rects: rects)!
        var c = Clip()
        c.type = .image; c.start = 0; c.duration = 1; c.x = 0.3; c.y = 0.4; c.scale = 1
        c.positionPath = "spline"
        XCTAssertTrue(ObjectTracking.apply(track: track, to: &c))
        XCTAssertNil(c.positionPath)
    }
}
