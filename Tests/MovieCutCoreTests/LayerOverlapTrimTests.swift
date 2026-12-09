import XCTest
@testable import MovieCutCore

/// 2026-12-09 レイヤー重なり修正の残り穴(トリム)の回帰テスト。
/// 前回はドラッグ移動だけが対象で、trimRight / trimLeft はクロスフェード形でない重なりを作れた。
/// 仕様は移動と同じ: 許す重なりはクロスフェード形だけ(後ろのクリップの頭が前のクリップの尻に重なり、
/// 重なりは後ろのクリップの長さの半分まで、かつ 5 秒まで)。伸ばす側の端はその限界で止まる。縮める方向は自由。
/// ロール / スライドは内部でトリムを使うが、最終形は隣り合ったままなので、従来どおり cap を超えて動けること。
final class LayerOverlapTrimTests: XCTestCase {
    private func clip(_ id: String, _ type: ClipType = .image, start: Double, dur: Double) -> Clip {
        var c = Clip(); c.id = id; c.type = type; c.start = start; c.duration = dur
        return c
    }
    private func video(_ id: String, start: Double, dur: Double, offset: Double = 0, src: Double = 10) -> Clip {
        var c = Clip(); c.id = id; c.type = .video; c.src = "/x/\(id).mov"; c.start = start; c.duration = dur
        c.offset = offset; c.srcDuration = src
        return c
    }
    private func get(_ p: Project, _ id: String) -> Clip { p.allClips.first { $0.id == id }! }

    /// クロスフェード形でない重なりの一覧。空なら健全(LayerOverlapTests と同じ判定)。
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

    // MARK: trimRight

