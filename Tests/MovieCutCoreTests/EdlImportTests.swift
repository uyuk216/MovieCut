import XCTest
@testable import MovieCutCore

/// EDL(CMX 3600)読み込みの検証。書き出し(EdlExporter)との往復で、配置
/// (start / duration / offset / speed)がフレーム精度で一致することを確かめる。
final class EdlImportTests: XCTestCase {

    private func clip(_ type: ClipType, src: String?, start: Double, duration: Double, offset: Double = 0) -> Clip {
        var c = Clip()
        c.type = type
        c.src = src
        c.start = start
        c.duration = duration
        c.offset = offset
        return c
    }

    private func track(_ name: String, _ clips: [Clip]) -> Track {
        var t = Track(name: name)
        t.clips = clips
        return t
    }

    // MARK: タイムコードの逆変換

    func testTimecodeInverseNonDrop() {
        for nominal in [24, 25, 30, 60] {
            for f in [0, 1, nominal - 1, nominal, nominal * 61 + 7, nominal * 3600 + nominal * 59 + 3, 123_456] {
                let s = EdlExporter.timecode(frame: f, nominal: nominal, drop: false)
                let tc = try! XCTUnwrap(EdlImporter.parseTimecode(s), s)
                XCTAssertEqual(EdlImporter.frames(timecode: tc, nominal: nominal, drop: false), f, "\(s) (公称 \(nominal))")
            }
        }
    }

    func testTimecodeInverseDrop() {
        // 29.97(公称 30・読み飛ばし 2): 1 分 = 1798〜1800、10 分 = 17982、1 時間 = 107892 フレーム。
        for f in [0, 1, 29, 30, 1799, 1800, 1801, 17981, 17982, 17983, 107_892, 107_893, 200_000] {
            let s = EdlExporter.timecode(frame: f, nominal: 30, drop: true)
            let tc = try! XCTUnwrap(EdlImporter.parseTimecode(s), s)
            XCTAssertEqual(EdlImporter.frames(timecode: tc, nominal: 30, drop: true), f, "\(s) (ドロップ 30)")
        }
        // 59.94(公称 60・読み飛ばし 4)。
        for f in [0, 3599, 3600, 3601, 35_964, 215_784] {
            let s = EdlExporter.timecode(frame: f, nominal: 60, drop: true)
            let tc = try! XCTUnwrap(EdlImporter.parseTimecode(s), s)
            XCTAssertEqual(EdlImporter.frames(timecode: tc, nominal: 60, drop: true), f, "\(s) (ドロップ 60)")
        }
        // `;` 区切りも読める。
        let tc = try! XCTUnwrap(EdlImporter.parseTimecode("00;01;00;02"))
        XCTAssertEqual(EdlImporter.frames(timecode: tc, nominal: 30, drop: true), 1800)
    }

    // MARK: 手書き EDL

    func testHandWrittenEdl() throws {
        let text = """
        TITLE: 手書き
        FCM: NON-DROP FRAME

        001  REEL1    V     C        00:00:01:00 00:00:03:00 00:00:00:00 00:00:02:00
        * FROM CLIP NAME: first.mp4
        * SOURCE FILE: /media/first.mp4
        002  REEL1    A     C        00:00:00:00 00:00:04:00 00:00:00:00 00:00:04:00
        * SOURCE FILE: /media/bgm.wav
        003  REEL2    A2    C        00:00:00:15 00:00:01:15 00:00:02:00 00:00:03:00
        * SOURCE FILE: /media/se.wav
        """
        let out = try EdlImporter.parse(text: text)
        XCTAssertEqual(out.project.fps, 30)
        XCTAssertEqual(out.project.width, 1920)
        XCTAssertEqual(out.project.height, 1080)
        XCTAssertEqual(out.project.tracks.count, 3, "V / A / A2 の順に 1 本ずつ")
        let v = out.project.tracks[0].clips
        XCTAssertEqual(v.count, 1)
        XCTAssertEqual(v[0].type, .video)
        XCTAssertEqual(v[0].src, "/media/first.mp4")
        XCTAssertEqual(v[0].start, 0)
        XCTAssertEqual(v[0].duration, 2)
        XCTAssertEqual(v[0].offset, 1)
        let a2 = out.project.tracks[2].clips
        XCTAssertEqual(a2.count, 1)
        XCTAssertEqual(a2[0].type, .audio)
        XCTAssertEqual(a2[0].start, 2)
        XCTAssertEqual(a2[0].duration, 1)
        XCTAssertEqual(a2[0].offset, 0.5)
        XCTAssertEqual(out.report.convertedCounts["video"], 1)
        XCTAssertEqual(out.report.convertedCounts["audio"], 2)
        XCTAssertFalse(out.report.hasLoss)
        XCTAssertTrue(out.report.notes.contains { $0.contains("仮定しました") }, "fps の自動決定は注記される: \(out.report.notes)")
        XCTAssertEqual(out.project.mediaPool, ["/media/first.mp4", "/media/bgm.wav", "/media/se.wav"])
    }

