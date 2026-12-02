import XCTest
import AVFoundation
@testable import MovieCutCore

/// 第7波 配線: AU の描画ホスト(実在の Apple 純正 AU を開き、音を処理し、パラメータ・状態を保存/復元する)。
final class AUHostRenderTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("auhost-tests-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// Apple 純正の AUDelay。入っていない Mac ではこのテストは飛ばす
    let delay = AUComponentIdentity(type: "aufx", subtype: "dely", manufacturer: "appl")

    func openDelay() throws -> AUUnitInstance {
        do { return try AUUnitInstance.open(delay) } catch { throw XCTSkip("AUDelay を開けない環境: \(error)") }
    }

    func testAvailabilityIsRenderAvailable() {
        XCTAssertTrue(AUHostAvailability.current.canProcessAudio)
        XCTAssertEqual(AudioFx.AUSlot(identity: delay).processingStatus, AUProcessingStatus.renderAvailable)
    }

    func testRealDelayProcessesAudioAndDiffersFromBypass() throws {
        _ = try openDelay()
        let proc = AUEffectProvider.processor(identity: delay, sampleRate: 48000, params: ["0": 100, "1": 0.25, "2": 0], stateData: nil)
        XCTAssertTrue(proc is AUProcessor, "実処理器になる: \(type(of: proc))")
        let n = 48000
        var l = (0..<n).map { Float(sin(Double($0) * 0.05)) * 0.5 }, r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in proc.process(left: lp.baseAddress!, right: rp.baseAddress!, frames: n) } }
        // 湿り 100%・0.25 秒遅れ: 最初の 0.2 秒は(ほぼ)無音、0.4 秒以降は音が出る
        XCTAssertLessThan(l[0..<9600].map { abs($0) }.max() ?? 1, 0.05)
        XCTAssertGreaterThan(l[19200..<n].map { abs($0) }.max() ?? 0, 0.3)
        XCTAssertEqual((proc as? AUProcessor)?.failedBlocks, 0)
    }

    func testStateSaveAndRestoreAndParameters() throws {
        let a = try openDelay()
        let params = try a.parameterList
        XCTAssertFalse(params.isEmpty, "パラメータ一覧が取れる")
        try a.setParameterValue(id: 1, value: 0.37)
        XCTAssertEqual(try a.parameterValue(id: 1), 0.37, accuracy: 1e-4)
        let state = try a.saveState()
        XCTAssertFalse(state.isEmpty)
        // 別のインスタンスへ復元すると、同じ値になる
        let b = try AUUnitInstance.open(delay)
        try b.restoreState(state)
        XCTAssertEqual(try b.parameterValue(id: 1), 0.37, accuracy: 1e-4)
        // 壊れた状態は断る
        XCTAssertThrowsError(try b.restoreState(Data([1, 2, 3])))
    }

    func testMissingPluginFallsBackToBypass() {
        let proc = AUEffectProvider.processor(identity: AUComponentIdentity(type: "aufx", subtype: "zzzz", manufacturer: "zzzz"),
                                              sampleRate: 48000, params: nil, stateData: nil)
        XCTAssertTrue(proc is BypassAudioEffectProcessor)
    }

    func testMixerAppliesAUSlotOnClip() throws {
        _ = try openDelay()
        let u = tmp.appendingPathComponent("a.wav")
        try AudioFixture.writeSine(u, segments: [(1, 0.4)])
        func peak(_ withAU: Bool) throws -> (early: Float, late: Float) {
            var c = Clip(); c.type = .audio; c.src = u.path; c.start = 0; c.duration = 1
            if withAU {
                var fx = AudioFx()
                fx.au = [AudioFx.AUSlot(identity: delay, name: "Delay", params: ["0": 100, "1": 0.25, "2": 0])]
                c.audioFx = fx
            }
            var t = Track(name: "t"); t.clips = [c]
            var p = Project(); p.tracks = [t]
            let out = tmp.appendingPathComponent("m-\(UUID().uuidString).caf")
            _ = try AudioMixer.mixdownDetailed(project: p, to: out)
            return (try AudioFixture.peak(out, from: 0.02, to: 0.2), try AudioFixture.peak(out, from: 0.5, to: 0.9))
        }
        let dry = try peak(false), wet = try peak(true)
        XCTAssertGreaterThan(dry.early, 0.3)      // AU なしは頭から鳴る
        XCTAssertLessThan(wet.early, 0.08)         // AU(遅れ 0.25 秒・湿り 100%)は頭が無音
        XCTAssertGreaterThan(wet.late, 0.2)        // 遅れて鳴る
    }

    func testAUTokenIsInRoutingCacheKey() {
        var fx = AudioFx(); fx.au = [AudioFx.AUSlot(identity: delay, params: ["1": 0.25])]
        var t = Track(name: "t"); t.trackFx = fx
        var p = Project(); p.tracks = [t]
        let a = MixerRouting.cacheToken(in: p)
        XCTAssertTrue(MixerRouting.needsRouting(t, in: p))
        fx.au = [AudioFx.AUSlot(identity: delay, params: ["1": 0.5])]
        p.tracks[0].trackFx = fx
        XCTAssertNotEqual(a, MixerRouting.cacheToken(in: p))
    }
}
