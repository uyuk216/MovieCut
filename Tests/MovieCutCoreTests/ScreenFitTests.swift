import XCTest
import CoreGraphics
@testable import MovieCutCore

/// 当てはめ(仕様12): データモデル・保存往復・収め方・四角/丸の両方式・
/// 多角形/メッシュ・追従の焼き込み・描画の画素確認。
/// 合成素材での四隅誤差と、フレーム目視は到達後の検証手順(APPLY.md)で別途行う。
final class ScreenFitTests: XCTestCase {
    private func quadRegion(quadMode: String = "perspective", fitMode: String = "fill") -> ScreenFitRegion {
        var r = ScreenFitEditing.newRegion(kind: .quad, name: "テレビ", at: 0, points: [
            PlanePoint(x: 0.25, y: 0.25), PlanePoint(x: 0.75, y: 0.25),
            PlanePoint(x: 0.75, y: 0.75), PlanePoint(x: 0.25, y: 0.75),
        ])
        r.quadMode = quadMode
        r.fitMode = fitMode
        return r
    }

    private func solidImage(width: Int = 64, height: Int = 64,
                            red: Double = 1, green: Double = 0, blue: Double = 0) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    /// 画像の画素(r, g, b, a)を 0〜1 で読む。y は上から。
    private func pixel(_ image: CGImage, x: Int, y: Int) -> (Double, Double, Double, Double) {
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &buf, width: image.width, height: image.height,
                            bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let i = (y * image.width + x) * 4
        return (Double(buf[i]) / 255, Double(buf[i + 1]) / 255,
                Double(buf[i + 2]) / 255, Double(buf[i + 3]) / 255)
    }

    // MARK: 保存往復

