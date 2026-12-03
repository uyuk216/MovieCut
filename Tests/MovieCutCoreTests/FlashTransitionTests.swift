import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import MovieCutCore

/// 音MAD向け T1: ホワイトアウト・ブラックアウト・フラッシュ(色へ抜けるトランジション)。
/// 出る側(in)は u=0 が全面その色・u=1 が元の絵、消える側(out)はその逆。全体の進み具合 p=0.5 が最大。
final class FlashTransitionTests: XCTestCase {
    static let kinds: [TransitionKind] = [.whiteOut, .blackOut, .flash]
    let W = 64, H = 36
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("flash-transition-tests-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    // MARK: 画素の道具

    func pixels(_ img: CGImage) -> [UInt8] {
        var d = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let c = CGContext(data: &d, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return d
    }

    func solid(_ name: String, r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255, w: Int? = nil, h: Int? = nil) throws -> String {
        let w = w ?? W, h = h ?? H
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: CGFloat(a) / 255))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let url = tmp.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, c.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url.path
    }

    func clip(_ path: String, tin: Transition? = nil, tout: Transition? = nil, scale: Double = 1) -> Clip {
        var c = Clip(); c.id = UUID().uuidString; c.type = .image; c.src = path; c.start = 0; c.duration = 4
        c.x = 0.5; c.y = 0.5; c.scale = scale; c.transitionIn = tin; c.transitionOut = tout
        return c
    }

    func render(_ clips: [Clip], _ t: Double) throws -> [UInt8] {
        var p = Project(); p.width = W; p.height = H; p.bg = "#000000"; p.characters = []
        var tr = Track(name: "L1"); tr.clips = clips; p.tracks = [tr]
        return pixels(try XCTUnwrap(Renderer(project: p, assets: RenderAssets()).renderImage(t: t)))
    }

    func lin(_ k: TransitionKind) -> Transition { Transition(k, duration: 1, ease: .linear) }

    /// 全画素の R/G/B が期待値の ±tol に収まる。
    func assertAll(_ d: [UInt8], _ rgb: (Int, Int, Int), tol: Int = 2, _ msg: String) {
        for i in 0..<(d.count / 4) {
            let got = (Int(d[i * 4]), Int(d[i * 4 + 1]), Int(d[i * 4 + 2]))
            guard abs(got.0 - rgb.0) <= tol, abs(got.1 - rgb.1) <= tol, abs(got.2 - rgb.2) <= tol else {
                return XCTFail("\(msg): 画素 \(i) が \(got)、期待 \(rgb)")
            }
        }
    }

    // MARK: 計算

    func testDipAmountCurve() {
        for k in Self.kinds {
            XCTAssertEqual(TransitionMath.dipAmount(kind: k, progress: 0), 0, accuracy: 1e-12, "\(k)")
            XCTAssertEqual(TransitionMath.dipAmount(kind: k, progress: 1), 0, accuracy: 1e-12, "\(k)")
            XCTAssertEqual(TransitionMath.dipAmount(kind: k, progress: 0.5), 1, accuracy: 1e-12, "\(k)")
        }
        XCTAssertEqual(TransitionMath.dipAmount(kind: .whiteOut, progress: 0.25), 0.5, accuracy: 1e-12)
        XCTAssertEqual(TransitionMath.dipAmount(kind: .whiteOut, progress: 0.75), 0.5, accuracy: 1e-12)
        XCTAssertEqual(TransitionMath.dipAmount(kind: .flash, progress: 0.25), 0.125, accuracy: 1e-12)
        XCTAssertLessThan(TransitionMath.dipAmount(kind: .flash, progress: 0.25), TransitionMath.dipAmount(kind: .whiteOut, progress: 0.25))
        // 範囲外は丸める
        XCTAssertEqual(TransitionMath.dipAmount(kind: .flash, progress: -3), 0)
        XCTAssertEqual(TransitionMath.dipAmount(kind: .flash, progress: 9), 0)
    }

