import XCTest
import Foundation
import CoreGraphics
@testable import MovieCutCore

final class CameraPointTrackingTests: XCTestCase {

    private func dummyImage() -> CGImage {
        let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
        return ctx.makeImage()!
    }

    /// 固定した個数のシードを返し、毎フレーム +dx ずつ動かす偽の追跡器。
    private final class ShiftingTracker: CameraPointTracking {
        var seedCount: Int
        var dx: Double
        var killAfterFrame: Int? = nil
        private var frame = 0
        init(seedCount: Int = 40, dx: Double = 0.001) { self.seedCount = seedCount; self.dx = dx }
        func seedPoints(in image: CGImage, maxCount: Int, minDistance: Double, avoiding existing: [PlanePoint]) -> [PlanePoint] {
            // 既存点と重ならないよう、格子をずらして返す
            var out: [PlanePoint] = []
            var i = existing.count
            while out.count < min(seedCount, maxCount) {
                let p = PlanePoint(x: 0.1 + 0.02 * Double(i % 30), y: 0.15 + 0.05 * Double(i / 30))
                if !existing.contains(where: { abs($0.x - p.x) < 1e-9 && abs($0.y - p.y) < 1e-9 }) { out.append(p) }
                i += 1
                if i > 10000 { break }
            }
            return out
        }
        func trackPoints(_ points: [PlanePoint], in image: CGImage) -> [PlanePoint?] {
            frame += 1
            if let kill = killAfterFrame, frame > kill { return points.map { _ in nil } }
            return points.map { p in
                let q = PlanePoint(x: p.x + dx, y: p.y)
                return q.x <= 1 ? q : nil
            }
        }
    }

    func testRunCollectsObservationsWithSerialIds() {
        let img = dummyImage()
        // シード 100 点(再シード閾値 60 以上)なので、ID は増えない
        let outcome = CameraTrackAnalysis.run(duration: 0.6, tracker: ShiftingTracker(seedCount: 100),
                                              frame: { _ in img })
        XCTAssertEqual(outcome?.stop, .completed)
        XCTAssertEqual(outcome?.framesProcessed, 10)
        let obs = outcome?.observations ?? []
        XCTAssertFalse(obs.isEmpty)
        XCTAssertEqual(Set(obs.map(\.pointId)).count, 100)
        XCTAssertTrue(obs.contains { $0.pointId == "p0" })
        XCTAssertTrue(obs.contains { $0.pointId == "p99" })
        // 時刻はクリップ内相対で 0 から始まる
        XCTAssertEqual(obs.map(\.time).min(), 0)
    }

    func testRunInsufficientSeeds() {
        let img = dummyImage()
        let outcome = CameraTrackAnalysis.run(duration: 0.6, tracker: ShiftingTracker(seedCount: 10),
                                              frame: { _ in img })
        XCTAssertEqual(outcome?.stop, .insufficientSeeds)
        XCTAssertTrue(outcome?.observations.isEmpty ?? false)
    }

    func testRunFrameUnavailable() {
        let img = dummyImage()
        var calls = 0
        let outcome = CameraTrackAnalysis.run(duration: 0.6, tracker: ShiftingTracker(),
                                              frame: { _ in calls += 1; return calls <= 3 ? img : nil })
        XCTAssertEqual(outcome?.stop, .frameUnavailable)
        XCTAssertEqual(outcome?.framesProcessed, 3)
    }

    func testRunCancelReturnsNil() {
        let img = dummyImage()
        var checks = 0
        let outcome = CameraTrackAnalysis.run(duration: 0.6, tracker: ShiftingTracker(),
                                              frame: { _ in img },
                                              shouldCancel: { checks += 1; return checks >= 3 })
        XCTAssertNil(outcome)
    }

    /// 1 コマだけ落ちて復帰する追跡器。落ちた点は終了し、復活しない
    /// (古い位置のまま追うと遅れた外れ値が同じ ID で記録されるため)。
    private final class FlakyTracker: CameraPointTracking {
        private var frame = 0
        func seedPoints(in image: CGImage, maxCount: Int, minDistance: Double, avoiding existing: [PlanePoint]) -> [PlanePoint] {
            (0..<30).map { i in PlanePoint(x: 0.1 + 0.02 * Double(i % 10), y: 0.2 + 0.1 * Double(i / 10)) }
        }
        func trackPoints(_ points: [PlanePoint], in image: CGImage) -> [PlanePoint?] {
            frame += 1
            return points.enumerated().map { i, p in
                if i == 0 && frame == 1 { return nil }
                let q = PlanePoint(x: p.x + 0.001, y: p.y)
                return q.x <= 1 ? q : nil
            }
        }
    }

