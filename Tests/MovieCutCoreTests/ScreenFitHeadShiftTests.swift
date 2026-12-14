import XCTest
@testable import MovieCutCore

/// 当てはめの形キーフレームは土台クリップの頭基準の時刻を持つので、
/// 頭トリム・切り落とし・分割で他の頭基準データ (オブジェクトマスク等) と
/// 同じくずれる/振り分けられることの確認 (2026-12-14 修正)。
final class ScreenFitHeadShiftTests: XCTestCase {
    private func region(times: [Double], lostAt: Double? = nil) -> ScreenFitRegion {
        var r = ScreenFitEditing.newRegion(kind: .quad, name: "画面", at: 0, points: nil)
        r.shapeKeyframes = times.map { t in
            ScreenFitShapeKeyframe(t: t, points: [
                PlanePoint(x: 0.1 + t * 0.01, y: 0.1), PlanePoint(x: 0.9, y: 0.1),
                PlanePoint(x: 0.9, y: 0.9), PlanePoint(x: 0.1, y: 0.9),
            ])
        }
        r.lostAt = lostAt
        return r
    }

    private func clipWithRegion(times: [Double], lostAt: Double? = nil) -> Clip {
        var c = Clip()
        c.id = "c1"; c.type = .video; c.start = 0; c.duration = 10; c.src = "/x/a.mp4"
        c.screenFitRegions = [region(times: times, lostAt: lostAt)]
        return c
    }

    private func project(_ c: Clip) -> Project {
        var tr = Track(); tr.id = "t1"; tr.clips = [c]
        var p = Project.new(); p.tracks = [tr]
        return p
    }

    // MARK: 型そのもののずらし/振り分け

    func testShiftedByHeadDropsEarlierKeyframesAndShiftsLostAt() {
        let r = region(times: [0.5, 2, 4], lostAt: 5).shiftedByHead(2)
        XCTAssertEqual(r.shapeKeyframes.map(\.t), [0, 2])
        XCTAssertEqual(r.lostAt, 3)
        // 頭を前へ延ばす (d が負) なら全部残って時刻が増える
        let extended = region(times: [0.5, 2, 4]).shiftedByHead(-1)
        XCTAssertEqual(extended.shapeKeyframes.map(\.t), [1.5, 3, 5])
        // 見失いが新しい頭より前なら、頭から見失っていることにする
        XCTAssertEqual(region(times: [1], lostAt: 1).shiftedByHead(2).lostAt, 0)
    }

    func testSplitDistributesKeyframesAndLostAt() {
        let parts = region(times: [1, 3, 5], lostAt: 4).split(at: 3)
        XCTAssertEqual(parts.left.shapeKeyframes.map(\.t), [1, 3])
        XCTAssertEqual(parts.right.shapeKeyframes.map(\.t), [0, 2])
        XCTAssertNil(parts.left.lostAt)
        XCTAssertEqual(parts.right.lostAt, 1)
        // 切れ目ですでに見失っていたら右は頭から見失い
        let lost = region(times: [1, 3], lostAt: 2).split(at: 3)
        XCTAssertEqual(lost.left.lostAt, 2)
        XCTAssertEqual(lost.right.lostAt, 0)
    }

    // MARK: 編集操作への結線

    func testTrimLeftShiftsScreenFitKeyframes() throws {
        let p = project(clipWithRegion(times: [1, 3, 5], lostAt: 6))
        let r = ClipEditing.trimLeft(in: p, clipId: "c1", deltaT: 2, playhead: 0, pps: 100, snapEnabled: false)
        let after = try XCTUnwrap(r.project.tracks.first?.clips.first)
        XCTAssertEqual(after.start, 2)
        XCTAssertEqual(after.screenFitRegions?.first?.shapeKeyframes.map(\.t), [1, 3])
        XCTAssertEqual(after.screenFitRegions?.first?.lostAt, 4)
    }

    func testTrimBeforeShiftsScreenFitKeyframes() throws {
        let p = project(clipWithRegion(times: [1, 3, 5]))
        let after = try XCTUnwrap(ClipEditing.trimBefore(in: p, clipId: "c1", at: 4))
        let clip = try XCTUnwrap(after.tracks.first?.clips.first)
        XCTAssertEqual(clip.start, 4)
        XCTAssertEqual(clip.screenFitRegions?.first?.shapeKeyframes.map(\.t), [1])
    }

    func testSplitDistributesScreenFitKeyframes() throws {
        let c = clipWithRegion(times: [1, 3, 5], lostAt: 4)
        let parts = try XCTUnwrap(ClipEditing.split(c, at: 3))
        XCTAssertEqual(parts.left.screenFitRegions?.first?.shapeKeyframes.map(\.t), [1, 3])
        XCTAssertEqual(parts.right.screenFitRegions?.first?.shapeKeyframes.map(\.t), [0, 2])
        XCTAssertEqual(parts.right.screenFitRegions?.first?.lostAt, 1)
    }

    /// トリム後の形が、トリム前の同じ素材位置の形と一致すること (絵が付いたまま)。
    func testShapeStaysGluedToSourceAfterTrimLeft() throws {
        let p = project(clipWithRegion(times: [0, 2, 4]))
        let before = try XCTUnwrap(p.tracks.first?.clips.first?.screenFitRegions?.first)
        let r = ClipEditing.trimLeft(in: p, clipId: "c1", deltaT: 2, playhead: 0, pps: 100, snapEnabled: false)
        let after = try XCTUnwrap(r.project.tracks.first?.clips.first?.screenFitRegions?.first)
        // トリム前 local 3.0 の形 == トリム後 local 1.0 の形
        XCTAssertEqual(before.shapePoints(at: 3)?.map(\.x), after.shapePoints(at: 1)?.map(\.x))
        XCTAssertEqual(before.shapePoints(at: 3)?.map(\.y), after.shapePoints(at: 1)?.map(\.y))
    }
}
