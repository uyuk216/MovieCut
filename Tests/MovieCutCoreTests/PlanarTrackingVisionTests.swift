import XCTest
import CoreGraphics
@testable import MovieCutCore

/// 第7波 配線: 平面トラッキングの Vision 計測(合成した絵を実際に動かして測る)。
/// 合成の絵は `ObjectTrackingTests` と同じ作り(黒地に白い四角)。実写での精度は未確認。
final class PlanarTrackingVisionTests: XCTestCase {
    let size = 128

    /// 黒地の中を、白い四角(40×40)が右へ 3px/コマで動く。
    func frame(_ k: Int?) -> CGImage? {
        guard let k else { return nil }
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 20 + 3 * k, y: 44, width: 40, height: 40))
        return ctx.makeImage()!
    }

    var startQuad: PlanarQuad {
        let s = Double(size)
        return PlanarQuad(topLeft: PlanePoint(x: 20 / s, y: 44 / s), topRight: PlanePoint(x: 60 / s, y: 44 / s),
                          bottomRight: PlanePoint(x: 60 / s, y: 84 / s), bottomLeft: PlanePoint(x: 20 / s, y: 84 / s))
    }

    func center(_ q: PlanarQuad) -> PlanePoint {
        PlanePoint(x: q.corners.map(\.x).reduce(0, +) / 4, y: q.corners.map(\.y).reduce(0, +) / 4)
    }

    func testCollectRunFollowsMovingSquare() throws {
        var k = -1
        let run = try XCTUnwrap(PlanarTracking.collectRun(duration: 1, startQuad: startQuad, frame: { _ in k += 1; return self.frame(k) }))
        XCTAssertEqual(run.quads.count, 11)
        let valid = run.quads.compactMap { $0 }
        XCTAssertGreaterThan(valid.count, 6, "大半のコマで追跡できる: \(valid.count)/11")
        if let first = valid.first, let last = valid.last {
            // 3px/コマ × 10 コマ = 30px = 0.23(幅 128)。方向(右・y 不変)と大きさの目安を確かめる
            XCTAssertGreaterThan(center(last).x - center(first).x, 0.08)
            XCTAssertEqual(center(last).y, center(first).y, accuracy: 0.05)
        }
        let track = try XCTUnwrap(PlanarTracking.makeTrack(sourceClipId: "src", startQuad: startQuad, run: run))
        XCTAssertTrue(track.hasValidSamples)
    }

    func testMissingFrameIsLostAndCancelReturnsNil() {
        var k = -1
        let run = PlanarTracking.collectRun(duration: 1, startQuad: startQuad, frame: { _ in k += 1; return self.frame(k < 3 ? k : nil) })
        XCTAssertNotNil(run?.lostAt)
        XCTAssertLessThan(run?.quads.count ?? 99, 11)
        XCTAssertNil(PlanarTracking.collectRun(duration: 1, startQuad: startQuad, frame: { _ in self.frame(0) }, shouldCancel: { true }))
    }

    func testInvalidStartQuadIsLostImmediately() {
        let bad = PlanarQuad(corners: [PlanePoint(x: 0, y: 0), PlanePoint(x: 0, y: 0), PlanePoint(x: 0, y: 0), PlanePoint(x: 0, y: 0)])
        let run = PlanarTracking.collectRun(duration: 1, startQuad: bad, frame: { _ in self.frame(0) })
        XCTAssertEqual(run?.lostAt, 0)
        XCTAssertNil(PlanarTracking.makeTrack(sourceClipId: "s", startQuad: bad, run: run!))
    }
}