    func testDroppedEventsAreReported() throws {
        let text = """
        TITLE: 落ちる例
        FCM: NON-DROP FRAME
        001  R1  V  C  00:00:00:00 00:00:00:00 00:00:00:00 00:00:00:00
        002  R1  V  C  00:00:03:00 00:00:01:00 00:00:00:00 00:00:02:00
        003  R1  B  C  00:00:00:00 00:00:01:00 00:00:00:00 00:00:01:00
        004  R1  V  D  025 00:00:00:00 00:00:01:00 00:00:00:00 00:00:01:00
        これはイベント行ではない
        """
        let out = try EdlImporter.parse(text: text, fpsHint: 30)
        XCTAssertEqual(out.report.convertedCount, 1, "D のイベントだけがクリップになる")
        XCTAssertEqual(out.report.dropped.count, 3)
        XCTAssertTrue(out.report.dropped.contains { $0.reason.contains("長さが 0 以下") })
        XCTAssertTrue(out.report.dropped.contains { $0.reason.contains("逆再生") })
        XCTAssertTrue(out.report.dropped.contains { $0.reason.contains("チャンネルが無い") })
        XCTAssertTrue(out.report.droppedFeatures.contains { $0.feature == "トランジション" })
        XCTAssertTrue(out.report.notes.contains { $0.contains("読めなかった行が 1 件") }, "\(out.report.notes)")
        XCTAssertTrue(out.report.hasLoss)
    }

    func testReelOnlySourceIsNoted() throws {
        let text = """
        TITLE: リールのみ
        FCM: NON-DROP FRAME
        001  REELX  V  C  00:00:00:00 00:00:01:00 00:00:00:00 00:00:01:00
        """
        let out = try EdlImporter.parse(text: text, fpsHint: 30)
        XCTAssertEqual(out.project.tracks[0].clips[0].src, "REELX")
        XCTAssertTrue(out.report.notes.contains { $0.contains("探し直し") })
    }

    func testNotEdlThrows() {
        XCTAssertThrowsError(try EdlImporter.parse(text: "ただのテキストです\n2 行目\n")) { e in
            XCTAssertEqual(e as? EdlImporter.ImportError, .notEdl)
        }
    }

    // MARK: 書き出しとの往復

    func testRoundTrip() throws {
        var p = Project()
        p.width = 1920; p.height = 1080; p.fps = 30
        var fast = clip(.video, src: "/media/b.mp4", start: 2, duration: 2)
        fast.speed = 2
        p.tracks = [
            track("レイヤー1", [clip(.video, src: "/media/a.mp4", start: 0, duration: 2, offset: 1), fast]),
            track("レイヤー2", [clip(.audio, src: "/media/bgm.wav", start: 0, duration: 4)]),
        ]
        let exported = EdlExporter.export(project: p)
        let out = try EdlImporter.parse(text: exported.text, fpsHint: 30)
        XCTAssertEqual(out.project.tracks.count, 2)
        let v = out.project.tracks[0].clips.sorted { $0.start < $1.start }
        XCTAssertEqual(v.count, 2)
        XCTAssertEqual(v[0].start, 0, accuracy: 1e-9)
        XCTAssertEqual(v[0].duration, 2, accuracy: 1e-9)
        XCTAssertEqual(v[0].offset, 1, accuracy: 1e-9)
        XCTAssertNil(v[0].speed)
        XCTAssertEqual(v[1].start, 2, accuracy: 1e-9)
        XCTAssertEqual(v[1].duration, 2, accuracy: 1e-9)
        XCTAssertEqual(v[1].speed ?? 0, 2, accuracy: 1e-9)
        let a = out.project.tracks[1].clips
        XCTAssertEqual(a.count, 1)
        XCTAssertEqual(a[0].duration, 4, accuracy: 1e-9)
        XCTAssertFalse(out.report.hasLoss, "\(out.report.summaryLines)")
    }

    func testDropFrameRoundTrip() throws {
        var p = Project()
        p.width = 1920; p.height = 1080; p.fps = 29.97
        p.tracks = [track("レイヤー1", [clip(.video, src: "/media/a.mp4", start: 60.06, duration: 1.8, offset: 0.5)])]
        let exported = EdlExporter.export(project: p)
        XCTAssertTrue(exported.text.contains("FCM: DROP FRAME"))
        // ヒントなし: FCM からドロップフレーム = 29.97fps と自動判定される。
        let out = try EdlImporter.parse(text: exported.text)
        XCTAssertEqual(out.project.fps, 29.97)
        let c = try XCTUnwrap(out.project.tracks[0].clips.first)
        let frame = 1.0 / 29.97 + 0.001
        XCTAssertEqual(c.start, 60.06, accuracy: frame)
        XCTAssertEqual(c.duration, 1.8, accuracy: frame)
        XCTAssertEqual(c.offset, 0.5, accuracy: frame)
    }

    /// A1-1 回帰: 巨大な時の値が `hh * 3600` のオーバーフローでトラップしないこと(解析段階で弾く)。
    func testHugeTimecodePartIsRejectedBeforeMultiplying() {
        XCTAssertNil(EdlImporter.parseTimecode("99999999999999999:00:00:00"))
        XCTAssertNil(EdlImporter.parseTimecode("00:00:99999999999:00"))
        XCTAssertNotNil(EdlImporter.parseTimecode("01:00:00:00"))
    }
}
