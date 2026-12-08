import XCTest
import CoreGraphics
@testable import MovieCutCore

/// BC4-03 回帰: 平面トラッキングで計測を棄却したコマが、次の計測の基準にならないこと。
/// 旧実装は棄却したコマでも prevImage を進めていたため、棄却区間の動きが欠落し、
/// 以後の四角形に遅れが残り続けた(累積方式)。
final class PlanarTrackingRejectedFrameTests: XCTestCase {
    /// 明るさでコマ番号を表す単色画像(100x100)。番号が大きいほど明るい。
    private func frameImage(_ k: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let g = CGFloat(0.2 + 0.1 * Double(k))
        ctx.setFillColor(CGColor(srgbRed: g, green: g, blue: g, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        return ctx.makeImage()!
    }

    /// 画像の平均の赤からコマ番号を復元する(単色画像の切り抜きは単色のまま)。
    private func index(of image: CGImage) -> Int {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let v = Double(ctx.data!.load(as: UInt8.self)) / 255.0
        return Int(((v - 0.2) / 0.1).rounded())
    }

    /// コマ番号の差 × 2px を右への動きとして返す測定器。コマ1への計測だけ失敗させる。
    private struct IndexEstimator: MotionEstimating {
        var indexOf: (CGImage) -> Int
        func displacement(from prev: CGImage, to next: CGImage) -> CGVector? {
            let a = indexOf(prev), b = indexOf(next)
            if b == 1 { return nil }
            return CGVector(dx: Double(b - a) * 2.0, dy: 0)
        }
    }

    func testRejectedFrameDoesNotBecomeMeasurementBase() throws {
        let start = PlanarQuad(topLeft: PlanePoint(x: 0.3, y: 0.3), topRight: PlanePoint(x: 0.6, y: 0.3),
                               bottomRight: PlanePoint(x: 0.6, y: 0.6), bottomLeft: PlanePoint(x: 0.3, y: 0.6))
        var k = -1
        let run = try XCTUnwrap(PlanarTracking.collectRun(
            duration: 0.4, startQuad: start, estimator: IndexEstimator(indexOf: { self.index(of: $0) }),
            frame: { _ in k += 1; return self.frameImage(k) }))
        XCTAssertNil(run.lostAt, "1コマの棄却では見失いにならない")
        XCTAssertEqual(run.quads.count, 5)
        XCTAssertNotNil(run.quads[0])
        XCTAssertNil(run.quads[1], "コマ1は計測失敗で nil")
        // 2px/コマ = 0.02(幅100)。コマ2は「コマ0→2」の2コマ分(0.04)進むのが正しい。
        // 旧実装はコマ1を基準にするため 0.02 しか進まず、以後ずっと 0.02 遅れる。
        func centerX(_ q: PlanarQuad?) -> Double { q!.corners.map(\.x).reduce(0, +) / 4 }
        XCTAssertEqual(centerX(run.quads[2]), 0.49, accuracy: 0.001, "棄却区間の動きも取り込まれる")
        XCTAssertEqual(centerX(run.quads[4]), 0.53, accuracy: 0.001, "遅れが残らない")
    }
}
