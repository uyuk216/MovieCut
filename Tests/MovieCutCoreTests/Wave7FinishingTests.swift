import XCTest
@testable import MovieCutCore

/// 仕上げ系(第7波 項目3の仮コード。統括作成・Claude 精査待ち)。
/// 3a トラックミキサーのエフェクト＋オートメーション / 3b 色管理の全体設定 / 3c スコープ常時表示 / 3d ショットマッチ。
final class Wave7FinishingTests: XCTestCase {
    // MARK: - 3a トラックのオートメーションと FX

    func testTrackVolumeAutomationInterpolates() {
        let keys = ["volume": [Keyframe(t: 0, v: 0.5), Keyframe(t: 2, v: 1.5)]]
        XCTAssertEqual(TrackAutomation.volume(at: 1, keys: keys, base: 1), 1.0, accuracy: 1e-9)
        XCTAssertEqual(TrackAutomation.volume(at: -1, keys: keys, base: 1), 0.5, accuracy: 1e-9)
        XCTAssertEqual(TrackAutomation.volume(at: 5, keys: keys, base: 1), 1.5, accuracy: 1e-9)
        // キーが無ければレイヤーの音量そのまま
        XCTAssertEqual(TrackAutomation.volume(at: 1, keys: [:], base: 0.75), 0.75, accuracy: 1e-9)
        // キーの値が範囲外なら丸める
        XCTAssertEqual(TrackAutomation.volume(at: 0, keys: ["volume": [Keyframe(t: 0, v: 5)]], base: 1), 2, accuracy: 1e-9)
        XCTAssertFalse(TrackAutomation.hasAutomation([:]))
        XCTAssertFalse(TrackAutomation.hasAutomation(["volume": []]))
        XCTAssertTrue(TrackAutomation.hasAutomation(keys))
    }

