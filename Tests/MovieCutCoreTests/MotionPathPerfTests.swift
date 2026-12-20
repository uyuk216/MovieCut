import Foundation
import XCTest
@testable import MovieCutCore

/// ラウンド11・項目3: overlayTarget の経路表示ブロックがサンプルごとに
/// 呼ぶ TransformBox.make（最大約 550 回）の実測。
/// (a) motionPathSamples 単体、(b) 現行方式（サンプル＋全点 TransformBox.make）、
/// (c) 分離方式（サンプル＋ center の直接換算）の 3 つを測り、(b) と (c) の
/// 中心点がビット一致することも固定する（分離が無損失である裏付け）。
/// TransformBox.make の center は Animation.value("x"/"y") × canvas で決まり
/// objectSize は width/height にしか効かない（KeyframeEditing.swift 実コード）。
final class MotionPathPerfTests: XCTestCase {
    private func worstClip() -> Clip {
        var c = Clip()
        c.id = "perf"
        c.type = .image
        c.start = 0
        c.duration = 40
        c.positionPath = "spline"
        var xs: [Keyframe] = []
        var ys: [Keyframe] = []
        for i in 0...40 {
            xs.append(Keyframe(t: Double(i), v: Double(i % 3) * 0.4, ease: .easeInOut))
            ys.append(Keyframe(t: Double(i), v: Double((i + 1) % 2) * 0.3, ease: .easeInOut))
        }
        // 回転・拡大のキーも混ぜる（make は rotation も評価する。center には効かない）
        c.keyframes = ["x": xs, "y": ys,
                       "rotation": [Keyframe(t: 0, v: 0), Keyframe(t: 40, v: 90)],
                       "scale": [Keyframe(t: 0, v: 1), Keyframe(t: 40, v: 1.5)]]
        return c
    }

    private func timeIt(_ label: String, _ body: () -> Void) -> Double {
        body()  // warm-up（キャッシュ構築を含む）
        #if DEBUG
        let n = 20   // デバッグでは反復を減らす（全体テストの所要時間対策）
        #else
        let n = 100
        #endif
        let t0 = CFAbsoluteTimeGetCurrent()
        for _ in 0..<n { body() }
        let dt = (CFAbsoluteTimeGetCurrent() - t0) / Double(n)
        print(String(format: "PERF %@: %.1f us/call", label, dt * 1e6))
        return dt
    }

    func testMeasureOverlayPathBlock() {
        let c = worstClip()
        let canvas = CGSize(width: 1280, height: 720)
        let size = CGSize(width: 320, height: 180)
        let cps = Animation.motionPathControlPoints(in: c) ?? []
        let samples = Animation.motionPathSamples(in: c) ?? []
        print("PERF fixture: controlPoints=\(cps.count) samples=\(samples.count) makes=\(samples.count + cps.count)")

        _ = timeIt("samples-only") {
            _ = Animation.motionPathSamples(in: c)
        }
        _ = timeIt("current (samples + TransformBox.make per point)") {
            guard let ss = Animation.motionPathSamples(in: c) else { return }
            var pts: [CGPoint] = []
            pts.reserveCapacity(ss.count + cps.count)
            for s in ss {
                pts.append(TransformBox.make(clip: c, objectSize: size, at: s.t, canvas: canvas).center)
            }
            for cp in cps {
                pts.append(TransformBox.make(clip: c, objectSize: size, at: cp.t, canvas: canvas).center)
            }
            XCTAssertEqual(pts.count, ss.count + cps.count)
        }
        _ = timeIt("separated (samples + direct center)") {
            guard let ss = Animation.motionPathSamples(in: c) else { return }
            var pts: [CGPoint] = []
            pts.reserveCapacity(ss.count + cps.count)
            for s in ss {
                pts.append(CGPoint(x: s.x * canvas.width, y: s.y * canvas.height))
            }
            for cp in cps {
                pts.append(CGPoint(x: cp.x * canvas.width, y: cp.y * canvas.height))
            }
            XCTAssertEqual(pts.count, ss.count + cps.count)
        }
    }

    /// 分離方式の中心点が現行方式とビット一致すること（最悪ケースの
    /// フィクスチャで全サンプル＋全制御点）。
    func testSeparatedCentersMatchTransformBoxCenters() {
        let c = worstClip()
        let canvas = CGSize(width: 1280, height: 720)
        let size = CGSize(width: 320, height: 180)
        let samples = Animation.motionPathSamples(in: c) ?? []
        XCTAssertFalse(samples.isEmpty)
        for s in samples {
            let viaMake = TransformBox.make(clip: c, objectSize: size, at: s.t, canvas: canvas).center
            XCTAssertEqual(viaMake.x, s.x * canvas.width)
            XCTAssertEqual(viaMake.y, s.y * canvas.height)
        }
        for cp in Animation.motionPathControlPoints(in: c) ?? [] {
            let viaMake = TransformBox.make(clip: c, objectSize: size, at: cp.t, canvas: canvas).center
            XCTAssertEqual(viaMake.x, cp.x * canvas.width)
            XCTAssertEqual(viaMake.y, cp.y * canvas.height)
        }
    }

