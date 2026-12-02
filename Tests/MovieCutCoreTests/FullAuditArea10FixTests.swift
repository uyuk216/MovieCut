import XCTest
@testable import MovieCutCore

/// 全体精査 領域10 B1 の回帰テスト。
/// オブジェクトマスクと追跡(どちらもクリップの頭基準の時刻を持つ)が、
/// 分割・頭トリムにキーフレームと同じく追従すること。
final class FullAuditArea10FixTests: XCTestCase {
    private func rect(_ x: Double) -> TrackRect { TrackRect(x: x, y: 0.1, w: 0.2, h: 0.2) }

    private func mask(times: [Double], seedTime: Double = 0) -> ObjectMask {
        ObjectMask(sourceClipId: "c1", seedTime: seedTime, seedRect: rect(0),
                   samples: times.map { ObjectMaskSample(t: $0, rect: rect($0 / 10)) })
    }

    private func track(times: [Double], lostAt: Double? = nil) -> ObjectTrack {
        ObjectTrack(sourceClipId: "c1", startRect: rect(0),
                    samples: times.map { TrackSample(t: $0, rect: rect($0 / 10)) }, lostAt: lostAt)
    }

    // 分割: サンプルは切れ目で振り分けられ、右は -cut される。境界のサンプルは両側に入る。
    func testObjectMaskSplitDividesSamples() {
        let parts = mask(times: [0, 2, 4, 6], seedTime: 2).split(at: 4)
        XCTAssertEqual(parts.left?.samples.map(\.t), [0, 2, 4])
        XCTAssertEqual(parts.left?.seedTime, 2)
        XCTAssertEqual(parts.right?.samples.map(\.t), [0, 2])
        XCTAssertEqual(parts.right?.seedTime, 0)   // 2 - 4 は 0 に丸める(型の約束)
        XCTAssertEqual(parts.right?.samples.first?.rect, rect(0.4))   // 元の t=4 の矩形が右の頭に来る
    }

    // 分割: 片側にサンプルが無ければ、その側はマスク無しになる。
    func testObjectMaskSplitOneSideEmpty() {
        let after = mask(times: [5, 6]).split(at: 4)
        XCTAssertNil(after.left)
        XCTAssertEqual(after.right?.samples.map(\.t), [1, 2])
        let before = mask(times: [1, 2]).split(at: 4)
        XCTAssertEqual(before.left?.samples.map(\.t), [1, 2])
        XCTAssertNil(before.right)
    }

    // 頭トリム: 頭より前になるサンプルは落ち、種の時刻もずれる。頭を前へ延ばすと全て残る。
    func testObjectMaskShiftedByHead() {
        let cut = mask(times: [0.5, 2, 4], seedTime: 3).shiftedByHead(2)
        XCTAssertEqual(cut.samples.map(\.t), [0, 2])
        XCTAssertEqual(cut.seedTime, 1)
        let extended = mask(times: [0.5, 2, 4], seedTime: 3).shiftedByHead(-1)
        XCTAssertEqual(extended.samples.map(\.t), [1.5, 3, 5])
        XCTAssertEqual(extended.seedTime, 4)
    }

    // 追跡の分割: 見失い時刻も振り分けられる。
    func testObjectTrackSplitWithLostAt() {
        let parts = track(times: [1, 3, 5], lostAt: 4).split(at: 2)
        XCTAssertEqual(parts.left?.samples.map(\.t), [1])
        XCTAssertNil(parts.left?.lostAt)   // 見失いは右の範囲で起きる
        XCTAssertEqual(parts.right?.samples.map(\.t), [1, 3])
        XCTAssertEqual(parts.right?.lostAt, 2)
        // 見失いが切れ目より前なら、右は追跡が成立しない
        let lost = track(times: [1, 3, 5], lostAt: 1).split(at: 2)
        XCTAssertEqual(lost.left?.lostAt, 1)
        XCTAssertNil(lost.right)
    }

    // クリップ分割の統合: マスクと追跡が右クリップへ正しく付く。
    func testClipSplitFollowsMaskAndTracking() throws {
        var c = Clip()
        c.id = "c1"; c.type = .video; c.start = 10; c.duration = 8; c.src = "/x/a.mp4"
        c.objectMask = mask(times: [0, 2, 4, 6], seedTime: 2)
        c.tracking = track(times: [1, 3])
        let pair = try XCTUnwrap(ClipEditing.split(c, at: 14))   // cut = 4
        XCTAssertEqual(pair.left.objectMask?.samples.map(\.t), [0, 2, 4])
        XCTAssertEqual(pair.right.objectMask?.samples.map(\.t), [0, 2])
        XCTAssertEqual(pair.left.tracking?.samples.map(\.t), [1, 3])
        XCTAssertNil(pair.right.tracking)   // 追跡のサンプルは全て左側
    }

    // 頭トリムの統合: マスクと追跡が頭の移動に追従する。
    func testTrimLeftShiftsMaskAndTracking() throws {
        var c = Clip()
        c.id = "c1"; c.type = .video; c.start = 0; c.duration = 10; c.src = "/x/a.mp4"
        c.objectMask = mask(times: [1, 3, 5], seedTime: 4)
        c.tracking = track(times: [2, 4])
        var tr = Track(); tr.id = "t1"; tr.clips = [c]
        var p = Project.new(); p.tracks = [tr]
        let r = ClipEditing.trimLeft(in: p, clipId: "c1", deltaT: 2, playhead: 0, pps: 100, snapEnabled: false)
        let after = try XCTUnwrap(r.project.tracks.first?.clips.first)
        XCTAssertEqual(after.start, 2)
        XCTAssertEqual(after.objectMask?.samples.map(\.t), [1, 3])
        XCTAssertEqual(after.objectMask?.seedTime, 2)
        XCTAssertEqual(after.tracking?.samples.map(\.t), [0, 2])
    }
}
