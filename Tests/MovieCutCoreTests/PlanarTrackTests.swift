import XCTest
@testable import MovieCutCore

/// 平面トラッキング(第7波 項目4の仮コード。統括作成・Claude 精査待ち)。
/// 棚卸し: 平面トラッキングは無かった(矩形の ObjectTrack のみ)。
final class PlanarTrackTests: XCTestCase {
    private func quad(_ pts: (Double, Double), _ p2: (Double, Double), _ p3: (Double, Double), _ p4: (Double, Double)) -> PlanarQuad {
        PlanarQuad(topLeft: PlanePoint(x: pts.0, y: pts.1),
                   topRight: PlanePoint(x: p2.0, y: p2.1),
                   bottomRight: PlanePoint(x: p3.0, y: p3.1),
                   bottomLeft: PlanePoint(x: p4.0, y: p4.1))
    }

    private func assertPoint(_ got: PlanePoint?, _ x: Double, _ y: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let got else { return XCTFail("点が写せなかった", file: file, line: line) }
        XCTAssertEqual(got.x, x, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(got.y, y, accuracy: 1e-6, file: file, line: line)
    }

    func testHomographyIdentity() {
        let q = quad((0.2, 0.2), (0.6, 0.2), (0.6, 0.6), (0.2, 0.6))
        guard let h = PlanarMath.homography(from: q, to: q) else { return XCTFail("恒等が解けない") }
        XCTAssertEqual(h[0][0], 1, accuracy: 1e-9)
        XCTAssertEqual(h[1][1], 1, accuracy: 1e-9)
        XCTAssertEqual(h[2][2], 1, accuracy: 1e-9)
        XCTAssertEqual(h[0][1], 0, accuracy: 1e-9)
        XCTAssertEqual(h[1][0], 0, accuracy: 1e-9)
        assertPoint(PlanarMath.apply(h, to: PlanePoint(x: 0.3, y: 0.4)), 0.3, 0.4)
    }

    func testHomographyTranslation() {
        let src = quad((0.2, 0.2), (0.6, 0.2), (0.6, 0.6), (0.2, 0.6))
        let dst = quad((0.3, 0.25), (0.7, 0.25), (0.7, 0.65), (0.3, 0.65))
        guard let h = PlanarMath.homography(from: src, to: dst) else { return XCTFail("平行移動が解けない") }
        assertPoint(PlanarMath.apply(h, to: PlanePoint(x: 0.2, y: 0.2)), 0.3, 0.25)
        assertPoint(PlanarMath.apply(h, to: PlanePoint(x: 0.4, y: 0.4)), 0.5, 0.45)
    }

    func testHomographyPerspectiveMapsCorners() {
        // 正方形→台形(パース)。4隅がそれぞれの対応先へ写ること。
        let src = quad((0, 0), (1, 0), (1, 1), (0, 1))
        let dst = quad((0, 0), (1, 0), (0.8, 1), (0.2, 1))
        guard let h = PlanarMath.homography(from: src, to: dst) else { return XCTFail("台形が解けない") }
        guard let mapped = PlanarMath.apply(h, to: src) else { return XCTFail("四角形が写せない") }
        for (got, want) in zip(mapped.corners, dst.corners) {
            XCTAssertEqual(got.x, want.x, accuracy: 1e-6)
            XCTAssertEqual(got.y, want.y, accuracy: 1e-6)
        }
        // 中の点も台形の中へ写る。y 方向はパースで線形ではない(中央 0.5 は 0.625 へ)。
        let mid = PlanarMath.apply(h, to: PlanePoint(x: 0.5, y: 0.5))
        assertPoint(mid, 0.5, 0.625)
    }

    func testDegenerateQuadReturnsNil() {
        // 角が重なった四角形
        let dup = quad((0.2, 0.2), (0.2, 0.2), (0.6, 0.6), (0.2, 0.6))
        XCTAssertFalse(dup.isValid)
        // 潰れた四角形(全部 y = 0)
        let flat = quad((0, 0), (0.5, 0), (1, 0), (0.2, 0))
        XCTAssertFalse(flat.isValid)
        let good = quad((0.2, 0.2), (0.6, 0.2), (0.6, 0.6), (0.2, 0.6))
        XCTAssertNil(PlanarMath.homography(from: dup, to: good))
        XCTAssertNil(PlanarMath.homography(from: good, to: flat))
    }

    func testQuadAtInterpolatesAndClamps() {
        let a = quad((0, 0), (1, 0), (1, 1), (0, 1))
        let b = quad((0.2, 0), (1, 0), (1, 1), (0.2, 1))
        let track = PlanarTrack(sourceClipId: "src",
                                startQuad: a,
                                samples: [PlanarTrackSample(t: 0, quad: a), PlanarTrackSample(t: 1, quad: b)])
        // 中間は線形補間(サンプル間隔は maxGap=1.0 秒以内にすること)
        XCTAssertEqual(track.quad(at: 0.5)?.corners[0].x ?? -1, 0.1, accuracy: 1e-9)
        // 端より外は maxGap 以内だけ端の値を保ち、その先は nil(ObjectTrack と同じ)
        XCTAssertEqual(track.quad(at: -0.5)?.corners[0].x ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(track.quad(at: 1.5)?.corners[0].x ?? -1, 0.2, accuracy: 1e-9)
        XCTAssertNil(track.quad(at: 5))
        XCTAssertNil(track.quad(at: -5))
        // 検出の無い区間が maxGap より大きいと nil
        let gapped = PlanarTrack(sourceClipId: "src",
                                 startQuad: a,
                                 samples: [PlanarTrackSample(t: 0, quad: a), PlanarTrackSample(t: 5, quad: b)])
        XCTAssertNil(gapped.quad(at: 2.5))
        // 見失い以降は nil
        let lost = PlanarTrack(sourceClipId: "src",
                               startQuad: a,
                               samples: [PlanarTrackSample(t: 0, quad: a), PlanarTrackSample(t: 1, quad: b)],
                               lostAt: 1)
        XCTAssertNil(lost.quad(at: 1.5))
        XCTAssertNotNil(lost.quad(at: 0.5))
    }

    func testNonConvexOrCollinearQuadIsInvalid() {
        // 蝶ネクタイ(ねじれ)・へこみ・3点一直線は無効
        XCTAssertFalse(quad((0, 0), (1, 1), (1, 0), (0, 1)).isValid)
        XCTAssertFalse(quad((0, 0), (1, 0), (0.2, 0.2), (0, 1)).isValid)
        XCTAssertFalse(quad((0, 0), (0.5, 0), (1, 0), (0.5, 1)).isValid)
        XCTAssertTrue(quad((0, 0), (1, 0), (1, 1), (0, 1)).isValid)
        // 逆回りでも凸なら有効
        XCTAssertTrue(quad((0, 0), (0, 1), (1, 1), (1, 0)).isValid)
    }

    func testPlanarTrackNormalized() {
        let a = quad((0, 0), (1, 0), (1, 1), (0, 1))
        let b = quad((0.2, 0), (1, 0), (1, 1), (0.2, 1))
        let track = PlanarTrack(sourceClipId: "src",
                                startQuad: a,
                                samples: [PlanarTrackSample(t: 2, quad: b), PlanarTrackSample(t: 0, quad: a), PlanarTrackSample(t: 3, quad: b)],
                                lostAt: 2.5)
        let n = track.normalized
        XCTAssertEqual(n.samples.map { $0.t }, [0, 2]) // 時刻順に並び、見失い以降は落ちる
        XCTAssertEqual(n.lostAt, 2.5)
        XCTAssertTrue(n.hasValidSamples)
        XCTAssertEqual(n.referenceQuad, a)
    }

    func testPlanarTrackRoundTripOnClip() throws {
        let json = """
        {"id":"c1","type":"video","start":0,"duration":5,"src":"a.mp4",
         "planarTrack":{"sourceClipId":"src","startQuad":{"corners":[{"x":0,"y":0},{"x":1,"y":0},{"x":1,"y":1},{"x":0,"y":1}]},
         "samples":[{"t":0,"quad":{"corners":[{"x":0,"y":0},{"x":1,"y":0},{"x":1,"y":1},{"x":0,"y":1}]}}]}}
        """
        let clip = try JSONDecoder().decode(Clip.self, from: Data(json.utf8))
        XCTAssertNotNil(clip.planarTrack)
        XCTAssertEqual(clip.planarTrack?.sourceClipId, "src")
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let once = try enc.encode(clip)
        let back = try JSONDecoder().decode(Clip.self, from: once)
        XCTAssertEqual(back.planarTrack, clip.planarTrack)
        XCTAssertEqual(once, try enc.encode(back))
        // キーが無いクリップは planarTrack を持たない
        let plain = try JSONDecoder().decode(Clip.self, from: Data(#"{"id":"c2","type":"video","start":0,"duration":5}"#.utf8))
        XCTAssertNil(plain.planarTrack)
        XCTAssertFalse(String(decoding: try enc.encode(plain), as: UTF8.self).contains("planarTrack"))
    }
}
