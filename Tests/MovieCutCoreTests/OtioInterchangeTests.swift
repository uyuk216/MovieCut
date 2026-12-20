import XCTest
@testable import MovieCutCore

/// OTIO(JSON)の書き出し構造・往復・外部製 OTIO の読み込み・変換レポートの検証。
final class OtioInterchangeTests: XCTestCase {

    private func clip(_ type: ClipType, src: String?, start: Double, duration: Double, offset: Double = 0) -> Clip {
        var c = Clip(); c.type = type; c.src = src; c.start = start; c.duration = duration; c.offset = offset
        return c
    }

    private func sample(fps: Double = 30) -> Project {
        var p = Project()
        p.width = 1280; p.height = 720; p.fps = fps
        var v = Track(name: "映像"); v.clips = [
            clip(.video, src: "/media/a.mp4", start: 0, duration: 2, offset: 1),
            clip(.video, src: "/media/b 日本語.mp4", start: 3, duration: 2),   // 2〜3 秒は Gap
        ]
        var a = Track(name: "音声"); a.clips = [clip(.audio, src: "/media/bgm.wav", start: 0, duration: 5)]
        p.tracks = [v, a]
        return p
    }

    private func json(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    func testExportStructure() {
        let out = OtioExporter.export(project: sample(), name: "T")
        let root = json(out.data)
        XCTAssertEqual(root["OTIO_SCHEMA"] as? String, "Timeline.1")
        let stack = root["tracks"] as! [String: Any]
        XCTAssertEqual(stack["OTIO_SCHEMA"] as? String, "Stack.1")
        let tracks = stack["children"] as! [[String: Any]]
        XCTAssertEqual(tracks.map { $0["kind"] as? String }, ["Video", "Audio"])
        XCTAssertEqual(tracks[0]["OTIO_SCHEMA"] as? String, "Track.1")
        let kids = tracks[0]["children"] as! [[String: Any]]
        XCTAssertEqual(kids.map { $0["OTIO_SCHEMA"] as? String }, ["Clip.1", "Gap.1", "Clip.1"])
        let sr = kids[0]["source_range"] as! [String: Any]
        XCTAssertEqual(sr["OTIO_SCHEMA"] as? String, "TimeRange.1")
        let st = sr["start_time"] as! [String: Any], du = sr["duration"] as! [String: Any]
        XCTAssertEqual(st["OTIO_SCHEMA"] as? String, "RationalTime.1")
        XCTAssertEqual(st["value"] as? Double, 30); XCTAssertEqual(du["value"] as? Double, 60); XCTAssertEqual(du["rate"] as? Double, 30)
        let gap = (kids[1]["source_range"] as! [String: Any])["duration"] as! [String: Any]
        XCTAssertEqual(gap["value"] as? Double, 30)
        let ref = kids[0]["media_reference"] as! [String: Any]
        XCTAssertEqual(ref["OTIO_SCHEMA"] as? String, "ExternalReference.1")
        XCTAssertEqual(ref["target_url"] as? String, "file://localhost/media/a.mp4")
        XCTAssertEqual(out.report.clipCount, 3)
        XCTAssertFalse(out.report.hasLoss)
    }

    func testFractionalRate() {
        let out = OtioExporter.export(project: sample(fps: 29.97), name: "T")
        let tracks = (json(out.data)["tracks"] as! [String: Any])["children"] as! [[String: Any]]
        let kids = tracks[0]["children"] as! [[String: Any]]
        let du = (kids[0]["source_range"] as! [String: Any])["duration"] as! [String: Any]
        XCTAssertEqual(du["rate"] as! Double, 30000.0 / 1001.0, accuracy: 1e-9)
    }

    func testRoundTrip() throws {
        let p = sample()
        let back = try OtioImporter.parse(data: OtioExporter.export(project: p).data)
        XCTAssertFalse(back.report.hasLoss)
        let q = back.project
        XCTAssertEqual(q.fps, 30); XCTAssertEqual(q.width, 1280); XCTAssertEqual(q.height, 720)
        XCTAssertEqual(q.tracks.map { $0.name }, ["映像", "音声"])
        XCTAssertEqual(q.tracks[0].clips.count, 2)
        for (a, b) in zip(p.tracks.flatMap { $0.clips }, q.tracks.flatMap { $0.clips }) {
            XCTAssertEqual(a.src, b.src); XCTAssertEqual(a.type, b.type)
            XCTAssertEqual(a.start, b.start, accuracy: 1e-6); XCTAssertEqual(a.duration, b.duration, accuracy: 1e-6)
            XCTAssertEqual(a.offset, b.offset, accuracy: 1e-6)
        }
    }

    func testRoundTripOverlapAndSpeedAndMixedTrack() throws {
        var p = Project(); p.fps = 30
        var t = Track(name: "混在")
        var fast = clip(.video, src: "/m/x.mp4", start: 0, duration: 2); fast.speed = 2
        t.clips = [fast, clip(.video, src: "/m/y.mp4", start: 1, duration: 2), clip(.audio, src: "/m/z.wav", start: 0, duration: 4)]
        p.tracks = [t]
        let q = try OtioImporter.parse(data: OtioExporter.export(project: p).data).project
        XCTAssertEqual(q.tracks.count, 1)
        XCTAssertEqual(q.tracks[0].clips.count, 3)
        let x = q.tracks[0].clips.first { $0.src == "/m/x.mp4" }!
        XCTAssertEqual(x.duration, 2, accuracy: 1e-6); XCTAssertEqual(x.speed, 2)
    }

    func testImportExternalMinimal() throws {
        let text = """
        {"OTIO_SCHEMA":"Timeline.1","name":"ext","tracks":{"OTIO_SCHEMA":"Stack.1","children":[
         {"OTIO_SCHEMA":"Track.1","kind":"Video","children":[
          {"OTIO_SCHEMA":"Clip.1","name":"c1","source_range":{"OTIO_SCHEMA":"TimeRange.1","start_time":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":24},"duration":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":48}},
           "media_reference":{"OTIO_SCHEMA":"ExternalReference.1","target_url":"file:///tmp/a%20b.mov"}},
          {"OTIO_SCHEMA":"Gap.1","source_range":{"OTIO_SCHEMA":"TimeRange.1","start_time":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":0},"duration":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":24}}},
          {"OTIO_SCHEMA":"Transition.1","name":"dis","transition_type":"SMPTE_Dissolve"},
          {"OTIO_SCHEMA":"Clip.1","name":"c2","source_range":{"OTIO_SCHEMA":"TimeRange.1","start_time":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":0},"duration":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":24}},
           "media_reference":{"OTIO_SCHEMA":"MissingReference.1"}}]},
         {"OTIO_SCHEMA":"Track.1","kind":"Audio","children":[
          {"OTIO_SCHEMA":"Clip.1","name":"s","source_range":{"OTIO_SCHEMA":"TimeRange.1","start_time":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":0},"duration":{"OTIO_SCHEMA":"RationalTime.1","rate":24,"value":24}},
           "media_reference":{"OTIO_SCHEMA":"ExternalReference.1","target_url":"/tmp/s.wav"}}]}]}}
        """
        let out = try OtioImporter.parse(data: Data(text.utf8))
        let p = out.project
        XCTAssertEqual(p.fps, 24)
        XCTAssertEqual(p.tracks.count, 2)
        let c = p.tracks[0].clips
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].src, "/tmp/a b.mov"); XCTAssertEqual(c[0].start, 0)
        XCTAssertEqual(c[0].duration, 2, accuracy: 1e-9); XCTAssertEqual(c[0].offset, 1, accuracy: 1e-9)
        XCTAssertEqual(p.tracks[1].clips[0].type, .audio)
        // Transition と MissingReference は落ちてレポートに出る
        XCTAssertEqual(Set(out.report.unsupported.map { $0.element }), ["Transition", "Clip"])
        XCTAssertTrue(out.report.hasLoss)
    }

    func testNotOtioAndMalformed() {
        XCTAssertThrowsError(try OtioImporter.parse(data: Data("{\"a\":1}".utf8)))
        XCTAssertThrowsError(try OtioImporter.parse(data: Data("nope".utf8)))
    }

    func testExportReportDroppedElements() {
        var p = Project(); p.fps = 30
        var t = Track(name: "L")
        var v = clip(.video, src: "/m/a.mp4", start: 0, duration: 2)
        v.transitionIn = Transition(kind: "fade")
        v.keyframes = ["x": [Keyframe(t: 0, v: 0)]]
        t.clips = [v, clip(.text, src: nil, start: 2, duration: 1), clip(.voice, src: nil, start: 3, duration: 1)]
        p.tracks = [t]
        let out = OtioExporter.export(project: p)
        XCTAssertTrue(out.report.hasLoss)
        XCTAssertEqual(out.report.dropped.count, 2)
        XCTAssertEqual(out.report.droppedFeatures["トランジション"], 1)
        XCTAssertEqual(out.report.droppedFeatures["キーフレーム"], 1)
        let mc = (json(out.data)["metadata"] as! [String: Any])["moviecut"] as! [String: Any]
        XCTAssertEqual((mc["droppedClips"] as! [String: Int])["text"], 1)
        XCTAssertTrue(out.report.summaryLines.joined().contains("トランジション"))
    }

    // MARK: - Opus 指摘の回帰テスト

    private func rt(_ v: Double, _ rate: Double = 24) -> String { "{\"OTIO_SCHEMA\":\"RationalTime.1\",\"rate\":\(rate),\"value\":\(v)}" }
    private func tr(_ s: Double, _ d: Double, _ rate: Double = 24) -> String { "{\"OTIO_SCHEMA\":\"TimeRange.1\",\"start_time\":\(rt(s, rate)),\"duration\":\(rt(d, rate))}" }
    private func extClip(_ name: String, src: String? = nil, dur: Double = 0, start: Double = 0, avail: String? = nil, effects: String = "[]", url: String = "file:///tmp/a.mov") -> String {
        let a = avail.map { ",\"available_range\":\($0)" } ?? ""
        let sr = src ?? tr(start, dur)
        return "{\"OTIO_SCHEMA\":\"Clip.1\",\"name\":\"\(name)\",\"source_range\":\(sr),\"effects\":\(effects),\"media_reference\":{\"OTIO_SCHEMA\":\"ExternalReference.1\",\"target_url\":\"\(url)\"\(a)}}"
    }
    private func timeline(_ tracks: [String], meta: String = "{}") -> Data {
        Data("{\"OTIO_SCHEMA\":\"Timeline.1\",\"name\":\"t\",\"metadata\":\(meta),\"tracks\":{\"OTIO_SCHEMA\":\"Stack.1\",\"children\":[\(tracks.joined(separator: ","))]}}".utf8)
    }
    private func vtrack(_ kids: [String], meta: String = "{}") -> String {
        "{\"OTIO_SCHEMA\":\"Track.1\",\"kind\":\"Video\",\"metadata\":\(meta),\"children\":[\(kids.joined(separator: ","))]}"
    }

    // 指摘1
    func testImportOffsetSubtractsAvailableStart() throws {
        // available_range.start が 01:00:00:00(3600 秒 = 86400 フレーム @24)の外部製 OTIO。
        let avail = tr(86400, 24 * 100)
        let out = try OtioImporter.parse(data: timeline([vtrack([extClip("c", dur: 48, start: 86400 + 24, avail: avail)])]))
        let c = out.project.tracks[0].clips[0]
        XCTAssertEqual(c.offset, 1, accuracy: 1e-9)
        XCTAssertEqual(c.srcDuration ?? 0, 100, accuracy: 1e-9)
    }

    // 指摘2
    func testImportExtremeNumbersDoNotCrash() throws {
        let meta = "{\"moviecut\":{\"width\":1e20,\"height\":1e20,\"fps\":30}}"
        let tmeta = "{\"moviecut\":{\"trackIndex\":1e30}}"
        let out = try OtioImporter.parse(data: timeline([vtrack([extClip("c", dur: 24)], meta: tmeta)], meta: meta))
        XCTAssertEqual(out.project.width, 1920); XCTAssertEqual(out.project.height, 1080)
        XCTAssertEqual(out.project.tracks.count, 1)
        XCTAssertEqual(out.project.tracks[0].clips.count, 1)
    }

    // 指摘3
    func testImportRejectsInfiniteAndNegativeTimes() throws {
        let inf = "{\"OTIO_SCHEMA\":\"TimeRange.1\",\"start_time\":\(rt(0)),\"duration\":{\"OTIO_SCHEMA\":\"RationalTime.1\",\"rate\":1e-10,\"value\":1e308}}"
        let negGap = "{\"OTIO_SCHEMA\":\"Gap.1\",\"source_range\":\(tr(0, -48))}"
        let out = try OtioImporter.parse(data: timeline([vtrack([
            extClip("a", dur: 24), negGap, extClip("inf", src: inf), extClip("b", dur: 24)])]))
        let clips = out.project.tracks[0].clips
        XCTAssertEqual(clips.count, 2)
        XCTAssertEqual(clips[0].start, 0, accuracy: 1e-9)
        XCTAssertEqual(clips[1].start, 1, accuracy: 1e-9)   // 負の Gap で戻らない
        for c in clips { XCTAssertTrue(c.duration.isFinite && c.duration > 0 && c.start >= 0) }
        XCTAssertTrue(out.report.hasLoss)
    }

    // 指摘4
    func testOutOfRangeTimeScalarKeepsNextClipPosition() throws {
        let warp = "[{\"OTIO_SCHEMA\":\"LinearTimeWarp.1\",\"time_scalar\":8}]"
        let slow = "[{\"OTIO_SCHEMA\":\"LinearTimeWarp.1\",\"time_scalar\":0.1}]"
        let out = try OtioImporter.parse(data: timeline([vtrack([
            extClip("fast", dur: 48, effects: warp), extClip("slow", dur: 48, effects: slow), extClip("next", dur: 24)])]))
        let clips = out.project.tracks[0].clips
        XCTAssertEqual(clips.count, 3)
        XCTAssertEqual(clips[0].duration, 2, accuracy: 1e-9)
        XCTAssertEqual(clips[1].start, 2, accuracy: 1e-9)
        XCTAssertEqual(clips[2].start, 4, accuracy: 1e-9)
    }

    // 指摘5
    func testClipAttributesRoundTripOrReportLoss() throws {
        var p = Project(); p.fps = 30
        var t = Track(name: "V")
        var c = clip(.video, src: "/m/a.mp4", start: 0, duration: 2)
        c.rotation = 15; c.flipH = true; c.flipV = true
        c.crop = Crop(); c.blendMode = .multiply; c.inputColorSpace = .rec2020
        c.frameBlend = true; c.locked = true; c.color = "#ff0000"; c.keepPitch = false
        t.clips = [c]; p.tracks = [t]
        let out = OtioExporter.export(project: p)
        let back = try OtioImporter.parse(data: out.data).project.tracks[0].clips[0]
        XCTAssertEqual(back.rotation, 15); XCTAssertEqual(back.flipH, true); XCTAssertEqual(back.flipV, true)
        XCTAssertEqual(back.crop, c.crop); XCTAssertEqual(back.blendMode, .multiply)
        XCTAssertEqual(back.inputColorSpace, .rec2020); XCTAssertEqual(back.frameBlend, true)
        XCTAssertEqual(back.locked, true); XCTAssertEqual(back.color, "#ff0000"); XCTAssertEqual(back.keepPitch, false)
        // 保持しきれない属性は hasLoss に載る
        var c2 = clip(.video, src: "/m/b.mp4", start: 0, duration: 2)
        c2.audioFx = AudioFx()
        var t2 = Track(name: "V"); t2.clips = [c2]; p.tracks = [t2]
        XCTAssertTrue(OtioExporter.export(project: p).report.hasLoss)
    }

    // 指摘6
    func testTrackStructureRoundTrip() throws {
        var p = Project(); p.fps = 30
        var a = Track(name: "A"); a.clips = [clip(.video, src: "/m/a.mp4", start: 0, duration: 1)]
        let empty = Track(name: "空"); 
        var textOnly = Track(name: "字幕"); textOnly.clips = [clip(.text, src: nil, start: 0, duration: 1)]
        var d = Track(name: "D"); d.clips = [clip(.video, src: "/m/d.mp4", start: 0, duration: 1)]
        d.locked = true; d.height = "large"
        p.tracks = [a, empty, textOnly, d]
        let q = try OtioImporter.parse(data: OtioExporter.export(project: p).data).project
        XCTAssertEqual(q.tracks.map { $0.name }, ["A", "空", "字幕", "D"])
        XCTAssertEqual(q.tracks[3].clips.count, 1)
        XCTAssertEqual(q.tracks[3].locked, true); XCTAssertEqual(q.tracks[3].height, "large")
        XCTAssertTrue(q.tracks[1].clips.isEmpty)
    }

    // 指摘7
    func testRelativeTargetURLResolvesAgainstOtioFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("otio-rel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("x.otio")
        try timeline([vtrack([extClip("c", dur: 24, url: "media/a.mov")])]).write(to: file)
        let out = try OtioImporter.read(from: file)
        XCTAssertEqual(out.project.tracks[0].clips[0].src, dir.path + "/media/a.mov")
    }

    // 指摘8
    func testZeroFrameClipDoesNotShareLaneWithNext() throws {
        var p = Project(); p.fps = 30
        var t = Track(name: "V")
        t.clips = [clip(.video, src: "/m/a.mp4", start: 0, duration: 0.01), clip(.video, src: "/m/b.mp4", start: 0, duration: 1)]
        p.tracks = [t]
        let tracks = (json(OtioExporter.export(project: p).data)["tracks"] as! [String: Any])["children"] as! [[String: Any]]
        XCTAssertEqual(tracks.count, 2)   // 別レーンに分かれ、1 フレーム押し出されない
        let back = try OtioImporter.parse(data: OtioExporter.export(project: p).data).project
        XCTAssertEqual(back.tracks.count, 1)
        XCTAssertEqual(back.tracks[0].clips.map { $0.start }, [0, 0])
    }

    // 再チェック指摘A
    func testInvalidMarkerRangeIsReportedNotSilentlyDropped() throws {
        let bad = "{\"OTIO_SCHEMA\":\"Marker.2\",\"name\":\"bad\",\"marked_range\":\(tr(24, -10))}"
        let good = "{\"OTIO_SCHEMA\":\"Marker.2\",\"name\":\"ok\",\"marked_range\":\(tr(24, 0))}"
        let data = Data("{\"OTIO_SCHEMA\":\"Timeline.1\",\"name\":\"t\",\"tracks\":{\"OTIO_SCHEMA\":\"Stack.1\",\"markers\":[\(bad),\(good)],\"children\":[\(vtrack([extClip("c", dur: 24)]))]}}".utf8)
        let out = try OtioImporter.parse(data: data)
        XCTAssertEqual(out.project.markers.map { $0.name }, ["ok"])
        XCTAssertTrue(out.report.hasLoss)
        XCTAssertTrue(out.report.unsupported.contains { $0.element == "Marker" && $0.label == "bad" })
    }

    // 再チェック指摘B
    func testClipExtraAttributesRoundTripOrReportLoss() throws {
        var p = Project(); p.fps = 30
        var c = clip(.audio, src: "/m/a.wav", start: 0, duration: 2)
        c.treatAsVoice = true; c.audioCategory = .music; c.note = "メモ"; c.group = "g1"; c.followsProjectEnd = true
        c.tracking = ObjectTrack(sourceClipId: "src1", startRect: TrackRect(x: 0.1, y: 0.2, w: 0.3, h: 0.4),
                                 samples: [TrackSample(t: 0, rect: TrackRect(x: 0.2, y: 0.2, w: 0.3, h: 0.4))])
        var t = Track(name: "A"); t.clips = [c]; p.tracks = [t]
        let out = OtioExporter.export(project: p)
        XCTAssertFalse(out.report.hasLoss)
        let back = try OtioImporter.parse(data: out.data).project.tracks[0].clips[0]
        XCTAssertEqual(back.treatAsVoice, true); XCTAssertEqual(back.audioCategory, .music)
        XCTAssertEqual(back.note, "メモ"); XCTAssertEqual(back.group, "g1"); XCTAssertEqual(back.followsProjectEnd, true)
        XCTAssertEqual(back.tracking, c.tracking)
        // 保持できない未知の拡張情報は申告される
        var c2 = clip(.video, src: "/m/b.mp4", start: 0, duration: 1)
        c2.extra["unknownKey"] = .string("x")
        var t2 = Track(name: "V"); t2.clips = [c2]; p.tracks = [t2]
        let out2 = OtioExporter.export(project: p)
        XCTAssertTrue(out2.report.hasLoss)
        XCTAssertEqual(out2.report.droppedFeatures["クリップの未知の拡張情報"], 1)
    }

    // 再チェック指摘B: Clip の属性が「保存」「申告」「OTIO で書かないクリップ専用」のどれにも入っていなければ失敗する(追加漏れ防止)
    func testEveryClipKeyIsPreservedReportedOrExplicitlyIgnored() {
        // 映像・音声・画像クリップに無関係(文字・声・図形・立ち絵・複合など OTIO では書かない種別専用)か、他の申告項目に付随する属性。
        let ignored: Set<String> = [
            "voicevoxAccent", "subtitleText", "tachieId", "mouthDrive", "speakingOnly", "playsAnimation",
            "text", "fontSize", "outline", "font", "charId", "subtitle", "w", "h", "strength", "shape", "blurMode", "bokehShape", "mosaicSize",
            "textStyle", "textAnim", "textAnimOut", "textAnimLoop", "bubble", "counter", "valueRef", "visualizer", "tracks", "sceneId", "ruby", "charDecor", "figure",
            "fadeCurve", "stabilizeRoll",   // fadeIn/fadeOut・stabilize の付随設定(単独では効かない)
        ]
        let covered = OtioExporter.preservedClipKeys.union(OtioExporter.reportedClipKeys).union(ignored)
        let missing = Clip.knownKeys.subtracting(covered)
        XCTAssertTrue(missing.isEmpty, "保存も申告もされていない Clip の属性: \(missing.sorted())")
    }

    // 再チェック指摘C
    func testTrackExtraIsReported() {
        var p = Project(); p.fps = 30
        var t = Track(name: "V"); t.clips = [clip(.video, src: "/m/a.mp4", start: 0, duration: 1)]
        t.extra["foo"] = .string("bar")
        p.tracks = [t]
        let r = OtioExporter.export(project: p).report
        XCTAssertTrue(r.hasLoss)
        XCTAssertEqual(r.droppedFeatures["トラック拡張情報"], 1)
    }

    // 再チェック指摘D
    func testOutOfRangeSizeNoteSaysOutOfRange() throws {
        let missing = try OtioImporter.parse(data: timeline([vtrack([extClip("c", dur: 24)])]))
        XCTAssertTrue(missing.report.notes.contains { $0.contains("画面サイズがない") })
        let meta = "{\"moviecut\":{\"width\":40000,\"height\":1080,\"fps\":30}}"
        let out = try OtioImporter.parse(data: timeline([vtrack([extClip("c", dur: 24)])], meta: meta))
        XCTAssertEqual(out.project.width, 1920)
        XCTAssertTrue(out.report.notes.contains { $0.contains("範囲外") })
        XCTAssertFalse(out.report.notes.contains { $0.contains("画面サイズがない") })
    }

    // MARK: follow / physics の読み戻し検証そろえ（プロジェクト読み込みと同じ作法）

    /// OTIO JSON 内の metadata.moviecut を再帰的に探し、指定キーを持つ最初のものを書き換える。
    private func mutateMoviecutMetadata(_ value: Any, _ key: String, _ mutate: (inout [String: Any]) -> Void) -> Any {
        if var dict = value as? [String: Any] {
            if var metadata = dict["metadata"] as? [String: Any],
               var mc = metadata["moviecut"] as? [String: Any], mc[key] != nil {
                mutate(&mc)
                metadata["moviecut"] = mc
                dict["metadata"] = metadata
                return dict
            }
            for (k, v) in dict { dict[k] = mutateMoviecutMetadata(v, key, mutate) }
            return dict
        }
        if let array = value as? [Any] {
            return array.map { mutateMoviecutMetadata($0, key, mutate) }
        }
        return value
    }

    private func reimportAfterMutating(_ data: Data, _ key: String, _ mutate: (inout [String: Any]) -> Void) throws -> Project {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let mutated = mutateMoviecutMetadata(root, key, mutate)
        let out = try JSONSerialization.data(withJSONObject: mutated)
        return try OtioImporter.parse(data: out).project
    }

    private func physicsProject() -> Project {
        var p = Project(); p.fps = 30
        var c = clip(.video, src: "/m/a.mp4", start: 0, duration: 4)
        c.x = 0.5; c.y = 200.0 / 1080
        let physics = ClipPhysics(
            gravityX: 0, gravityY: 3000, restitution: 0.6, friction: 0.25,
            boundsFloor: true, boundsLeft: true, boundsRight: true, boundsCeiling: false,
            obstacles: [], startCenterX: 960, startCenterY: 200,
            startWidth: 100, startHeight: 100, canvasWidth: 1920, canvasHeight: 1080,
            sampleInterval: 1.0 / 30)
        XCTAssertTrue(ClipPhysicsMath.apply(physics: physics, to: &c))
        var t = Track(name: "V"); t.clips = [c]; p.tracks = [t]
        return p
    }

    func testOtioImportNormalizesPhysicsOnReadBack() throws {
        let out = OtioExporter.export(project: physicsProject())
        let back = try reimportAfterMutating(out.data, "physics") { mc in
            var physics = mc["physics"] as? [String: Any] ?? [:]
            physics["restitution"] = 2.0
            physics["gravityY"] = 99999.0
            physics["obstacles"] = [["centerX": 100.0, "centerY": 100.0, "width": -5.0, "height": 40.0]]
            mc["physics"] = physics
        }
        let restored = try XCTUnwrap(back.tracks.first?.clips.first)
        let physics = try XCTUnwrap(restored.physics)
        XCTAssertEqual(physics.restitution, 1)
        XCTAssertEqual(physics.gravityY, 20000)
        XCTAssertTrue(physics.obstacles.isEmpty)
    }

    func testOtioRoundTripPreservesFaceCaptureWithoutPhysics() throws {
        var p = Project(); p.fps = 30
        var c = clip(.video, src: "/m/a.mp4", start: 0, duration: 4)
        c.faceCapture = FaceCaptureTrack(samples: [
            FaceCaptureSample(t: 0, eye: .open, mouth: .closed),
            FaceCaptureSample(t: 0.5, eye: .closed),
        ])
        var t = Track(name: "V"); t.clips = [c]; p.tracks = [t]
        let out = OtioExporter.export(project: p)
        let back = try OtioImporter.parse(data: out.data).project
        let restored = try XCTUnwrap(back.tracks.first?.clips.first)
        XCTAssertNil(restored.physics)
        XCTAssertEqual(restored.faceCapture, c.faceCapture)
    }

    func testOtioImportDropsInvalidPhysicsOnReadBack() throws {
        let out = OtioExporter.export(project: physicsProject())
        let back = try reimportAfterMutating(out.data, "physics") { mc in
            var physics = mc["physics"] as? [String: Any] ?? [:]
            physics["canvasWidth"] = 0.0
            mc["physics"] = physics
        }
        let restored = try XCTUnwrap(back.tracks.first?.clips.first)
        XCTAssertNil(restored.physics)
    }

    func testOtioImportDropsInvalidFollowOnReadBack() throws {
        var p = Project(); p.fps = 30
        var c = clip(.video, src: "/m/a.mp4", start: 0, duration: 2)
        c.follow = ClipFollow(sourceClipId: "source", baseX: 0.1, baseY: 0.2, baseScale: 1, baseRotation: 0,
                              sourceBaseX: 0.3, sourceBaseY: 0.4, sourceBaseScale: 1, sourceBaseRotation: 0)
        var t = Track(name: "V"); t.clips = [c]; p.tracks = [t]
        let out = OtioExporter.export(project: p)
        // 正常な往復では保持される。
        let kept = try OtioImporter.parse(data: out.data).project.tracks[0].clips[0]
        XCTAssertEqual(kept.follow, c.follow)
        // 追従先 ID が空の follow は読み戻しで採用しない（プロジェクト読み込みと同じ）。
        let back = try reimportAfterMutating(out.data, "follow") { mc in
            var follow = mc["follow"] as? [String: Any] ?? [:]
            follow["sourceClipId"] = ""
            mc["follow"] = follow
        }
        XCTAssertNil(back.tracks.first?.clips.first?.follow)
    }
}
