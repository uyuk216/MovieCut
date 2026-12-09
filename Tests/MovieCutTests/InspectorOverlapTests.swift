import XCTest
import MovieCutCore
@testable import MovieCut

/// 2026-12-09 レイヤー重なり修正の残り穴(インスペクタ数値入力)の回帰テスト。
/// ClipField.apply が start / duration を直接書いていたため、開始・長さの数値入力で
/// クロスフェード形でない重なりが無チェックで作れた。
/// 仕様は移動・トリムと同じ: 開始は move と同じ射影で置ける一番近い位置に丸め、
/// 長さは trimRight と同じ限界で丸める。範囲内・縮小は従来どおり。
@MainActor
final class InspectorOverlapTests: XCTestCase {
    private func clip(_ id: String, start: Double, dur: Double) -> Clip {
        var c = Clip(); c.id = id; c.type = .image; c.start = start; c.duration = dur
        return c
    }
    private func model(_ clips: [Clip]) -> ProjectModel {
        let m = ProjectModel(project: .new())
        m.project.tracks[0].clips = clips
        return m
    }

    /// 開始を数値入力で隣の中へ入れようとしたら、move と同じ射影でクロスフェード形の限界に丸まる。
    func testInspectorStartIsProjectedToCrossfadeLimit() {
        let m = model([clip("a", start: 0, dur: 10), clip("b", start: 12, dur: 5)])
        m.selectedClipId = "b"
        m.setClipField(.start, 5)
        XCTAssertEqual(m.clip("b")?.start ?? -1, 7.5, accuracy: 1e-9, "重なりは b の長さの半分(2.5 秒)まで")
    }

    /// 開始がクロスフェード形の範囲内ならそのまま入る。
    func testInspectorStartWithinCrossfadeLimitIsKept() {
        let m = model([clip("a", start: 0, dur: 10), clip("b", start: 12, dur: 5)])
        m.selectedClipId = "b"
        m.setClipField(.start, 8.5)
        XCTAssertEqual(m.clip("b")?.start ?? -1, 8.5, accuracy: 1e-9)
    }

    /// ライブ入力(スライダー等)の経路でも同じ丸めが効く。
    func testInspectorLiveStartIsProjectedToo() {
        let m = model([clip("a", start: 0, dur: 10), clip("b", start: 12, dur: 5)])
        m.selectedClipId = "b"
        m.liveClipField(.start, 5)
        XCTAssertEqual(m.clip("b")?.start ?? -1, 7.5, accuracy: 1e-9)
    }

    /// 長さを数値入力で伸ばしても、trimRight と同じ限界で止まる。
    func testInspectorDurationIsClampedLikeTrimRight() {
        let m = model([clip("a", start: 0, dur: 5), clip("b", start: 6, dur: 4)])
        m.selectedClipId = "a"
        m.setClipField(.duration, 9)
        XCTAssertEqual(m.clip("a")?.duration ?? -1, 8, accuracy: 1e-9, "終わりは b の頭 + b の cap(2 秒)で止まる")
    }

    /// 長さがクロスフェード形の範囲内ならそのまま、縮めるのも従来どおり。
    func testInspectorDurationWithinLimitAndShrinkAreKept() {
        let m = model([clip("a", start: 0, dur: 5), clip("b", start: 6, dur: 4)])
        m.selectedClipId = "a"
        m.setClipField(.duration, 7.5)
        XCTAssertEqual(m.clip("a")?.duration ?? -1, 7.5, accuracy: 1e-9)
        m.setClipField(.duration, 3)
        XCTAssertEqual(m.clip("a")?.duration ?? -1, 3, accuracy: 1e-9)
    }
}
