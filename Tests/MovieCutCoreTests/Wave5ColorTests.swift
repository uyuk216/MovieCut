import XCTest
import ImageIO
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

    // MARK: 精査で足した確認(極端な分布・壊れた入力・フレームからの経路)

    func testAutoColorExtremeHistogramsStayBounded() throws {
        let cases: [[Int]] = [
            histogram([(0...0, 1000), (255...255, 1)]),          // ほぼ真っ黒 + 白い点 1 つ
            histogram([(254...255, 1000)]),                       // ほぼ真っ白
            histogram([(1...2, 1000)]),                           // ほぼ黒の狭い帯
            histogram([(0...0, 500), (255...255, 500)]),          // 黒と白に二分
            histogram([(100...100, Int.max / 1024)]),             // 大きな数
        ]
        for h in cases {
            guard let a = AutoColorCorrection.analyze(luminanceHistogram: h) else { continue }
            XCTAssertTrue(a.exposureEV.isFinite && a.exposureEV >= -2 && a.exposureEV <= 2, "\(a)")
            XCTAssertTrue(a.contrast.isFinite && a.contrast >= 1 && a.contrast <= 1.8, "\(a)")
            for e in AutoColorCorrection.effects(for: a) {
                for (k, v) in e.params {
                    let spec = try XCTUnwrap(EffectKind(rawValue: e.kind)?.params.first { $0.key == k })
                    XCTAssertTrue(spec.range.contains(v), "パラメータの範囲内: \(e.kind) \(k)=\(v)")
                }
            }
        }
    }

    func testAutoColorBrokenInputsDoNotProduceNaN() throws {
        var h = histogram([(16...64, 100)])
        h[200] = -5000
        let a = try XCTUnwrap(AutoColorCorrection.analyze(luminanceHistogram: h, clipFraction: .nan, targetMean: .nan))
        XCTAssertTrue(a.exposureEV.isFinite && a.contrast.isFinite)
        let b = try XCTUnwrap(AutoColorCorrection.analyze(luminanceHistogram: histogram([(16...64, 100)]), targetMean: 0))
        XCTAssertTrue(b.exposureEV.isFinite)
    }

    func testLuminanceHistogramSkipsTransparentAndUnpremultiplies() throws {
        // 2 画素: 透明(数えない)と、アルファ 128 で乗算済みの灰色(戻すと 200 前後)
        let px: [UInt8] = [0, 0, 0, 0, 100, 100, 100, 128]
        let h = try XCTUnwrap(AutoColorCorrection.luminanceHistogram(rgbaPremultiplied: px, width: 2, height: 1))
        XCTAssertEqual(h.reduce(0, +), 1)
        XCTAssertEqual(h.firstIndex { $0 > 0 }, 199)
        XCTAssertNil(AutoColorCorrection.luminanceHistogram(rgbaPremultiplied: [0, 0, 0], width: 1, height: 1))
    }

    func testIsolatedProjectAndApplyingReplaceExposureContrast() throws {
        var p = Project()
        p.bg = "#ff0000"
        var other = Track(); var o = Clip(); o.type = .image; o.start = 0; o.duration = 5; other.clips = [o]
        var c = Clip(); c.type = .image; c.start = 0; c.duration = 5; c.opacity = 0.2
        c.effects = [Effect(.exposure), Effect(.vibrance), Effect(.contrast)]
        var t = Track(); t.clips = [c]
        p.tracks = [other, t]
        let iso = try XCTUnwrap(AutoColorCorrection.isolatedProject(for: c, in: p))
        XCTAssertEqual(iso.tracks.count, 1)
        XCTAssertTrue(iso.hasTransparentBackground)
        XCTAssertTrue(iso.tracks[0].clips[0].effects.isEmpty, "素の素材で計る(補正は先頭に入る)")
        XCTAssertEqual(iso.tracks[0].clips[0].opacityOrDefault, 1)
        var text = Clip(); text.type = .text
        XCTAssertNil(AutoColorCorrection.isolatedProject(for: text, in: p))

        let adj = AutoColorCorrection.Adjustment(exposureEV: 0.7, contrast: 1.3, blackPoint: 0, whitePoint: 1)
        // 既存: [露出, 自然な彩度, コントラスト]。自然な彩度(番号 1)にキーフレーム、露出(番号 0)にもキーフレーム
        var k = c
        k.keyframes[EffectKey.make(1, "amount")] = [Keyframe(t: 0, v: 0.1), Keyframe(t: 1, v: 0.9)]
        k.keyframes[EffectKey.make(0, "ev")] = [Keyframe(t: 0, v: 1)]
        XCTAssertTrue(AutoColorCorrection.apply(adj, to: &k))
        XCTAssertEqual(k.effects.map(\.kind), ["exposure", "contrast", "vibrance"], "押し直しても積み重ならない")
        XCTAssertEqual(k.effects[0].params["ev"] ?? 0, 0.7, accuracy: 1e-9)
        XCTAssertEqual(k.keyframes[EffectKey.make(2, "amount")]?.count, 2, "自然な彩度のキーフレームは新しい番号へ付け替える")
        XCTAssertNil(k.keyframes[EffectKey.make(0, "ev")], "置き換えた露出の古いキーフレームは消す")
        XCTAssertNil(k.keyframes[EffectKey.make(1, "amount")])
        XCTAssertFalse(AutoColorCorrection.apply(adj, to: &k), "同じ補正をもう一度当てても変わらない")
        let neutral = AutoColorCorrection.Adjustment(exposureEV: 0, contrast: 1, blackPoint: 0, whitePoint: 1)
        var n = c
        XCTAssertTrue(AutoColorCorrection.apply(neutral, to: &n))
        XCTAssertEqual(n.effects.map(\.kind), ["vibrance"])
    }

    /// 描画経路での確認: 暗い 2 段の画像を、プレビューと同じ Renderer で単体に描いて計る → 補正 → 描き直すと明るくなる。
    /// 余白(透明)は数えない。
    func testEndToEndAutoColorThroughRealRenderer() throws {
        let w = 40, h = 40
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 20.0 / 255, green: 20.0 / 255, blue: 20.0 / 255, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
        ctx.setFillColor(CGColor(srgbRed: 70.0 / 255, green: 70.0 / 255, blue: 70.0 / 255, alpha: 1)); ctx.fill(CGRect(x: 20, y: 0, width: 20, height: 40))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("w5ac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("dark.png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        var c = Clip(); c.id = "i"; c.type = .image; c.src = url.path; c.start = 0; c.duration = 2; c.x = 0.5; c.y = 0.5; c.scale = 1
        var p = Project(); p.width = 192; p.height = 108; p.bg = "#ffffff"; p.characters = []
        var t = Track(name: "L1"); t.clips = [c]; p.tracks = [t]

        let iso = try XCTUnwrap(AutoColorCorrection.isolatedProject(for: c, in: p))
        let img = try XCTUnwrap(Renderer(project: iso, assets: RenderAssets()).renderImage(t: 0.5))
        let hist = try XCTUnwrap(AutoColorCorrection.luminanceHistogram(image: img))
        let counted = hist.reduce(0, +)
        XCTAssertGreaterThan(counted, 0)
        XCTAssertLessThan(counted, img.width * img.height, "余白(透明)は数えない")
        XCTAssertEqual(hist[255], 0, "白い背景は混ざらない")
        let adj = try XCTUnwrap(AutoColorCorrection.analyze(luminanceHistogram: hist))
        XCTAssertGreaterThan(adj.exposureEV, 0.5, "\(adj)")

        func meanLuma(_ clip: Clip) throws -> Double {
            var q = iso; q.tracks[0].clips = [clip]
            let im = try XCTUnwrap(Renderer(project: q, assets: RenderAssets()).renderImage(t: 0.5))
            let hh = try XCTUnwrap(AutoColorCorrection.luminanceHistogram(image: im))
            let n = Double(hh.reduce(0, +))
            return hh.enumerated().reduce(0.0) { $0 + Double($1.offset * $1.element) } / n / 255
        }
        var fixed = iso.tracks[0].clips[0]
        XCTAssertTrue(AutoColorCorrection.apply(adj, to: &fixed))
        let before = try meanLuma(iso.tracks[0].clips[0]), after = try meanLuma(fixed)
        XCTAssertGreaterThan(after, before + 0.1, "明るくなる: \(before) → \(after)")
    }
}
