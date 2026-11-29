import XCTest
@testable import MovieCutCore

/// T2: 拍でカット(分割位置・個数・範囲外・トランジション付与)と、定速の速度変更・逆再生でのビート時刻の写し。
final class BeatCutTests: XCTestCase {
    private func project(markers: [Double], type: ClipType = .video, start: Double = 2, duration: Double = 4) -> Project {
        var c = Clip(); c.id = "a"; c.type = type; c.src = "/tmp/none.mp4"; c.start = start; c.duration = duration
        c.srcDuration = 100
        var p = Project.new()
        p.tracks[0].clips = [c]
        p.markers = markers.map { Marker(time: $0, name: "ビート") }
        return p
    }

    private func clips(_ p: Project) -> [Clip] { p.tracks[0].clips.sorted { $0.start < $1.start } }

    func testCutsAtEveryMarkerInsideTheClip() throws {
        // クリップは 2〜6 秒。3 / 4 / 5 が範囲内、1 と 9 は範囲外
        guard case let .applied(p, ids, cuts, trs) = BeatCut.cut(in: project(markers: [1, 3, 4, 5, 9]), clipId: "a") else { return XCTFail() }
        XCTAssertEqual(cuts, 3); XCTAssertEqual(trs, 0); XCTAssertEqual(ids.count, 4)
        let cs = clips(p)
        XCTAssertEqual(cs.map(\.start), [2, 3, 4, 5])
        XCTAssertEqual(cs.map(\.duration), [1, 1, 1, 1])
        // 素材の頭(offset)も手動の分割と同じに進む
        XCTAssertEqual(cs.map(\.offset), [0, 1, 2, 3])
        XCTAssertTrue(cs.allSatisfy { $0.transitionIn == nil && $0.transitionOut == nil })
    }

    func testMarkersOutsideOrAtTheEdgesDoNotCut() {
        // 範囲外・頭ちょうど・終わりちょうど・終わりのごく近くでは割らない
        for ms in [[1.0, 9.0], [2.0], [6.0], [5.99], [], [3.0 + 1e-9, 3.001]] as [[Double]] {
            let r = BeatCut.cut(in: project(markers: ms), clipId: "a")
            if ms == [3.0 + 1e-9, 3.001] { // 3 秒の近い 2 つは 1 か所にまとまる
                guard case let .applied(_, _, cuts, _) = r else { return XCTFail() }
                XCTAssertEqual(cuts, 1)
            } else {
                XCTAssertEqual(r, .noBeats, "\(ms)")
            }
        }
    }

    func testAudioClipsAreCutAndPlainTypesOnly() {
        guard case let .applied(p, _, cuts, trs) = BeatCut.cut(in: project(markers: [3], type: .audio), clipId: "a", transition: .flash) else { return XCTFail() }
        XCTAssertEqual(cuts, 1); XCTAssertEqual(trs, 0, "音声にはトランジションを付けない")
        XCTAssertTrue(p.tracks[0].clips.allSatisfy { $0.transitionIn == nil && $0.transitionOut == nil })
        XCTAssertEqual(BeatCut.cut(in: project(markers: [3], type: .text), clipId: "a"), .unsupported)
        XCTAssertEqual(BeatCut.cut(in: project(markers: [3]), clipId: "zz"), .unsupported)
    }

    func testTransitionIsSetOnEveryCutPoint() throws {
        for t in BeatCut.CutTransition.allCases {
            guard case let .applied(p, _, cuts, trs) = BeatCut.cut(in: project(markers: [3, 4, 5]), clipId: "a", transition: t) else { return XCTFail() }
            XCTAssertEqual(cuts, 3); XCTAssertEqual(trs, 3)
            let cs = clips(p)
            for i in 0..<3 {
                XCTAssertEqual(cs[i].transitionOut?.kind, t.kind.rawValue)
                XCTAssertEqual(cs[i + 1].transitionIn?.kind, t.kind.rawValue)
                // 長さは既定の 0.5 秒(各断片は 1 秒なので半分の 0.5 秒まで)で、両側同じ
                XCTAssertEqual(cs[i].transitionOut?.duration ?? 0, 0.5, accuracy: 1e-9)
                XCTAssertEqual(cs[i + 1].transitionIn?.duration ?? 0, 0.5, accuracy: 1e-9)
            }
            // 元のクリップの頭と終わりには付けない
            XCTAssertNil(cs[0].transitionIn); XCTAssertNil(cs[3].transitionOut)
        }
        XCTAssertEqual(BeatCut.CutTransition.crossDissolve.kind, .fade)
    }

