import XCTest
@testable import MovieCut
@testable import MovieCutCore

@MainActor
final class CameraAnchorAppTests: XCTestCase {

    /// src(0〜10 の映像、3D トラック付き)と target(2〜7 の文字)。
    private func makeModel() -> ProjectModel {
        var p = Project.new()
        p.width = 400; p.height = 200
        var src = Clip()
        src.id = "src"; src.type = .video; src.start = 0; src.duration = 10
        src.src = "/tmp/src.mp4"
        var tr = CameraTrack3D()
        tr.intrinsics = CameraIntrinsics(fx: 1, fy: 1, cx: 0.5, cy: 0.5)
        tr.poses = [
            CameraPoseSample(time: 0, pose: CameraPose(rotation: .identity, center: Vec3(x: 0, y: 0, z: 0))),
            CameraPoseSample(time: 10, pose: CameraPose(rotation: .identity, center: Vec3(x: 1, y: 0, z: 0))),
        ]
        tr.points = [CameraTrackPoint(id: "p0", position: Vec3(x: 0, y: 0, z: 4))]
        src.cameraTrack3D = tr
        var target = Clip()
        target.id = "target"; target.type = .text; target.start = 2; target.duration = 5
        target.text = "あ"; target.fontSize = 80
        p.tracks[0].clips = [src, target]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    private func clip(_ m: ProjectModel, _ id: String) -> Clip {
        m.project.allClips.first { $0.id == id }!
    }

    func testCandidatesExcludeSelfAndRequireTrack() {
        let m = makeModel()
        XCTAssertEqual(m.cameraAnchorSourceCandidates(for: "target").map(\.id), ["src"])
        XCTAssertEqual(m.cameraAnchorSourceCandidates(for: "src").map(\.id), [])
    }

    func testApplyAndClear() throws {
        let m = makeModel()
        XCTAssertTrue(m.applyCameraAnchor(toClip: "target", sourceClipId: "src", pointId: "p0", withScale: false, withRotation: false))
        let t = clip(m, "target")
        let a = try XCTUnwrap(t.cameraAnchor)
        XCTAssertEqual(a.sourceClipId, "src")
        XCTAssertEqual(a.sourcePointId, "p0")
        XCTAssertEqual(a.anchor, [0, 0, 4])
        XCTAssertNotNil(t.keyframes["x"])
        XCTAssertTrue(m.clearCameraAnchor(fromClip: "target"))
        let cleared = clip(m, "target")
        XCTAssertNil(cleared.cameraAnchor)
        XCTAssertNil(cleared.keyframes["x"])
    }

    func testApplyFailsForUnknownPoint() {
        let m = makeModel()
        XCTAssertFalse(m.applyCameraAnchor(toClip: "target", sourceClipId: "src", pointId: "nope", withScale: false, withRotation: false))
        XCTAssertNil(clip(m, "target").cameraAnchor)
    }

    func testReapplyFailsWhenSourceTrackRemoved() throws {
        let m = makeModel()
        XCTAssertTrue(m.applyCameraAnchor(toClip: "target", sourceClipId: "src", pointId: "p0", withScale: false, withRotation: false))
        // 出典のトラックを消す(プロジェクトを直接差し替える)
        var p = m.project
        let loc = try XCTUnwrap(ClipEditing.locate("src", in: p))
        p.tracks[loc.track].clips[loc.index].cameraTrack3D = nil
        m.project = p
        XCTAssertFalse(m.reapplyCameraAnchor(toClip: "target"))
    }
}
