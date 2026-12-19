import XCTest
@testable import MovieCutCore

final class MotionPathTests: XCTestCase {
    private func sampler(_ pts: [(Double, Double, Double, Ease)]) -> MotionPathSampler {
        MotionPathSampler(points: pts.map { PathControlPoint(t: $0.0, x: $0.1, y: $0.2, ease: $0.3) })
    }

    // MARK: 基本

    func testEmptyReturnsNil() {
        XCTAssertNil(MotionPathSampler(points: []).sample(at: 0))
    }

    func testSinglePointIsConstant() {
        let s = sampler([(2, 0.3, -0.5, .linear)])
        for t in [-10.0, 0, 2, 99] {
            let p = s.sample(at: t)
            XCTAssertEqual(p?.x, 0.3); XCTAssertEqual(p?.y, -0.5)
        }
    }

    func testOutsideRangeClampsToEnds() {
        let s = sampler([(1, 0, 0, .linear), (3, 2, 2, .linear)])
        XCTAssertEqual(s.sample(at: -5)?.x, 0)
        XCTAssertEqual(s.sample(at: 1)?.y, 0)
        XCTAssertEqual(s.sample(at: 3)?.x, 2)
        XCTAssertEqual(s.sample(at: 100)?.y, 2)
    }

    // MARK: 直線（弧長一様）

    func testStraightLineIsArcLengthUniform() {
        // 2 点・直線では弧長割合＝位置の割合になる
        let s = sampler([(0, 0, 0, .linear), (4, 2, 1, .linear)])
        let mid = s.sample(at: 2)
        XCTAssertEqual(mid?.x ?? .nan, 1, accuracy: 1e-6)
        XCTAssertEqual(mid?.y ?? .nan, 0.5, accuracy: 1e-6)
        var prev = -1.0
        for k in 0...8 {
            let p = s.sample(at: Double(k) * 0.5)
            let d = hypot(p?.x ?? 0, p?.y ?? 0)
            XCTAssertGreaterThan(d, prev, "等間隔に進むはず")
            prev = d
        }
    }

    func testCollinearMiddlePointStaysLinear() {
        // 3 点が一直線なら、経路も直線のまま（中点はちょうど真ん中）
        let s = sampler([(0, 0, 0, .linear), (1, 1, 1, .linear), (2, 2, 2, .linear)])
        let p = s.sample(at: 0.5)
        XCTAssertEqual(p?.x ?? .nan, 0.5, accuracy: 1e-6)
        XCTAssertEqual(p?.y ?? .nan, 0.5, accuracy: 1e-6)
    }

    // MARK: 制御点の通過

    func testPassesThroughControlPoints() {
        let s = sampler([(0, 0, 0, .linear), (1, 1, 1, .linear), (2, 2, 0, .easeInOut), (3.5, -1, 2, .linear)])
        for (t, x, y) in [(0.0, 0.0, 0.0), (1.0, 1.0, 1.0), (2.0, 2.0, 0.0), (3.5, -1.0, 2.0)] {
            let p = s.sample(at: t)
            XCTAssertEqual(p?.x ?? .nan, x, accuracy: 1e-9, "t=\(t)")
            XCTAssertEqual(p?.y ?? .nan, y, accuracy: 1e-9, "t=\(t)")
        }
    }

    func testSymmetricPeak() {
        let s = sampler([(0, 0, 0, .linear), (1, 1, 1, .linear), (2, 2, 0, .linear)])
        let p = s.sample(at: 1)
        XCTAssertEqual(p?.x ?? .nan, 1, accuracy: 1e-9)
        XCTAssertEqual(p?.y ?? .nan, 1, accuracy: 1e-9)
    }

    func testContinuousAroundKnots() {
        // 結び目のちょうどの時刻は端点の近道を通るので、前後わずかにずらして
        // スプライン計算そのものが結び目へ連続につながることを確かめる
        let s = sampler([(0, 0, 0, .linear), (1, 1, 1, .linear), (2, 2, 0, .easeInOut), (3, 3, 2, .linear)])
        for (t, x, y) in [(1.0, 1.0, 1.0), (2.0, 2.0, 0.0)] {
            for dt in [-1e-6, 1e-6] {
                let p = s.sample(at: t + dt)
                XCTAssertEqual(p?.x ?? .nan, x, accuracy: 1e-3, "t=\(t)+\(dt)")
                XCTAssertEqual(p?.y ?? .nan, y, accuracy: 1e-3, "t=\(t)+\(dt)")
            }
        }
    }

