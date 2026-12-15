import XCTest
@testable import MovieCutCore

/// 2026-12-09 ユーザー実機報告の回帰テスト:「レイヤーの真上にレイヤー置ける／何本でも乗っけられそう」。
/// 原因はドラッグ移動(move / moveMany / 隣のレイヤーへ移す)が、同じレイヤーの時間の重なりを一切見ていなかったこと。
/// 配置・貼り付け・末尾への追加は以前から重ならない規則だったので、移動もそれに合わせた。
/// 許す重なりはクロスフェード形だけ(後ろのクリップの頭が前のクリップの尻に、後ろの長さの半分・5 秒までの範囲で重なる組み合わせ)。
final class LayerOverlapTests: XCTestCase {
    private func clip(_ id: String, _ type: ClipType = .image, start: Double, dur: Double) -> Clip {
        var c = Clip(); c.id = id; c.type = type; c.start = start; c.duration = dur
        return c
    }

    /// クロスフェード形でない重なり(すっぽり重なる・上限を超える)の一覧。空なら健全。
    private func badOverlaps(in p: Project) -> [String] {
        let eps = 1e-9
        var bad: [String] = []
        for t in p.tracks {
            let cs = t.clips.sorted { $0.start < $1.start }
            for i in cs.indices {
                for j in (i + 1)..<cs.count {
                    let x = cs[i], y = cs[j]
                    let ov = x.start + x.duration - y.start
                    if ov <= eps { continue }
                    let conforming = y.start > x.start && y.start + y.duration > x.start + x.duration
                        && ov <= min(y.duration / 2, Transition.maxDuration) + eps
                    if !conforming { bad.append("\(t.name): \(x.id) と \(y.id)") }
                }
            }
        }
        return bad
    }

