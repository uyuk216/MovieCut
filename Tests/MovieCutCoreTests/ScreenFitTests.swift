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

    /// 無効な形(交差四角・一直線多角形・2点輪郭・点数不足メッシュ・半径0丸・
    /// キーフレーム空)は、開いて保存しても消えない(Windows と同じ「保持する」)。
    /// 描画だけはガードで描かない。負半径の丸は有効な楕円として描ける。
    func testInvalidShapesSurviveProjectRoundTrip() throws {
        let json = #"""
        {"width":1280,"height":720,"tracks":[{"id":"t1","clips":[
          {"id":"base","type":"image","src":"base.png","start":0,"duration":2,
           "screenFitRegions":[
            {"id":"bowtie","name":"交差四角","shapeKind":"quad","assignedClipId":"mat",
             "shapeKeyframes":[{"t":0,"points":[{"x":0.1,"y":0.1},{"x":0.3,"y":0.3},{"x":0.3,"y":0.1},{"x":0.1,"y":0.3}]},
                               {"t":1,"points":[{"x":0.1,"y":0.1},{"x":0.3,"y":0.1},{"x":0.3,"y":0.3},{"x":0.1,"y":0.3}]}]},
            {"id":"line","name":"一直線","shapeKind":"polygon","assignedClipId":"mat",
             "shapeKeyframes":[{"t":0,"points":[{"x":0.4,"y":0.2},{"x":0.5,"y":0.2},{"x":0.6,"y":0.2}]}]},
            {"id":"two","name":"2点輪郭","shapeKind":"contour","assignedClipId":"mat",
             "shapeKeyframes":[{"t":0,"points":[{"x":0.7,"y":0.1},{"x":0.8,"y":0.3}]}]},
            {"id":"meshbad","name":"点数不足","shapeKind":"mesh","meshCols":4,"meshRows":3,
             "assignedClipId":"mat",
             "shapeKeyframes":[{"t":0,"points":[{"x":0.1,"y":0.5},{"x":0.3,"y":0.5},{"x":0.3,"y":0.7},{"x":0.1,"y":0.7}]}]},
            {"id":"ellipse0","name":"半径0","shapeKind":"ellipse","assignedClipId":"mat",
             "shapeKeyframes":[{"t":0,"points":[{"x":0.5,"y":0.6},{"x":0.5,"y":0.6}]}]},
            {"id":"ellipseneg","name":"負半径","shapeKind":"ellipse","assignedClipId":"mat",
             "shapeKeyframes":[{"t":0,"points":[{"x":0.8,"y":0.6},{"x":0.7,"y":0.5}]}]},
            {"id":"empty","name":"空","shapeKind":"quad","shapeKeyframes":[]}
           ]}]}]}
        """#
        let project = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        let regions = try XCTUnwrap(project.allClips.first?.screenFitRegions)
        XCTAssertEqual(regions.map(\.id),
                       ["bowtie", "line", "two", "meshbad", "ellipse0", "ellipseneg", "empty"],
                       "無効な形の領域が読み込みで消えている")
        XCTAssertEqual(regions[0].shapeKeyframes.count, 2, "無効なキーフレームが落ちている")
        XCTAssertFalse(regions[0].pointsAreValid(regions[0].shapeKeyframes[0].points))
        XCTAssertTrue(regions[0].pointsAreValid(regions[0].shapeKeyframes[1].points))
        XCTAssertFalse(regions[4].hasValidShape)
        XCTAssertTrue(regions[5].hasValidShape, "負半径の丸は有効")
        // 保存→再読込でも同じ(往復が安定し、形が消えない)
        let back = try JSONDecoder().decode(Project.self,
                                            from: JSONEncoder().encode(project))
        XCTAssertEqual(back.allClips.first?.screenFitRegions, regions)
        // 無効な形は描かず、負半径の丸は描ける
        let source = solidImage()
        XCTAssertNil(ScreenFitRender.render(
            source: source, region: regions[0],
            points: regions[0].shapeKeyframes[0].points,
            canvasWidth: 100, canvasHeight: 100))
        let neg = try XCTUnwrap(ScreenFitRender.render(
            source: source, region: regions[5],
            points: regions[5].shapeKeyframes[0].points,
            canvasWidth: 100, canvasHeight: 100))
        XCTAssertGreaterThan(pixel(neg, x: 80, y: 60).3, 0.9, "負半径の丸の中心は素材で埋まる")
    }

    /// 顔の範囲の切り出し割合は Windows 版 faceRangePoints と同じ値に固定する
    /// (目元 横0.04〜0.96・縦0.28〜0.52 / 口元 横0.10〜0.90・縦0.62〜0.90)。
    func testFaceRangeFractionsMatchWindows() {
        let face = [PlanePoint(x: 0, y: 0), PlanePoint(x: 1, y: 0),
                    PlanePoint(x: 1, y: 1), PlanePoint(x: 0, y: 1)]
        let eyes = ScreenFitMath.faceRangeQuad(points: face, range: "eyes")!
        XCTAssertEqual(eyes[0].x, 0.04, accuracy: 1e-9)
        XCTAssertEqual(eyes[0].y, 0.28, accuracy: 1e-9)
        XCTAssertEqual(eyes[2].x, 0.96, accuracy: 1e-9)
        XCTAssertEqual(eyes[2].y, 0.52, accuracy: 1e-9)
        let mouth = ScreenFitMath.faceRangeQuad(points: face, range: "mouth")!
        XCTAssertEqual(mouth[0].x, 0.10, accuracy: 1e-9)
        XCTAssertEqual(mouth[0].y, 0.62, accuracy: 1e-9)
        XCTAssertEqual(mouth[2].x, 0.90, accuracy: 1e-9)
        XCTAssertEqual(mouth[2].y, 0.90, accuracy: 1e-9)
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

    func testRankCandidatesPrefersInnerScreenOverBezel() {
        // ベゼル外形(外側の四角)と画面面(内側の四角)が両方候補に挙がったとき、
        // 信頼度が同じなら画面面(内側)が先に来るべき。ベゼル外形は面積が
        // 大きい分だけスコアで勝ってしまい、先に来るのが従来の不具合。
        func quad(_ x: Double, _ y: Double, _ w: Double) -> PlanarQuad {
            PlanarQuad(corners: [
                PlanePoint(x: x, y: y), PlanePoint(x: x + w, y: y),
                PlanePoint(x: x + w, y: y + w * 9 / 16), PlanePoint(x: x, y: y + w * 9 / 16),
            ])
        }
        let bezel = ScreenFitCandidate(id: "bezel", quad: quad(0.10, 0.20, 0.60), confidence: 0.9, source: "native")
        let screen = ScreenFitCandidate(id: "screen", quad: quad(0.13, 0.217, 0.54), confidence: 0.9, source: "native")
        let ranked = ScreenFitMath.rankCandidates([bezel, screen])
        XCTAssertEqual(ranked.count, 2)
        XCTAssertEqual(ranked.first?.id, "screen")
    }

    func testRankCandidatesKeepsScreenAheadOfSmallInnerWindow() {
        // 画面の中にある小さい小窓(面積比が小さい)は、画面より前に出てはいけない。
        // ベゼル対策の「内側優先」が小窓にまで効かないことの担保。
        func quad(_ x: Double, _ y: Double, _ w: Double) -> PlanarQuad {
            PlanarQuad(corners: [
                PlanePoint(x: x, y: y), PlanePoint(x: x + w, y: y),
                PlanePoint(x: x + w, y: y + w * 9 / 16), PlanePoint(x: x, y: y + w * 9 / 16),
            ])
        }
        let screen = ScreenFitCandidate(id: "screen", quad: quad(0.10, 0.20, 0.60), confidence: 0.9, source: "native")
        let small = ScreenFitCandidate(id: "small", quad: quad(0.15, 0.25, 0.20), confidence: 0.9, source: "native")
        let ranked = ScreenFitMath.rankCandidates([screen, small])
        XCTAssertEqual(ranked.count, 2)
        XCTAssertEqual(ranked.first?.id, "screen")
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

// MARK: - 当てはめ拡張(任意輪郭・顔トラッカー)

extension ScreenFitTests {
    private func contourPoints() -> [PlanePoint] {
        // 不規則な星型に近い輪郭
        [(0.50, 0.15), (0.60, 0.38), (0.85, 0.35), (0.66, 0.52), (0.78, 0.80),
         (0.50, 0.64), (0.22, 0.80), (0.34, 0.52), (0.15, 0.35), (0.40, 0.38)]
            .map { PlanePoint(x: $0.0, y: $0.1) }
    }

    func testContourAndFaceKeysRoundTripAndDefaultsOmitted() throws {
        var contour = ScreenFitEditing.newRegion(kind: .contour, name: "形1", at: 0,
                                                 points: contourPoints())
        contour.contourSimplify = 0.6
        contour.contourSmooth = 0.4
        contour.quadMode = "flat"
        contour.curveMode = "wrap"
        var face = ScreenFitEditing.newRegion(kind: .quad, name: "顔1", at: 0, points: [
            PlanePoint(x: 0.35, y: 0.2), PlanePoint(x: 0.65, y: 0.2),
            PlanePoint(x: 0.65, y: 0.7), PlanePoint(x: 0.35, y: 0.7),
        ])
        face.anchorKind = "face"
        face.faceRange = "eyes"
        face.faceEffect = "mosaic"
        // 既定値の領域は新キーを書かない
        let plain = ScreenFitEditing.newRegion(kind: .contour, name: "形2", at: 0,
                                               points: contourPoints())
        let plainJSON = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        for key in ["contourSimplify", "contourSmooth", "anchorKind", "faceRange", "faceEffect"] {
            XCTAssertFalse(plainJSON.contains(key), "既定値なのに \(key) が書かれている")
        }
        for region in [contour, face] {
            let data = try JSONEncoder().encode(region)
            let back = try JSONDecoder().decode(ScreenFitRegion.self, from: data)
            XCTAssertEqual(back, region)
            let again = try JSONDecoder().decode(ScreenFitRegion.self,
                                                 from: JSONEncoder().encode(back))
            XCTAssertEqual(again, back, "往復が安定していない")
        }
        let faceJSON = String(decoding: try JSONEncoder().encode(face), as: UTF8.self)
        XCTAssertTrue(faceJSON.contains("\"anchorKind\":\"face\"") || faceJSON.contains("\"anchorKind\" : \"face\""))
        XCTAssertTrue(faceJSON.contains("mosaic"))
        // 知らないキーと新キーの共存
        let json = #"{"id":"r2","name":"形","shapeKind":"contour","shapeKeyframes":[{"t":0,"points":[{"x":0.2,"y":0.2},{"x":0.8,"y":0.2},{"x":0.5,"y":0.8}]}],"contourSimplify":0.5,"futureKey":3}"#
        let decoded = try JSONDecoder().decode(ScreenFitRegion.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.shapeKind, .contour)
        XCTAssertEqual(decoded.contourSimplifyOrDefault, 0.5, accuracy: 1e-9)
        XCTAssertTrue(String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
            .contains("futureKey"))
        // 範囲外・不正値は整える
        var bad = face
        bad.faceRange = "nose"; bad.faceEffect = "sparkle"; bad.anchorKind = "dog"
        bad.contourSimplify = 5
        let normalized = bad.normalized
        XCTAssertEqual(normalized.faceRange, "full")
        XCTAssertEqual(normalized.faceEffect, "material")
        XCTAssertEqual(normalized.anchorKind, "shape")
        XCTAssertEqual(normalized.contourSimplifyOrDefault, 1, accuracy: 1e-9)
    }

    func testSimplifyAndSmoothContour() {
        // 円周上の多点
        let circle = (0..<360).map { i -> PlanePoint in
            let a = Double(i) / 360 * 2 * Double.pi
            return PlanePoint(x: 0.5 + 0.3 * cos(a), y: 0.5 + 0.3 * sin(a))
        }
        let fine = ScreenFitMath.simplifyContour(circle, amount: 0)
        let coarse = ScreenFitMath.simplifyContour(circle, amount: 1)
        XCTAssertLessThanOrEqual(fine.count, 64)
        XCTAssertLessThan(coarse.count, fine.count)
        XCTAssertGreaterThanOrEqual(coarse.count, 3)
        // 間引いても面積が大きく崩れない
        XCTAssertEqual(abs(ScreenFitMath.polygonArea(coarse)),
                       abs(ScreenFitMath.polygonArea(circle)), accuracy: 0.03)
        let smoothed = ScreenFitMath.smoothContour(contourPoints(), amount: 1)
        XCTAssertEqual(smoothed.count, contourPoints().count)
        XCTAssertEqual(ScreenFitMath.smoothContour(contourPoints(), amount: 0), contourPoints())
        // 推定四隅は輪郭をほぼ包む
        let quad = ScreenFitMath.estimatedQuad(of: contourPoints())
        XCTAssertEqual(quad?.count, 4)
        if let quad {
            XCTAssertGreaterThan(abs(ScreenFitMath.polygonArea(quad)), 0.2)
        }
    }

    func testContourPointInsertDeleteAndResimplify() {
        var region = ScreenFitEditing.newRegion(kind: .contour, name: "形", at: 0,
                                                points: contourPoints())
        region.shapeKeyframes.append(ScreenFitShapeKeyframe(
            t: 2, points: contourPoints().map { PlanePoint(x: $0.x + 0.05, y: $0.y) }))
        let inserted = ScreenFitEditing.insertingPoint(region, after: 0)
        XCTAssertEqual(inserted.shapeKeyframes.map { $0.points.count }, [11, 11])
        let removed = ScreenFitEditing.removingPoint(inserted, index: 1)
        XCTAssertEqual(removed.shapeKeyframes.map { $0.points.count }, [10, 10])
        let resimplified = ScreenFitEditing.resimplifyingContour(region, amount: 1, at: 0)
        XCTAssertEqual(resimplified.contourSimplifyOrDefault, 1, accuracy: 1e-9)
        let counts = Set(resimplified.shapeKeyframes.map { $0.points.count })
        XCTAssertEqual(counts.count, 1, "全キーフレームで点数がそろっていない")
        XCTAssertNotNil(resimplified.shapePoints(at: 1), "補間できない")
    }

    func testRenderContourAllModes() throws {
        let source = solidImage()
        // clip(flat+clip) / flat / perspective / wrap の全方式で、輪郭内だけに絵が入る
        let combos: [(String, String)] = [("flat", "clip"), ("perspective", "clip"),
                                           ("flat", "wrap"), ("perspective", "wrap")]
        for (quadMode, curveMode) in combos {
            var region = ScreenFitEditing.newRegion(kind: .contour, name: "形", at: 0,
                                                    points: contourPoints())
            region.quadMode = quadMode
            region.curveMode = curveMode
            region.contourSmooth = 0.3
            let points = try XCTUnwrap(region.shapePoints(at: 0))
            let img = try XCTUnwrap(ScreenFitRender.render(
                source: source, region: region, points: points,
                canvasWidth: 100, canvasHeight: 100), "\(quadMode)/\(curveMode)")
            XCTAssertGreaterThan(pixel(img, x: 50, y: 50).3, 0.9,
                                 "\(quadMode)/\(curveMode): 輪郭の中央は素材で埋まる")
            XCTAssertLessThan(pixel(img, x: 3, y: 3).3, 0.1,
                              "\(quadMode)/\(curveMode): 輪郭の外は透明")
            XCTAssertLessThan(pixel(img, x: 50, y: 8).3, 0.1,
                              "\(quadMode)/\(curveMode): 輪郭の上は透明")
        }
    }

    func testFaceRangeQuadAndRoll() {
        let face = [PlanePoint(x: 0.3, y: 0.2), PlanePoint(x: 0.7, y: 0.2),
                    PlanePoint(x: 0.7, y: 0.8), PlanePoint(x: 0.3, y: 0.8)]
        XCTAssertEqual(ScreenFitMath.faceRangeQuad(points: face, range: "full"), face)
        let eyes = ScreenFitMath.faceRangeQuad(points: face, range: "eyes")!
        XCTAssertEqual(eyes[0].y, 0.2 + 0.6 * 0.28, accuracy: 1e-9)
        XCTAssertEqual(eyes[2].y, 0.2 + 0.6 * 0.52, accuracy: 1e-9)
        let mouth = ScreenFitMath.faceRangeQuad(points: face, range: "mouth")!
        XCTAssertGreaterThan(mouth[0].y, eyes[2].y, "口元は目元より下")
        let upper = ScreenFitMath.faceRangeQuad(points: face, range: "upper")!
        let lower = ScreenFitMath.faceRangeQuad(points: face, range: "lower")!
        XCTAssertEqual(upper[2].y, lower[0].y, accuracy: 1e-9)
        // 傾き: roll 正で右側が下がる(時計回り)
        let tilted = ScreenFitMath.faceQuad(
            rect: CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.6), roll: 0.3)
        XCTAssertGreaterThan(tilted[1].y, tilted[0].y)
        XCTAssertEqual(tilted.count, 4)
    }

    func testRenderFaceMosaicAndBlur() throws {
        // 細かい市松模様の土台。モザイク/ぼかしで顔範囲の中だけ模様が潰れる
        let size = 100
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for y in 0..<10 {
            for x in 0..<10 {
                let white = (x + y) % 2 == 0
                ctx.setFillColor(CGColor(srgbRed: white ? 1 : 0, green: white ? 1 : 0,
                                         blue: white ? 1 : 0, alpha: 1))
                ctx.fill(CGRect(x: x * 10, y: y * 10, width: 10, height: 10))
            }
        }
        let base = ctx.makeImage()!
        let facePoints = [PlanePoint(x: 0.3, y: 0.2), PlanePoint(x: 0.7, y: 0.2),
                          PlanePoint(x: 0.7, y: 0.8), PlanePoint(x: 0.3, y: 0.8)]
        for effect in ["mosaic", "blur"] {
            var region = ScreenFitEditing.newRegion(kind: .quad, name: "顔", at: 0,
                                                    points: facePoints)
            region.anchorKind = "face"
            region.faceRange = "eyes"
            region.faceEffect = effect
            let img = try XCTUnwrap(ScreenFitRender.renderFaceEffect(
                base: base, region: region, points: facePoints,
                canvasWidth: size, canvasHeight: size), effect)
            // 目元帯(縦 0.368〜0.512)の中は不透明、帯の外(口元・顔の外)は透明
            XCTAssertGreaterThan(pixel(img, x: 50, y: 44).3, 0.9, "\(effect): 目元は効果が掛かる")
            XCTAssertLessThan(pixel(img, x: 50, y: 75).3, 0.1, "\(effect): 口元には掛からない")
            XCTAssertLessThan(pixel(img, x: 10, y: 44).3, 0.1, "\(effect): 顔の外には掛からない")
            if effect == "blur" {
                // 市松の白黒が混ざって灰色に近づく
                let p = pixel(img, x: 45, y: 44)
                XCTAssertTrue(p.0 > 0.05 && p.0 < 0.95, "ぼかしで模様が潰れているはず: \(p.0)")
            } else {
                // モザイクはブロックの中が一色になる(市松の境目をまたいでも同じ色)
                let a = pixel(img, x: 46, y: 44), b = pixel(img, x: 49, y: 44)
                XCTAssertEqual(a.0, b.0, accuracy: 0.01, "モザイクのブロック内は一色のはず")
            }
        }
        // material は土台効果ではない
        var material = ScreenFitEditing.newRegion(kind: .quad, name: "顔", at: 0, points: facePoints)
        material.anchorKind = "face"
        XCTAssertNil(ScreenFitRender.renderFaceEffect(base: base, region: material,
                                                      points: facePoints,
                                                      canvasWidth: size, canvasHeight: size))
    }

    /// Vision輪郭検出が合成の不規則多角形と曲線形を拾い、輪郭の誤差が小さいこと
    /// (2026-12-11 実機プローブ: 多角形1480点・楕円392点の生点列を確認)。
    func testVisionDetectsSyntheticContours() throws {
        let W = 640, H = 480
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.9, green: 0.9, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        let truth = contourPoints()
        ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.3, blue: 0.8, alpha: 1))
        ctx.beginPath()
        for (i, p) in truth.enumerated() {
            let pt = CGPoint(x: p.x * Double(W), y: (1 - p.y) * Double(H))
            if i == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
        }
        ctx.closePath(); ctx.fillPath()
        // 曲線の形(楕円)も置く
        ctx.setFillColor(CGColor(srgbRed: 0.8, green: 0.2, blue: 0.2, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 0.03 * Double(W), y: 0.03 * Double(H),
                                   width: 0.16 * Double(W), height: 0.22 * Double(H)))
        let image = try XCTUnwrap(ctx.makeImage())

        let cands = VisionContourProvider().contourCandidates(in: image)
        XCTAssertFalse(cands.isEmpty, "Visionが輪郭を1件も拾わなかった")
        // 真の多角形に一番近い候補: 外接矩形と面積の誤差で測る
        let truthBounds = ScreenFitMath.bounds(of: truth)!
        let truthArea = abs(ScreenFitMath.polygonArea(truth))
        var best = Double.greatestFiniteMagnitude
        for c in cands {
            guard let b = ScreenFitMath.bounds(of: c.points) else { continue }
            let err = max(abs(b.minX - truthBounds.minX), abs(b.minY - truthBounds.minY),
                          abs(b.maxX - truthBounds.maxX), abs(b.maxY - truthBounds.maxY),
                          abs(abs(ScreenFitMath.polygonArea(c.points)) - truthArea))
            best = min(best, err)
        }
        print("[screenfit] contour candidates=\(cands.count) bestError=\(best) points=\(cands.map { $0.points.count })")
        XCTAssertLessThan(best, 0.03, "多角形候補の誤差が大きすぎる: \(best)")
        XCTAssertTrue(cands.allSatisfy { $0.points.count <= 64 && $0.points.count >= 3 })
    }

    /// 輪郭点が多い形の追従(代表点+補間)。動く不規則形を前後へ追う。
    func testContourTrackingFollowsMovingShape() throws {
        let size = 160
        func frame(at t: Double) -> CGImage? {
            let k = Int((t * 10).rounded())
            let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            // 星型を右へ動かす(中心 x = 55 + 3k)
            let cx = 55.0 + 3.0 * Double(k), cy = 80.0
            ctx.beginPath()
            for i in 0..<20 {
                let a = Double(i) / 20 * 2 * Double.pi
                let r = i % 2 == 0 ? 38.0 : 20.0
                let pt = CGPoint(x: cx + r * cos(a), y: Double(size) - (cy + r * sin(a)))
                if i == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
            }
            ctx.closePath(); ctx.fillPath()
            return ctx.makeImage()
        }
        // t=0.5(k=5、中心x=70)での輪郭点(24点=代表点方式になる数)
        let s = Double(size)
        let start = (0..<24).map { i -> PlanePoint in
            let a = Double(i) / 24 * 2 * Double.pi
            let r = (i % 2 == 0 ? 38.0 : 20.0)
            return PlanePoint(x: (70 + r * cos(a)) / s, y: (80 + r * sin(a)) / s)
        }
        let run = try XCTUnwrap(ScreenFitTracking.collect(
            duration: 1, anchorTime: 0.5, startPoints: start, shapeKind: .contour,
            smoothness: 0, frame: frame))
        XCTAssertGreaterThan(run.samples.count, 6)
        let first = try XCTUnwrap(run.samples.first)
        let last = try XCTUnwrap(run.samples.last)
        func centerX(_ pts: [PlanePoint]) -> Double { pts.map(\.x).reduce(0, +) / Double(pts.count) }
        XCTAssertLessThan(centerX(first.points), centerX(start) - 0.03)
        XCTAssertGreaterThan(centerX(last.points), centerX(start) + 0.03)
        print("[screenfit] contour tracking samples=\(run.samples.count) firstCenterX=\(centerX(first.points)) lastCenterX=\(centerX(last.points)) truthLast=\(85.0 / 160) lostAt=\(String(describing: run.lostAt))")
        XCTAssertEqual(last.points.count, start.count)
    }

    /// 顔追従の再検出併用(偽の検出器で検証。Visionは合成顔を検出しないため)。
    func testFaceTrackingWithRedetectionAndLoss() throws {
        struct FakeFaces: ScreenFitFaceDetecting {
            // 顔が右へ動く。t は画像の明るさでは分からないので、呼び出し回数で進める
            final class Counter: @unchecked Sendable { var n = 0 }
            let counter = Counter()
            func faceCandidates(in image: CGImage) -> [ScreenFitFaceCandidate] {
                counter.n += 1
                let x = 0.30 + 0.01 * Double(counter.n)
                return [ScreenFitFaceCandidate(id: "f", points: [
                    PlanePoint(x: x, y: 0.25), PlanePoint(x: x + 0.25, y: 0.25),
                    PlanePoint(x: x + 0.25, y: 0.65), PlanePoint(x: x, y: 0.65),
                ], confidence: 0.9, source: "native")]
            }
        }
        let size = 64
        func frame(at t: Double) -> CGImage? {
            if t > 1.6 { return nil }   // 後半はコマが取れない=見失い
            let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            return ctx.makeImage()
        }
        let start = [PlanePoint(x: 0.31, y: 0.25), PlanePoint(x: 0.56, y: 0.25),
                     PlanePoint(x: 0.56, y: 0.65), PlanePoint(x: 0.31, y: 0.65)]
        let run = try XCTUnwrap(ScreenFitTracking.collectFaceForward(
            duration: 2, from: 0, startPoints: start, smoothness: 0,
            detector: FakeFaces(), frame: frame))
        XCTAssertGreaterThan(run.samples.count, 5)
        let last = try XCTUnwrap(run.samples.last)
        XCTAssertGreaterThan(last.points[0].x, start[0].x + 0.05, "再検出で右へ追えている")
        // コマが取れなくなった先は見失いで止まる(暴走しない)
        XCTAssertNotNil(run.lostAt)
    }

    /// 領域の無い通常プロジェクトでは割り当て走査をしない(性能回帰防止)。
    /// Renderer が init で1回だけ判定するフラグの真偽を確認する。
    func testRendererSkipsAssignmentScanWithoutRegions() {
        var plain = Project()
        var plainTrack = Track()
        plainTrack.clips = [Clip()]
        plain.tracks = [plainTrack]
        XCTAssertFalse(Renderer(project: plain, assets: RenderAssets()).hasScreenFitRegions)

        var base = Clip()
        base.screenFitRegions = [quadRegion()]
        var fitted = Project()
        var fittedTrack = Track()
        fittedTrack.clips = [base]
        fitted.tracks = [fittedTrack]
        XCTAssertTrue(Renderer(project: fitted, assets: RenderAssets()).hasScreenFitRegions)
    }
}
