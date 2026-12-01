import XCTest
@testable import MovieCutCore

/// 第7波: AAF 書き出しの計画(モデル＋写像＋検証)の仮コードのテスト。
/// AAF 本体はバイナリのため、ここでは plan の写像・検証・JSON 往復をテストする。
/// 実ファイルの読み書き検証は統合時に行う。
final class AafExportTests: XCTestCase {

    private func projectWithClips() -> Project {
        var p = Project()
        p.fps = 30
        var vt = Track()
        vt.name = "V1"
        var v = ClipEditing.makeMediaClip(path: "a.mp4", kind: .video, duration: 4, start: 10)
        v.srcDuration = 1000
        v.offset = 100
        vt.clips = [v]
        var at = Track()
        at.name = "A1"
        var a = ClipEditing.makeMediaClip(path: "b.wav", kind: .audio, duration: 4, start: 10)
        a.srcDuration = 1000
        at.clips = [a]
        p.tracks = [vt, at]
        return p
    }

    func testBasicMappingFrames() {
        let out = AafExporter.plan(project: projectWithClips())
        XCTAssertEqual(out.report.clipCount, 2)
        XCTAssertTrue(out.report.dropped.isEmpty)
        XCTAssertEqual(out.timeline.fps, 30)
        XCTAssertEqual(out.timeline.tracks.count, 2)
        let v = out.timeline.tracks[0].clips[0]
        XCTAssertEqual(v.startFrames, 300)
        XCTAssertEqual(v.durationFrames, 120)
        XCTAssertEqual(v.sourceStartFrames, 3000)
        XCTAssertEqual(v.speed, 1)
        XCTAssertFalse(v.reversed)
        XCTAssertEqual(out.timeline.sourceMobs.count, 2)
    }

    func testSameSourceSharesMob() {
        var p = Project()
        p.fps = 30
        var t = Track()
        let c1 = ClipEditing.makeMediaClip(path: "a.mp4", kind: .video, duration: 2, start: 0)
        let c2 = ClipEditing.makeMediaClip(path: "a.mp4", kind: .video, duration: 2, start: 2)
        t.clips = [c1, c2]
        p.tracks = [t]
        let out = AafExporter.plan(project: p)
        XCTAssertEqual(out.report.clipCount, 2)
        XCTAssertEqual(out.timeline.sourceMobs.count, 1)
        XCTAssertEqual(out.timeline.tracks[0].clips[0].sourceMobId,
                       out.timeline.tracks[0].clips[1].sourceMobId)
    }

    func testTextClipDropped() {
        var p = projectWithClips()
        var t = Track()
        var c = Clip()
        c.type = .text
        c.text = "字幕"
        c.start = 0
        c.duration = 2
        t.clips = [c]
        p.tracks.append(t)
        let out = AafExporter.plan(project: p)
        XCTAssertEqual(out.report.clipCount, 2)
        XCTAssertEqual(out.report.dropped.count, 1)
        XCTAssertTrue(out.report.dropped[0].reason.contains("表せない"))
    }

    func testMissingSourceDropped() {
        var p = Project()
        p.fps = 30
        var t = Track()
        var c = ClipEditing.makeMediaClip(path: "a.mp4", kind: .video, duration: 2, start: 0)
        c.src = nil
        t.clips = [c]
        p.tracks = [t]
        let out = AafExporter.plan(project: p)
        XCTAssertEqual(out.report.clipCount, 0)
        XCTAssertEqual(out.report.dropped.count, 1)
        XCTAssertTrue(out.report.dropped[0].reason.contains("素材ファイルが無い"))
    }

    func testInvalidDurationDropped() {
        var p = Project()
        p.fps = 30
        var t = Track()
        var c = ClipEditing.makeMediaClip(path: "a.mp4", kind: .video, duration: 0, start: 0)
        t.clips = [c]
        p.tracks = [t]
        let out = AafExporter.plan(project: p)
        XCTAssertEqual(out.report.clipCount, 0)
        XCTAssertEqual(out.report.dropped.count, 1)
    }

    func testSpeedKeptAndReverseReportedLikeOtio() {
        var p = Project()
        p.fps = 30
        var t = Track()
        var c = ClipEditing.makeMediaClip(path: "a.mp4", kind: .video, duration: 4, start: 0)
        c.srcDuration = 1000
        c.speed = 2
        t.clips = [c]
        p.tracks = [t]
        var out = AafExporter.plan(project: p)
        XCTAssertEqual(out.timeline.tracks[0].clips[0].speed, 2)
        XCTAssertNil(out.report.droppedFeatures["速度ランプ・逆再生・フリーズ"])
        // 逆再生は OTIO と同じく 1 倍で書いて「落ちた要素」として報告する
        p.tracks[0].clips[0].reverse = true
        out = AafExporter.plan(project: p)
        XCTAssertEqual(out.report.clipCount, 1)
        XCTAssertEqual(out.timeline.tracks[0].clips[0].speed, 1)
        XCTAssertEqual(out.report.droppedFeatures["速度ランプ・逆再生・フリーズ"], 1)
        // 報告は OTIO 書き出しと同じ(落ちた要素の名前が同じ)
        let otio = OtioExporter.export(project: p).report
        XCTAssertEqual(out.report.droppedFeatures["速度ランプ・逆再生・フリーズ"], otio.droppedFeatures["速度ランプ・逆再生・フリーズ"])
    }

