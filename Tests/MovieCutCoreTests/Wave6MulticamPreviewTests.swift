import XCTest
@testable import MovieCutCore

/// 第6波 A-6: マルチカム同時プレビュー(各アングルの素材時刻の解決)。
final class Wave6MulticamPreviewTests: XCTestCase {
    private func angleClip(src: String, start: Double, offset: Double, duration: Double) -> Clip {
        var c = Clip(); c.type = .video; c.src = src; c.start = start; c.offset = offset; c.duration = duration
        return c
    }

    private func project() -> Project {
        var p = Project()
        let ref = angleClip(src: "/media/cam1.mp4", start: 10, offset: 100, duration: 20)
        // 角度2: 同じ瞬間が素材の +2.5 秒にある。使う区間は素材 95〜120。
        let a2 = angleClip(src: "/media/cam2.mp4", start: 5, offset: 95, duration: 25)
        let g = MulticamGroup(name: "MC", angles: [
            MulticamAngle(name: "カメラ1", clip: ref, syncOffset: 0),
            MulticamAngle(name: "カメラ2", clip: a2, syncOffset: 2.5),
        ], targetTrackId: "target")
        var t = Track(name: Multicam.layerName); t.id = "target"
        p.tracks = [t]
        p.multicams = [g]
        return p
    }

    func testAngleFramesResolveSourceTimes() {
        let p = project()
        let frames = Multicam.angleFrames(in: p, at: 15)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames[0].sourceTime, 105, accuracy: 0.001, "基準: offset + (t - start)")
        XCTAssertEqual(frames[1].sourceTime, 107.5, accuracy: 0.001, "角度2: 基準の素材時刻 + syncOffset")
        XCTAssertEqual(frames[1].src, "/media/cam2.mp4")
    }

    func testAngleFramesDropOutOfRangeAngles() {
        let p = project()
        // t=29: 基準は 119(区間 100〜120 の内側)。角度2 は 121.5 で区間(95〜120)の外。
        let frames = Multicam.angleFrames(in: p, at: 29)
        XCTAssertEqual(frames.map { $0.index }, [0])
        // グループの範囲外(基準 10〜30 の外)は空。
        XCTAssertTrue(Multicam.angleFrames(in: p, at: 31).isEmpty)
        XCTAssertTrue(Multicam.angleFrames(in: p, at: 9).isEmpty)
    }
}