    func testStateEdgesMapToHalves() {
        for k in Self.kinds {
            let tin = TransitionMath.state(kind: k, edge: .in, u: 0)
            XCTAssertEqual(tin.dip?.amount ?? -1, 1, accuracy: 1e-12, "\(k) in u=0 は全面その色")
            XCTAssertEqual(tin.dip?.white, k != .blackOut)
            XCTAssertTrue(TransitionMath.state(kind: k, edge: .in, u: 1).isIdentity, "\(k) in u=1 は元の絵")
            let tout = TransitionMath.state(kind: k, edge: .out, u: 0)
            XCTAssertEqual(tout.dip?.amount ?? -1, 1, accuracy: 1e-12, "\(k) out u=0 は全面その色")
            XCTAssertTrue(TransitionMath.state(kind: k, edge: .out, u: 1).isIdentity, "\(k) out u=1 は元の絵")
            // 他のフィールドは変えない
            var s = tin; s.dip = nil
            XCTAssertTrue(s.isIdentity, "\(k)")
        }
        XCTAssertEqual(TransitionMath.state(kind: .whiteOut, edge: .in, u: 0.5).dip?.amount ?? -1, 0.5, accuracy: 1e-12)
        XCTAssertEqual(TransitionMath.state(kind: .flash, edge: .out, u: 0.5).dip?.amount ?? -1, 0.125, accuracy: 1e-12)
    }

    func testCombinedKeepsStrongerDip() {
        var a = TransitionState(); a.dip = TransitionDip(amount: 0.3, white: true)
        var b = TransitionState(); b.dip = TransitionDip(amount: 0.8, white: false)
        XCTAssertEqual(a.combined(with: b).dip, b.dip)
        XCTAssertEqual(b.combined(with: a).dip, b.dip)
        XCTAssertEqual(a.combined(with: TransitionState()).dip, a.dip)
    }

    // MARK: 描画(画素)

    func testEndpointsShowTheOriginalPicture() throws {
        let red = try solid("r.png", r: 200, g: 30, b: 60)
        for k in Self.kinds {
            // 出る側: 全長に達したら元の絵。消える側: 手前までは元の絵
            let tin = [clip(red, tin: lin(k))]
            assertAll(try render(tin, 1), (200, 30, 60), "\(k) in 終点")
            assertAll(try render(tin, 2), (200, 30, 60), "\(k) in 後")
            let tout = [clip(red, tout: lin(k))]
            assertAll(try render(tout, 3), (200, 30, 60), "\(k) out 始点")
            assertAll(try render(tout, 1), (200, 30, 60), "\(k) out 手前")
        }
    }

    func testMidpointIsSolidColor() throws {
        let red = try solid("r.png", r: 200, g: 30, b: 60)
        let cases: [(TransitionKind, Int)] = [(.whiteOut, 255), (.blackOut, 0), (.flash, 255)]
        for (k, v) in cases {
            assertAll(try render([clip(red, tin: lin(k))], 0), (v, v, v), "\(k) in 中間点")
            assertAll(try render([clip(red, tout: lin(k))], 3.999), (v, v, v), "\(k) out 中間点")
        }
    }

    func testFlashIsSharperThanWhiteOutAwayFromMidpoint() throws {
        let red = try solid("r.png", r: 255, g: 0, b: 0)
        for edgeIn in [true, false] {
            let t = edgeIn ? 0.5 : 3.5     // u=0.5(全体の 0.25 / 0.75)
            func g(_ k: TransitionKind) throws -> Int {
                Int(try render([edgeIn ? clip(red, tin: lin(k)) : clip(red, tout: lin(k))], t)[1 + 4 * (W / 2 + W * (H / 2))])
            }
            let white = try g(.whiteOut), flash = try g(.flash), black = try g(.blackOut)
            XCTAssertEqual(white, 128, accuracy: 2, "ホワイトアウトは半分白")
            XCTAssertEqual(flash, 32, accuracy: 2, "フラッシュは 1/8 だけ白")
            XCTAssertLessThan(flash, white)
            XCTAssertEqual(black, 0, accuracy: 2, "赤を半分黒へ寄せても緑は 0 のまま")
        }
        // 黒は明るさが半分になる
        let gray = try solid("g.png", r: 200, g: 200, b: 200)
        let d = try render([clip(gray, tin: lin(.blackOut))], 0.5)
        XCTAssertEqual(Int(d[0]), 100, accuracy: 2)
    }