    func testMissedPointEndsImmediately() {
        let img = dummyImage()
        let outcome = CameraTrackAnalysis.run(duration: 0.6, tracker: FlakyTracker(), frame: { _ in img })
        XCTAssertEqual(outcome?.stop, .completed)
        let p0 = (outcome?.observations ?? []).filter { $0.pointId == "p0" }
        XCTAssertEqual(p0.count, 1)
        XCTAssertEqual(p0.first?.time, 0)
    }

    func testRunPointsExhausted() {
        let img = dummyImage()
        let tracker = ShiftingTracker(seedCount: 40)
        tracker.killAfterFrame = 2   // 3 フレーム目から全点落ち → 即終了で全点消失
        let outcome = CameraTrackAnalysis.run(duration: 2.0, tracker: tracker, frame: { _ in img })
        XCTAssertEqual(outcome?.stop, .pointsExhausted)
    }

    func testRunReseedsWhenSurvivorsDrop() {
        let img = dummyImage()
        // 初期 25 点(< 再シード閾値 60)なので、2 フレーム目で再シードされ ID が増える
        let outcome = CameraTrackAnalysis.run(duration: 0.6, tracker: ShiftingTracker(seedCount: 25),
                                              frame: { _ in img })
        XCTAssertEqual(outcome?.stop, .completed)
        let ids = Set((outcome?.observations ?? []).map(\.pointId))
        XCTAssertGreaterThan(ids.count, 25)
        XCTAssertTrue(ids.contains("p25"))
    }

    func testFrameInterval() {
        XCTAssertEqual(CameraTrackAnalysis.frameInterval(duration: 60), 1.0 / 15.0, accuracy: 1e-12)
        XCTAssertEqual(CameraTrackAnalysis.frameInterval(duration: 3600), 2.0, accuracy: 1e-12)
    }

    func testMovedPointConversion() {
        // フローの値は位置から差し引く(符号の根拠は Vision 実走テスト側)
        let p = VisionPointTracker.moved(PlanePoint(x: 0.5, y: 0.5), flow: (dx: 96, dy: -54), width: 960, height: 540)
        XCTAssertEqual(p.x, 0.4, accuracy: 1e-12)
        XCTAssertEqual(p.y, 0.6, accuracy: 1e-12)
    }

    // MARK: - Vision 実装の向き(決定的なスモーク)

