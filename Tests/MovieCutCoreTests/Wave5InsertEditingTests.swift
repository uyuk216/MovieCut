import XCTest
@testable import MovieCutCore

/// 第5波: 挿入編集・上書き編集・マッチフレーム・同期ロック。
final class Wave5InsertEditingTests: XCTestCase {

    private func mediaClip(start: Double, duration: Double, offset: Double = 0, src: String = "/media/a.mp4") -> Clip {
        var c = Clip()
        c.type = .video
        c.src = src
        c.start = start
        c.duration = duration
        c.offset = offset
        return c
    }

    private func project(tracks: [[Clip]]) -> Project {
        var p = Project()
        p.tracks = tracks.map { clips in
            var t = Track()
            t.clips = clips
            return t
        }
        return p
    }

    // MARK: 挿入編集

    func testInsertShiftsLaterClipsOnTargetTrack() throws {
        let p = project(tracks: [[mediaClip(start: 0, duration: 2), mediaClip(start: 5, duration: 2)]])
        let out = try XCTUnwrap(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: 3, src: "/media/new.mp4"), trackIndex: 0, at: 4))
        let clips = out.tracks[0].clips
        XCTAssertEqual(clips.count, 3)
        XCTAssertEqual(clips[0].start, 0)
        XCTAssertEqual(clips[1].start, 4)
        XCTAssertEqual(clips[1].src, "/media/new.mp4")
        XCTAssertEqual(clips[2].start, 8, "後ろのクリップは挿入分だけずれる")
    }

    func testInsertSplitsStraddlingClip() throws {
        let p = project(tracks: [[mediaClip(start: 0, duration: 10, offset: 100)]])
        let out = try XCTUnwrap(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: 2, src: "/media/new.mp4"), trackIndex: 0, at: 4))
        let clips = out.tracks[0].clips
        XCTAssertEqual(clips.count, 3)
        XCTAssertEqual(clips[0].duration, 4)
        XCTAssertEqual(clips[1].start, 4)
        XCTAssertEqual(clips[2].start, 6)
        XCTAssertEqual(clips[2].duration, 6)
        XCTAssertEqual(clips[2].offset, 104, "分割した右側は素材の続きから始まる")
    }

    func testInsertShiftsSyncLockedTracksOnly() throws {
        var p = project(tracks: [
            [mediaClip(start: 0, duration: 2)],
            [mediaClip(start: 3, duration: 2)],
            [mediaClip(start: 3, duration: 2)],
        ])
        p.tracks[2].syncLock = false
        let out = try XCTUnwrap(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: 5), trackIndex: 0, at: 1))
        XCTAssertEqual(out.tracks[1].clips[0].start, 8, "同期ロック有効なレイヤーは一緒にずれる")
        XCTAssertEqual(out.tracks[2].clips[0].start, 3, "同期ロックを外したレイヤーはずれない")
    }

    func testInsertIntoLockedTrackReturnsNil() {
        var p = project(tracks: [[mediaClip(start: 0, duration: 2)]])
        p.tracks[0].locked = true
        XCTAssertNil(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: 1), trackIndex: 0, at: 0))
    }

    // MARK: 上書き編集

    func testOverwriteReplacesRange() throws {
        let p = project(tracks: [[mediaClip(start: 0, duration: 10, offset: 0)]])
        let out = try XCTUnwrap(InsertEditing.overwrite(in: p, clip: mediaClip(start: 0, duration: 4, src: "/media/new.mp4"), trackIndex: 0, at: 3))
        let clips = out.tracks[0].clips
        XCTAssertEqual(clips.count, 3)
        XCTAssertEqual(clips[0].duration, 3)
        XCTAssertEqual(clips[1].start, 3)
        XCTAssertEqual(clips[1].duration, 4)
        XCTAssertEqual(clips[1].src, "/media/new.mp4")
        XCTAssertEqual(clips[2].start, 7)
        XCTAssertEqual(clips[2].duration, 3)
        XCTAssertEqual(clips[2].offset, 7, "後ろの残りは素材の続き")
    }

    func testOverwriteDeletesFullyCoveredClips() throws {
        let p = project(tracks: [[
            mediaClip(start: 0, duration: 2), mediaClip(start: 2, duration: 2), mediaClip(start: 4, duration: 2),
        ]])
        let out = try XCTUnwrap(InsertEditing.overwrite(in: p, clip: mediaClip(start: 0, duration: 6, src: "/media/new.mp4"), trackIndex: 0, at: 0))
        XCTAssertEqual(out.tracks[0].clips.count, 1)
        XCTAssertEqual(out.tracks[0].clips[0].src, "/media/new.mp4")
    }

    // MARK: マッチフレーム

    func testMatchFrameBasicAndSpeed() throws {
        var fast = mediaClip(start: 10, duration: 4, offset: 100)
        fast.speed = 2
        let p = project(tracks: [[fast]])
        let m = try XCTUnwrap(InsertEditing.matchFrame(in: p, trackIndex: 0, at: 11))
        XCTAssertEqual(m.sourceTime, 102, accuracy: 0.0001, "素材内時刻 = offset + 経過×速度")
    }

    func testMatchFrameReverse() throws {
        var rev = mediaClip(start: 0, duration: 4, offset: 50)
        rev.reverse = true
        let p = project(tracks: [[rev]])
        let m = try XCTUnwrap(InsertEditing.matchFrame(in: p, trackIndex: 0, at: 1))
        XCTAssertEqual(m.sourceTime, 53, accuracy: 0.0001, "逆再生は素材の後ろ側から")
    }

    func testMatchFrameTextClipReturnsNil() {
        var text = Clip()
        text.type = .text
        text.start = 0
        text.duration = 5
        let p = project(tracks: [[text]])
        XCTAssertNil(InsertEditing.matchFrame(in: p, trackIndex: 0, at: 2))
    }

    // MARK: 同期ロックの保存形式

    func testSyncLockRoundTrip() throws {
        var p = project(tracks: [[mediaClip(start: 0, duration: 1)], [mediaClip(start: 0, duration: 1)]])
        p.tracks[1].syncLock = false
        let data = try JSONEncoder().encode(p)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"syncLock\":false"), "外したときだけ書く")
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertTrue(back.tracks[0].isSyncLocked, "未設定は有効")
        XCTAssertFalse(back.tracks[1].isSyncLocked)
        XCTAssertEqual(back, p)
    }

    // MARK: 精査で足した確認

    /// 再生ヘッドがクリップの端から誤差ぶんだけずれていても、長さほぼ 0 の断片を作らない。
    func testInsertNearEdgeDoesNotLeaveSliver() throws {
        let p = project(tracks: [[mediaClip(start: 0, duration: 2), mediaClip(start: 2, duration: 2)]])
        let out = try XCTUnwrap(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: 1, src: "/media/new.mp4"), trackIndex: 0, at: 2 - 1e-9))
        let clips = out.tracks[0].clips
        XCTAssertEqual(clips.count, 3, "端の誤差では分割しない")
        XCTAssertTrue(clips.allSatisfy { $0.duration > 0.5 })
        XCTAssertEqual(clips[2].start, 3, accuracy: 1e-6, "端ぴったりで始まるクリップは丸ごとずれる")
        let out2 = try XCTUnwrap(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: 1), trackIndex: 0, at: 2 + 1e-9))
        XCTAssertEqual(out2.tracks[0].clips.count, 3)
        XCTAssertTrue(out2.tracks[0].clips.allSatisfy { $0.duration > 0.5 })
    }

    func testOverwriteNearEdgeDoesNotLeaveSliver() throws {
        let p = project(tracks: [[mediaClip(start: 0, duration: 2), mediaClip(start: 2, duration: 2), mediaClip(start: 4, duration: 2)]])
        let out = try XCTUnwrap(InsertEditing.overwrite(in: p, clip: mediaClip(start: 0, duration: 2, src: "/media/new.mp4"), trackIndex: 0, at: 2 + 1e-9))
        let clips = out.tracks[0].clips
        XCTAssertEqual(clips.count, 3)
        XCTAssertTrue(clips.allSatisfy { $0.duration > 0.5 })
        XCTAssertEqual(clips[1].src, "/media/new.mp4")
    }

    func testInsertRejectsNonFinite() {
        let p = project(tracks: [[mediaClip(start: 0, duration: 2)]])
        XCTAssertNil(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: .infinity), trackIndex: 0, at: 1))
        XCTAssertNil(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: 1), trackIndex: 0, at: .nan))
        XCTAssertNil(InsertEditing.overwrite(in: p, clip: mediaClip(start: 0, duration: .nan), trackIndex: 0, at: 1))
    }

    /// 対象レイヤー自身の同期ロックが外れていても、対象レイヤーはずれる(同期ロックは「連動するか」だけを決める)。
    /// ロックされた同期ロックのレイヤーは動かさない。
    func testInsertTargetIgnoresOwnSyncLockAndSkipsLockedTracks() throws {
        var p = project(tracks: [[mediaClip(start: 5, duration: 1)], [mediaClip(start: 5, duration: 1)], [mediaClip(start: 5, duration: 1)]])
        p.tracks[0].syncLock = false
        p.tracks[2].locked = true
        let out = try XCTUnwrap(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: 2), trackIndex: 0, at: 1))
        XCTAssertEqual(out.tracks[0].clips.last?.start, 7)
        XCTAssertEqual(out.tracks[1].clips.first?.start, 7)
        XCTAssertEqual(out.tracks[2].clips.first?.start, 5)
    }

    /// 分割の作法(ClipEditing.split)のまま: 頭のトランジションは左、終わりのトランジションは右に残り、キーフレームは振り分け。
    func testInsertSplitKeepsTransitionsAtOuterEdges() throws {
        var c = mediaClip(start: 0, duration: 10)
        c.transitionIn = Transition(kind: "fade", duration: 0.5)
        c.transitionOut = Transition(kind: "fade", duration: 0.5)
        c.keyframes = ["opacity": [Keyframe(t: 0, v: 0), Keyframe(t: 10, v: 1)]]
        let p = project(tracks: [[c]])
        let out = try XCTUnwrap(InsertEditing.insert(in: p, clip: mediaClip(start: 0, duration: 2), trackIndex: 0, at: 4))
        let clips = out.tracks[0].clips
        XCTAssertNotNil(clips[0].transitionIn); XCTAssertNil(clips[0].transitionOut)
        XCTAssertNil(clips[2].transitionIn); XCTAssertNotNil(clips[2].transitionOut)
        XCTAssertEqual(clips[2].keyframes["opacity"]?.first?.v ?? -1, 0.4, accuracy: 1e-6, "右の頭は切れ目の値から")
    }

    func testMatchFrameVoiceStretch() throws {
        var v = mediaClip(start: 0, duration: 4, offset: 1)
        v.type = .voice
        v.speed = 2
        let p = project(tracks: [[v]])
        let m = try XCTUnwrap(InsertEditing.matchFrame(in: p, trackIndex: 0, at: 1))
        XCTAssertEqual(m.sourceTime, 3, accuracy: 1e-9)
    }

    /// 型が違う syncLock は捨てずに書き戻す(他の A6 項目と同じ作法)。未知キーとしても他の版と衝突しない。
    func testSyncLockWrongTypeIsPreserved() throws {
        let json = #"{"tracks":[{"id":"t1","name":"A","syncLock":"no","clips":[]}]}"#
        let p = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        XCTAssertNil(p.tracks[0].syncLock)
        XCTAssertTrue(p.tracks[0].isSyncLocked)
        let out = String(decoding: try JSONEncoder().encode(p), as: UTF8.self)
        XCTAssertTrue(out.contains(#""syncLock":"no""#))
    }

    // MARK: UI 配線のための純粋関数

    func testSourceTimeUsesTheGivenClipEvenWhenOverlapped() throws {
        let a = mediaClip(start: 0, duration: 10, offset: 0)
        let b = mediaClip(start: 2, duration: 4, offset: 30)
        let p = project(tracks: [[a, b]])
        XCTAssertEqual(InsertEditing.matchFrame(in: p, trackIndex: 0, at: 3)?.sourceTime, 3, "レイヤーの先頭から探すと a")
        XCTAssertEqual(InsertEditing.sourceTime(of: b, at: 3), 31, "選んだ b を指定すれば b の素材内時刻")
        XCTAssertNil(InsertEditing.sourceTime(of: b, at: 6), "終わりは含まない")
        XCTAssertNil(InsertEditing.sourceTime(of: b, at: .nan))
    }

    func testMakeSourceClip() throws {
        let v = try XCTUnwrap(InsertEditing.makeSourceClip(path: "/m/a.mov", kind: .video, sourceDuration: 20, sourceIn: 12, duration: nil))
        XCTAssertEqual(v.offset, 12); XCTAssertEqual(v.duration, 8); XCTAssertEqual(v.srcDuration, 20)
        let short = try XCTUnwrap(InsertEditing.makeSourceClip(path: "/m/a.mov", kind: .video, sourceDuration: 20, sourceIn: 12, duration: 100))
        XCTAssertEqual(short.duration, 8, "素材の終わりで止める")
        XCTAssertNil(InsertEditing.makeSourceClip(path: "/m/a.mov", kind: .video, sourceDuration: 20, sourceIn: 20, duration: nil))
        let neg = try XCTUnwrap(InsertEditing.makeSourceClip(path: "/m/a.m4a", kind: .audio, sourceDuration: 5, sourceIn: -3, duration: 2))
        XCTAssertEqual(neg.offset, 0); XCTAssertEqual(neg.duration, 2)
        let img = try XCTUnwrap(InsertEditing.makeSourceClip(path: "/m/a.png", kind: .image, sourceDuration: 5, sourceIn: 3, duration: nil))
        XCTAssertEqual(img.offset, 0); XCTAssertEqual(img.duration, 5); XCTAssertNil(img.srcDuration)
    }
}