    func testTransparencyAndSmallFrameStayIntact() throws {
        // 半透明の絵: 透明度は保ったまま色だけ寄る(全面白にはならず、背景の黒が残る)
        let half = try solid("h.png", r: 255, g: 0, b: 0, a: 128)
        let d = try render([clip(half, tin: lin(.whiteOut))], 0)
        let i = 4 * (W / 2 + W * (H / 2))
        XCTAssertGreaterThan(Int(d[i]), 100); XCTAssertLessThan(Int(d[i]), 160, "半透明の白 128/255 を黒の背景へ重ねた明るさ")
        XCTAssertEqual(Int(d[i]), Int(d[i + 1]), accuracy: 2); XCTAssertEqual(Int(d[i]), Int(d[i + 2]), accuracy: 2)
        // 枠がキャンバスより小さい絵: 絵の部分だけ白くなり、外は背景のまま
        let small = try solid("s.png", r: 10, g: 200, b: 10, w: 16, h: 9)
        let s = try render([clip(small, tin: lin(.whiteOut), scale: 0.5)], 0)
        let centre = 4 * (W / 2 + W * (H / 2)), corner = 0
        XCTAssertGreaterThan(Int(s[centre]), 250)
        XCTAssertLessThan(Int(s[corner]) + Int(s[corner + 1]) + Int(s[corner + 2]), 6)
        let b = try render([clip(small, tin: lin(.blackOut), scale: 0.5)], 0)
        XCTAssertEqual(Int(b[centre]) + Int(b[centre + 1]) + Int(b[centre + 2]), 0, accuracy: 4)
    }

    // MARK: カメラ付き・減算ブレンドとの両立(Opus 指摘の回帰)

    func renderProject(_ p: Project, _ t: Double) throws -> [UInt8] {
        pixels(try XCTUnwrap(Renderer(project: p, assets: RenderAssets()).renderImage(t: t)))
    }

    func cameraProject(_ clips: [Clip], zoomedIn: Bool) -> Project {
        var p = Project(); p.width = W; p.height = H; p.bg = "#000000"; p.characters = []
        var tr = Track(name: "L1"); tr.clips = clips; p.tracks = [tr]
        var cam = CameraSettings()
        if zoomedIn { cam.fov = 30; cam.x = 0.6; cam.y = 0.55 } else { cam.fov = 120 }
        p.camera = cam
        return p
    }

    /// カメラ(ズーム+パン)付きでも、dip が 0 を超えた瞬間に絵の位置・大きさが飛ばない。
    func testDipDoesNotApplyCameraTwice() throws {
        let green = try solid("g.png", r: 10, g: 200, b: 10, w: 16, h: 9)
        // dip なし(トランジション無し)と、dip がごく小さい(u=0.9 → 量 0.1)の絵の占める画素を比べる
        let plain = try renderProject(cameraProject([clip(green, scale: 0.5)], zoomedIn: true), 0.9)
        let dipped = try renderProject(cameraProject([clip(green, tin: lin(.whiteOut), scale: 0.5)], zoomedIn: true), 0.9)
        func footprint(_ d: [UInt8]) -> [Bool] { (0..<(d.count / 4)).map { Int(d[$0 * 4 + 1]) > 60 } }
        let a = footprint(plain), b = footprint(dipped)
        XCTAssertGreaterThan(a.filter { $0 }.count, 50, "絵が映っている")
        let diff = zip(a, b).filter { $0 != $1 }.count
        XCTAssertLessThanOrEqual(diff, 4, "dip の有無で絵の範囲がずれた(画素差 \(diff))")
    }

