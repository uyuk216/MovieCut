import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import MovieCutCore

/// 第7波 配線: 色管理(プロジェクト既定)・ショットマッチ・レンズ補正・ローリングシャッター補正が描画に効くこと。
final class Wave7RenderWiringTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("w7render-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func pixels(_ img: CGImage) -> [UInt8] { Array(img.dataProvider!.data! as Data) }

    func textProject(cs: InputColorSpace?, projectDefault: InputColorSpace?) -> Project {
        var c = Clip(); c.type = .text; c.start = 0; c.duration = 1; c.text = "■■■"; c.fontSize = 40; c.color = "#336699"; c.inputColorSpace = cs
        var p = Project(); p.width = 64; p.height = 36
        p.tracks = [{ var t = Track(name: "t"); t.clips = [c]; return t }()]
        if let d = projectDefault { p.colorSettings = ProjectColorSettings(defaultInput: d) }
        return p
    }
    func frame(_ p: Project) throws -> [UInt8] {
        pixels(try XCTUnwrap(Renderer(project: p, assets: RenderAssets()).renderImage(t: 0.5)))
    }

    func testProjectDefaultColorSpaceAppliesAndClipOverrides() throws {
        let base = try frame(textProject(cs: nil, projectDefault: nil))
        XCTAssertTrue(base.contains { $0 != 0 })
        // プロジェクト既定 S-Log3: クリップ指定が無ければ変換がかかる
        XCTAssertNotEqual(try frame(textProject(cs: nil, projectDefault: .sLog3)), base)
        // クリップ指定(Rec.709)はプロジェクト既定より優先 → 変換なし
        XCTAssertEqual(try frame(textProject(cs: .rec709, projectDefault: .sLog3)), base)
        // クリップ指定(V-Log)とプロジェクト既定(S-Log3)なら、クリップ指定どおり(プロジェクト既定なしと同じ)
        XCTAssertEqual(try frame(textProject(cs: .vLog, projectDefault: .sLog3)), try frame(textProject(cs: .vLog, projectDefault: nil)))
        // 既定の Rec.709 は従来と同じ
        XCTAssertEqual(try frame(textProject(cs: nil, projectDefault: .rec709)), base)
    }

    // MARK: ショットマッチ

    func solidPNG(_ name: String, r: UInt8, g: UInt8, b: UInt8) throws -> String {
        let w = 32, h = 32
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) { px[i * 4] = r; px[i * 4 + 1] = g; px[i * 4 + 2] = b }
        // 単色だと分散 0 なので、半分だけ明るくする(統計に幅を持たせる)
        for i in 0..<(w * h / 2) { px[i * 4] = UInt8(min(255, Int(r) + 60)); px[i * 4 + 1] = UInt8(min(255, Int(g) + 60)); px[i * 4 + 2] = UInt8(min(255, Int(b) + 60)) }
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let img = ctx.makeImage()!
        let url = tmp.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url.path
    }

    func shotProject(match: ShotMatchSettings?) throws -> Project {
        var a = Clip(); a.type = .image; a.src = try solidPNG("warm.png", r: 200, g: 120, b: 60); a.start = 0; a.duration = 1
        var b = Clip(); b.type = .image; b.src = try solidPNG("cool.png", r: 40, g: 90, b: 180); b.start = 1; b.duration = 1
        b.shotMatch = match
        var p = Project(); p.width = 64; p.height = 36
        p.tracks = [{ var t = Track(name: "t"); t.clips = [a, b]; return t }()]
        return p
    }

    func testShotMatchPullsTowardNeighborAndStrengthZeroIsIdentity() throws {
        func render(_ m: ShotMatchSettings?) throws -> [UInt8] {
            pixels(try XCTUnwrap(Renderer(project: try shotProject(match: m), assets: RenderAssets()).renderImage(t: 1.5)))
        }
        let base = try render(nil)
        XCTAssertNotEqual(try render(ShotMatchSettings(source: "previous", strength: 1)), base)
        // 強さ 0 は設定しても従来と同じ絵
        XCTAssertEqual(try render(ShotMatchSettings(source: "previous", strength: 0)), base)
        // 参照先(次)が無いクリップは何もしない
        XCTAssertEqual(try render(ShotMatchSettings(source: "next", strength: 1)), base)
    }

    // MARK: レンズ・ローリングシャッター

    func gradient(w: Int = 40, h: Int = 30) -> CGImage {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            px[i] = UInt8(x * 255 / (w - 1)); px[i + 1] = UInt8(y * 255 / (h - 1)); px[i + 2] = 128
        } }
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    func testLensCorrectionChangesEdgesAndKeepsCenter() throws {
        let img = gradient()
        XCTAssertNil(FrameGeometry.correctLens(img, lens: LensCorrection()))   // 係数 0 は何もしない
        let out = try XCTUnwrap(FrameGeometry.correctLens(img, lens: LensCorrection(k1: 0.3)))
        let a = pixels(img), b = pixels(out)
        XCTAssertEqual(out.width, img.width); XCTAssertEqual(out.height, img.height)
        let w = img.width, h = img.height
        func at(_ p: [UInt8], _ x: Int, _ y: Int) -> [UInt8] { Array(p[(y * w + x) * 4..<(y * w + x) * 4 + 3]) }
        // 中心は(ほぼ)動かない / 隅は動く
        let cx = w / 2, cy = h / 2
        for k in 0..<3 { XCTAssertEqual(Int(at(a, cx, cy)[k]), Int(at(b, cx, cy)[k]), accuracy: 8) }
        XCTAssertNotEqual(at(a, w / 4, h / 4), at(b, w / 4, h / 4))   // 内側の点は外側を読むので変わる
    }

    func testRollingShutterShiftsLowerLinesMore() throws {
        let img = gradient()
        let rs = RollingShutterCorrection(strength: 1, direction: "topToBottom")
        XCTAssertNil(FrameGeometry.correctRollingShutter(img, correction: rs, motion: (0, 0)))   // 動き 0 は何もしない
        let out = try XCTUnwrap(FrameGeometry.correctRollingShutter(img, correction: rs, motion: (dx: 8, dy: 0)))
        let a = pixels(img), b = pixels(out), w = img.width, h = img.height
        // 先頭行は動かず、末尾行はずれる(赤は x に比例するので、右へ 8px 読むと値が増える)
        XCTAssertEqual(a[(0 * w + 10) * 4], b[(0 * w + 10) * 4], accuracy: 6)
        XCTAssertGreaterThan(Int(b[((h - 1) * w + 10) * 4]), Int(a[((h - 1) * w + 10) * 4]) + 20)
        // 強さ 0 は何もしない
        XCTAssertNil(FrameGeometry.correctRollingShutter(img, correction: RollingShutterCorrection(strength: 0), motion: (dx: 8, dy: 0)))
    }

    // MARK: 平面トラッキングの貼り付け

    func testPlanarQuadPinsImageIntoQuadOnly() throws {
        var c = Clip(); c.type = .image; c.src = try solidPNG("red.png", r: 220, g: 20, b: 20); c.start = 0; c.duration = 2
        let q = PlanarQuad(topLeft: PlanePoint(x: 0.5, y: 0.2), topRight: PlanePoint(x: 0.9, y: 0.2),
                           bottomRight: PlanePoint(x: 0.9, y: 0.8), bottomLeft: PlanePoint(x: 0.5, y: 0.8))
        c.planarTrack = PlanarTrack(sourceClipId: "x", startQuad: q, samples: [PlanarTrackSample(t: 0, quad: q), PlanarTrackSample(t: 1, quad: q)])
        var p = Project(); p.width = 100; p.height = 100
        p.tracks = [{ var t = Track(name: "t"); t.clips = [c]; return t }()]
        let img = try XCTUnwrap(Renderer(project: p, assets: RenderAssets()).renderImage(t: 0.5))
        let px = pixels(img)
        func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {   // BGRA premultipliedFirst little-endian
            let i = (y * img.width + x) * 4; return (Int(px[i + 2]), Int(px[i + 1]), Int(px[i]))
        }
        let inside = rgb(70, 50), outside = rgb(20, 50)
        XCTAssertGreaterThan(inside.0, 150)    // 四角形の中は赤
        XCTAssertLessThan(inside.1, 100)
        XCTAssertEqual(outside.0 + outside.1 + outside.2, 0)   // 外は背景(黒)のまま
        // 追跡の範囲外(見失い以降)は通常の描き方に戻る = 画面全体に絵が出る
        var lost = p
        lost.tracks[0].clips[0].planarTrack?.lostAt = 0.4
        let img2 = try XCTUnwrap(Renderer(project: lost, assets: RenderAssets()).renderImage(t: 0.5))
        let px2 = pixels(img2)
        XCTAssertGreaterThan(Int(px2[(50 * img2.width + 20) * 4 + 2]), 100)
    }
}
