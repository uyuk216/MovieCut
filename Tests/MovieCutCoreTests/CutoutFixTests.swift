import XCTest
import CoreGraphics
import CoreImage
import CoreVideo
@testable import MovieCutCore

/// 機能7(AI切り抜き・物体除去)の Opus 指摘修正の回帰テスト。
/// 作業解像度の上限(指摘1・2・4)、全面が穴(指摘6)、除去モードの引き継ぎ(指摘3)、人物マスクの向きと中間値(指摘5)。
final class CutoutFixTests: XCTestCase {
    private let ctx = CIContext(options: [.useSoftwareRenderer: true])

    /// 市松模様(8 画素)の単色でない画像。ぼやけた複製と元絵を見分けるために使う。
    private func checker(_ w: Int, _ h: Int) -> CIImage {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let v: UInt8 = ((x / 8) + (y / 8)) % 2 == 0 ? 0 : 255
            let i = (y * w + x) * 4
            px[i] = v; px[i + 1] = v; px[i + 2] = v
        } }
        let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                         provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return CIImage(cgImage: cg)
    }

    private func white(_ rect: CGRect, in ext: CGRect) -> CIImage {
        CIImage(color: .white).cropped(to: rect).composited(over: CIImage(color: .black).cropped(to: ext)).cropped(to: ext)
    }

    private func pixels(_ img: CIImage, _ rect: CGRect) throws -> [UInt8] {
        let w = Int(rect.width), h = Int(rect.height)
        var d = [UInt8](repeating: 0, count: w * h * 4)
        ctx.render(img, toBitmap: &d, rowBytes: w * 4, bounds: rect, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return d
    }

    // MARK: 指摘1・2・4 作業解像度の上限

    func testWorkingSizeIsCappedForLargeImages() {
        let cap = Inpainting.workingMaxSide
        XCTAssertEqual(cap, 640, "プレビューの上限(長辺 640)と同じ")
        for maxSide in [nil, 640, 4000] as [Int?] {
            let s = Inpainting.workingSize(width: 3840, height: 2160, maxSide: maxSide)
            XCTAssertLessThanOrEqual(max(s.width, s.height), cap, "maxSide=\(String(describing: maxSide)) でも作業解像度は上限以下")
            XCTAssertEqual(Double(s.width) / Double(s.height), 3840.0 / 2160.0, accuracy: 0.02, "縦横比は保つ")
        }
        let small = Inpainting.workingSize(width: 200, height: 100, maxSide: nil)
        XCTAssertEqual(small.width, 200, "上限より小さい画像は縮小しない")
        XCTAssertEqual(Inpainting.workingSize(width: 3840, height: 2160, maxSide: 64).width, 64, "より小さい指定はそれを使う")
    }

    func testRelaxIterationsFollowWorkingSize() {
        XCTAssertEqual(Inpainting.relaxIterations(forLongSide: 640), Inpainting.defaultRelaxIterations)
        XCTAssertEqual(Inpainting.relaxIterations(forLongSide: 64), Inpainting.defaultRelaxIterations, "小さい画像でも減らさない")
        XCTAssertGreaterThan(Inpainting.relaxIterations(forLongSide: 1280), Inpainting.defaultRelaxIterations, "大きい作業解像度では増やす")
        XCTAssertEqual(Inpainting.relaxIterations(forLongSide: 640), Inpainting.relaxIterations(forLongSide: 640),
                       "同じ作業解像度なら反復回数は同じ(プレビューと書き出しで仕上がりが揃う)")
    }

    /// 1920×1080 で画面の半分ほどが穴。上限なし(nil)でも作業量は上限つきなので終わる。
    /// 時間の上限は「固まらない・フル解像度で埋め戻す退行をしない」ための番人であり、
    /// 性能の仕様ではない。単独実行では約4秒だが、全体テストの並行負荷では実時間が
    /// 大きく伸びるため、余裕を持たせている(ライン6の監査を受けた調整)。
    /// 上限なしで埋めると作業量は桁違い(長辺比で反復増+面積比)になり、この上限でも検出できる。
    func testLargeImageWithBigHoleFinishesInBoundedTime() throws {
        let ext = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let img = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.8)).cropped(to: ext)
        let mask = white(CGRect(x: 480, y: 0, width: 960, height: 1080), in: ext)
        let t0 = Date()
        let out = Inpainting.apply(img, holeMask: mask, maxSide: nil)
        let px = try pixels(out, CGRect(x: 900, y: 500, width: 4, height: 4))
        XCTAssertLessThan(Date().timeIntervalSince(t0), 20, "フル解像度で埋めない(作業量は入力の大きさに比例しない)")
        XCTAssertEqual(Int(px[0]), 51, accuracy: 6); XCTAssertEqual(Int(px[2]), 204, accuracy: 6)
    }

    /// プレビュー(maxSide 640)と書き出し(nil)は同じ方針なので、同じ入力から同じ絵になる。
    func testPreviewAndExportGiveSameResult() throws {
        let ext = CGRect(x: 0, y: 0, width: 1280, height: 720)
        // 横グラデーション + 中央の穴
        var px = [UInt8](repeating: 255, count: 1280 * 720 * 4)
        for y in 0..<720 { for x in 0..<1280 { let i = (y * 1280 + x) * 4; let v = UInt8(x * 255 / 1279); px[i] = v; px[i + 1] = v; px[i + 2] = v } }
        let cg = CGImage(width: 1280, height: 720, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 5120, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                         provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let img = CIImage(cgImage: cg)
        let mask = white(CGRect(x: 400, y: 200, width: 480, height: 320), in: ext)
        let probe = CGRect(x: 600, y: 350, width: 4, height: 4)
        let a = try pixels(Inpainting.apply(img, holeMask: mask, maxSide: 640), probe)
        let b = try pixels(Inpainting.apply(img, holeMask: mask, maxSide: nil), probe)
        XCTAssertEqual(Int(a[0]), Int(b[0]), accuracy: 2)
        XCTAssertEqual(Int(a[0]), 600 * 255 / 1279, accuracy: 12, "線形グラデーションは連続に埋まる")
    }

    // MARK: 指摘4 静止画・連番・PNG+WAV の書き出し経路

    /// 経路ごとの指定は無くなり、`Renderer` は常に上限つきの作業解像度を使う(フル解像度の別経路は無い)。
    func testRendererUsesCappedInpaintingOnEveryPath() {
        XCTAssertEqual(ObjectMaskRenderer.defaultInpaintMaxSide, Inpainting.workingMaxSide)
        XCTAssertEqual(Renderer.inpaintMaxSide, Inpainting.workingMaxSide, "静止画・連番・PNG+WAV・動画で同じ方針")
    }

    // MARK: 指摘6 全面が穴

    func testFullyHoleImageIsNotReplacedByBlurredCopy() throws {
        let ext = CGRect(x: 0, y: 0, width: 128, height: 128)
        let img = checker(128, 128)
        let out = Inpainting.apply(img, holeMask: white(ext, in: ext), maxSide: 32)
        XCTAssertEqual(try pixels(out, ext), try pixels(img, ext), "埋める材料が無いので元の画像のまま(ぼやけた複製にしない)")
    }

    // MARK: 指摘3 作り直しで除去モードを引き継ぐ

    func testRebuildInheritsRemovalFeatherInvert() {
        var prev = ObjectMask(sourceClipId: "s", seedRect: TrackRect(x: 0.3, y: 0.3, w: 0.4, h: 0.4), removal: true)
        prev.feather = 0.4; prev.invert = true
        let o = ObjectMaskPropagation.options(inheriting: prev, invertOverride: nil)
        XCTAssertTrue(o.removal); XCTAssertEqual(o.feather, 0.4); XCTAssertTrue(o.invert)
        XCTAssertFalse(ObjectMaskPropagation.options(inheriting: nil, invertOverride: nil).removal)
        XCTAssertFalse(ObjectMaskPropagation.options(inheriting: prev, invertOverride: false).invert, "人物(自動)の指定は反転だけ上書き")
        XCTAssertTrue(ObjectMaskPropagation.options(inheriting: prev, invertOverride: false).removal, "上書きしても除去モードは残る")
        let rect = TrackRect(x: 0.3, y: 0.3, w: 0.4, h: 0.4)
        let om = ObjectMaskPropagation.build(sourceClipId: "s", seedTime: 0, seedRect: rect, seedMaskBase64: nil,
                                             track: ObjectTrack(sourceClipId: "s", startRect: rect, samples: [TrackSample(t: 0, rect: rect)]),
                                             feather: o.feather, invert: o.invert, removal: o.removal)
        XCTAssertEqual(om?.removal, true)
    }

    // MARK: 指摘5 人物マスクの向きと中間値(CIImage(cvPixelBuffer:) の実経路)

    private func buffer(_ w: Int, _ h: Int, _ value: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_OneComponent8, nil, &pb)
        let b = try XCTUnwrap(pb)
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(b)
        for y in 0..<h { for x in 0..<w { base[y * bpr + x] = value(x, y) } }   // 1 行目 = 画像の上端
        return b
    }

    func testPersonMaskOrientationThroughPixelBuffer() throws {
        // 左上寄りの縦長(x 8..<24, y 4..<36 / 64×64)。上下左右が非対称。
        let b = try buffer(64, 64) { x, y in (8..<24).contains(x) && (4..<36).contains(y) ? 255 : 0 }
        let inst = try XCTUnwrap(PersonMaskInstance.make(from: CIImage(cvPixelBuffer: b), imageSize: CGSize(width: 320, height: 160), context: ctx).first)
        XCTAssertEqual(inst.rect.x, 8.0 / 64, accuracy: 0.02)
        XCTAssertEqual(inst.rect.y, 4.0 / 64, accuracy: 0.02, "上端が上(左上原点)")
        XCTAssertEqual(inst.rect.w, 16.0 / 64, accuracy: 0.02)
        XCTAssertEqual(inst.rect.h, 32.0 / 64, accuracy: 0.02)
    }

    /// 縁の中間値(0.5 相当)が暗くならず、外接矩形が縮まない。
    func testPersonMaskMidValueKeepsRectAndValue() throws {
        // 中央の芯(255)の周りに 1 画素幅で 128(0.5)の縁。
        let b = try buffer(64, 64) { x, y in
            if (16..<48).contains(x) && (16..<48).contains(y) { return 255 }
            if (15..<49).contains(x) && (15..<49).contains(y) { return 128 }
            return 0
        }
        let inst = try XCTUnwrap(PersonMaskInstance.make(from: CIImage(cvPixelBuffer: b), imageSize: CGSize(width: 64, height: 64), context: ctx).first)
        var d = [UInt8](repeating: 0, count: 64 * 64)
        let c = CGContext(data: &d, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                          bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        c.draw(inst.mask, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let edge = Int(d[(64 - 1 - 32) * 64 + 15])   // 左の縁の 1 画素(CGContext は下原点)
        XCTAssertEqual(edge, 128, accuracy: 8, "縁の中間値がガンマで暗くならない(実測: \(edge))")
        XCTAssertEqual(inst.rect.x, 15.0 / 64, accuracy: 0.001, "縁まで含めた外接矩形(実測 x=\(inst.rect.x))")
    }

    // MARK: 指摘5(再) 生バイトでの検証(CGContext に描かず dataProvider を直接読む)

    private func rawByte(_ cg: CGImage, x: Int, y: Int) throws -> UInt8 {
        XCTAssertEqual(cg.bitsPerPixel, 8, "L8 のまま取り出される")
        let data = try XCTUnwrap(cg.dataProvider?.data)
        let ptr = try XCTUnwrap(CFDataGetBytePtr(data))
        return ptr[y * cg.bytesPerRow + x]   // 行 0 = 画像の上端
    }

    private func midValueInstance() throws -> ForegroundInstance {
        let b = try buffer(64, 64) { x, y in
            if (16..<48).contains(x) && (16..<48).contains(y) { return 255 }
            if (15..<49).contains(x) && (15..<49).contains(y) { return 128 }
            return 0
        }
        return try XCTUnwrap(PersonMaskInstance.make(from: CIImage(cvPixelBuffer: b), imageSize: CGSize(width: 64, height: 64), context: ctx).first)
    }

    func testPersonMaskRawBytesMidValue() throws {
        let inst = try midValueInstance()
        let edge = try rawByte(inst.mask, x: 15, y: 32)
        let core = try rawByte(inst.mask, x: 32, y: 32)
        let out = try rawByte(inst.mask, x: 5, y: 32)
        print("RAWBYTES edge=\(edge) core=\(core) out=\(out) cs=\(String(describing: inst.mask.colorSpace?.name))")
        XCTAssertEqual(core, 255); XCTAssertEqual(out, 0)
        XCTAssertEqual(Int(edge), 128, accuracy: 8, "生バイトで縁の中間値が保たれる(実測: \(edge))")
    }

    /// 後段(cropped → pngBase64 → 復号 → 外接矩形)へ渡っても縁が残る。
    func testPersonMaskMidValueSurvivesDownstream() throws {
        let inst = try midValueInstance()
        let crop = try XCTUnwrap(ObjectMaskImage.cropped(inst.mask, toNormalized: inst.rect))
        let b64 = try XCTUnwrap(ObjectMaskImage.pngBase64(of: crop))
        let back = try XCTUnwrap(ObjectMaskImage.image(fromBase64: b64))
        let edge = try rawByte(back, x: 0, y: back.height / 2)
        print("DOWNSTREAM bpp=\(back.bitsPerPixel) cs=\(String(describing: back.colorSpace?.name)) edgeRaw=\(edge)")
        XCTAssertEqual(Int(edge), 128, accuracy: 8, "PNG 往復後の生バイト(実測: \(edge))")
        XCTAssertEqual(inst.rect.x, 15.0 / 64, accuracy: 0.001)
    }
}