    func testTrackPanAutomationInterpolates() {
        let keys = ["pan": [Keyframe(t: 0, v: -1), Keyframe(t: 1, v: 1)]]
        XCTAssertEqual(TrackAutomation.pan(at: 0.5, keys: keys, base: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(TrackAutomation.pan(at: 3, keys: keys, base: 0), 1, accuracy: 1e-9)
        XCTAssertEqual(TrackAutomation.pan(at: 0, keys: [:], base: -0.5), -0.5, accuracy: 1e-9)
    }

    func testTrackFxActiveCheck() {
        XCTAssertFalse(TrackAutomation.hasActiveFx(nil))
        XCTAssertFalse(TrackAutomation.hasActiveFx(AudioFx()))
        var fx = AudioFx()
        fx.denoise = 0.5
        XCTAssertTrue(TrackAutomation.hasActiveFx(fx))
    }

    func testTrackFxAndAutomationRoundTrip() throws {
        var p = Project()
        var fx = AudioFx()
        fx.denoise = 0.5
        p.tracks[0].trackFx = fx
        p.tracks[0].trackAutomation = ["volume": [Keyframe(t: 0, v: 0.5), Keyframe(t: 2, v: 1.5)]]
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let once = try enc.encode(p)
        let back = try JSONDecoder().decode(Project.self, from: once)
        XCTAssertEqual(back.tracks[0].trackFx, fx)
        XCTAssertEqual(back.tracks[0].trackAutomation, ["volume": [Keyframe(t: 0, v: 0.5), Keyframe(t: 2, v: 1.5)]])
        XCTAssertEqual(once, try enc.encode(back))
        // 未設定のレイヤーは trackFx・trackAutomation を書かない
        var p2 = Project()
        XCTAssertFalse(String(decoding: try enc.encode(p2), as: UTF8.self).contains("trackFx"))
        XCTAssertFalse(String(decoding: try enc.encode(p2), as: UTF8.self).contains("trackAutomation"))
    }

    // MARK: - 3b 色管理のプロジェクト全体設定

    func testEffectiveInputColorSpace() {
        var clip = Clip()
        clip.inputColorSpace = .vLog
        XCTAssertEqual(ProjectColorSettings.effectiveInputColorSpace(for: clip, settings: ProjectColorSettings(defaultInput: .sLog3)), .vLog)
        let plain = Clip()
        XCTAssertEqual(ProjectColorSettings.effectiveInputColorSpace(for: plain, settings: ProjectColorSettings(defaultInput: .sLog3)), .sLog3)
        XCTAssertEqual(ProjectColorSettings.effectiveInputColorSpace(for: plain, settings: ProjectColorSettings()), .rec709)
    }

    func testProjectColorSettingsRoundTrip() throws {
        var p = Project()
        p.colorSettings = ProjectColorSettings(defaultInput: .sLog3)
        XCTAssertFalse(p.colorSettings.isDefault)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let once = try enc.encode(p)
        let back = try JSONDecoder().decode(Project.self, from: once)
        XCTAssertEqual(back.colorSettings, p.colorSettings)
        XCTAssertEqual(once, try enc.encode(back))
        // 既定の設定は書かない
        let p2 = Project()
        XCTAssertTrue(p2.colorSettings.isDefault)
        XCTAssertFalse(String(decoding: try enc.encode(p2), as: UTF8.self).contains("colorSettings"))
    }

    // MARK: - 3c スコープ常時表示

    func testScopeRefreshGateThrottles() {
        var gate = ScopeRefreshGate(interval: 1)
        let t0 = Date()
        XCTAssertTrue(gate.shouldRecompute(now: t0))
        XCTAssertFalse(gate.shouldRecompute(now: t0.addingTimeInterval(0.5)))
        XCTAssertTrue(gate.shouldRecompute(now: t0.addingTimeInterval(1.0)))
        XCTAssertFalse(gate.shouldRecompute(now: t0.addingTimeInterval(1.5)))
    }

    func testScopePanelSettingsDefaults() throws {
        let s = ScopePanelSettings()
        XCTAssertEqual(s.intervalOrDefault, 0.25, accuracy: 1e-9)
        XCTAssertEqual(ScopePanelSettings(updateInterval: 10).intervalOrDefault, 5, accuracy: 1e-9)
        XCTAssertEqual(ScopePanelSettings(updateInterval: 0).intervalOrDefault, 0.25, accuracy: 1e-9)
        let data = try JSONEncoder().encode(ScopePanelSettings(visible: [.vectorscope, .parade], followPlayhead: false, updateInterval: 0.5))
        let back = try JSONDecoder().decode(ScopePanelSettings.self, from: data)
        XCTAssertEqual(back.visible, [.vectorscope, .parade])
        XCTAssertFalse(back.followPlayhead)
    }

    // MARK: - 3d ショットマッチ

    private func threeClipProject() throws -> Project {
        let json = """
        {"formatVersion":2,"tracks":[
          {"id":"t0","name":"L1","clips":[
            {"id":"c1","type":"video","start":0,"duration":5,"src":"a.mp4"},
            {"id":"c2","type":"video","start":5,"duration":7,"src":"b.mp4","shotMatch":{"source":"previous","strength":0.8}},
            {"id":"c3","type":"video","start":12,"duration":3,"src":"c.mp4"}]},
          {"id":"t1","name":"L2","clips":[
            {"id":"c9","type":"video","start":0,"duration":5,"src":"d.mp4"}]}
        ]}
        """
        return try JSONDecoder().decode(Project.self, from: Data(json.utf8))
    }

    func testShotMatchNeighbors() throws {
        let p = try threeClipProject()
        let c2 = p.tracks[0].clips[1]
        let n = ShotMatch.neighbors(for: c2, in: p)
        XCTAssertEqual(n.previous?.id, "c1")
        XCTAssertEqual(n.next?.id, "c3")
        // 先頭の前・末尾の次は無い
        XCTAssertNil(ShotMatch.neighbors(for: p.tracks[0].clips[0], in: p).previous)
        XCTAssertNil(ShotMatch.neighbors(for: p.tracks[0].clips[2], in: p).next)
        // 別レイヤーのクリップは参照しない
        let c9 = p.tracks[1].clips[0]
        XCTAssertNil(ShotMatch.neighbors(for: c9, in: p).previous)
        XCTAssertNil(ShotMatch.neighbors(for: c9, in: p).next)
    }

    func testShotMatchReferenceClipFollowsSource() throws {
        let p = try threeClipProject()
        let c2 = p.tracks[0].clips[1]
        XCTAssertEqual(ShotMatch.referenceClip(for: c2, in: p)?.id, "c1")
        // next に変えると次のショット
        var p2 = p
        p2.tracks[0].clips[1].shotMatch?.source = "next"
        XCTAssertEqual(ShotMatch.referenceClip(for: p2.tracks[0].clips[1], in: p2)?.id, "c3")
        // 未知の source 文字列は previous として扱い、文字列自体は残る
        var p3 = p
        p3.tracks[0].clips[1].shotMatch?.source = "sideways"
        XCTAssertEqual(ShotMatch.referenceClip(for: p3.tracks[0].clips[1], in: p3)?.id, "c1")
        XCTAssertEqual(p3.tracks[0].clips[1].shotMatch?.source, "sideways")
        // 設定が無いクリップは参照先なし
        XCTAssertNil(ShotMatch.referenceClip(for: p.tracks[0].clips[0], in: p))
    }

    func testShotMatchSettingsRoundTrip() throws {
        let p = try threeClipProject()
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let once = try enc.encode(p)
        let back = try JSONDecoder().decode(Project.self, from: once)
        XCTAssertEqual(back.tracks[0].clips[1].shotMatch, ShotMatchSettings(source: "previous", strength: 0.8))
        XCTAssertEqual(once, try enc.encode(back))
    }

    func testShotMatchCubeData() {
        let src = ColorTransfer.Stats(mean: [0.5, 0.5, 0.5], std: [0.1, 0.1, 0.1])
        let ref = ColorTransfer.Stats(mean: [0.6, 0.4, 0.5], std: [0.2, 0.2, 0.2])
        let a = ShotMatch.cubeData(src: src, ref: ref, strength: 1)
        let b = ShotMatch.cubeData(src: src, ref: ref, strength: 1)
        XCTAssertEqual(a, b) // 決定的
        XCTAssertEqual(a.count, 32 * 32 * 32 * 4 * 4)
        // strength 0 は恒等(黒は黒、白は白)
        let id = ShotMatch.cubeData(src: src, ref: ref, strength: 0)
        let floats = id.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        XCTAssertEqual(floats.count, 32 * 32 * 32 * 4)
        XCTAssertEqual(floats[0], 0, accuracy: 1e-6)
        XCTAssertEqual(floats[1], 0, accuracy: 1e-6)
        XCTAssertEqual(floats[2], 0, accuracy: 1e-6)
        XCTAssertEqual(floats[3], 1, accuracy: 1e-6)
        let last = ((31 * 32 + 31) * 32 + 31) * 4
        XCTAssertEqual(floats[last], 1, accuracy: 1e-6)
        XCTAssertEqual(floats[last + 1], 1, accuracy: 1e-6)
        XCTAssertEqual(floats[last + 2], 1, accuracy: 1e-6)
    }
}

final class ScopeRefreshGateReviewTests: XCTestCase {
    func testInvalidateForcesRecomputeAndClockRewindDoesNotStall() {
        var g = ScopeRefreshGate(interval: 0.25)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(g.shouldRecompute(now: t0))
        XCTAssertFalse(g.shouldRecompute(now: t0.addingTimeInterval(0.1)))
        g.invalidate()
        XCTAssertTrue(g.shouldRecompute(now: t0.addingTimeInterval(0.11)))
        XCTAssertTrue(g.shouldRecompute(now: t0.addingTimeInterval(-50)))
    }
}