    /// カメラで縮小(ズームアウト)して、キャンバスの外へはみ出したクリップ部分にも色が乗る。
    func testDipColorsPartOutsideCanvasWhenCameraZoomsOut() throws {
        let red = try solid("r.png", r: 200, g: 30, b: 60)
        let d = try renderProject(cameraProject([clip(red, tin: lin(.whiteOut), scale: 2)], zoomedIn: false), 0)
        var white = 0
        for i in 0..<(d.count / 4) {
            let r = Int(d[i * 4]), g = Int(d[i * 4 + 1]), bl = Int(d[i * 4 + 2])
            XCTAssertLessThanOrEqual(max(r, g, bl) - min(r, g, bl), 4, "画素 \(i) に元の赤が残っている (\(r),\(g),\(bl))")
            if r > 250 { white += 1 }
        }
        XCTAssertGreaterThan(white, 100, "白く抜けている")
    }

    /// 減算ブレンドのクリップでも色へ抜ける。下地 = 灰 200、上 = 灰 100 の減算 → 通常は 200-100+255 → 255(白)。
    /// ホワイトアウト中心(上が白)は下地そのまま、ブラックアウト中心(上が黒)は白。
    func testDipWorksWithSubtractBlend() throws {
        let base = try solid("base.png", r: 60, g: 60, b: 60)
        let top = try solid("top.png", r: 200, g: 200, b: 200)
        func center(_ k: TransitionKind?, _ t: Double) throws -> Int {
            var b = clip(base); b.id = "base"
            var c = clip(top, tin: k.map { lin($0) }); c.blendMode = .subtract
            var p = Project(); p.width = W; p.height = H; p.bg = "#000000"; p.characters = []
            var t1 = Track(name: "L1"); t1.clips = [b]
            var t2 = Track(name: "L2"); t2.clips = [c]
            p.tracks = [t1, t2]
            return Int(try renderProject(p, t)[4 * (W / 2 + W * (H / 2))])
        }
        let plain = try center(nil, 0)
        XCTAssertEqual(plain, 115, accuracy: 3, "減算(dip なし): 60-200+255")
        XCTAssertEqual(try center(.whiteOut, 0), 60, accuracy: 3, "上が白へ → 下地そのまま")
        XCTAssertEqual(try center(.blackOut, 0), 255, accuracy: 3, "上が黒へ → 白")
        let half = try center(.whiteOut, 0.5)
        XCTAssertGreaterThan(half, 60 + 5); XCTAssertLessThan(half, plain - 5, "中間は白へ寄っている途中")
    }

    // MARK: 種類の登録・保存と復元

    func testKindRegistrationAndRoundTrip() throws {
        XCTAssertEqual(TransitionKind.allCases.count, 47, "既存 44 種 + 3 種")
        let expected: [(TransitionKind, String, String)] = [(.whiteOut, "whiteOut", "ホワイトアウト"), (.blackOut, "blackOut", "ブラックアウト"), (.flash, "flash", "フラッシュ")]
        for (k, raw, label) in expected {
            XCTAssertEqual(k.rawValue, raw)
            XCTAssertEqual(TransitionKind(rawValue: raw), k)
            XCTAssertEqual(k.label, label)
            XCTAssertEqual(k.category, .effect)
            XCTAssertFalse(k.needsSize); XCTAssertFalse(k.isMorphCut)
            XCTAssertNil(EntrancePresets.keyframeKeys(for: k), "キーフレームでは表せない(トランジション専用)")
            let tr = Transition(k, duration: 0.3)
            let back = try JSONDecoder().decode(Transition.self, from: JSONEncoder().encode(tr))
            XCTAssertEqual(back, tr); XCTAssertEqual(back.known, k)
            XCTAssertEqual(L10n.t(label, in: .en).isEmpty, false)
            XCTAssertNotEqual(L10n.t(label, in: .en), label, "英語表示名がある")
        }
        // 旧アプリが書いた未知の種類は known が nil のまま(何もしない)
        XCTAssertNil(Transition(kind: "whiteOutX").known)
    }
}
