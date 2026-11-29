import XCTest
import CoreGraphics
import CoreImage
@testable import MovieCutCore

/// ミラーエフェクトの検証。画素がすべて違う非対称パターンに 4 方向・複数の分割位置でかけ、
/// 境界に対する鏡像(出力(境界の手前 i 画素) == 出力(境界の先 i 画素))と、元の側が変わらないことを数値で見る。
final class MirrorEffectTests: XCTestCase {
    static let w = 40, h = 30

    /// 画素ごとに色が違う(x と y で R・G が変わる)不透明な画像。左右・上下どちらにも非対称。
    func patternImage() -> CGImage {
        var d = [UInt8](repeating: 255, count: Self.w * Self.h * 4)
        for y in 0..<Self.h { for x in 0..<Self.w {
            let i = (y * Self.w + x) * 4
            d[i] = UInt8(x * 6); d[i + 1] = UInt8(y * 8); d[i + 2] = UInt8((x * 7 + y * 3) % 256); d[i + 3] = 255
        } }
        let ctx = CGContext(data: &d, width: Self.w, height: Self.h, bitsPerComponent: 8, bytesPerRow: Self.w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    func rgba(_ img: CGImage) -> [UInt8] {
        var d = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let c = CGContext(data: &d, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return d
    }

    func apply(_ src: CGImage, _ values: [String: Double]) -> [UInt8] {
        let fx = [ResolvedEffect(kind: .mirror, values: values, color: "#000000")]
        let bounds = CGRect(x: 0, y: 0, width: src.width, height: src.height)
        let out = EffectPipeline.apply(CIImage(cgImage: src), effects: fx, bounds: bounds, scale: 1)
        return rgba(EffectPipeline.makeImage(out, from: bounds)!)
    }

    func px(_ d: [UInt8], _ x: Int, _ y: Int) -> [UInt8] { let i = (y * Self.w + x) * 4; return Array(d[i..<i + 4]) }

    /// 期待値: 境界 b(画素数、左端/上端から)。埋める側は 2b−1−p の画素(絵の外は端の画素)。
    func expected(_ src: [UInt8], direction: Int, b: Int) -> [UInt8] {
        var out = src
        func put(_ x: Int, _ y: Int, from sx: Int, _ sy: Int) {
            let sx = min(max(sx, 0), Self.w - 1), sy = min(max(sy, 0), Self.h - 1)
            for k in 0..<4 { out[(y * Self.w + x) * 4 + k] = src[(sy * Self.w + sx) * 4 + k] }
        }
        for y in 0..<Self.h { for x in 0..<Self.w {
            switch direction {
            case 0: if x >= b { put(x, y, from: 2 * b - 1 - x, y) }
            case 1: if x < b { put(x, y, from: 2 * b - 1 - x, y) }
            case 2: if y >= b { put(x, y, from: x, 2 * b - 1 - y) }   // 上側(y 小)を残し、下側を埋める
            default: if y < b { put(x, y, from: x, 2 * b - 1 - y) }   // 下側を残し、上側を埋める
            }
        } }
        return out
    }

    /// 元画像との比較は、CoreImage の色空間往復による ±1 階調の量子化誤差を許す(出力どうしの対称性は厳密に 0)。
    func near(_ a: [UInt8], _ b: [UInt8], _ msg: String = "", line: UInt = #line) { XCTAssertLessThanOrEqual(maxDiff(a, b), 1, msg, line: line) }

    func maxDiff(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0 }

    // MARK: 仕様

    func testRegisteredWithLabelAndParams() {
        XCTAssertEqual(EffectKind.mirror.label, "ミラー")
        XCTAssertEqual(EffectKind.mirror.params.map(\.key), ["direction", "split"])
        XCTAssertEqual(EffectKind.mirror.spec("direction")?.unit, .mirrorDirection)
        XCTAssertEqual(EffectKind.mirror.spec("direction")?.range, 0...3)
        XCTAssertEqual(EffectKind.mirror.spec("split")?.range, 0...1)
        XCTAssertEqual(EffectKind.mirror.spec("split")?.defaultValue, 0.5)
        XCTAssertEqual(EffectKind.mirror.params.count, 2, "強さ等の余計な引数は無い")
        for k in ["ミラー", "方向", "分割位置", "左→右", "右→左", "上→下", "下→上"] { XCTAssertTrue(L10n.hasEnglish(k), k) }
    }

    func testDirectionMapping() {
        XCTAssertEqual(MirrorEffect.direction(value: 0), .leftToRight)
        XCTAssertEqual(MirrorEffect.direction(value: 1), .rightToLeft)
        XCTAssertEqual(MirrorEffect.direction(value: 2), .topToBottom)
        XCTAssertEqual(MirrorEffect.direction(value: 3), .bottomToTop)
        XCTAssertEqual(MirrorEffect.direction(value: 99), .bottomToTop)
        XCTAssertEqual(MirrorEffect.direction(value: .nan), .leftToRight)
    }

    // MARK: 画素検証

    func testMirrorSymmetryAllDirectionsAndSplits() {
        let src = patternImage(); let base = rgba(src)
        for dir in 0...3 {
            for split in [0.5, 0.25, 0.75, 0.4] {
                let len = dir < 2 ? Self.w : Self.h
                let b = Int((split * Double(len)).rounded())
                let out = apply(src, ["direction": Double(dir), "split": split])
                XCTAssertLessThanOrEqual(maxDiff(out, expected(base, direction: dir, b: b)), 1, "dir=\(dir) split=\(split): 期待の鏡像と全画素一致(±1 まで)")
            }
        }
    }

    func testSymmetryAroundBoundaryAtHalf() {
        let src = patternImage(); let base = rgba(src)
        // 左→右 0.5: 境界 x=20 を挟んで 出力(19−i) == 出力(20+i)、左半分は元のまま
        let lr = apply(src, ["direction": 0, "split": 0.5])
        for y in 0..<Self.h { for i in 0..<20 {
            XCTAssertEqual(px(lr, 19 - i, y), px(lr, 20 + i, y)); near(px(lr, 19 - i, y), px(base, 19 - i, y))
        } }
        // 右→左: 右半分が元のまま、左へ複写
        let rl = apply(src, ["direction": 1, "split": 0.5])
        for y in 0..<Self.h { for i in 0..<20 {
            XCTAssertEqual(px(rl, 19 - i, y), px(rl, 20 + i, y)); near(px(rl, 20 + i, y), px(base, 20 + i, y))
        } }
        // 上→下: 境界 y=15。上(画面の上=行番号小)が元のまま
        let tb = apply(src, ["direction": 2, "split": 0.5])
        for x in 0..<Self.w { for i in 0..<15 {
            XCTAssertEqual(px(tb, x, 14 - i), px(tb, x, 15 + i)); near(px(tb, x, 14 - i), px(base, x, 14 - i))
        } }
        let bt = apply(src, ["direction": 3, "split": 0.5])
        for x in 0..<Self.w { for i in 0..<15 {
            XCTAssertEqual(px(bt, x, 14 - i), px(bt, x, 15 + i)); near(px(bt, x, 15 + i), px(base, x, 15 + i))
        } }
    }

    func testSplitQuarterBoundaryPosition() {
        let src = patternImage(); let base = rgba(src)
        // 左→右 0.25: 境界 x=10。x<10 は元のまま、x=10 は x=9 と同じ、x=19 は x=0 と同じ、x≥20 は端(x=0)の延長
        let out = apply(src, ["direction": 0, "split": 0.25])
        near(px(out, 9, 5), px(base, 9, 5))
        near(px(out, 10, 5), px(base, 9, 5))
        near(px(out, 19, 5), px(base, 0, 5))
        near(px(out, 25, 5), px(base, 0, 5), "鏡像が元の絵の外へ出た所は端の画素")
        XCTAssertGreaterThan(maxDiff(px(out, 10, 5), px(base, 10, 5)), 1, "境界位置が 0.5 でないことを画素で区別できる")
    }

    // MARK: 恒等・解決・保存

    func testIdentityConditions() {
        XCTAssertTrue(MirrorEffect.isIdentity(direction: 0, split: 1))
        XCTAssertTrue(MirrorEffect.isIdentity(direction: 2, split: 1))
        XCTAssertTrue(MirrorEffect.isIdentity(direction: 1, split: 0))
        XCTAssertTrue(MirrorEffect.isIdentity(direction: 3, split: 0))
        XCTAssertFalse(MirrorEffect.isIdentity(direction: 0, split: 0.5))
        // 既定値で追加すると効く(恒等で捨てられない)
        var c = Clip(); c.effects = [Effect(.mirror)]
        XCTAssertEqual(EffectPipeline.resolve(c, atClipTime: 0).count, 1)
        // 恒等値では画素が一致
        let src = patternImage()
        XCTAssertEqual(apply(src, ["direction": 0, "split": 1]), rgba(src))
        XCTAssertEqual(apply(src, ["direction": 1, "split": 0]), rgba(src))
    }

    func testNoEffectClipPixelsUnchanged() {
        let src = patternImage()
        let bounds = CGRect(x: 0, y: 0, width: src.width, height: src.height)
        let out = EffectPipeline.apply(CIImage(cgImage: src), effects: [], bounds: bounds, scale: 1)
        XCTAssertEqual(rgba(EffectPipeline.makeImage(out, from: bounds)!), rgba(src))
    }

    func testSaveRestoreRoundTripAndKeyframe() throws {
        var clip = Clip(); clip.type = .image; clip.src = "/a.png"
        var m = Effect(.mirror); m.params = ["direction": 3, "split": 0.25]
        clip.effects = [m]
        clip.keyframes["fx.0.split"] = [Keyframe(t: 0, v: 0.2), Keyframe(t: 1, v: 0.8)]
        var p = Project(); p.tracks = [Track(name: "t")]; p.tracks[0].clips = [clip]
        let p2 = try Project.decode(from: try p.encoded())
        XCTAssertEqual(p, p2)
        let r = p2.allClips[0]
        XCTAssertEqual(r.effects[0].kind, "mirror")
        XCTAssertEqual(r.effects[0].params["direction"], 3)
        XCTAssertEqual(r.effects[0].params["split"], 0.25)
        let mid = EffectPipeline.resolve(r, atClipTime: 0.5)
        XCTAssertEqual(mid.count, 1)
        XCTAssertEqual(mid[0].v("split"), 0.5, accuracy: 1e-9, "分割位置はキーフレームで補間される")
        XCTAssertEqual(mid[0].v("direction"), 3)
    }

    // MARK: 境界の丸め・端の仕様(Opus 指摘の回帰)

    /// 任意サイズの非対称パターン(画素ごとに色が違う)。
    func pattern(_ w: Int, _ h: Int) -> CGImage {
        var d = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            d[i] = UInt8((x * 5) % 256); d[i + 1] = UInt8((y * 9) % 256); d[i + 2] = UInt8((x * 7 + y * 3) % 256)
        } }
        let ctx = CGContext(data: &d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    /// 画像は (0,0,w,h) に置き、鏡の計算に使う bounds だけを任意にして適用する。
    func applyWith(_ src: CGImage, bounds: CGRect, direction: Int, split: Double) -> [UInt8] {
        let fx = [ResolvedEffect(kind: .mirror, values: ["direction": Double(direction), "split": split], color: "#000000")]
        let ext = CGRect(x: 0, y: 0, width: src.width, height: src.height)
        let out = EffectPipeline.apply(CIImage(cgImage: src), effects: fx, bounds: bounds, scale: 1)
        return rgba(EffectPipeline.makeImage(out, from: ext)!)
    }

    /// 出力どうしの画素単位の対称性: 境界 b(左端/上端から)で 出力(b−1−i) == 出力(b+i)。
    func assertSymmetric(_ out: [UInt8], w: Int, h: Int, direction: Int, b: Int, _ msg: String, line: UInt = #line) {
        func p(_ x: Int, _ y: Int) -> [UInt8] { let i = (y * w + x) * 4; return Array(out[i..<i + 4]) }
        let horizontal = direction < 2
        let len = horizontal ? w : h
        for i in 0..<min(b, len - b) {
            for t in 0..<(horizontal ? h : w) {
                let (a, c) = horizontal ? (p(b - 1 - i, t), p(b + i, t)) : (p(t, b - 1 - i), p(t, b + i))
                XCTAssertEqual(a, c, "\(msg) i=\(i) t=\(t)", line: line)
                if a != c { return }
            }
        }
    }

    func testSymmetryWithFractionalBoundsOrigin() {
        let w = Self.w, h = Self.h
        let src = patternImage()
        for (ox, oy) in [(0.3, 0.3), (0.7, 0.2), (459.5 - 459, 0.25), (0.45, 0.6)] {
            let bounds = CGRect(x: ox, y: oy, width: Double(w), height: Double(h))
            for dir in 0...3 {
                let horizontal = dir < 2
                let offset = (0.5 * Double(horizontal ? w : h)).rounded()
                // CI 座標の境界(丸め後)→ 左端/上端からの画素数 b
                let b: Int = horizontal ? Int((ox + offset).rounded()) : h - Int((oy + Double(h) - offset).rounded())
                let out = applyWith(src, bounds: bounds, direction: dir, split: 0.5)
                assertSymmetric(out, w: w, h: h, direction: dir, b: b, "origin=(\(ox),\(oy)) dir=\(dir)")
            }
        }
    }

    func testSymmetryWithOddSizeAndFractionalOrigin() {
        let w = 41, h = 31
        let src = pattern(w, h)
        for (ox, oy) in [(0.0, 0.0), (0.3, 0.3), (0.6, 0.35)] {
            let bounds = CGRect(x: ox, y: oy, width: Double(w), height: Double(h))
            for dir in 0...3 {
                for split in [0.5, 0.3] {
                    let horizontal = dir < 2
                    let len = horizontal ? w : h
                    let offset = (split * Double(len)).rounded()
                    let b: Int = horizontal ? Int((ox + offset).rounded()) : h - Int((oy + Double(h) - offset).rounded())
                    let out = applyWith(src, bounds: bounds, direction: dir, split: split)
                    assertSymmetric(out, w: w, h: h, direction: dir, b: b, "odd origin=(\(ox),\(oy)) dir=\(dir) split=\(split)")
                }
            }
        }
    }

    func testZeroKeptSideIsIdentity() {
        // 残す側が空になる端(左→右・上→下は split=0、右→左・下→上は split=1)は何もしない
        let src = patternImage(); let base = rgba(src)
        for (dir, split) in [(0, 0.0), (2, 0.0), (1, 1.0), (3, 1.0), (0, 0.001), (3, 0.999)] {
            XCTAssertEqual(apply(src, ["direction": Double(dir), "split": split]), base, "dir=\(dir) split=\(split)")
            let frac = CGRect(x: 0.3, y: 0.3, width: Double(Self.w), height: Double(Self.h))
            XCTAssertEqual(applyWith(src, bounds: frac, direction: dir, split: split), base, "小数 bounds dir=\(dir) split=\(split)")
        }
        let odd = pattern(41, 31), oddBase = rgba(odd)
        for (dir, split) in [(0, 0.0), (2, 0.0), (1, 1.0), (3, 1.0)] {
            XCTAssertEqual(applyWith(odd, bounds: CGRect(x: 0, y: 0, width: 41, height: 31), direction: dir, split: split), oddBase, "奇数 dir=\(dir) split=\(split)")
        }
    }
}
