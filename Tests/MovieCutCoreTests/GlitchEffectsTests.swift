import XCTest
import CoreGraphics
import CoreImage
@testable import MovieCutCore

/// RGBずらし・グリッチの検証。画素ごとに色が違う非対称パターンにかけ、ずれた画素を数値で確認する。
final class GlitchEffectsTests: XCTestCase {
    static let w = 40, h = 30
    let helper = MirrorEffectTests()

    func src() -> CGImage { helper.patternImage() }

    func run(_ kind: EffectKind, _ values: [String: Double], time: Double = 0) -> [UInt8] {
        let s = src()
        let fx = [ResolvedEffect(kind: kind, values: values, color: "#000000", time: time)]
        let bounds = CGRect(x: 0, y: 0, width: s.width, height: s.height)
        let out = EffectPipeline.apply(CIImage(cgImage: s), effects: fx, bounds: bounds, scale: 1)
        return helper.rgba(EffectPipeline.makeImage(out, from: bounds)!)
    }

    func ch(_ d: [UInt8], _ x: Int, _ y: Int, _ k: Int) -> Int {
        let cx = min(max(x, 0), Self.w - 1), cy = min(max(y, 0), Self.h - 1)
        return Int(d[(cy * Self.w + cx) * 4 + k])
    }

    // MARK: 仕様

    func testRegisteredWithLabelAndParams() {
        XCTAssertEqual(EffectKind.rgbShift.label, "RGBずらし")
        XCTAssertEqual(EffectKind.rgbShift.params.map(\.key), ["amount", "direction"])
        XCTAssertEqual(EffectKind.rgbShift.spec("amount")?.defaultValue, 0)
        XCTAssertEqual(EffectKind.glitch.label, "グリッチ")
        XCTAssertEqual(EffectKind.glitch.params.map(\.key), ["amount", "bands", "seed", "fixed"])
        XCTAssertEqual(EffectKind.glitch.spec("fixed")?.defaultValue, 0)
        XCTAssertEqual(EffectKind.glitch.spec("fixed")?.unit, .toggle)
        for k in ["RGBずらし", "グリッチ", "ずれ量（px）", "帯の数", "シード", "固定", "水平", "垂直"] { XCTAssertTrue(L10n.hasEnglish(k), k) }
        XCTAssertEqual(RGBShift.direction(value: 1), .vertical)
        XCTAssertEqual(RGBShift.direction(value: .nan), .horizontal)
    }

    // MARK: RGBずらし