    /// メモリ上で既知の量だけずらした画像ペアを作り、VisionPointTracker が
    /// その向き・量で点を動かすことを固定する。フローの格子・符号・寸法の
    /// 取り違えは往復検査では検出できないため、実走で押さえる。
    func testVisionTrackerMovesPointsInKnownDirection() {
        let w = 128, h = 96
        var rng: UInt64 = 0x9E3779B97F4A7C15
        func byte() -> UInt8 {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return UInt8((rng >> 33) & 0xFF)
        }
        var a = [UInt8](repeating: 0, count: w * h * 4)
        for i in stride(from: 0, to: w * h, by: 1) {
            a[i * 4] = byte(); a[i * 4 + 1] = byte(); a[i * 4 + 2] = byte(); a[i * 4 + 3] = 255
        }
        let dx = 8, dy = 4
        var b = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let sx = x - dx, sy = y - dy
                guard sx >= 0, sy >= 0 else { continue }
                let si = (sy * w + sx) * 4, di = (y * w + x) * 4
                b[di] = a[si]; b[di + 1] = a[si + 1]; b[di + 2] = a[si + 2]; b[di + 3] = 255
            }
        }
        func image(_ pixels: [UInt8]) -> CGImage {
            let data = Data(pixels)
            let provider = CGDataProvider(data: data as CFData)!
            return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false,
                           intent: .defaultIntent)!
        }
        let tracker = VisionPointTracker()
        let seeds = tracker.seedPoints(in: image(a), maxCount: 60, minDistance: 0.05, avoiding: [])
        XCTAssertGreaterThanOrEqual(seeds.count, 20)
        let moved = tracker.trackPoints(seeds, in: image(b))
        var dxs: [Double] = [], dys: [Double] = []
        for (p, q) in zip(seeds, moved) {
            guard let q else { continue }
            dxs.append((q.x - p.x) * Double(w))
            dys.append((q.y - p.y) * Double(h))
        }
        XCTAssertGreaterThan(dxs.count, 10)
        func median(_ v: [Double]) -> Double {
            let s = v.sorted()
            return s.isEmpty ? .nan : s[s.count / 2]
        }
        XCTAssertEqual(median(dxs), Double(dx), accuracy: 2.5)
        XCTAssertEqual(median(dys), Double(dy), accuracy: 2.5)
    }

    // MARK: - 合成カメラ経路での通し(収集 → 推定)

    /// 既知の 3 次元点群と横移動するカメラから観測を作る偽の追跡器。
    /// seedPoints はそのフレームの投影を返し、trackPoints は前フレームの
    /// 投影に最も近い 3 次元点を次のフレームへ投影し直す。
    private final class SyntheticTracker: CameraPointTracking {
        let points3D: [Vec3]
        let intrinsics = CameraIntrinsics()
        private var frame = 0
        init(points3D: [Vec3]) { self.points3D = points3D }
        private func pose(_ k: Int) -> CameraPose {
            CameraPose(rotation: .identity, center: Vec3(x: 0.06 * Double(k), y: 0, z: 0))
        }
        private func projections(_ k: Int) -> [PlanePoint?] {
            points3D.map { pose(k).project($0, intrinsics: intrinsics) }
        }
        func seedPoints(in image: CGImage, maxCount: Int, minDistance: Double, avoiding existing: [PlanePoint]) -> [PlanePoint] {
            var out: [PlanePoint] = []
            for p in projections(frame).compactMap({ $0 }) {
                guard p.x >= 0.05, p.x <= 0.95, p.y >= 0.05, p.y <= 0.95 else { continue }
                if existing.contains(where: { hypot($0.x - p.x, $0.y - p.y) < minDistance }) { continue }
                if out.contains(where: { hypot($0.x - p.x, $0.y - p.y) < minDistance }) { continue }
                out.append(p)
                if out.count >= maxCount { break }
            }
            return out
        }
        func trackPoints(_ points: [PlanePoint], in image: CGImage) -> [PlanePoint?] {
            let before = projections(frame)
            frame += 1
            let after = projections(frame)
            return points.map { p in
                var best: Int? = nil
                var bestDist = 0.01
                for (i, q) in before.enumerated() {
                    guard let q else { continue }
                    let d = hypot(q.x - p.x, q.y - p.y)
                    if d < bestDist { bestDist = d; best = i }
                }
                guard let i = best, let next = after[i],
                      next.x >= 0, next.x <= 1, next.y >= 0, next.y <= 1 else { return nil }
                return next
            }
        }
    }

    func testRunThroughEstimationRecoversPoses() throws {
        // 決定的な点群(箱状に散らす)
        var rng: UInt64 = 0x12345678
        func rand() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double((rng >> 11) & 0x1FFFFFFFFFFFFF) / Double(0x20000000000000)
        }
        let points = (0..<80).map { _ in
            Vec3(x: -2.5 + 5 * rand(), y: -1.8 + 3.6 * rand(), z: 4 + 5 * rand())
        }
        let img = dummyImage()
        let outcome = CameraTrackAnalysis.run(duration: 0.6, tracker: SyntheticTracker(points3D: points),
                                              frame: { _ in img })
        XCTAssertEqual(outcome?.stop, .completed)
        let result = CameraEstimator.estimate(observations: outcome?.observations ?? [], intrinsics: CameraIntrinsics())
        guard case .success(let track, let report) = result else {
            XCTFail("推定が成功するはず: \(result)")
            return
        }
        XCTAssertEqual(report.poseCount, 10)
        XCTAssertGreaterThanOrEqual(report.pointCount, 20)
        XCTAssertEqual(track.poses.count, 10)
    }
}