    func testTransitionDurationIsClampedToTheShorterFragment() throws {
        // 断片が 0.2 秒と 3.8 秒 → 両側とも短いほうの半分(0.1 秒)に揃う
        guard case let .applied(p, _, _, _) = BeatCut.cut(in: project(markers: [2.2]), clipId: "a", transition: .whiteOut) else { return XCTFail() }
        let cs = clips(p)
        XCTAssertEqual(cs[0].transitionOut?.duration ?? 0, 0.1, accuracy: 1e-9)
        XCTAssertEqual(cs[1].transitionIn?.duration ?? 0, 0.1, accuracy: 1e-9)
    }

    func testOnlyTheSelectedClipIsCut() throws {
        var p = project(markers: [3])
        var other = Clip(); other.id = "b"; other.type = .video; other.src = "/tmp/o.mp4"; other.start = 2; other.duration = 4
        p.tracks[0].clips.append(other)
        guard case let .applied(r, _, _, _) = BeatCut.cut(in: p, clipId: "a") else { return XCTFail() }
        XCTAssertEqual(r.tracks[0].clips.filter { $0.id == "b" }.count, 1)
        XCTAssertEqual(r.tracks[0].clips.count, 3)
    }

    // MARK: 検出対象の拡張: 素材の拍 → クリップの時刻

    private func audioClip(speed: Double?, reverse: Bool, duration: Double = 4, ramp: Bool = false) -> Clip {
        var c = Clip(); c.type = .audio; c.src = "/tmp/a.wav"; c.start = 10; c.duration = duration; c.offset = 0; c.srcDuration = 100
        c.speed = speed; c.reverse = reverse ? true : nil
        if ramp { c.speedRamp = [SpeedKey(t: 0, v: 1), SpeedKey(t: duration, v: 2)] }
        return c
    }

    func testSupportsConstantSpeedAndReverseButNotRamp() {
        XCTAssertTrue(BeatDetector.supports(audioClip(speed: nil, reverse: false)))
        XCTAssertTrue(BeatDetector.supports(audioClip(speed: 2, reverse: false)))
        XCTAssertTrue(BeatDetector.supports(audioClip(speed: 0.5, reverse: false)))
        XCTAssertTrue(BeatDetector.supports(audioClip(speed: nil, reverse: true)))
        XCTAssertTrue(BeatDetector.supports(audioClip(speed: 2, reverse: true)))
        XCTAssertFalse(BeatDetector.supports(audioClip(speed: nil, reverse: false, ramp: true)), "速度ランプは対象外")
        var noSrc = audioClip(speed: nil, reverse: false); noSrc.src = nil
        XCTAssertFalse(BeatDetector.supports(noSrc))
    }

    func testSourceBeatsMapToTimelineBySpeed() {
        // 素材の拍は 0.5 秒刻み(120 BPM)。クリップは 10 秒から
        let src = (0..<20).map { Double($0) * 0.5 }
        let g = BeatGrid(bpm: 120, beats: src, confidence: 1)
        // 等速・順方向: 従来と同じ(クリップの長さ 4 秒の中の 0〜3.5 秒)
        XCTAssertEqual(BeatDetector.projectTimes(g, clip: audioClip(speed: nil, reverse: false)), (0..<8).map { 10 + Double($0) * 0.5 })
        // 2 倍速: クリップの長さ 4 秒 = 素材 8 秒。拍は半分の間隔 0.25 秒
        let fast = BeatDetector.projectTimes(g, clip: audioClip(speed: 2, reverse: false))
        XCTAssertEqual(fast, (0..<16).map { 10 + Double($0) * 0.25 })
        // 0.5 倍速: 素材 2 秒ぶん。拍は倍の間隔 1 秒
        let slow = BeatDetector.projectTimes(g, clip: audioClip(speed: 0.5, reverse: false))
        XCTAssertEqual(slow, [10, 11, 12, 13])
    }

