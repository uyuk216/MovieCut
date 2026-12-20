import Foundation
import XCTest
@testable import MovieCutCore

/// 経路表示用サンプリング（第2段 UI・第2歩）の不変条件を固定する:
/// 制御点は必ず含む（端点を含む）、間引きは制御点の間の内側サンプルだけ、
/// 内側サンプルの総数は上限以下（制御点は数に含めない）。
final class MotionPathDisplayTests: XCTestCase {
    private func pathClip(xs: [(Double, Double, Ease)], ys: [(Double, Double, Ease)]) -> Clip {
        var c = Clip()
        c.id = "path"
        c.type = .image
        c.start = 0
        c.duration = 10
        c.positionPath = "spline"
        c.keyframes = [
            "x": xs.map { Keyframe(t: $0.0, v: $0.1, ease: $0.2) },
            "y": ys.map { Keyframe(t: $0.0, v: $0.1, ease: $0.2) },
        ]
        return c
    }

    private func lClip() -> Clip {
        pathClip(xs: [(0, 0, .linear), (1, 1, .easeInOut), (2, 1, .linear), (3, 2, .linear)],
                 ys: [(0, 0, .linear), (1, 0, .linear), (2, 1, .linear), (3, 1, .linear)])
    }

    func testNilWhenNotPathMode() {
        var c = lClip()
        c.positionPath = nil
        XCTAssertNil(Animation.motionPathControlPoints(in: c))
        XCTAssertNil(Animation.motionPathSamples(in: c))
    }

    func testNilWhenFewerThanTwoControlPoints() {
        let c = pathClip(xs: [(0, 0.5, .linear)], ys: [])
        XCTAssertNil(Animation.motionPathSamples(in: c))
    }

    func testControlPointsMatchSampler() throws {
        let c = lClip()
        let cps = try XCTUnwrap(Animation.motionPathControlPoints(in: c))
        XCTAssertEqual(cps.map { $0.t }, [0, 1, 2, 3])
        XCTAssertEqual(cps.map { $0.x }, [0, 1, 1, 2])
        XCTAssertEqual(cps.map { $0.y }, [0, 0, 1, 1])
    }

    /// 不変条件: 折れ線は全制御点を、制御点の値そのもので通る。
    func testSamplesIncludeEveryControlPointExactly() throws {
        let c = lClip()
        let cps = try XCTUnwrap(Animation.motionPathControlPoints(in: c))
        let samples = try XCTUnwrap(Animation.motionPathSamples(in: c))
        for cp in cps {
            let hit = samples.first { abs($0.t - cp.t) < 1e-12 }
            XCTAssertNotNil(hit, "制御点 t=\(cp.t) が折れ線に無い")
            XCTAssertEqual(hit?.x, cp.x)
            XCTAssertEqual(hit?.y, cp.y)
        }
        // 時刻は昇順で、両端は最初と最後の制御点
        XCTAssertEqual(samples.map { $0.t }, samples.map { $0.t }.sorted())
        XCTAssertEqual(samples.first?.t, cps.first?.t)
        XCTAssertEqual(samples.last?.t, cps.last?.t)
    }

    /// 内側サンプルは曲線の上にある（サンプラーの評価と一致する）。
    func testInteriorSamplesLieOnCurve() throws {
        let c = lClip()
        let samples = try XCTUnwrap(Animation.motionPathSamples(in: c))
        for s in samples {
            let p = Animation.position(in: c, at: s.t)
            XCTAssertEqual(s.x, p.x, accuracy: 1e-9)
            XCTAssertEqual(s.y, p.y, accuracy: 1e-9)
        }
    }

    /// 既定の点数: 区間ごとに両端含み 16 点（内側 15）。
    func testDefaultDensity() throws {
        let c = lClip()   // 3 区間
        let samples = try XCTUnwrap(Animation.motionPathSamples(in: c))
        XCTAssertEqual(samples.count, 4 + 15 * 3)
    }

    /// 内側予算を超える場合は間引くが、制御点は全て残る（予算に数えない）。
    func testThinningKeepsAllControlPointsWithinBudget() throws {
        // 40 区間 = 制御点 41 個。既定密度では内側 15*40=600 > 512 なので間引かれる
        var xs: [(Double, Double, Ease)] = []
        var ys: [(Double, Double, Ease)] = []
        for i in 0...40 {
            xs.append((Double(i), Double(i % 3) * 0.4, .linear))
            ys.append((Double(i), Double((i + 1) % 2) * 0.3, .linear))
        }
        let c = pathClip(xs: xs, ys: ys)
        let cps = try XCTUnwrap(Animation.motionPathControlPoints(in: c))
        XCTAssertEqual(cps.count, 41)
        let samples = try XCTUnwrap(Animation.motionPathSamples(in: c))
        let interior = samples.count - cps.count
        XCTAssertLessThanOrEqual(interior, 512)
        for cp in cps {
            XCTAssertTrue(samples.contains { abs($0.t - cp.t) < 1e-12 && $0.x == cp.x && $0.y == cp.y },
                          "間引きで制御点 t=\(cp.t) が落ちた")
        }
    }

    /// ドラッグの引き継ぎ Ease（MotionPathEditing.pathEffectiveEase）が、
    /// サンプラーが実際に採用する制御点 Ease と全制御点で一致すること。
    /// 規則が乖離すると、補完・追加のたびに経路の緩急が黙って変わる。
    func testPathEffectiveEaseMatchesSampler() {
        let clips: [Clip] = [
            pathClip(xs: [(0, 0, .easeIn), (3, 2, .linear)],
                     ys: [(0, 0, .linear), (1.5, 1, .easeOut), (3, 1, .linear)]),
            pathClip(xs: [], ys: [(0, 0, .easeOut), (2, 1, .easeIn), (4, 0.5, .bezier(0.7, 0, 0.2, 1))]),
            pathClip(xs: [(0, 0, .easeInOut), (2, 1, .hold)],
                     ys: [(0, 0, .linear), (1, 0.5, .easeIn), (2, 1, .linear), (5, 0, .easeOut)]),
            pathClip(xs: [(1, 0.2, .easeIn)], ys: [(0, 0, .linear), (3, 1, .easeOut)]),
        ]
        for c in clips {
            let cps = Animation.motionPathControlPoints(in: c) ?? []
            XCTAssertFalse(cps.isEmpty)
            for cp in cps {
                XCTAssertEqual(MotionPathEditing.pathEffectiveEase(of: c, at: cp.t), cp.ease,
                               "t=\(cp.t) で引き継ぎ Ease とサンプラーの採用 Ease が食い違う")
            }
        }
    }

    /// 内側 0 でも制御点だけの折れ線が返る。
    func testZeroInteriorStillReturnsControlPoints() throws {
        let c = lClip()
        let samples = try XCTUnwrap(Animation.motionPathSamples(in: c, samplesPerSegment: 1))
        XCTAssertEqual(samples.count, 4)
        XCTAssertEqual(samples.map { $0.t }, [0, 1, 2, 3])
    }
}