    /// 前のクリップを後ろのクリップの中へ食い込ませる(プローブ実測の再現): cap を超えたら限界で止まる。
    func testTrimRightStopsAtCrossfadeLimit() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", start: 0, dur: 5), clip("b", start: 6, dur: 4)]
        let r = ClipEditing.trimRight(in: p, clipId: "a", deltaT: 4, playhead: 0, pps: 100, snapEnabled: false)
        let a = get(r.project, "a")
        XCTAssertEqual(a.duration, 8, accuracy: 1e-9, "終わりは b の頭 + b の cap(長さの半分 2 秒)で止まる")
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty, badOverlaps(in: r.project).joined(separator: ", "))
    }

    /// クロスフェード形の範囲内なら従来どおり伸ばせる(止めすぎない)。
    func testTrimRightWithinCrossfadeLimitIsAllowed() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", start: 0, dur: 5), clip("b", start: 6, dur: 4)]
        let r = ClipEditing.trimRight(in: p, clipId: "a", deltaT: 2.5, playhead: 0, pps: 100, snapEnabled: false)
        XCTAssertEqual(get(r.project, "a").duration, 7.5, accuracy: 1e-9)
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty)
    }

    /// 縮める方向は従来どおり自由。
    func testTrimRightShrinkIsFree() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", start: 0, dur: 5), clip("b", start: 6, dur: 4)]
        let r = ClipEditing.trimRight(in: p, clipId: "a", deltaT: -2, playhead: 0, pps: 100, snapEnabled: false)
        XCTAssertEqual(get(r.project, "a").duration, 3, accuracy: 1e-9)
    }

    // MARK: trimLeft

    /// 後ろのクリップの頭を前へ伸ばして 5 秒上限を超える重なりを作る(プローブ実測の再現): 上限で止まる。
    func testTrimLeftStopsAtFiveSecondCap() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", start: 0, dur: 20), clip("b", start: 22, dur: 4)]
        let r = ClipEditing.trimLeft(in: p, clipId: "b", deltaT: -10, playhead: 0, pps: 100, snapEnabled: false)
        let b = get(r.project, "b")
        XCTAssertEqual(b.start, 15, accuracy: 1e-9, "重なりは 5 秒(Transition の上限)まで")
        XCTAssertEqual(b.duration, 11, accuracy: 1e-9)
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty, badOverlaps(in: r.project).joined(separator: ", "))
    }

    /// クロスフェード形の範囲内なら従来どおり伸ばせる。
    func testTrimLeftWithinCrossfadeLimitIsAllowed() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", start: 0, dur: 10), clip("b", start: 12, dur: 4)]
        let r = ClipEditing.trimLeft(in: p, clipId: "b", deltaT: -3, playhead: 0, pps: 100, snapEnabled: false)
        let b = get(r.project, "b")
        XCTAssertEqual(b.start, 9, accuracy: 1e-9)
        XCTAssertEqual(b.duration, 7, accuracy: 1e-9)
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty)
    }

    /// 短い前のクリップをすっぽり含む形にはしない: 前のクリップの頭より前へは伸ばさない。
    func testTrimLeftDoesNotSwallowShortPreviousClip() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", start: 9, dur: 1), clip("b", start: 11, dur: 1)]
        let r = ClipEditing.trimLeft(in: p, clipId: "b", deltaT: -3, playhead: 0, pps: 100, snapEnabled: false)
        let b = get(r.project, "b")
        XCTAssertGreaterThan(b.start, 9, "a の頭以下にはならない")
        XCTAssertLessThanOrEqual(b.start, 9.001)
        XCTAssertTrue(badOverlaps(in: r.project).isEmpty, badOverlaps(in: r.project).joined(separator: ", "))
    }

    /// 縮める方向(頭を後ろへ)は従来どおり自由。
    func testTrimLeftShrinkIsFree() {
        var p = Project.new()
        p.tracks[0].clips = [clip("a", start: 0, dur: 10), clip("b", start: 12, dur: 4)]
        let r = ClipEditing.trimLeft(in: p, clipId: "b", deltaT: 2, playhead: 0, pps: 100, snapEnabled: false)
        let b = get(r.project, "b")
        XCTAssertEqual(b.start, 14, accuracy: 1e-9)
        XCTAssertEqual(b.duration, 2, accuracy: 1e-9)
    }

    // MARK: ロール / スライド / クロスフェード作成の回帰

    /// ロールは境界を cap 超えで動かせる(最終形は隣り合ったままで重ならない)。
    /// 内部のトリムに cap をそのままかけると壊れることの回帰確認。
    func testRollBeyondCrossfadeCapStillWorks() throws {
        var p = Project.new()
        p.fps = 30
        p.tracks[0].clips = [video("a", start: 0, dur: 2, offset: 3), video("b", start: 2, dur: 3, offset: 1)]
        let r = try XCTUnwrap(ClipRollSlip.roll(in: p, leftClipId: "a", deltaT: 2))
        let a = get(r, "a"), b = get(r, "b")
        XCTAssertEqual(a.duration, 4, accuracy: 1e-9)
        XCTAssertEqual(b.start, 4, accuracy: 1e-9)
        XCTAssertEqual(b.duration, 1, accuracy: 1e-9)
        XCTAssertEqual(a.start + a.duration, b.start, accuracy: 1e-9, "境界はつながったまま")
        XCTAssertTrue(badOverlaps(in: r).isEmpty)
    }

    /// スライドも cap 超えで動かせる(最終形は 3 つとも隣り合ったまま)。
    func testSlideBeyondCrossfadeCapStillWorks() throws {
        var p = Project.new()
        p.fps = 30
        p.tracks[0].clips = [clip("i", start: 0, dur: 2), clip("j", start: 2, dur: 2), clip("k", start: 4, dur: 2)]
        let r = try XCTUnwrap(ClipRollSlip.slide(in: p, clipId: "j", deltaT: 1.5))
        XCTAssertEqual(get(r, "i").duration, 3.5, accuracy: 1e-9)
        XCTAssertEqual(get(r, "j").start, 3.5, accuracy: 1e-9)
        XCTAssertEqual(get(r, "k").start, 5.5, accuracy: 1e-9)
        XCTAssertEqual(get(r, "k").duration, 0.5, accuracy: 1e-9)
        XCTAssertTrue(badOverlaps(in: r).isEmpty)
    }

    /// 正規のクロスフェード作成(重なりに合わせる / ずらして重ねる)が従来どおりできる。
    func testCrossfadeCreationStillWorks() {
        var p = Project.new()
        p.tracks[0].clips = [video("a", start: 0, dur: 10), video("b", start: 9, dur: 5)]
        guard case .applied(_, let seconds, _) = TransitionEditing.crossfade(in: p, clipId: "b") else {
            return XCTFail("既存の重なりからクロスフェードが作れるはず")
        }
        XCTAssertEqual(seconds, 1, accuracy: 1e-9)

        var q = Project.new()
        q.tracks[0].clips = [video("a", start: 0, dur: 10), video("b", start: 10, dur: 5)]
        guard case .applied(let shifted, _, _) = TransitionEditing.overlapCrossfade(in: q, clipId: "b", duration: 2) else {
            return XCTFail("隣り合うクリップをずらしてクロスフェードが作れるはず")
        }
        XCTAssertEqual(get(shifted, "b").start, 8, accuracy: 1e-9)
        XCTAssertTrue(badOverlaps(in: shifted).isEmpty)
    }
}