    /// 混合 Ease（hold / bezier / 線形 / easeIn / easeOut）の経路でも
    /// 等価性が成り立つことを固定する（ゲート推奨で追加）。
    func testSeparatedCentersMatchWithMixedEases() {
        var c = Clip()
        c.id = "mixed"
        c.type = .image
        c.start = 0
        c.duration = 12
        c.positionPath = "spline"
        let eases: [Ease] = [.hold, .bezier(0.7, 0, 0.2, 1), .linear, .easeIn, .easeOut]
        var xs: [Keyframe] = []
        var ys: [Keyframe] = []
        for i in 0...12 {
            xs.append(Keyframe(t: Double(i), v: 0.1 + 0.05 * Double(i), ease: eases[i % eases.count]))
            ys.append(Keyframe(t: Double(i), v: 0.2 + 0.04 * Double(i), ease: eases[(i + 2) % eases.count]))
        }
        c.keyframes = ["x": xs, "y": ys]
        let canvas = CGSize(width: 1280, height: 720)
        let size = CGSize(width: 320, height: 180)
        let samples = Animation.motionPathSamples(in: c) ?? []
        XCTAssertFalse(samples.isEmpty)
        for s in samples {
            let viaMake = TransformBox.make(clip: c, objectSize: size, at: s.t, canvas: canvas).center
            XCTAssertEqual(viaMake.x, s.x * canvas.width)
            XCTAssertEqual(viaMake.y, s.y * canvas.height)
        }
        for cp in Animation.motionPathControlPoints(in: c) ?? [] {
            let viaMake = TransformBox.make(clip: c, objectSize: size, at: cp.t, canvas: canvas).center
            XCTAssertEqual(viaMake.x, cp.x * canvas.width)
            XCTAssertEqual(viaMake.y, cp.y * canvas.height)
        }
    }

    /// ラウンド12: テキスト種別クリップでも等価性が成り立つことを固定
    /// する（ゲート非ブロッカーの消化）。TransformBox.make の center は
    /// Animation.value("x"/"y") × canvas のみで決まり、クリップ種別には
    /// 依存しない（KeyframeEditing.swift 実コード）。将来 make が種別で
    /// 分岐するようになった場合に、分離方式の前提が崩れたことを検出
    /// するための番人。キー構成は混合 Ease フィクスチャと同じ。
    func testSeparatedCentersMatchForTextClip() {
        var c = Clip()
        c.id = "textpath"
        c.type = .text
        c.text = "経路テキスト"
        c.start = 0
        c.duration = 12
        c.positionPath = "spline"
        let eases: [Ease] = [.hold, .bezier(0.7, 0, 0.2, 1), .linear, .easeIn, .easeOut]
        var xs: [Keyframe] = []
        var ys: [Keyframe] = []
        for i in 0...12 {
            xs.append(Keyframe(t: Double(i), v: 0.1 + 0.05 * Double(i), ease: eases[i % eases.count]))
            ys.append(Keyframe(t: Double(i), v: 0.2 + 0.04 * Double(i), ease: eases[(i + 2) % eases.count]))
        }
        c.keyframes = ["x": xs, "y": ys,
                       "rotation": [Keyframe(t: 0, v: 0), Keyframe(t: 12, v: 45)]]
        let canvas = CGSize(width: 1280, height: 720)
        let size = CGSize(width: 320, height: 180)
        let samples = Animation.motionPathSamples(in: c) ?? []
        XCTAssertFalse(samples.isEmpty)
        for s in samples {
            let viaMake = TransformBox.make(clip: c, objectSize: size, at: s.t, canvas: canvas).center
            XCTAssertEqual(viaMake.x, s.x * canvas.width)
            XCTAssertEqual(viaMake.y, s.y * canvas.height)
        }
        let cps = Animation.motionPathControlPoints(in: c) ?? []
        XCTAssertFalse(cps.isEmpty)
        for cp in cps {
            let viaMake = TransformBox.make(clip: c, objectSize: size, at: cp.t, canvas: canvas).center
            XCTAssertEqual(viaMake.x, cp.x * canvas.width)
            XCTAssertEqual(viaMake.y, cp.y * canvas.height)
        }
    }
}