    func testReverseMapsFromTheEndOfTheSourceSpan() {
        // 逆再生・等速: 素材の範囲は 4 秒。素材の 0 秒はクリップの終わり(除外)、素材の 0.5 秒はクリップの 3.5 秒、素材の 4 秒はクリップの頭
        let src = (0..<20).map { Double($0) * 0.5 }
        let g = BeatGrid(bpm: 120, beats: src, confidence: 1)
        let rev = BeatDetector.projectTimes(g, clip: audioClip(speed: nil, reverse: true))
        XCTAssertEqual(rev, [10, 10.5, 11, 11.5, 12, 12.5, 13, 13.5], "素材の 0〜3.5 秒の拍が、向きを逆にして並ぶ(0 秒の拍は終わりの外)")
        XCTAssertEqual(BeatDetector.clipTime(sourceBeat: 0.5, clip: audioClip(speed: nil, reverse: true)), 3.5, accuracy: 1e-9)
        // 逆再生 + 2 倍速: 素材の範囲 8 秒。クリップ時刻 = (8 − s) / 2
        let c = audioClip(speed: 2, reverse: true)
        XCTAssertEqual(BeatDetector.clipTime(sourceBeat: 1, clip: c), 3.5, accuracy: 1e-9)
        XCTAssertEqual(BeatDetector.clipTime(sourceBeat: 7.5, clip: c), 0.25, accuracy: 1e-9)
        let times = BeatDetector.projectTimes(g, clip: c)
        XCTAssertEqual(times.first ?? -1, 10, accuracy: 1e-9, "素材の 8 秒(範囲の終わり)はクリップの頭")
        XCTAssertTrue(times.contains { abs($0 - 10.25) < 1e-9 })
        XCTAssertEqual(times, times.sorted(), "昇順")
        XCTAssertTrue(times.allSatisfy { $0 >= 10 && $0 < 14 })
    }

    // MARK: 追加の回帰

    func testReverseMappingIgnoresSourceOffset() {
        // 拍は「素材の使う範囲の頭からの秒」なので、offset(素材の使用開始)がずれていても時刻は変わらない
        let g = BeatGrid(bpm: 120, beats: (0..<20).map { Double($0) * 0.5 }, confidence: 1)
        var shifted = audioClip(speed: 2, reverse: true); shifted.offset = 5
        let base = audioClip(speed: 2, reverse: true)
        XCTAssertEqual(BeatDetector.projectTimes(g, clip: shifted), BeatDetector.projectTimes(g, clip: base))
        XCTAssertEqual(BeatDetector.clipTime(sourceBeat: 1, clip: shifted), 3.5, accuracy: 1e-9)
        var plain = audioClip(speed: nil, reverse: true); plain.offset = 7
        XCTAssertEqual(BeatDetector.clipTime(sourceBeat: 0.5, clip: plain), 3.5, accuracy: 1e-9)
        XCTAssertEqual(BeatDetector.projectTimes(g, clip: plain).first ?? -1, 10, accuracy: 1e-9)
    }

