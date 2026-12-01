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
}