    /// スクショ1の再現: 先頭のレイヤーに動画がある所へ、立ち絵を別のレイヤーからドラッグで重ねようとした。
    func testDragOntoOccupiedLayerKeepsOwnLayer() {
        var p = Project.new()
        p.tracks[0].clips = [clip("video", .video, start: 0, dur: 19.22)]
        p.tracks[4].clips = [clip("tachie", start: 7.673, dur: 5)]
        let r = ClipEditing.move(in: p, clipId: "tachie", deltaT: 0, targetTrackIndex: 0, playhead: 0, pps: 100, snapEnabled: false)
        let loc = ClipEditing.locate("tachie", in: r.project)
        XCTAssertEqual(loc?.track, 4, "行き先で重なるのでレイヤーは変わらない")
        XCTAssertEqual(loc.map { r.project.tracks[$0.track].clips[$0.index].start } ?? -1, 7.673, accuracy: 1e-9)
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty, badOverlaps(in: r.project).joined(separator: ", "))
    }

    /// 同じレイヤーの中へドラッグ: クロスフェード形の限界で止まる(すっぽりは重ならない)。
    func testDragWithinLayerStopsAtCrossfadeLimit() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", .video, start: 0, dur: 10), clip("b", .video, start: 12, dur: 5)]
        let r = ClipEditing.move(in: p, clipId: "b", deltaT: -5, targetTrackIndex: nil, playhead: 0, pps: 100, snapEnabled: false)
        let b = r.project.tracks[0].clips.first { $0.id == "b" }!
        XCTAssertEqual(b.start, 7.5, accuracy: 1e-9, "重なりは b の長さの半分(2.5 秒)まで")
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty)
    }

    /// クロスフェード形の範囲内なら、その位置まで普通に動ける(止めすぎない)。
    func testDragWithinLayerCrossfadeShapeIsAllowed() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", .video, start: 0, dur: 10), clip("b", .video, start: 12, dur: 5)]
        let r = ClipEditing.move(in: p, clipId: "b", deltaT: -3.5, targetTrackIndex: nil, playhead: 0, pps: 100, snapEnabled: false)
        let b = r.project.tracks[0].clips.first { $0.id == "b" }!
        XCTAssertEqual(b.start, 8.5, accuracy: 1e-9)
    }

    /// 空いているレイヤーへのドラッグは今まで通り動く。
    func testDragAcrossLayersToFreeSpotStillWorks() {
        var p = Project.new()
        p.tracks[4].clips = [clip("tachie", start: 7.673, dur: 5)]
        let r = ClipEditing.move(in: p, clipId: "tachie", deltaT: 0, targetTrackIndex: 2, playhead: 0, pps: 100, snapEnabled: false)
        XCTAssertEqual(ClipEditing.locate("tachie", in: r.project)?.track, 2)
    }

    /// 複数選択のドラッグでも、同じレイヤーに積み重ならない。
    func testMoveManyCannotStack() {
        var p = Project.new()
        p.tracks[0].clips = [clip("video", .video, start: 0, dur: 19.22)]
        p.tracks[3].clips = [clip("t1", start: 7.673, dur: 5)]
        p.tracks[4].clips = [clip("t2", start: 7.673, dur: 5)]
        let r = ClipEditing.moveMany(in: p, clipIds: ["t1", "t2"], primaryId: "t1", deltaT: 0, targetTrackIndex: 0, playhead: 0, pps: 100, snapEnabled: false)
        XCTAssertEqual(r.project.allClips.count, 3)
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty, badOverlaps(in: r.project).joined(separator: ", "))
        XCTAssertEqual(ClipEditing.locate("t1", in: r.project)?.track, 3, "行き先で動画と重なるので元のレイヤーのまま")
        XCTAssertEqual(ClipEditing.locate("t2", in: r.project)?.track, 1, "レイヤーの移動量(-3)は空いている所まで適用される")
    }

    /// 1 コマ移動(キーボード)も同じ規則: 隣のクリップへはクロスフェード形の限界まで。
    func testNudgeStopsAtCrossfadeLimit() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", .video, start: 0, dur: 2), clip("b", .video, start: 3, dur: 2)]
        let r = ClipNudge.nudge(in: p, clipIds: ["b"], frames: -600)
        let b = r!.tracks[0].clips.first { $0.id == "b" }!
        XCTAssertEqual(b.start, 1, accuracy: 1e-9, "重なりは b の長さの半分(1 秒)まで")
    }

    /// 頭合わせ(相手の頭と自分の頭が同じ位置)はクロスフェード形ではないので置けない。
    /// 2026-12-15 後追い精査 S1: 動かす側が短い(dur <= min(相手の半分, 5秒))とき、
    /// forbiddenStartRange の lo が相手の頭で頭打ちになり、s == xs が置けると判定されていた。
    func testMoveOntoSameHeadIsRejected() {
        var p = Project.new()
        p.tracks[0].clips = [clip("video", .video, start: 0, dur: 20)]
        p.tracks[4].clips = [clip("telop", start: 3, dur: 1)]
        let r = ClipEditing.move(in: p, clipId: "telop", deltaT: -3, targetTrackIndex: 0, playhead: 0, pps: 100, snapEnabled: false)
        XCTAssertEqual(ClipEditing.locate("telop", in: r.project)?.track, 4, "頭合わせは置けないので行き先レイヤーへは移らない")
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty, badOverlaps(in: r.project).joined(separator: ", "))
    }

    /// 同じレイヤー内でも、相手の頭へぴったり寄せるドラッグは頭の手前で止まる(頭合わせにならない)。
    func testDragToBlockerHeadStopsJustBefore() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", .video, start: 10, dur: 20), clip("b", start: 0, dur: 1)]
        let r = ClipEditing.move(in: p, clipId: "b", deltaT: 10, targetTrackIndex: nil, playhead: 0, pps: 100, snapEnabled: false)
        let b = r.project.tracks[0].clips.first { $0.id == "b" }!
        XCTAssertLessThan(b.start, 10, "頭合わせにはならない")
        XCTAssertGreaterThan(b.start, 9.9)
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty)
    }

    /// 貼り付けは以前から重ならない(スクショ2で疑われた経路。規則が崩れていないことの固定)。
    func testPasteStillAvoidsOverlap() throws {
        var p = Project.new()
        p.tracks[0].clips = [clip("video", .video, start: 0, dur: 19.22)]
        let copied = clip("src", start: 0, dur: 5)
        let cb = ClipClipboard(items: [.init(track: 0, clip: copied)])
        let r = try XCTUnwrap(ClipEditing.paste(cb, in: p, at: 7.673, targetTrack: 0))
        XCTAssertEqual(r.newIds.count, 1)
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty)
    }
}
