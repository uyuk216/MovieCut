import XCTest
@testable import MovieCutCore

/// 第7波: 置換編集・3点編集・ソースモニターの仮コードのテスト。
final class Wave7SourceEditingTests: XCTestCase {

    private func projectWithClip(start: Double = 10, duration: Double = 4, offset: Double = 100) -> Project {
        var p = Project()
        var track = Track()
        var c = ClipEditing.makeMediaClip(path: "old.mp4", kind: .video, duration: duration, start: start)
        c.srcDuration = 1000
        c.offset = offset
        track.clips = [c]
        p.tracks = [track]
        return p
    }

    private func sourceClip(offset: Double = 0, speed: Double? = nil, reverse: Bool? = nil, srcDuration: Double = 500) -> Clip {
        var c = ClipEditing.makeMediaClip(path: "new.mp4", kind: .video, duration: 10, start: 0)
        c.srcDuration = srcDuration
        c.offset = offset
        c.speed = speed
        c.reverse = reverse
        return c
    }

    // MARK: 置換編集

    func testReplaceKeepsSpanAndAlignsPlayhead() {
        // 元クリップ [10,14)、再生ヘッド t=11(クリップ内 1 秒)。
        // 素材の再生ヘッド 50 を t に合わせる → offset = 50 - 1 = 49、範囲は [10,14) のまま
        let p = projectWithClip()
        let out = SourceEditing.replace(in: p, source: sourceClip(), sourcePlayhead: 50, trackIndex: 0, at: 11)
        XCTAssertNotNil(out)
        let clips = out!.tracks[0].clips
        XCTAssertEqual(clips.count, 1)
        XCTAssertEqual(clips[0].src, "new.mp4")
        XCTAssertEqual(clips[0].start, 10, accuracy: 1e-9)
        XCTAssertEqual(clips[0].duration, 4, accuracy: 1e-9)
        XCTAssertEqual(clips[0].offset, 49, accuracy: 1e-9)
        // 再生ヘッドのコマの素材内時刻が 50 に一致する
        XCTAssertEqual(InsertEditing.sourceTime(of: clips[0], at: 11) ?? -1, 50, accuracy: 1e-9)
    }

    func testReplaceWithSpeedAndReverse() {
        let p = projectWithClip()
        // 速度2: offset = 50 - 1*2 = 48。末尾は 48 + 4*2 = 56 <= 500 で足りる
        let fast = SourceEditing.replace(in: p, source: sourceClip(speed: 2), sourcePlayhead: 50, trackIndex: 0, at: 11)
        XCTAssertEqual(fast?.tracks[0].clips[0].offset, 48)
        XCTAssertEqual(InsertEditing.sourceTime(of: fast!.tracks[0].clips[0], at: 11) ?? -1, 50)
        // 逆再生: offset = 50 - (4-1)*1 = 47
        let rev = SourceEditing.replace(in: p, source: sourceClip(reverse: true), sourcePlayhead: 50, trackIndex: 0, at: 11)
        XCTAssertEqual(rev?.tracks[0].clips[0].offset, 47)
        XCTAssertEqual(InsertEditing.sourceTime(of: rev!.tracks[0].clips[0], at: 11) ?? -1, 50)
    }

    func testReplaceFailsWhenSourceTooShortOrOutside() {
        let p = projectWithClip()
        // 再生ヘッドを合わせると頭が負になる(素材の再生ヘッド 0.5、クリップ内 1 秒)
        XCTAssertNil(SourceEditing.replace(in: p, source: sourceClip(), sourcePlayhead: 0.5, trackIndex: 0, at: 11))
        // 末尾が素材を超える(再生ヘッド 499、残り区間 4 秒)
        XCTAssertNil(SourceEditing.replace(in: p, source: sourceClip(), sourcePlayhead: 499, trackIndex: 0, at: 11))
        // クリップが無い時刻
        XCTAssertNil(SourceEditing.replace(in: p, source: sourceClip(), sourcePlayhead: 50, trackIndex: 0, at: 99))
    }

    // MARK: 3点編集

    func testThreePointSourceInOut() {
        var p = Project()
        p.tracks = [Track()]
        // 素材 [20,28) を速度1で置く → タイムライン長 8、開始 5
        let out = SourceEditing.threePoint(in: p, source: sourceClip(), sourceIn: 20, sourceOut: 28, trackIndex: 0, timelineIn: 5)
        XCTAssertNotNil(out)
        let c = out!.tracks[0].clips[0]
        XCTAssertEqual(c.start, 5, accuracy: 1e-9)
        XCTAssertEqual(c.duration, 8, accuracy: 1e-9)
        XCTAssertEqual(c.offset, 20, accuracy: 1e-9)
        // 速度2ではタイムライン長は半分
        let fast = SourceEditing.threePoint(in: p, source: sourceClip(speed: 2), sourceIn: 20, sourceOut: 28, trackIndex: 0, timelineIn: 5)
        XCTAssertEqual(fast?.tracks[0].clips[0].duration, 4)
    }

    func testThreePointTimelineInOut() {
        var p = Project()
        p.tracks = [Track()]
        // タイムライン [5,9) の 4 秒、素材イン 20 → 素材アウトは 24
        let out = SourceEditing.threePoint(in: p, source: sourceClip(), sourceIn: 20, trackIndex: 0, timelineIn: 5, timelineOut: 9)
        XCTAssertNotNil(out)
        let c = out!.tracks[0].clips[0]
        XCTAssertEqual(c.duration, 4, accuracy: 1e-9)
        XCTAssertEqual(c.offset, 20, accuracy: 1e-9)
        // 素材の長さを超える指定は nil(20 + 4 > srcDuration 23)
        XCTAssertNil(SourceEditing.threePoint(in: p, source: sourceClip(srcDuration: 23), sourceIn: 20, trackIndex: 0, timelineIn: 5, timelineOut: 9))
    }

    // MARK: ソースモニター

    func testSourceMonitorClip() {
        var m = SourceMonitor(src: "a.mp4", kind: .video, srcDuration: 100)
        m.inPoint = 10
        m.outPoint = 30
        m.speed = 2
        let c = m.sourceClip()
        XCTAssertNotNil(c)
        XCTAssertEqual(c?.duration ?? -1, 10, accuracy: 1e-9)   // (30-10)/2
        XCTAssertEqual(c?.offset ?? -1, 10, accuracy: 1e-9)
        XCTAssertEqual(c?.speed, 2)
        // アウト未指定は終わりまで。インが終わり以降なら nil
        var m2 = SourceMonitor(src: "a.mp4", kind: .video, srcDuration: 100)
        m2.inPoint = 90
        XCTAssertEqual(m2.sourceClip()?.duration ?? -1, 10, accuracy: 1e-9)
        m2.inPoint = 100
        XCTAssertNil(m2.sourceClip())
    }
}