    func testSourceOverrunUsesSpeed() {
        var p = Project()
        p.fps = 30
        var c = ClipEditing.makeMediaClip(path: "a.mp4", kind: .video, duration: 4, start: 0)   // 120 フレーム
        c.srcDuration = 4          // 素材は 120 フレーム
        c.speed = 2                // 4 秒ぶんで素材 8 秒を読む → 超過
        var t = Track(); t.clips = [c]; p.tracks = [t]
        let out = AafExporter.plan(project: p)
        let tc = out.timeline.tracks[0].clips[0]
        XCTAssertEqual(tc.durationFrames, 60)   // 素材 120 フレーム ÷ 速度 2
        XCTAssertEqual(out.report.droppedFeatures["素材の長さを超える部分"], 1)
        XCTAssertTrue(out.timeline.validate().isEmpty)
    }

    func testNewWave7ClipFeaturesAreReportedLikeOtio() {
        var p = Project()
        p.fps = 30
        var c = ClipEditing.makeMediaClip(path: "a.mp4", kind: .video, duration: 2, start: 0)
        c.shotMatch = ShotMatchSettings()
        c.lensCorrection = LensCorrection(k1: 0.1)
        var t = Track(); t.clips = [c]; p.tracks = [t]
        let aaf = AafExporter.plan(project: p).report.droppedFeatures
        let otio = OtioExporter.export(project: p).report.droppedFeatures
        XCTAssertEqual(aaf["ショットマッチ"], 1)
        XCTAssertEqual(aaf["ローリングシャッター・レンズ補正"], 1)
        for (k, v) in otio { XCTAssertEqual(aaf[k], v, "OTIO が報告する「\(k)」を AAF も同じ数で報告する") }
    }

    func testNtscFrameRateIsCanonical() {
        var p = projectWithClips()
        p.fps = 29.97
        XCTAssertEqual(AafExporter.plan(project: p).timeline.fps, OtioExporter.export(project: p).report.clipCount > 0 ? p.frameRate.value : 0, accuracy: 1e-9)
    }

    func testMarkersMapped() {
        var p = projectWithClips()
        var m = Marker()
        m.name = "見出し"
        m.time = 5
        p.markers = [m]
        let out = AafExporter.plan(project: p)
        XCTAssertEqual(out.timeline.markers.count, 1)
        XCTAssertEqual(out.timeline.markers[0].frames, 150)
        XCTAssertEqual(out.timeline.markers[0].name, "見出し")
    }

    func testOverlappingClipsSplitIntoLanes() {
        var p = Project()
        p.fps = 30
        var t = Track()
        t.name = "V1"
        let c1 = ClipEditing.makeMediaClip(path: "a.mp4", kind: .video, duration: 4, start: 0)
        let c2 = ClipEditing.makeMediaClip(path: "b.mp4", kind: .video, duration: 4, start: 2)
        t.clips = [c1, c2]
        p.tracks = [t]
        let out = AafExporter.plan(project: p)
        XCTAssertEqual(out.report.clipCount, 2)
        XCTAssertEqual(out.timeline.tracks.count, 2)
        XCTAssertTrue(out.report.notes.contains { $0.contains("2 本のトラックに分けました") })
        XCTAssertTrue(out.timeline.validate().isEmpty)
    }

    func testJsonRoundTrip() {
        let out = AafExporter.plan(project: projectWithClips())
        let data = out.timeline.toJSONData()
        XCTAssertNotNil(data)
        let back = data.flatMap { AafTimeline.fromJSONData($0) }
        XCTAssertEqual(back, out.timeline)
    }

    func testValidateFindsOverlapAndMissingMob() {
        var tl = AafTimeline(name: "t", fps: 30, width: 1920, height: 1080)
        let mob = AafSourceMob(id: "m1", filePath: "a.mp4", kind: "Video", sourceDurationFrames: 100)
        tl.sourceMobs = [mob]
        let c1 = AafTimelineClip(id: "c1", name: "a", sourceMobId: "m1",
                                 startFrames: 0, durationFrames: 60, sourceStartFrames: 0)
        let c2 = AafTimelineClip(id: "c2", name: "b", sourceMobId: "m1",
                                 startFrames: 30, durationFrames: 60, sourceStartFrames: 60)
        tl.tracks = [AafTrack(name: "V1", kind: "Video", enabled: true, clips: [c1, c2])]
        let issues = tl.validate()
        XCTAssertTrue(issues.contains { $0.contains("重なっています") })
        // 素材の長さ(100)を超えるクリップも検出する
        XCTAssertTrue(issues.contains { $0.contains("素材の長さを超えています") })
    }

    func testTimecodeString() {
        let tc = AafTimecode(seconds: 3661.5, fps: 30)
        XCTAssertEqual(tc.frames, 109845)
        XCTAssertEqual(tc.string, "01:01:01:15")
    }

    func testOutOfRangeFpsIsClampedLikeOtio() {
        var p = projectWithClips()
        p.fps = 0
        let out = AafExporter.plan(project: p)
        XCTAssertEqual(out.timeline.fps, p.frameRate.value)   // OTIO 書き出しと同じレート
        XCTAssertTrue(out.report.notes.contains { $0.contains("範囲外") })
        XCTAssertTrue(out.timeline.validate().isEmpty)
    }
}
