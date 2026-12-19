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

    // MARK: 置換系の書き手の経路モード解除(ラウンド6: 全数調査の「要」)

    func testAnimationPresetSlideClearsPositionPath() {
        var c = lShapedClip()
        c.positionPath = "spline"
        XCTAssertTrue(AnimationPreset.slideFromLeft.apply(to: &c))
        XCTAssertNil(c.positionPath, "x のキー列を置き換えたら経路モードを解除(片軸置換でも両軸分)")
        XCTAssertEqual(c.keyframes["x"]?.count, 2)
        XCTAssertEqual(c.keyframes["y"]?.count, 4, "y のキー列は元のまま(解除はモードだけ)")
    }

    func testAnimationPresetKenBurnsClearsPositionPath() {
        var c = lShapedClip()
        c.positionPath = "spline"
        XCTAssertTrue(AnimationPreset.kenBurns.apply(to: &c))
        XCTAssertNil(c.positionPath)
    }

    func testAnimationPresetWithoutXYKeepsPositionPath() {
        var c = lShapedClip()
        c.positionPath = "spline"
        XCTAssertTrue(AnimationPreset.zoomIn.apply(to: &c))
        XCTAssertEqual(c.positionPath, "spline", "scale だけのプリセットは x/y に触らないので解除しない")
        XCTAssertTrue(AnimationPreset.spinIn.apply(to: &c))
        XCTAssertEqual(c.positionPath, "spline", "rotation/scale/opacity だけでも解除しない")
    }

    func testBeatShakeClearsPositionPath() {
        var c = lShapedClip()
        c.positionPath = "spline"
        let r = BeatKeyframes.applyShake(to: &c)
        guard case .applied = r else { return XCTFail("シェイクが適用されるはず: \(r)") }
        XCTAssertNil(c.positionPath, "x/y のキー列を置き換えたら経路モードを解除")
    }

    func testBeatShakeRotationOnlyKeepsPositionPath() {
        var c = lShapedClip()
        c.positionPath = "spline"
        let r = BeatKeyframes.applyShake(to: &c, options: BeatKeyframes.ShakeOptions(amplitude: 0, rotationDegrees: 10))
        guard case .applied = r else { return XCTFail("回転シェイクが適用されるはず: \(r)") }
        XCTAssertEqual(c.positionPath, "spline", "回転だけのシェイクは x/y に触らないので解除しない")
    }

    func testEntrancePresetKeyframesSlideClearsPositionPath() throws {
        let p = try XCTUnwrap(EntrancePresets.preset(id: "screenLeft"))
        var c = lShapedClip()
        c.positionPath = "spline"
        XCTAssertTrue(EntrancePresets.applyAsKeyframes(p, edge: .in, to: &c))
        XCTAssertNil(c.positionPath, "x のキー列を置き換えたら経路モードを解除")
        XCTAssertNotNil(c.keyframes["x"])
    }

    func testEntrancePresetKeyframesFadeKeepsPositionPath() throws {
        let p = try XCTUnwrap(EntrancePresets.preset(id: "fade"))
        var c = lShapedClip()
        c.positionPath = "spline"
        XCTAssertTrue(EntrancePresets.applyAsKeyframes(p, edge: .in, to: &c))
        XCTAssertEqual(c.positionPath, "spline", "opacity だけのプリセットは x/y に触らないので解除しない")
    }

    func testItemTemplateApplyCopiesPositionPathMode() {
        var src = lShapedClip()
        src.positionPath = "spline"
        let tpl = ItemTemplate(id: "t1", name: "t1", clip: src)
        var dst = lShapedClip()
        XCTAssertTrue(tpl.apply(to: &dst))
        XCTAssertEqual(dst.positionPath, "spline", "キー列ごと写すので経路モードもテンプレート側に合わせる")
        XCTAssertEqual(dst.keyframes, src.keyframes)
    }

    func testItemTemplateApplyWithoutModeClearsTargetMode() {
        let tpl = ItemTemplate(id: "t2", name: "t2", clip: lShapedClip())
        var dst = lShapedClip()
        dst.positionPath = "spline"
        XCTAssertTrue(tpl.apply(to: &dst))
        XCTAssertNil(dst.positionPath, "テンプレートが経路モードでなければ、対象のモードは残さない(写したキーが経路として再解釈される)")
    }

    func testItemTemplateSplineOverUnknownExtraWritesPositionPathOnce() throws {
        // 対象が未知値 "bezier" を extra に保持し、テンプレートが "spline" の場合:
        // 適用後は typed が "spline" になり、書き出しで positionPath は1回だけ・"spline" で出る(二重書きにならない)
        let src = #"{"id":"u","type":"image","start":0,"duration":3,"offset":0,"positionPath":"bezier"}"#
        var dst = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        XCTAssertNil(dst.positionPath)
        var tplClip = lShapedClip()
        tplClip.positionPath = "spline"
        let tpl = ItemTemplate(id: "t3", name: "t3", clip: tplClip)
        XCTAssertTrue(tpl.apply(to: &dst))
        XCTAssertEqual(dst.positionPath, "spline")
        let written = String(data: try JSONEncoder().encode(dst), encoding: .utf8)!
        let occurrences = written.components(separatedBy: "\"positionPath\"").count - 1
        XCTAssertEqual(occurrences, 1, written)
        XCTAssertTrue(written.contains("\"positionPath\":\"spline\""), written)
    }

    func testItemTemplateTypeMismatchLeavesPositionPath() {
        let tpl = ItemTemplate(id: "t4", name: "t4", clip: lShapedClip())
        var dst = lShapedClip()
        dst.type = .text
        dst.positionPath = "spline"
        XCTAssertFalse(tpl.apply(to: &dst), "種類が違うクリップには何もしない")
        XCTAssertEqual(dst.positionPath, "spline")
    }

    func testBeatShakeReplacesXYKeyLists() {
        var c = lShapedClip()
        c.positionPath = "spline"
        let beforeX = c.keyframes["x"]
        let r = BeatKeyframes.applyShake(to: &c)
        guard case .applied(let keys) = r else { return XCTFail("シェイクが適用されるはず: \(r)") }
        XCTAssertTrue(keys > 0)
        XCTAssertNotEqual(c.keyframes["x"], beforeX, "x のキー列が実際にシェイクの列へ置き換わっている")
        XCTAssertEqual(c.keyframes["x"]?.count, c.keyframes["y"]?.count)
    }

    func testEntrancePresetKeyframesSlideOutClearsPositionPath() throws {
        let p = try XCTUnwrap(EntrancePresets.preset(id: "screenRight"))
        var c = lShapedClip()
        c.positionPath = "spline"
        XCTAssertTrue(EntrancePresets.applyAsKeyframes(p, edge: .out, to: &c))
        XCTAssertNil(c.positionPath, "退場側(.out)でも x のキー列を置き換えたら解除")
    }

    // MARK: 二重書き・未知値の往復(ラウンド6: 観点 (iii)〜(viii))

    func testDoubleWriteModelStateTypedSplineOverUnknownExtra() throws {
        // (iii) モデル状態テスト: extra に "bezier" を保持したまま typed に
        // "spline" を代入してエンコードすると、positionPath は1回だけ・"spline" で出る
        let src = #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":"bezier"}"#
        var c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        XCTAssertNil(c.positionPath)
        XCTAssertNotNil(c.extra["positionPath"])
        c.positionPath = "spline"
        let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        let occurrences = written.components(separatedBy: "\"positionPath\"").count - 1
        XCTAssertEqual(occurrences, 1, written)
        XCTAssertTrue(written.contains("\"positionPath\":\"spline\""), written)
    }

    func testClearedSplineDoesNotReviveFromExtra() throws {
        // (iv) "spline" を解除したあとの再書き出しでキーは出ず、extra からも復活しない
        let src = #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":"spline"}"#
        var c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        XCTAssertEqual(c.positionPath, "spline")
        c.positionPath = nil
        let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        XCTAssertFalse(written.contains("positionPath"), written)
        let back = try JSONDecoder().decode(Clip.self, from: Data(written.utf8))
        XCTAssertNil(back.positionPath)
        XCTAssertNil(back.extra["positionPath"])
    }

    func testUnknownValueSurvivesPresetApply() throws {
        // (v) 未知値を保持したままの焼き込み・置換系適用でも未知値は保持される(プリセットで確認)
        let src = #"{"id":"u","type":"image","start":0,"duration":2,"offset":0,"positionPath":"bezier"}"#
        var c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        XCTAssertTrue(AnimationPreset.slideFromLeft.apply(to: &c))
        XCTAssertNil(c.positionPath)
        let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        XCTAssertTrue(written.contains("\"positionPath\":\"bezier\""), written)
    }

    func testPositionPathSpellingAndTypeVariantsArePreserved() throws {
        // (vi) 値の型・表記の揺れは extra に損失なく入る。"spline" 完全一致だけが有効値
        for raw in ["\"Spline\"", "\" spline \"", "\"spline \"", "[1,2]", "{\"a\":1}", "true"] {
            let src = "{\"id\":\"u\",\"type\":\"image\",\"start\":0,\"duration\":1,\"offset\":0,\"positionPath\":\(raw)}"
            let c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
            XCTAssertNil(c.positionPath, "\(raw) は有効値として読まない")
            let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
            XCTAssertTrue(written.contains("\"positionPath\":\(raw)"), "\(raw) が原文のまま書き戻される: \(written)")
        }
    }

    func testDuplicatePositionPathKeysInOneObject() throws {
        // (vii) 同名キー2つの JSON の不変条件: どちらの値が勝っても、
        // 書き出しでキーは1回だけ出て、値は2つのうちどちらかであり、
        // 読み書きで壊れないこと(勝敗そのものは次の観測テスト側)。
        for src in [
            #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":"bezier","positionPath":"spline"}"#,
            #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":"spline","positionPath":"bezier"}"#,
        ] {
            let c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
            let effective = c.positionPath ?? (c.extra["positionPath"] == .string("bezier") ? "bezier" : nil)
            XCTAssertTrue(effective == "spline" || effective == "bezier", "値は2つのうちどちらか: \(src)")
            let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
            let occurrences = written.components(separatedBy: "\"positionPath\"").count - 1
            XCTAssertEqual(occurrences, 1, written)
        }
    }

    func testDuplicatePositionPathKeysObservedWinner() throws {
        // (vii・観測) 同名キー2つの勝敗は JSON 仕様では未規定で、
        // ここで固定するのは Foundation 実装の観測結果であり仕様では
        // ない(2026-12-20 実測: 先勝ち)。土台の実装が変われば観測も
        // 変わりうる。その場合は不変条件テスト側が本体なので、
        // こちらは観測の更新として直すこと。
        let src = #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":"bezier","positionPath":"spline"}"#
        let c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        XCTAssertNil(c.positionPath, "先の \"bezier\" が勝つので有効値にはならない")
        XCTAssertEqual(c.extra["positionPath"], .string("bezier"))
        let src2 = #"{"id":"u","type":"image","start":0,"duration":1,"offset":0,"positionPath":"spline","positionPath":"bezier"}"#
        let c2 = try JSONDecoder().decode(Clip.self, from: Data(src2.utf8))
        XCTAssertEqual(c2.positionPath, "spline")
        XCTAssertNil(c2.extra["positionPath"])
    }

    func testNestedClipPositionPathRoundTrips() throws {
        // (viii) compound の内側のクリップでも同じデコード経路を通り、未知値が保持される
        let src = #"{"id":"p","type":"compound","start":0,"duration":2,"offset":0,"tracks":[{"id":"t1","clips":[{"id":"in1","type":"image","start":0,"duration":2,"offset":0,"positionPath":"bezier"},{"id":"in2","type":"image","start":0,"duration":2,"offset":0,"positionPath":"spline"}]}]}"#
        let c = try JSONDecoder().decode(Clip.self, from: Data(src.utf8))
        let inner = try XCTUnwrap(c.tracks?.first?.clips)
        XCTAssertEqual(inner.count, 2)
        XCTAssertNil(inner[0].positionPath)
        XCTAssertNotNil(inner[0].extra["positionPath"])
        XCTAssertEqual(inner[1].positionPath, "spline")
        let written = String(data: try JSONEncoder().encode(c), encoding: .utf8)!
        XCTAssertTrue(written.contains("\"positionPath\":\"bezier\""), written)
        XCTAssertTrue(written.contains("\"positionPath\":\"spline\""), written)
    }

    func testClearAllClearsPositionPath() {
        var c = lShapedClip()
        c.positionPath = "spline"
        let vx = Animation.value(of: "x", in: c, at: 1)
        let vy = Animation.value(of: "y", in: c, at: 1)
        let n = KeyframeEditing.clearAll(&c, at: 1)
        XCTAssertEqual(n, 2)
        XCTAssertTrue(c.keyframes.isEmpty)
        XCTAssertNil(c.positionPath, "全消去では経路モードも解除(後からキーを足したときに意図せず効かないように)")
        XCTAssertEqual(c.xOrDefault, vx, accuracy: 1e-9, "設定値は経路評価値で焼かれるので解除しても見た目は変わらない")
        XCTAssertEqual(c.yOrDefault, vy, accuracy: 1e-9)
    }

    // MARK: 派生クリップ群の経路モード解除(ラウンド7: 全数調査 M21・推奨案 A)

    func testFreezeClipClearsPositionPath() {
        var c = Clip()
        c.id = "v"; c.type = .video; c.src = "/tmp/v.mp4"; c.start = 0; c.duration = 4
        c.keyframes = [
            "x": [Keyframe(t: 0, v: 0), Keyframe(t: 2, v: 1)],
            "y": [Keyframe(t: 0, v: 0), Keyframe(t: 2, v: 0.5)],
        ]
        c.positionPath = "spline"
        let f = SpeedEditing.makeFreezeClip(from: c, at: 1, fps: 30)
        XCTAssertTrue(f.keyframes.isEmpty)
        XCTAssertNil(f.positionPath, "キーを消して作る静止画クリップは経路モードも解除する(モードは消したキー列に紐づいていた)")
    }

    func testFreezeClipKeepsAppearanceAtFreezeTime() {
        var c = Clip()
        c.id = "v"; c.type = .video; c.src = "/tmp/v.mp4"; c.start = 0; c.duration = 4
        c.keyframes = [
            "x": [Keyframe(t: 0, v: 0), Keyframe(t: 2, v: 1)],
            "y": [Keyframe(t: 0, v: 0), Keyframe(t: 2, v: 0.5)],
        ]
        c.positionPath = "spline"
        let before = Animation.position(in: c, at: 1)
        let f = SpeedEditing.makeFreezeClip(from: c, at: 1, fps: 30)
        XCTAssertEqual(f.xOrDefault, before.x, accuracy: 1e-9, "静止画の x はフリーズ時刻の経路評価値で焼かれる")
        XCTAssertEqual(f.yOrDefault, before.y, accuracy: 1e-9, "静止画の y はフリーズ時刻の経路評価値で焼かれる")
    }

    func testFreezeClipWithSingleAxisKeysKeepsAppearance() {
        var c = Clip()
        c.id = "v"; c.type = .video; c.src = "/tmp/v.mp4"; c.start = 0; c.duration = 4
        c.keyframes = ["x": [Keyframe(t: 0, v: 0), Keyframe(t: 2, v: 1)]]
        c.y = 0.3
        c.positionPath = "spline"
        let before = Animation.position(in: c, at: 1)
        let f = SpeedEditing.makeFreezeClip(from: c, at: 1, fps: 30)
        XCTAssertEqual(f.xOrDefault, before.x, accuracy: 1e-9)
        XCTAssertEqual(f.yOrDefault, before.y, accuracy: 1e-9, "キー無し軸は経路評価でも設定値どおりなので、焼かれなくても変わらない")
        XCTAssertNil(f.positionPath)
    }

    func testFreezeClipPreservesUnknownPositionPath() {
        var c = Clip()
        c.id = "v"; c.type = .video; c.src = "/tmp/v.mp4"; c.start = 0; c.duration = 4
        c.keyframes = ["x": [Keyframe(t: 0, v: 0), Keyframe(t: 2, v: 1)]]
        c.extra["positionPath"] = .string("bezier")
        let f = SpeedEditing.makeFreezeClip(from: c, at: 1, fps: 30)
        XCTAssertNil(f.positionPath)
        XCTAssertEqual(f.extra["positionPath"], .string("bezier"), "未知値は typed 解除の対象外で原文保持")
    }

    func testMulticamAngleClipClearsPositionPath() throws {
        var angle = Clip()
        angle.id = "a1"; angle.type = .video; angle.src = "/tmp/cam.mp4"; angle.start = 0; angle.duration = 20; angle.offset = 0
        angle.keyframes = ["x": [Keyframe(t: 0, v: 0)]]
        angle.positionPath = "spline"
        var ref = Clip()
        ref.id = "r"; ref.type = .video; ref.start = 0; ref.duration = 20; ref.offset = 0
        let g = MulticamGroup(name: "g", angles: [MulticamAngle(name: "a", clip: angle, syncOffset: 0)], targetTrackId: "t")
        let made = try XCTUnwrap(Multicam.angleClip(g, angle: 0, start: 2, duration: 3, reference: ref))
        XCTAssertTrue(made.keyframes.isEmpty)
        XCTAssertNil(made.positionPath, "キーを消して作る角度クリップは経路モードも解除する")
    }

    func testRoughCutSceneClipClearsPositionPath() throws {
        var p = Project.new()
        var v = Clip(); v.id = "v1"; v.type = .video; v.src = "/tmp/a.mp4"; v.start = 0; v.duration = 60; v.offset = 10
        v.keyframes = ["x": [Keyframe(t: 1, v: 0.5)]]
        v.positionPath = "spline"
        var t = Track(name: "映像"); t.clips = [v]
        p.tracks = [t]
        let s = try XCTUnwrap(RoughCutBuilder.makeScene(plan: RoughCutPlan(segments: [RoughCutSegment(clipId: "v1", start: 20, end: 30)]), in: p, name: "x"))
        let clip = try XCTUnwrap(s.tracks[0].clips.first)
        XCTAssertTrue(clip.keyframes.isEmpty)
        XCTAssertNil(clip.positionPath, "キーを消して作るシーンのクリップは経路モードも解除する")
    }

    func testTranscriptRestoreClipClearsPositionPath() throws {
        let sentences = [
            TranscriptSentence(text: "一文目。", start: 0, end: 0.5),
            TranscriptSentence(text: "二文目。", start: 0.6, end: 1.0),
            TranscriptSentence(text: "三文目。", start: 1.2, end: 1.9),
        ]
        var c = Clip(); c.id = "src"; c.type = .audio; c.start = 1; c.duration = 2; c.offset = 0.5; c.src = "/tmp/a.wav"
        var t = Track(name: "音"); t.clips = [c]
        var p = Project.new(); p.tracks = [t]
        let r = try XCTUnwrap(TranscriptScripting.link(in: p, clipId: "src", sentences: sentences))
        var proj = r.project
        for i in proj.tracks[0].clips.indices {
            proj.tracks[0].clips[i].positionPath = "spline"
            proj.tracks[0].clips[i].keyframes = ["x": [Keyframe(t: 0, v: 0.1)]]
        }
        let sc = try XCTUnwrap(TranscriptScripting.script(withId: r.scriptId, in: proj))
        let id = sc.sentences[0].id
        let del = try XCTUnwrap(TranscriptScripting.deleteSentence(in: proj, scriptId: sc.id, sentenceId: id, ripple: true))
        let back = try XCTUnwrap(TranscriptScripting.restoreSentence(in: del, scriptId: sc.id, sentenceId: id))
        let restored = try XCTUnwrap(back.tracks[0].clips.first { $0.scriptSentenceId == id })
        XCTAssertTrue(restored.keyframes.isEmpty)
        XCTAssertNil(restored.positionPath, "キーを消して作る台本復元クリップは経路モードも解除する")
    }
}