    func testRGBShiftHorizontalMovesOnlyRedAndBlue() {
        let s = helper.rgba(src()), d = 5
        let o = run(.rgbShift, ["amount": Double(d), "direction": 0])
        for y in 0..<Self.h { for x in 0..<Self.w {
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 0) - ch(s, x - d, y, 0)), 1, "赤は右へ \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 1) - ch(s, x, y, 1)), 1, "緑は固定 \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 2) - ch(s, x + d, y, 2)), 1, "青は左へ \(x),\(y)")
            XCTAssertEqual(ch(o, x, y, 3), 255)
        } }
    }

    func testRGBShiftVerticalMovesOnlyRedAndBlue() {
        let s = helper.rgba(src()), d = 4
        let o = run(.rgbShift, ["amount": Double(d), "direction": 1])
        for y in 0..<Self.h { for x in 0..<Self.w {
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 0) - ch(s, x, y + d, 0)), 1, "赤は上へ(画面) \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 1) - ch(s, x, y, 1)), 1, "緑は固定 \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 2) - ch(s, x, y - d, 2)), 1, "青は下へ(画面) \(x),\(y)")
        } }
    }

    func testRGBShiftZeroIsIdentity() {
        XCTAssertTrue(EffectPipeline.isIdentity(.rgbShift) { $0 == "amount" ? 0 : 0 })
        let s = helper.rgba(src())
        XCTAssertEqual(run(.rgbShift, ["amount": 0, "direction": 0]), s)
        XCTAssertEqual(run(.rgbShift, ["amount": 0, "direction": 1]), s)
    }

    // MARK: グリッチ

    func testGlitchDeterministicSameTime() {
        let v: [String: Double] = ["amount": 8, "bands": 6, "seed": 3]
        XCTAssertEqual(run(.glitch, v, time: 1.25), run(.glitch, v, time: 1.25))
        XCTAssertNotEqual(run(.glitch, v, time: 1.25), run(.glitch, v, time: 1.5), "時刻が違えば帯のずれも変わる")
        XCTAssertNotEqual(run(.glitch, v, time: 1.25), run(.glitch, ["amount": 8, "bands": 6, "seed": 4], time: 1.25), "seed が違えば変わる")
        XCTAssertEqual(GlitchEffect.shifts(bands: 6, maxShift: 8, seed: 3, tick: 75), GlitchEffect.shifts(bands: 6, maxShift: 8, seed: 3, tick: 75))
        XCTAssertEqual(GlitchEffect.tick(atClipTime: 1.25), 75)
        XCTAssertEqual(GlitchEffect.tick(atClipTime: 3.0 / 60), 3, "刻みの境界で 1 つ手前に落ちない")
    }

    func testGlitchZeroIsIdentity() {
        XCTAssertTrue(EffectPipeline.isIdentity(.glitch) { _ in 0 })
        XCTAssertEqual(run(.glitch, ["amount": 0, "bands": 8, "seed": 1], time: 2), helper.rgba(src()))
    }

    func testGlitchBandsShiftByTheirOwnAmount() {
        let s = helper.rgba(src()), bands = 5, amount = 9.0, time = 0.7
        let dx = GlitchEffect.shifts(bands: bands, maxShift: amount, seed: 11, tick: GlitchEffect.tick(atClipTime: time))
        XCTAssertTrue(dx.contains { $0 != 0 })
        XCTAssertTrue(dx.allSatisfy { abs($0) <= 9 })
        let edges = GlitchEffect.rowEdges(height: Self.h, bands: bands)
        XCTAssertEqual(edges, [0, 6, 12, 18, 24, 30])
        let o = run(.glitch, ["amount": amount, "bands": Double(bands), "seed": 11], time: time)
        for i in 0..<bands { for y in edges[i]..<edges[i + 1] { for x in 0..<Self.w { for k in 0..<4 {
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, k) - ch(s, x - dx[i], y, k)), 1, "帯\(i) 行\(y) 列\(x)")
        } } } }
    }

    func testGlitchTransparentHolesNotCreated() {
        let o = run(.glitch, ["amount": 30, "bands": 10, "seed": 5], time: 0.3)
        for i in stride(from: 3, to: o.count, by: 4) { XCTAssertEqual(o[i], 255) }
    }

    func testNoEffectClipPixelsUnchanged() {
        let s = src()
        let bounds = CGRect(x: 0, y: 0, width: s.width, height: s.height)
        let out = EffectPipeline.apply(CIImage(cgImage: s), effects: [], bounds: bounds, scale: 1)
        XCTAssertEqual(helper.rgba(EffectPipeline.makeImage(out, from: bounds)!), helper.rgba(s))
    }

    // MARK: 回帰(Opus 指摘の修正)

    /// 透明な背景に、(alpha, 白)の正方形(x 15..<25, y 10..<20)を置いた絵。premultiplied。
    func squareImage(alpha: UInt8) -> CGImage {
        var d = [UInt8](repeating: 0, count: Self.w * Self.h * 4)
        for y in 10..<20 { for x in 15..<25 { let i = (y * Self.w + x) * 4; d[i] = alpha; d[i + 1] = alpha; d[i + 2] = alpha; d[i + 3] = alpha } }
        let ctx = CGContext(data: &d, width: Self.w, height: Self.h, bitsPerComponent: 8, bytesPerRow: Self.w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    func runOn(_ s: CGImage, _ kind: EffectKind, _ values: [String: Double]) -> [UInt8] {
        let fx = [ResolvedEffect(kind: kind, values: values, color: "#000000")]
        let bounds = CGRect(x: 0, y: 0, width: s.width, height: s.height)
        let out = EffectPipeline.apply(CIImage(cgImage: s), effects: fx, bounds: bounds, scale: 1)
        return helper.rgba(EffectPipeline.makeImage(out, from: bounds)!)
    }

    func testMarginCoversRGBShiftAndGlitch() {
        let rgb = [ResolvedEffect(kind: .rgbShift, values: ["amount": 10, "direction": 0], color: "#000000")]
        XCTAssertEqual(EffectPipeline.margin(of: rgb, scale: 2), 20, accuracy: 1e-9)
        let gl = [ResolvedEffect(kind: .glitch, values: ["amount": 8, "bands": 6, "seed": 1, "fixed": 0], color: "#000000")]
        XCTAssertEqual(EffectPipeline.margin(of: gl, scale: 2), 17, accuracy: 1e-9, "(8*2).rounded() + 1(帯ずれの丸めの余裕)")
    }

    func testRGBShiftKeepsFringeOutsideTransparentShape() {
        let o = runOn(squareImage(alpha: 255), .rgbShift, ["amount": 4, "direction": 0])
        // 赤は右へ 4: 図形(〜x=24)の右外 x=27 に赤だけの縁。青は左へ: 左外 x=12 に青だけの縁。
        XCTAssertEqual(ch(o, 27, 15, 0), 255); XCTAssertEqual(ch(o, 27, 15, 1), 0); XCTAssertEqual(ch(o, 27, 15, 2), 0); XCTAssertEqual(ch(o, 27, 15, 3), 255)
        XCTAssertEqual(ch(o, 12, 15, 2), 255); XCTAssertEqual(ch(o, 12, 15, 0), 0); XCTAssertEqual(ch(o, 12, 15, 3), 255)
        XCTAssertEqual(ch(o, 20, 15, 3), 255); XCTAssertEqual(ch(o, 20, 15, 0), 255)
        XCTAssertEqual(ch(o, 30, 15, 3), 0, "ずれの届かない外側は透明のまま")
    }

    func testRGBShiftSemiTransparentNotDoubleDarkened() {
        let o = runOn(squareImage(alpha: 128), .rgbShift, ["amount": 4, "direction": 0])
        // 3 チャンネルが重なる中央は、元の絵(premultiplied で 128/128/128/128)のまま。
        for k in 0..<4 { XCTAssertLessThanOrEqual(abs(ch(o, 20, 15, k) - 128), 2, "中央 ch\(k)") }
        // 赤だけの縁は、半透明の赤(premultiplied で r=128, a=128)。
        XCTAssertLessThanOrEqual(abs(ch(o, 27, 15, 0) - 128), 2); XCTAssertLessThanOrEqual(abs(ch(o, 27, 15, 3) - 128), 2)
        XCTAssertLessThanOrEqual(ch(o, 27, 15, 1), 1)
    }

    /// 透明な背景に、色付き(r,g,b 不透明)の正方形(x 15..<25, y 10..<20)を置いた絵。
    func coloredSquareImage(r: UInt8, g: UInt8, b: UInt8) -> CGImage {
        var d = [UInt8](repeating: 0, count: Self.w * Self.h * 4)
        for y in 10..<20 { for x in 15..<25 { let i = (y * Self.w + x) * 4; d[i] = r; d[i + 1] = g; d[i + 2] = b; d[i + 3] = 255 } }
        let ctx = CGContext(data: &d, width: Self.w, height: Self.h, bitsPerComponent: 8, bytesPerRow: Self.w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    func testRGBShiftRedShapeHasNoBlackFringe() {
        let o = runOn(coloredSquareImage(r: 255, g: 0, b: 0), .rgbShift, ["amount": 4, "direction": 0])
        // 青がずれる左外(x=12)は、青チャンネルが 0 の図形なので何も出ない(透明のまま。黒い縁を出さない)。
        XCTAssertEqual(ch(o, 12, 15, 3), 0, "左外は透明のまま"); XCTAssertEqual(ch(o, 12, 15, 2), 0)
        // 赤がずれる右外(x=27)には赤の縁。
        XCTAssertEqual(ch(o, 27, 15, 0), 255); XCTAssertEqual(ch(o, 27, 15, 1), 0); XCTAssertEqual(ch(o, 27, 15, 3), 255)
        // 図形の中は元のまま。
        XCTAssertEqual(ch(o, 20, 15, 0), 255); XCTAssertEqual(ch(o, 20, 15, 3), 255)
    }

    func testMarginCoversRenderedShiftAtFractionalScale() {
        let scale = 0.667
        let rgb = [ResolvedEffect(kind: .rgbShift, values: ["amount": 7, "direction": 0], color: "#000000")]
        XCTAssertGreaterThanOrEqual(EffectPipeline.margin(of: rgb, scale: scale), (7 * scale).rounded())
        for amount in [3.0, 5.0, 7.0, 9.0, 11.0, 13.0] {
            let fx = [ResolvedEffect(kind: .rgbShift, values: ["amount": amount, "direction": 0], color: "#000000")]
            XCTAssertGreaterThanOrEqual(EffectPipeline.margin(of: fx, scale: scale), (amount * scale).rounded(), "rgbShift amount \(amount)")
            let gl = [ResolvedEffect(kind: .glitch, values: ["amount": amount, "bands": 6, "seed": 1, "fixed": 0], color: "#000000")]
            // 描画の最大ずれ = 帯ずれの丸め((rng*2-1)*maxShift を丸める)。maxShift を丸めた値以上を申告する。
            XCTAssertGreaterThanOrEqual(EffectPipeline.margin(of: gl, scale: scale), (amount * scale).rounded(), "glitch amount \(amount)")
        }
        // 小数 scale で、丸めた最大ずれ(amount*scale を切り上げ側へ丸めた値)にも届く。
        let gl = [ResolvedEffect(kind: .glitch, values: ["amount": 7, "bands": 6, "seed": 1, "fixed": 0], color: "#000000")]
        XCTAssertGreaterThanOrEqual(EffectPipeline.margin(of: gl, scale: scale), (7 * scale).rounded() + 1)
    }

    func testGlitchFixedIgnoresTime() {
        let v: [String: Double] = ["amount": 8, "bands": 6, "seed": 3, "fixed": 1]
        XCTAssertEqual(run(.glitch, v, time: 1.25), run(.glitch, v, time: 1.5))
        XCTAssertEqual(run(.glitch, v, time: 0), run(.glitch, v, time: 9.7))
        XCTAssertNotEqual(run(.glitch, v, time: 1.25), helper.rgba(src()), "固定でも形はある")
        XCTAssertNotEqual(run(.glitch, v, time: 1.25), run(.glitch, ["amount": 8, "bands": 6, "seed": 4, "fixed": 1], time: 1.25), "seed が違えば固定でも変わる")
        var w = v; w["fixed"] = 0
        XCTAssertNotEqual(run(.glitch, w, time: 1.25), run(.glitch, w, time: 1.5), "固定 0 は従来どおり時刻で変わる")
    }

    func testGlitchFixedResolvedTimeIsZero() {
        var clip = Clip(); clip.type = .image; clip.src = "/a.png"
        var g = Effect(.glitch); g.params = ["amount": 40, "bands": 16, "seed": 77, "fixed": 1]
        clip.effects = [g]
        XCTAssertEqual(EffectPipeline.resolve(clip, atClipTime: 0.5)[0].time, 0, "固定なら時刻は鍵に入れない")
    }

    // MARK: 保存・復元・キーフレーム・時刻

    func testSaveRestoreRoundTripAndKeyframe() throws {
        var clip = Clip(); clip.type = .image; clip.src = "/a.png"
        var a = Effect(.rgbShift); a.params = ["amount": 12, "direction": 1]
        var g = Effect(.glitch); g.params = ["amount": 40, "bands": 16, "seed": 77]
        clip.effects = [a, g]
        clip.keyframes["fx.1.amount"] = [Keyframe(t: 0, v: 0), Keyframe(t: 1, v: 100)]
        var p = Project(); p.tracks = [Track(name: "t")]; p.tracks[0].clips = [clip]
        let p2 = try Project.decode(from: try p.encoded())
        XCTAssertEqual(p, p2)
        let r = p2.allClips[0]
        XCTAssertEqual(r.effects[0].kind, "rgbShift"); XCTAssertEqual(r.effects[0].params["amount"], 12); XCTAssertEqual(r.effects[0].params["direction"], 1)
        XCTAssertEqual(r.effects[1].kind, "glitch"); XCTAssertEqual(r.effects[1].params["bands"], 16); XCTAssertEqual(r.effects[1].params["seed"], 77)
        let mid = EffectPipeline.resolve(r, atClipTime: 0.5)
        XCTAssertEqual(mid.count, 2)
        XCTAssertEqual(mid[1].v("amount"), 50, accuracy: 1e-9)
        XCTAssertEqual(mid[1].time, 0.5, "グリッチには解決時の時刻が入る")
        XCTAssertEqual(mid[0].time, 0, "他のエフェクトは時刻を持たない(キャッシュの鍵を変えない)")
    }
}