    func testMirrorSymmetry() {
        // (0,0),(1,1),(2,0) は t=1 を中心に左右対称。サンプルも対称になるはず
        let s = sampler([(0, 0, 0, .linear), (1, 1, 1, .linear), (2, 2, 0, .linear)])
        let a = s.sample(at: 0.5), b = s.sample(at: 1.5)
        XCTAssertEqual((a?.x ?? .nan) + (b?.x ?? .nan), 2, accuracy: 1e-6)
        XCTAssertEqual(a?.y ?? .nan, b?.y ?? .nan, accuracy: 1e-6)
    }

    // MARK: イージング（区間の弧長割合に効く）

    func testEaseInStaysCloserToStart() {
        let s = sampler([(0, 0, 0, .easeIn), (2, 2, 0, .linear)])
        let p = s.sample(at: 1) // u = 0.5
        XCTAssertLessThan(p?.x ?? .nan, 0.9) // 直線の中点 1.0 よりはっきり始点寄り
        XCTAssertGreaterThan(p?.x ?? .nan, 0)
    }

    func testEaseOutStaysCloserToEnd() {
        let s = sampler([(0, 0, 0, .easeOut), (2, 2, 0, .linear)])
        let p = s.sample(at: 1)
        XCTAssertGreaterThan(p?.x ?? .nan, 1.1)
        XCTAssertLessThan(p?.x ?? .nan, 2)
    }

    func testHoldStaysUntilSegmentEnd() {
        let s = sampler([(0, 0.25, 0.75, .hold), (1, 1, 1, .linear)])
        let before = s.sample(at: 0.999)
        XCTAssertEqual(before?.x, 0.25); XCTAssertEqual(before?.y, 0.75)
        let at = s.sample(at: 1)
        XCTAssertEqual(at?.x, 1); XCTAssertEqual(at?.y, 1)
    }

    // MARK: 曲線らしさ

    func testCurveLeavesTheChord() {
        // L 字の角の区間では、接線の影響で直線の弦（x = 1）から外側に膨らむ
        let s = sampler([(0, 0, 0, .linear), (1, 1, 0, .linear), (2, 1, 1, .linear), (3, 2, 1, .linear)])
        let p = s.sample(at: 1.25)
        XCTAssertGreaterThan(p?.x ?? 0, 1.02)
        XCTAssertLessThan(p?.x ?? 9, 1.1)
        XCTAssertGreaterThan(p?.y ?? -1, 0)
        XCTAssertLessThan(p?.y ?? 9, 0.5)
    }

    // MARK: 正規化

    func testNormalizationSortsDedupesAndDropsNonFinite() {
        let s = MotionPathSampler(points: [
            PathControlPoint(t: 1, x: 1, y: 1),
            PathControlPoint(t: 0, x: 0, y: 0),
            PathControlPoint(t: 1, x: 1, y: 5), // 同時刻は後勝ち
            PathControlPoint(t: .nan, x: 9, y: 9),
            PathControlPoint(t: 2, x: .infinity, y: 0),
        ])
        XCTAssertEqual(s.points.count, 2)
        XCTAssertEqual(s.sample(at: 1)?.y, 5)
        XCTAssertEqual(s.sample(at: 50)?.y, 5) // 最後の有効点で止まる
    }

    func testAllPointsIdenticalIsConstant() {
        // 全点が同じ場所なら、弧長 0 の区間として常時その点（隣接の影響も出ない形）
        let s = sampler([(0, 0.5, 0.5, .linear), (1, 0.5, 0.5, .linear), (2, 0.5, 0.5, .linear)])
        for t in [0.5, 1.0, 1.5] {
            let p = s.sample(at: t)
            XCTAssertEqual(p?.x, 0.5); XCTAssertEqual(p?.y, 0.5)
        }
    }
}
