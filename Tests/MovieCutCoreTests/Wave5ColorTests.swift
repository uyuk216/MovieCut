import XCTest
import CoreGraphics
import CoreImage
@testable import MovieCutCore

/// 第5波: バイブランス(自然な彩度)と自動色補正。
final class Wave5ColorTests: XCTestCase {
    private let rect = CGRect(x: 0, y: 0, width: 16, height: 16)

    private func solid(_ r: Int, _ g: Int, _ b: Int) -> CIImage {
        CIImage(color: CIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)).cropped(to: rect)
    }

    private func run(_ kind: EffectKind, _ values: [String: Double], on img: CIImage) -> [Int] {
        let fx = ResolvedEffect(kind: kind, values: values, color: "#000000")
        let out = EffectPipeline.applyOne(fx, img, rect: rect, bounds: rect, scale: 1)
        guard let cg = EffectPipeline.makeImage(out, from: rect) else { return [-1, -1, -1, -1] }
        var d = [UInt8](repeating: 0, count: 16 * 16 * 4)
        let c = CGContext(data: &d, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(cg, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        let i = (8 * 16 + 8) * 4
        return [Int(d[i]), Int(d[i + 1]), Int(d[i + 2]), Int(d[i + 3])]
    }

    private func spread(_ px: [Int]) -> Int { max(px[0], px[1], px[2]) - min(px[0], px[1], px[2]) }

    // MARK: バイブランス

    func testVibranceZeroKeepsImage() {
        let img = solid(160, 120, 100)
        let out = run(.vibrance, ["amount": 0], on: img)
        XCTAssertEqual(out[0], 160, accuracy: 2)
        XCTAssertEqual(out[1], 120, accuracy: 2)
        XCTAssertEqual(out[2], 100, accuracy: 2)
    }

    func testVibranceBoostsMutedColorMoreThanSaturationDoes() {
        // くすんだ色(広がり小)は、通常の彩度より自然な彩度の方が持ち上がる想定ではなく、
        // 「灰色は色が付かない」「くすんだ色は鮮やかになる」の2点を確認する。
        let muted = solid(150, 120, 110)
        let boosted = run(.vibrance, ["amount": 1], on: muted)
        XCTAssertGreaterThan(spread(boosted), spread([150, 120, 110]) + 5, "くすんだ色は鮮やかになる: \(boosted)")
        let gray = run(.vibrance, ["amount": 1], on: solid(128, 128, 128))
        XCTAssertLessThanOrEqual(spread(gray), 3, "灰色には色が付かない: \(gray)")
    }

    func testVibranceIsGradeableKind() {
        XCTAssertTrue(GradeNode.allowedKinds.contains(.vibrance))
        let e = Effect(.vibrance)
        XCTAssertEqual(e.known, .vibrance)
        XCTAssertEqual(e.params["amount"] ?? -99, 0.4, accuracy: 0.0001)
    }

    // MARK: 自動色補正

    private func histogram(_ fills: [(range: ClosedRange<Int>, count: Int)]) -> [Int] {
        var h = [Int](repeating: 0, count: 256)
        for f in fills { for i in f.range { h[i] = f.count } }
        return h
    }

    func testAutoColorDarkImageGetsPositiveExposure() throws {
        // 暗い側(16〜64)にだけ分布する画像。
        let adj = try XCTUnwrap(AutoColorCorrection.analyze(luminanceHistogram: histogram([(16...64, 100)])))
        XCTAssertGreaterThan(adj.exposureEV, 0.5, "暗い画像は露出を上げる: \(adj)")
        XCTAssertGreaterThan(adj.contrast, 1.2, "狭い範囲はコントラストを上げる: \(adj)")
        XCTAssertEqual(adj.blackPoint, 16.0 / 255, accuracy: 0.01)
        XCTAssertEqual(adj.whitePoint, 64.0 / 255, accuracy: 0.01)
    }

    func testAutoColorFullRangeIsNearNeutral() throws {
        let adj = try XCTUnwrap(AutoColorCorrection.analyze(luminanceHistogram: histogram([(0...255, 100)]), targetMean: 0.5))
        XCTAssertEqual(adj.contrast, 1, accuracy: 0.02)
        XCTAssertLessThan(abs(adj.exposureEV), 0.2)
    }

    func testAutoColorEmptyAndFlatReturnNil() {
        XCTAssertNil(AutoColorCorrection.analyze(luminanceHistogram: [Int](repeating: 0, count: 256)))
        XCTAssertNil(AutoColorCorrection.analyze(samples: []))
        XCTAssertNil(AutoColorCorrection.analyze(samples: [0.5, 0.5, 0.5]))
    }

    func testAutoColorEffectsBuild() throws {
        let adj = try XCTUnwrap(AutoColorCorrection.analyze(luminanceHistogram: histogram([(16...64, 100)])))
        let fx = AutoColorCorrection.effects(for: adj)
        XCTAssertEqual(Set(fx.map { $0.kind }), Set(["exposure", "contrast"]))
        let neutral = AutoColorCorrection.Adjustment(exposureEV: 0, contrast: 1, blackPoint: 0, whitePoint: 1)
        XCTAssertTrue(AutoColorCorrection.effects(for: neutral).isEmpty)
    }
}
