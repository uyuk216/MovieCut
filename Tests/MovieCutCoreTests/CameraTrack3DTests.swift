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