    func testOriginalEdgeTransitionsSurviveOnFirstAndLastFragment() throws {
        var p = project(markers: [3, 4, 5])
        p.tracks[0].clips[0].transitionIn = Transition(kind: TransitionKind.fade.rawValue, duration: 0.3)
        p.tracks[0].clips[0].transitionOut = Transition(kind: TransitionKind.zoom.rawValue, duration: 0.4)
        guard case let .applied(r, _, cuts, trs) = BeatCut.cut(in: p, clipId: "a", transition: .flash) else { return XCTFail() }
        XCTAssertEqual(cuts, 3); XCTAssertEqual(trs, 3)
        let cs = clips(r)
        XCTAssertEqual(cs[0].transitionIn?.kind, TransitionKind.fade.rawValue)
        XCTAssertEqual(cs[0].transitionIn?.duration ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(cs[3].transitionOut?.kind, TransitionKind.zoom.rawValue)
        XCTAssertEqual(cs[3].transitionOut?.duration ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertEqual(cs[0].transitionOut?.kind, TransitionKind.flash.rawValue)
        XCTAssertEqual(cs[3].transitionIn?.kind, TransitionKind.flash.rawValue)
    }

    func testCloseBeatsKeepFragmentAndTransitionCountsConsistent() throws {
        // 0.05 秒未満の間隔の拍(3.00 / 3.03 / 3.06)を含んでも、断片数 − 1 = カット数 = トランジション数
        let p = project(markers: [3.0, 3.03, 3.06, 4.0])
        guard case let .applied(r, ids, cuts, trs) = BeatCut.cut(in: p, clipId: "a", transition: .blackOut) else { return XCTFail() }
        XCTAssertEqual(ids.count - 1, cuts); XCTAssertEqual(cuts, trs)
        let cs = clips(r)
        XCTAssertEqual(cs.count, ids.count)
        XCTAssertEqual(cs.dropLast().filter { $0.transitionOut != nil }.count, trs)
        XCTAssertEqual(cs.dropFirst().filter { $0.transitionIn != nil }.count, trs)
        XCTAssertTrue(cs.allSatisfy { $0.duration >= ClipEditing.minDuration - 1e-9 })
        // 0.03 秒の拍は 0.05 秒未満の断片になるので割られない(4 断片・3 カット)
        XCTAssertEqual(cs.map(\.start).map { ($0 * 100).rounded() / 100 }, [2, 3, 3.06, 4])
    }

    func testLinkedAudioFadesFollowTheTransitionOnVideoClip() throws {
        // 音声フェードと連動(isAudioLinked)している映像クリップを割った実際の動きを固定する
        var p = project(markers: [3, 4, 5])
        TransitionEditing.edit(&p.tracks[0].clips[0]) {
            _ = TransitionEditing.setKind(&$0, edge: .in, kind: .fade)
            _ = TransitionEditing.setDuration(&$0, edge: .in, 0.3)
            _ = TransitionEditing.setKind(&$0, edge: .out, kind: .fade)
            _ = TransitionEditing.setDuration(&$0, edge: .out, 0.4)
        }
        TransitionEditing.setAudioLinked(&p.tracks[0].clips[0], true)
        XCTAssertTrue(TransitionEditing.isAudioLinked(p.tracks[0].clips[0]))
        guard case let .applied(r, _, _, _) = BeatCut.cut(in: p, clipId: "a", transition: .crossDissolve) else { return XCTFail() }
        let cs = clips(r)
        // 現在の動きの固定: 音声フェードが付くのは最初と最後の断片だけ。
        // 先頭の断片は連動のまま「頭 0.3 / 終わり 0.5(切れ目のトランジションに合わせる)」、
        // 最後の断片は「頭 0.5(切れ目に合わせる) / 終わり 0.4」。間の断片には音声フェードは付かない(切れ目の音声は直接つながる)。
        XCTAssertEqual(cs[0].fadeIn ?? -1, 0.3, accuracy: 1e-9)
        XCTAssertEqual(cs[0].fadeOut ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(cs[3].fadeIn ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(cs[3].fadeOut ?? -1, 0.4, accuracy: 1e-9)
        for i in 1...2 { XCTAssertNil(cs[i].fadeIn); XCTAssertNil(cs[i].fadeOut) }
        // 映像のトランジションは全カット点に付いている
        XCTAssertTrue(cs.dropLast().allSatisfy { $0.transitionOut != nil })
        XCTAssertTrue(cs.dropFirst().allSatisfy { $0.transitionIn != nil })
    }

    func testRemixStillRequiresOneToOne() {
        XCTAssertFalse(Remix.supports(audioClip(speed: 2, reverse: false)))
        XCTAssertFalse(Remix.supports(audioClip(speed: nil, reverse: true)))
        XCTAssertTrue(Remix.supports(audioClip(speed: nil, reverse: false)))
    }
}