    func testProjectRoundTripKeepsRegionsAndAdjustments() throws {
        var base = Clip()
        base.id = "base"; base.type = .video; base.src = "/tmp/base.mp4"
        base.start = 0; base.duration = 10
        var region = quadRegion(quadMode: "flat", fitMode: "fit")
        region.assignedClipId = "mat"
        region.marginMode = "blur"
        region.margin = 0.05
        region.feather = 0.02
        region.opacity = 0.8
        region.brightness = 0.1
        region.tintStrength = 0.4
        region.reflection = 0.3
        region.adjustX = 0.01
        region.adjustScale = 1.1
        region.adjustRotation = 2
        region.trackingSmoothness = 0.6
        region.sourceOffset = 1.5
        region.sourceSpeed = 0.5
        region.detectionSource = "native"
        var ellipse = ScreenFitEditing.newRegion(kind: .ellipse, name: "丸1", at: 1)
        ellipse.curveMode = "wrap"
        ellipse.curveStrength = 0.8
        ellipse.visible = false
        base.screenFitRegions = [region, ellipse]
        var project = Project()
        var track = Track()
        track.clips = [base]
        project.tracks = [track]

        let data = try JSONEncoder().encode(project)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"screenFitRegions\""))
        XCTAssertTrue(json.contains("\"quadMode\":\"flat\"") || json.contains("\"quadMode\" : \"flat\""))
        let back = try JSONDecoder().decode(Project.self, from: data)
        let regions = try XCTUnwrap(back.allClips.first?.screenFitRegions)
        XCTAssertEqual(regions.count, 2)
        XCTAssertEqual(regions[0].assignedClipId, "mat")
        XCTAssertEqual(regions[0].quadMode, "flat")
        XCTAssertEqual(regions[0].fitMode, "fit")
        XCTAssertEqual(regions[0].marginMode, "blur")
        XCTAssertEqual(regions[0].sourceSpeedOrDefault, 0.5, accuracy: 1e-9)
        XCTAssertEqual(regions[1].shapeKind, .ellipse)
        XCTAssertEqual(regions[1].curveMode, "wrap")
        XCTAssertFalse(regions[1].visible)
        // もう一度書いても同じ(往復が安定)
        let again = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(back))
        XCTAssertEqual(again.allClips.first?.screenFitRegions, regions)
    }

    func testOldProjectWithoutRegionsOpens() throws {
        let json = #"{"width":1920,"height":1080,"tracks":[{"id":"t1","clips":[{"id":"c1","type":"video","start":0,"duration":5,"src":"/tmp/a.mp4"}]}]}"#
        let project = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        XCTAssertNil(project.allClips.first?.screenFitRegions)
    }

    func testUnknownKeysArePreserved() throws {
        let json = #"{"id":"r1","name":"テレビ","shapeKind":"quad","shapeKeyframes":[{"t":0,"points":[{"x":0.2,"y":0.2},{"x":0.8,"y":0.2},{"x":0.8,"y":0.8},{"x":0.2,"y":0.8}]}],"futureKey":{"a":1}}"#
        let region = try JSONDecoder().decode(ScreenFitRegion.self, from: Data(json.utf8))
        let out = String(decoding: try JSONEncoder().encode(region), as: UTF8.self)
        XCTAssertTrue(out.contains("futureKey"))
    }

    // MARK: 形の評価・編集

    func testShapeInterpolationAndLostHold() {
        var r = quadRegion()
        r.shapeKeyframes = [
            ScreenFitShapeKeyframe(t: 0, points: ScreenFitEditing.defaultPoints(kind: .quad)),
            ScreenFitShapeKeyframe(t: 2, points: ScreenFitEditing.defaultPoints(kind: .quad)
                .map { PlanePoint(x: $0.x + 0.1, y: $0.y) }),
        ]
        let mid = r.shapePoints(at: 1)
        XCTAssertEqual(mid?[0].x ?? -1, 0.35, accuracy: 1e-9)
        // 範囲の外は端の形で止める
        XCTAssertEqual(r.shapePoints(at: 99)?[0].x ?? -1, 0.4, accuracy: 1e-9)
        XCTAssertEqual(r.shapePoints(at: -5)?[0].x ?? -1, 0.3, accuracy: 1e-9)
        // 見失い以降も最後の形で止める(浮かせない)
        r.lostAt = 1
        XCTAssertEqual(r.shapePoints(at: 99)?[0].x ?? -1, 0.35, accuracy: 1e-9)
        XCTAssertTrue(r.isLost(at: 2))
        // 追従 OFF は最初の形で固定
        r.trackingEnabled = false
        XCTAssertEqual(r.shapePoints(at: 1)?[0].x ?? -1, 0.3, accuracy: 1e-9)
    }

    func testSettingPointAndApplyingTracking() {
        let r = quadRegion()
        let moved = ScreenFitEditing.settingPoint(r, index: 0, to: PlanePoint(x: 0.2, y: 0.2),
                                                  at: 3, tolerance: 0.01)
        XCTAssertEqual(moved.shapeKeyframes.count, 2)
        XCTAssertEqual(moved.shapePoints(at: 3)?[0].x ?? -1, 0.2, accuracy: 1e-9)
        let tracked = ScreenFitEditing.applyingTracking(
            moved,
            samples: [(3, ScreenFitEditing.defaultPoints(kind: .quad)),
                      (4, ScreenFitEditing.defaultPoints(kind: .quad))],
            from: 3, lostAt: 4)
        XCTAssertEqual(tracked.shapeKeyframes.map(\.t), [0, 3, 4])
        XCTAssertEqual(tracked.lostAt, 4)
    }

    // MARK: 収め方・巻き

    func testSourceUVFillAndFit() {
        // 素材 16:9 を正方形の領域へ。fill は左右を切り抜く、fit は上下に余白
        let fill = quadRegion(fitMode: "fill")
        let center = ScreenFitMath.sourceUV(regionU: 0.5, regionV: 0.5,
                                            sourceAspect: 16.0 / 9.0, regionAspect: 1, region: fill)
        XCTAssertEqual(center?.u ?? -1, 0.5, accuracy: 1e-9)
        let left = ScreenFitMath.sourceUV(regionU: 0, regionV: 0.5,
                                          sourceAspect: 16.0 / 9.0, regionAspect: 1, region: fill)
        XCTAssertEqual(left?.u ?? -1, 0.5 - (9.0 / 16.0) / 2, accuracy: 1e-9)
        let fit = quadRegion(fitMode: "fit")
        XCTAssertNil(ScreenFitMath.sourceUV(regionU: 0.5, regionV: 0,
                                            sourceAspect: 16.0 / 9.0, regionAspect: 1, region: fit))
        let fitCenter = ScreenFitMath.sourceUV(regionU: 0.5, regionV: 0.5,
                                               sourceAspect: 16.0 / 9.0, regionAspect: 1, region: fit)
        XCTAssertEqual(fitCenter?.v ?? -1, 0.5, accuracy: 1e-9)
    }

    func testWrapUVEdgesAndFlat() {
        let flat = ScreenFitMath.wrapUV(dx: 0.5, dy: 0, strength: 0)
        XCTAssertEqual(flat.u, 0.75, accuracy: 1e-9)
        let wrapped = ScreenFitMath.wrapUV(dx: 1, dy: -1, strength: 1)
        XCTAssertEqual(wrapped.u, 1, accuracy: 1e-9)
        XCTAssertEqual(wrapped.v, 0, accuracy: 1e-9)
        // 巻くと端ほど読み位置が速く進む(端が圧縮されて見える)
        let nearEdge = ScreenFitMath.wrapUV(dx: 0.9, dy: 0, strength: 1).u
        let nearCenter = ScreenFitMath.wrapUV(dx: 0.1, dy: 0, strength: 1).u
        XCTAssertGreaterThan(nearEdge - 0.5, (0.9 / 0.1) * (nearCenter - 0.5) * 0.5)
    }

    func testRankCandidatesDedupesAndOrders() {
        func candidate(_ x: Double, _ conf: Double) -> ScreenFitCandidate {
            ScreenFitCandidate(id: "\(x)-\(conf)", quad: PlanarQuad(corners: [
                PlanePoint(x: x, y: 0.2), PlanePoint(x: x + 0.5, y: 0.2),
                PlanePoint(x: x + 0.5, y: 0.2 + 0.5 * 9 / 16), PlanePoint(x: x, y: 0.2 + 0.5 * 9 / 16),
            ]), confidence: conf, source: "native")
        }
        let ranked = ScreenFitMath.rankCandidates([candidate(0.1, 0.4), candidate(0.1, 0.9), candidate(0.4, 0.5)])
        XCTAssertEqual(ranked.count, 2)
        XCTAssertEqual(ranked.first?.confidence, 0.9)
    }

    func testTriangulateConcavePolygon() {
        // へこんだ五角形
        let points = [PlanePoint(x: 0, y: 0), PlanePoint(x: 1, y: 0), PlanePoint(x: 1, y: 1),
                      PlanePoint(x: 0.5, y: 0.5), PlanePoint(x: 0, y: 1)]
        let tris = ScreenFitMath.triangulate(points)
        XCTAssertEqual(tris.count, 3)
        // 三角形の面積の合計 = 多角形の面積
        var area = 0.0
        for (a, b, c) in tris {
            area += abs(ScreenFitMath.polygonArea([points[a], points[b], points[c]]))
        }
        XCTAssertEqual(area, abs(ScreenFitMath.polygonArea(points)), accuracy: 1e-9)
    }

    // MARK: 描画(四角両方式・丸両方式・多角形・メッシュ)

    func testRenderQuadPerspectiveAndFlat() throws {
        let source = solidImage()
        for mode in ["perspective", "flat"] {
            let region = quadRegion(quadMode: mode)
            let points = try XCTUnwrap(region.shapePoints(at: 0))
            let img = try XCTUnwrap(ScreenFitRender.render(source: source, region: region, points: points,
                                                           canvasWidth: 100, canvasHeight: 100))
            XCTAssertGreaterThan(pixel(img, x: 50, y: 50).3, 0.9, "\(mode): 中央は素材で埋まる")
            XCTAssertLessThan(pixel(img, x: 5, y: 5).3, 0.1, "\(mode): 領域の外は透明")
        }
    }

    func testRenderEllipseClipAndWrap() throws {
        let source = solidImage()
        for mode in ["clip", "wrap"] {
            var region = ScreenFitEditing.newRegion(kind: .ellipse, name: "丸", at: 0)
            region.curveMode = mode
            let points = try XCTUnwrap(region.shapePoints(at: 0))
            let img = try XCTUnwrap(ScreenFitRender.render(source: source, region: region, points: points,
                                                           canvasWidth: 100, canvasHeight: 100))
            XCTAssertGreaterThan(pixel(img, x: 50, y: 50).3, 0.9, "\(mode): 中央は素材で埋まる")
            XCTAssertLessThan(pixel(img, x: 5, y: 5).3, 0.1, "\(mode): 円の外は透明")
        }
    }

    func testRenderPolygonAndMesh() throws {
        let source = solidImage()
        for kind in [ScreenFitShapeKind.polygon, .mesh] {
            let region = ScreenFitEditing.newRegion(kind: kind, name: "形", at: 0)
            let points = try XCTUnwrap(region.shapePoints(at: 0))
            let img = try XCTUnwrap(ScreenFitRender.render(source: source, region: region, points: points,
                                                           canvasWidth: 100, canvasHeight: 100))
            XCTAssertGreaterThan(pixel(img, x: 50, y: 50).3, 0.9, "\(kind): 中央は素材で埋まる")
            XCTAssertLessThan(pixel(img, x: 2, y: 2).3, 0.1, "\(kind): 形の外は透明")
        }
    }

    func testRenderMarginModes() throws {
        // 横長の素材を正方形の領域へ fit。上下の余白の見せ方を確かめる
        let source = solidImage(width: 128, height: 72)
        for (mode, expectAlpha) in [("transparent", 0.0), ("color", 1.0), ("blur", 1.0)] {
            var region = quadRegion(fitMode: "fit")
            region.marginMode = mode
            region.marginColor = "#0000ff"
            let points = try XCTUnwrap(region.shapePoints(at: 0))
            let img = try XCTUnwrap(ScreenFitRender.render(source: source, region: region, points: points,
                                                           canvasWidth: 100, canvasHeight: 100))
            let margin = pixel(img, x: 50, y: 30)   // 領域の中・素材の上(余白)
            XCTAssertEqual(margin.3, expectAlpha, accuracy: 0.1, "\(mode): 余白の不透明度")
            if mode == "color" {
                XCTAssertGreaterThan(margin.2, 0.9, "背景色で埋まる")
            }
            XCTAssertGreaterThan(pixel(img, x: 50, y: 50).3, 0.9, "\(mode): 中央は素材")
        }
    }

    // MARK: 追従(合成素材)

    func testTrackingFollowsMovingSquareBothDirections() throws {
        // 黒地の中を白い四角が右へ動く。中央の時刻を基準に前後へ追う
        let size = 128
        func frame(at t: Double) -> CGImage? {
            let k = Int((t * 10).rounded())
            let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 20 + 3 * k, y: 44, width: 40, height: 40))
            return ctx.makeImage()
        }
        // t=0.5(k=5)での四角の四隅
        let s = Double(size)
        let start = [PlanePoint(x: 35 / s, y: 44 / s), PlanePoint(x: 75 / s, y: 44 / s),
                     PlanePoint(x: 75 / s, y: 84 / s), PlanePoint(x: 35 / s, y: 84 / s)]
        let run = try XCTUnwrap(ScreenFitTracking.collect(
            duration: 1, anchorTime: 0.5, startPoints: start, shapeKind: .quad,
            smoothness: 0, frame: frame))
        XCTAssertGreaterThan(run.samples.count, 6)
        let first = try XCTUnwrap(run.samples.first)
        let last = try XCTUnwrap(run.samples.last)
        // 頭側は左、終わり側は右へ動いている(四隅誤差の目安: 期待移動量の半分以上)
        XCTAssertLessThan(first.points[0].x, start[0].x - 0.03)
        XCTAssertGreaterThan(last.points[0].x, start[0].x + 0.03)
        XCTAssertEqual(last.points[0].y, start[0].y, accuracy: 0.05)
    }

    /// Vision矩形検出が合成テレビ画面を拾い、画面面の四隅誤差が小さいこと
    /// (2026-12-11 Mac実測: 候補2件=ベゼル外形と画面面、最良の最大四隅誤差0.0023)。
    func testVisionDetectsSyntheticTVScreen() throws {
        let W = 1280, H = 720
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.35, green: 0.30, blue: 0.28, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        let truthPx = [(160.0, 110.0), (900.0, 170.0), (870.0, 580.0), (130.0, 520.0)]
        func cg(_ p: (Double, Double)) -> CGPoint { CGPoint(x: p.0, y: Double(H) - p.1) }
        let cx = truthPx.map(\.0).reduce(0, +) / 4, cy = truthPx.map(\.1).reduce(0, +) / 4
        let bezel = truthPx.map { (cx + ($0.0 - cx) * 1.06, cy + ($0.1 - cy) * 1.10) }
        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1))
        ctx.beginPath(); ctx.move(to: cg(bezel[0]))
        for p in bezel.dropFirst() { ctx.addLine(to: cg(p)) }
        ctx.closePath(); ctx.fillPath()
        ctx.setFillColor(CGColor(srgbRed: 0.10, green: 0.14, blue: 0.20, alpha: 1))
        ctx.beginPath(); ctx.move(to: cg(truthPx[0]))
        for p in truthPx.dropFirst() { ctx.addLine(to: cg(p)) }
        ctx.closePath(); ctx.fillPath()
        let image = try XCTUnwrap(ctx.makeImage())

        let cands = VisionScreenFitProvider().candidates(in: image)
        XCTAssertFalse(cands.isEmpty, "Visionが合成テレビ画面を1件も拾わなかった")
        let truth = truthPx.map { PlanePoint(x: $0.0 / Double(W), y: $0.1 / Double(H)) }
        var best = Double.greatestFiniteMagnitude
        for c in cands {
            var err = 0.0
            for i in 0..<4 {
                err = max(err, hypot(c.quad.corners[i].x - truth[i].x,
                                     c.quad.corners[i].y - truth[i].y))
            }
            best = min(best, err)
        }
        XCTAssertLessThan(best, 0.01, "画面面候補の最大四隅誤差が大きすぎる: \(best)")
    }
}
