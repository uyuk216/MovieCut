import XCTest
@testable import MovieCutCore

/// カメラトラッキング(3D解析)(第7波 項目9)の確認。合成データで三角測量・
/// 再投影誤差・姿勢の補間を固定する。特徴点の検出・追跡と描画への配線は未実装。
final class CameraTrack3DTests: XCTestCase {

    let intrinsics = CameraIntrinsics(fx: 1.0, fy: 1.0, cx: 0.5, cy: 0.5)
    let poseA = CameraPose(rotation: .identity, center: Vec3(x: 0, y: 0, z: 0))
    let poseB = CameraPose(rotation: .identity, center: Vec3(x: 1, y: 0, z: 0))

    func assertVec3Equal(_ a: Vec3?, _ b: Vec3, accuracy: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { XCTFail("nil のベクトル", file: file, line: line); return }
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, file: file, line: line)
    }

    // MARK: ベクトル・行列

    func testVec3Ops() {
        let a = Vec3(x: 1, y: 0, z: 0), b = Vec3(x: 0, y: 1, z: 0)
        XCTAssertEqual(a.dot(b), 0, accuracy: 1e-12)
        XCTAssertEqual(a.cross(b), Vec3(x: 0, y: 0, z: 1))
        XCTAssertEqual(Vec3(x: 3, y: 4, z: 0).length, 5, accuracy: 1e-12)
        XCTAssertEqual(Vec3(x: 0, y: 0, z: 0).normalized, Vec3(x: 0, y: 0, z: 1), "ゼロベクトルの正規化は前向きを返す")
    }

    func testMat3RotationsAndInverse() {
        assertVec3Equal(Mat3.rotationY(Double.pi / 2) * Vec3(x: 0, y: 0, z: 1), Vec3(x: 1, y: 0, z: 0))
        assertVec3Equal(Mat3.rotationZ(Double.pi / 2) * Vec3(x: 1, y: 0, z: 0), Vec3(x: 0, y: 1, z: 0))
        let m = Mat3.rotationX(0.3) * Mat3.rotationY(0.5)
        let inv = m.inverse
        XCTAssertNotNil(inv)
        let product = m * inv!
        for r in 0..<3 {
            for c in 0..<3 {
                XCTAssertEqual(product[r, c], r == c ? 1 : 0, accuracy: 1e-9, "逆行列との積は単位行列")
            }
        }
        XCTAssertNil(Mat3(elements: [1, 2, 3, 2, 4, 6, 0, 0, 0]).inverse, "特異な行列は nil")
        XCTAssertEqual(Mat3(elements: [1, 2]).elements, Mat3.identity.elements, "9 件でなければ単位行列")
    }

    // MARK: 投影・光線

    func testProjectAndRayRoundTrips() {
        let p = Vec3(x: 0.2, y: 0.1, z: 5)
        let projected = poseA.project(p, intrinsics: intrinsics)
        XCTAssertNotNil(projected)
        XCTAssertEqual(projected!.x, 0.54, accuracy: 1e-12)
        XCTAssertEqual(projected!.y, 0.52, accuracy: 1e-12)
        // 光線を戻すと元の方向と一致する
        let ray = poseA.worldRayDirection(for: projected!, intrinsics: intrinsics)
        assertVec3Equal(ray, (p - poseA.center).normalized)
        XCTAssertNil(poseA.project(Vec3(x: 0, y: 0, z: -1), intrinsics: intrinsics), "カメラの後ろは nil")
        XCTAssertFalse(CameraIntrinsics(fx: 0).isValid, "焦点距離 0 は不正")
    }

    // MARK: 三角測量

    func testTriangulateRecoversKnownPoint() {
        let p = Vec3(x: 0.2, y: 0.1, z: 5)
        let obsA = poseA.project(p, intrinsics: intrinsics)!
        let obsB = poseB.project(p, intrinsics: intrinsics)!
        XCTAssertEqual(obsB.x, 0.34, accuracy: 1e-12)
        let recovered = CameraTrackMath.triangulate(poseA: poseA, pointA: obsA,
                                                    poseB: poseB, pointB: obsB,
                                                    intrinsics: intrinsics)
        XCTAssertNotNil(recovered)
        XCTAssertEqual(recovered!.x, p.x, accuracy: 1e-6)
        XCTAssertEqual(recovered!.y, p.y, accuracy: 1e-6)
        XCTAssertEqual(recovered!.z, p.z, accuracy: 1e-6)
    }

    func testTriangulateRejectsParallelRays() {
        let obs = PlanePoint(x: 0.5, y: 0.5)
        XCTAssertNil(CameraTrackMath.triangulate(poseA: poseA, pointA: obs,
                                                 poseB: poseA, pointB: obs,
                                                 intrinsics: intrinsics),
                     "同じ姿勢・同じ観測は平行で解けない")
    }

    func testTriangulateRejectsPointBehindCameras() {
        // 後ろの点(1, 0, -5)を無理に観測したときの画像座標(手計算)
        let obsA = PlanePoint(x: 0.3, y: 0.5)
        let obsB = PlanePoint(x: 0.7, y: 0.5)
        XCTAssertNil(CameraTrackMath.triangulate(poseA: poseA, pointA: obsA,
                                                 poseB: CameraPose(rotation: .identity, center: Vec3(x: 2, y: 0, z: 0)),
                                                 pointB: obsB, intrinsics: intrinsics),
                     "後ろで交わる光線は棄てる")
    }

    func testReprojectionError() {
        let p = Vec3(x: 0.2, y: 0.1, z: 5)
        let obsA = poseA.project(p, intrinsics: intrinsics)!
        let obsB = poseB.project(p, intrinsics: intrinsics)!
        XCTAssertEqual(CameraTrackMath.reprojectionError(point3D: p, pose: poseA, observed: obsA, intrinsics: intrinsics) ?? -1, 0, accuracy: 1e-9)
        let mean = CameraTrackMath.meanReprojectionError(point3D: p, observations: [(poseA, obsA), (poseB, obsB)], intrinsics: intrinsics)
        XCTAssertEqual(mean ?? -1, 0, accuracy: 1e-9)
        // 観測を 0.01 ずらすと誤差も約 0.01 になる
        let shifted = PlanePoint(x: obsA.x + 0.01, y: obsA.y)
        XCTAssertEqual(CameraTrackMath.reprojectionError(point3D: p, pose: poseA, observed: shifted, intrinsics: intrinsics) ?? -1, 0.01, accuracy: 1e-9)
        XCTAssertNil(CameraTrackMath.reprojectionError(point3D: Vec3(x: 0, y: 0, z: -5), pose: poseA, observed: obsA, intrinsics: intrinsics),
                     "カメラの後ろの点は誤差を測れない")
        XCTAssertNil(CameraTrackMath.meanReprojectionError(point3D: p, observations: [], intrinsics: intrinsics), "観測が無ければ nil")
    }

    // MARK: トラックの型・保存形式

    func testCameraTrackPoseInterpolation() {
        var track = CameraTrack3D()
        track.poses = [CameraPoseSample(time: 0, pose: poseA),
                       CameraPoseSample(time: 2, pose: CameraPose(rotation: .identity, center: Vec3(x: 2, y: 0, z: 0)))]
        track.points = [CameraTrackPoint(id: "0", position: Vec3(x: 0.2, y: 0.1, z: 5))]
        XCTAssertTrue(track.hasValidSamples)
        XCTAssertEqual(track.pose(at: 1)?.center, Vec3(x: 1, y: 0, z: 0))
        XCTAssertEqual(track.pose(at: -1)?.center, Vec3(x: 0, y: 0, z: 0), "範囲外は端で止める")
        XCTAssertEqual(track.pose(at: 99)?.center, Vec3(x: 2, y: 0, z: 0), "範囲外は端で止める")
    }

    func testCameraTrackNeedsTwoPoses() {
        var track = CameraTrack3D()
        track.poses = [CameraPoseSample(time: 0, pose: poseA)]
        track.points = [CameraTrackPoint(id: "0", position: Vec3(x: 0, y: 0, z: 5))]
        XCTAssertFalse(track.hasValidSamples, "姿勢が 1 件だけでは三角測量ができない")
        track.poses = []
        XCTAssertFalse(track.hasValidSamples)
    }

    func testCameraTrackRoundTrips() throws {
        var c = Clip(); c.type = .video; c.duration = 2
        var track = CameraTrack3D()
        track.poses = [CameraPoseSample(time: 0, pose: poseA),
                       CameraPoseSample(time: 2, pose: poseB)]
        track.points = [CameraTrackPoint(id: "0", position: Vec3(x: 0.2, y: 0.1, z: 5), firstSeen: 0, lastSeen: 2)]
        c.cameraTrack3D = track
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.cameraTrack3D, c.cameraTrack3D)
    }

    func testInvalidCameraTrackIsUnsetOnDecode() throws {
        // 姿勢が 1 件だけのものは読んだ時点で未設定と同じ
        let data = Data(#"{"type":"video","duration":2,"cameraTrack3D":{"intrinsics":{"fx":1,"fy":1,"cx":0.5,"cy":0.5},"poses":[{"time":0,"pose":{"rotation":{"elements":[1,0,0,0,1,0,0,0,1]},"center":{"x":0,"y":0,"z":0}}}],"points":[{"id":"0","position":{"x":0,"y":0,"z":5}}]}}"#.utf8)
        let clip = try JSONDecoder().decode(Clip.self, from: data)
        XCTAssertNil(clip.cameraTrack3D, "有効なサンプルが無ければ未設定と同じ")
        // 壊れた型でも落ちず、値は extra に残る
        let broken = try JSONDecoder().decode(Clip.self, from: Data(#"{"type":"video","duration":2,"cameraTrack3D":42}"#.utf8))
        XCTAssertNil(broken.cameraTrack3D)
        XCTAssertEqual(broken.extra["cameraTrack3D"], .number(42))
        // 未設定のときは書かない
        let empty = try JSONEncoder().encode(Clip())
        XCTAssertFalse(String(decoding: empty, as: UTF8.self).contains("cameraTrack3D"))
    }
}

/// フェーズ2-A: 回転の球面補間(slerp)。規則と定数(0.9995 の分岐)は
/// 設計 round19 §3 のとおりで、Windows と同じ入力で同じ出力になることを
/// ゴールデン値でも固定する。
final class CameraSlerpTests: XCTestCase {

    private func assertMat3Equal(_ a: Mat3, _ b: Mat3, accuracy: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        for i in 0..<9 {
            XCTAssertEqual(a.elements[i], b.elements[i], accuracy: accuracy, "elements[\(i)]", file: file, line: line)
        }
    }

    func testQuatRoundTripsRotationMatrices() {
        let cases: [Mat3] = [
            .identity,
            Mat3.rotationX(0.3) * Mat3.rotationY(0.5),
            Mat3.rotationZ(-1.2),
            Mat3.rotationX(.pi),
            Mat3.rotationY(0.9) * Mat3.rotationZ(0.4) * Mat3.rotationX(-0.7),
            // 180°級: 対角要素が全部負に寄るケースでも往復できる
            Mat3.rotationX(2.8) * Mat3.rotationY(-2.9),
        ]
        for m in cases {
            assertMat3Equal(Quat(m).matrix, m)
        }
    }

    func testSlerpEndpointsMatchInputs() {
        let a = Mat3.rotationX(0.3) * Mat3.rotationY(0.5)
        let b = Mat3.rotationZ(-0.8) * Mat3.rotationX(0.2)
        assertMat3Equal(Quat.slerp(Quat(a), Quat(b), 0).matrix, a)
        assertMat3Equal(Quat.slerp(Quat(a), Quat(b), 1).matrix, b)
    }

    func testSlerpMidpointOf90DegreesIs45() {
        let mid = Quat.slerp(Quat(.identity), Quat(Mat3.rotationY(.pi / 2)), 0.5).matrix
        assertMat3Equal(mid, Mat3.rotationY(.pi / 4))
    }

    func testSlerpTakesShortestPath() {
        // +170° と -170° の中点は 180°(遠回りの 0° ではない)
        let a = Mat3.rotationZ(170 * .pi / 180)
        let b = Mat3.rotationZ(-170 * .pi / 180)
        let mid = Quat.slerp(Quat(a), Quat(b), 0.5).matrix
        assertMat3Equal(mid, Mat3.rotationZ(.pi))
    }

    func testSlerpNearlyParallelUsesNlerpBranch() {
        // 角が小さい組は nlerp 分岐(dot > 0.9995)。中点はほぼ真ん中の回転になる
        let a = Mat3.rotationX(0.001)
        let b = Mat3.rotationX(0.002)
        let mid = Quat.slerp(Quat(a), Quat(b), 0.5).matrix
        assertMat3Equal(mid, Mat3.rotationX(0.0015), accuracy: 1e-9)
    }

    func testSlerpResultStaysOrthonormalAndDeterministic() {
        let a = Quat(Mat3.rotationX(0.3) * Mat3.rotationY(0.5))
        let b = Quat(Mat3.rotationZ(-0.8) * Mat3.rotationX(0.2))
        let r1 = Quat.slerp(a, b, 0.35).matrix
        let r2 = Quat.slerp(a, b, 0.35).matrix
        XCTAssertEqual(r1.elements, r2.elements, "同じ入力では決定的に同じ出力")
        let p = r1 * r1.transposed
        for r in 0..<3 {
            for c in 0..<3 {
                XCTAssertEqual(p[r, c], r == c ? 1 : 0, accuracy: 1e-9, "R・R^T は単位行列")
            }
        }
        XCTAssertEqual(r1.determinant, 1, accuracy: 1e-9)
    }

    func testPoseInterpolatesRotationBySlerp() {
        var track = CameraTrack3D()
        track.poses = [CameraPoseSample(time: 0, pose: CameraPose(rotation: .identity, center: Vec3(x: 0, y: 0, z: 0))),
                       CameraPoseSample(time: 2, pose: CameraPose(rotation: Mat3.rotationY(.pi / 2), center: Vec3(x: 2, y: 0, z: 0)))]
        track.points = [CameraTrackPoint(id: "0", position: Vec3(x: 0.2, y: 0.1, z: 5))]
        let mid = track.pose(at: 1)
        XCTAssertNotNil(mid)
        assertMat3Equal(mid!.rotation, Mat3.rotationY(.pi / 4))
        XCTAssertEqual(mid!.center, Vec3(x: 1, y: 0, z: 0), "並進は従来どおり線形補間")
        // 端点はサンプルの回転と一致する
        assertMat3Equal(track.pose(at: 0)!.rotation, .identity)
        assertMat3Equal(track.pose(at: 2)!.rotation, Mat3.rotationY(.pi / 2))
    }

    func testQuatOfDegenerateMatricesIsIdentity() {
        // ゼロ行列・非有限な行列は回転として解釈せず、単位クォータニオンにする
        XCTAssertEqual(Quat(Mat3(elements: [0, 0, 0, 0, 0, 0, 0, 0, 0])), .identity)
        XCTAssertEqual(Quat(Mat3(elements: [.nan, 0, 0, 0, 1, 0, 0, 0, 1])), .identity)
        XCTAssertEqual(Quat(Mat3(elements: [1, 0, 0, 0, 0, 0, 0, 0, 0])), .identity, "ゼロ行がある行列も単位")
        // 拡大した単位行列は正規化されて単位回転になる
        XCTAssertEqual(Quat(Mat3(elements: [2, 0, 0, 0, 2, 0, 0, 0, 2])), .identity)
    }

    func testQuatTieBreakingPrefersEarlierBranch() {
        // X 軸 90°: trace = m00 = 1 の同値では w 分岐が勝つ(w が正)
        let qx = Quat(Mat3.rotationX(.pi / 2))
        XCTAssertEqual(qx.w, (0.5).squareRoot(), accuracy: 1e-12)
        XCTAssertEqual(qx.x, (0.5).squareRoot(), accuracy: 1e-12)
        XCTAssertEqual(qx.y, 0, accuracy: 1e-12)
        XCTAssertEqual(qx.z, 0, accuracy: 1e-12)
        // 巡回置換(120° 回転): 対角要素が全部 0 の同値でも w 分岐で (0.5, 0.5, 0.5, 0.5)
        let cyclic = Mat3(elements: [0, 0, 1, 1, 0, 0, 0, 1, 0])
        let qc = Quat(cyclic)
        XCTAssertEqual(qc.w, 0.5, accuracy: 1e-12)
        XCTAssertEqual(qc.x, 0.5, accuracy: 1e-12)
        XCTAssertEqual(qc.y, 0.5, accuracy: 1e-12)
        XCTAssertEqual(qc.z, 0.5, accuracy: 1e-12)
        assertMat3Equal(qc.matrix, cyclic)
    }

    func testPoseWithSameRotationsIsUnchanged() {
        // 回転が両サンプルで同一なら、従来(近い方のサンプル)とも一致する
        let rot = Mat3.rotationX(0.3) * Mat3.rotationY(0.5)
        var track = CameraTrack3D()
        track.poses = [CameraPoseSample(time: 0, pose: CameraPose(rotation: rot, center: Vec3(x: 0, y: 0, z: 0))),
                       CameraPoseSample(time: 2, pose: CameraPose(rotation: rot, center: Vec3(x: 2, y: 0, z: 0)))]
        track.points = [CameraTrackPoint(id: "0", position: Vec3(x: 0.2, y: 0.1, z: 5))]
        assertMat3Equal(track.pose(at: 0.7)!.rotation, rot)
        assertMat3Equal(track.pose(at: 1.3)!.rotation, rot)
    }
}

final class CameraTrack3DWave7ReviewTests: XCTestCase {
    func testUnreadablePosesAreKeptVerbatimOnClip() throws {
        let json = #"{"id":"c1","type":"video","start":0,"duration":1,"cameraTrack3D":{"poses":"oops","points":[]}}"#
        let c = try JSONDecoder().decode(Clip.self, from: Data(json.utf8))
        XCTAssertNil(c.cameraTrack3D)
        XCTAssertTrue(String(data: try JSONEncoder().encode(c), encoding: .utf8)!.contains("oops"))
    }

    /// A1-FG10-1 回帰: 要素数が 9 件でない行列を読んでも、添字アクセスでトラップしない(単位行列になる)。
    func testMat3DecodeWithWrongElementCountFallsBackToIdentity() throws {
        let short = try JSONDecoder().decode(Mat3.self, from: Data(#"{"elements":[1,2,3]}"#.utf8))
        XCTAssertEqual(short, Mat3.identity)
        let ok = try JSONDecoder().decode(Mat3.self, from: Data(#"{"elements":[1,0,0,0,2,0,0,0,3]}"#.utf8))
        XCTAssertEqual(ok[1, 1], 2)
    }

    func testNearlyParallelRaysAreRejected() {
        let a = CameraPose(rotation: .identity, center: Vec3(x: 0, y: 0, z: 0))
        let b = CameraPose(rotation: .identity, center: Vec3(x: 1e-9, y: 0, z: 0))
        XCTAssertNil(CameraTrackMath.triangulate(poseA: a, pointA: PlanePoint(x: 0.5, y: 0.5), poseB: b, pointB: PlanePoint(x: 0.5, y: 0.5), intrinsics: CameraIntrinsics()))
    }
}

final class CameraSlerpGoldenTests: XCTestCase {
    /// Windows と同じ入力で同じ出力になることの固定値(ゴールデン)。
    /// 入力: A = rotationX(0.3)・rotationY(0.5)、B = rotationZ(-0.8)・rotationX(0.2)、t = 0.35。
    func testGoldenValues() {
        let qa = Quat(Mat3.rotationX(0.3) * Mat3.rotationY(0.5))
        XCTAssertEqual(qa.w, 0.95803257964045552, accuracy: 1e-12)
        XCTAssertEqual(qa.x, 0.14479246283091118, accuracy: 1e-12)
        XCTAssertEqual(qa.y, 0.24462587947773937, accuracy: 1e-12)
        XCTAssertEqual(qa.z, 0.036971585637570345, accuracy: 1e-12)
        let a = Quat(Mat3.rotationX(0.3) * Mat3.rotationY(0.5))
        let b = Quat(Mat3.rotationZ(-0.8) * Mat3.rotationX(0.2))
        let r = Quat.slerp(a, b, 0.35).matrix
        let expected: [Double] = [0.92839960592103754, 0.26554780323141775, 0.25992024916237388,
                                  -0.18793330005352013, 0.93899290093138976, -0.28805104882893023,
                                  -0.32055459200681535, 0.21857881004210225, 0.92166591417059729]
        for i in 0..<9 {
            XCTAssertEqual(r.elements[i], expected[i], accuracy: 1e-9, "elements[\(i)]")
        }
    }
}
