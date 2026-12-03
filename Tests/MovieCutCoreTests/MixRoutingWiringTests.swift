import XCTest
import AVFoundation
@testable import MovieCutCore

/// 第7波 配線: バス・センド・トラックFX・オートメーションが `AudioMixer.mixdownDetailed` に効くこと。
final class MixRoutingWiringTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mixrouting-tests-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func project(volume: Double? = nil, edit: (inout Track, inout Project) -> Void = { _, _ in }) throws -> Project {
        let u = tmp.appendingPathComponent("a-\(UUID().uuidString).wav")
        try AudioFixture.writeSine(u, segments: [(1, 0.2)])
        var c = Clip(); c.type = .audio; c.src = u.path; c.start = 0; c.duration = 1
        var t = Track(name: "L0"); t.clips = [c]; t.volume = volume
        var p = Project()
        edit(&t, &p)
        p.tracks = [t]
        return p
    }

    func peak(_ p: Project) throws -> Float {
        let out = tmp.appendingPathComponent("mix-\(UUID().uuidString).caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: out)
        return try AudioFixture.peak(out, from: 0.1, to: 0.9)
    }

    func testBaselineWithoutRoutingIsUnchanged() throws {
        let p = try project()
        XCTAssertFalse(MixerRouting.needsRouting(p.tracks[0], in: p))
        XCTAssertEqual(MixerRouting.cacheToken(in: p), "")
        XCTAssertEqual(try peak(p), 0.2, accuracy: 0.01)
    }

    func testOutputBusGainAppliesOnceAndDoesNotDoubleApplyTrackVolume() throws {
        let p = try project(volume: 0.5) { t, p in
            let b = MixerBus(id: "b1", name: "BGM", gain: 0.5)
            p.mixerBuses = [b]
            t.outputBusId = "b1"
        }
        // トラック音量 0.5 × バス 0.5 = 0.25 倍(0.2 → 0.05)。トラック音量が二重に掛かると 0.0125 になる
        XCTAssertEqual(try peak(p), 0.05, accuracy: 0.005)
    }

    func testUnknownOutputBusGoesDirectToMaster() throws {
        let p = try project { t, _ in t.outputBusId = "nope" }
        XCTAssertFalse(MixerRouting.needsRouting(p.tracks[0], in: p))
        XCTAssertEqual(try peak(p), 0.2, accuracy: 0.01)
        XCTAssertFalse(MixerRouting.problems(in: p).isEmpty)
    }

    func testSendAddsBusSignalAndUnknownSendIsDropped() throws {
        let p = try project { t, p in
            p.mixerBuses = [MixerBus(id: "fx", name: "FX")]
            t.busSends = [BusSend(busId: "fx", level: 0.5), BusSend(busId: "ghost", level: 1)]
        }
        // マスター直行 1.0 + センド 0.5 = 1.5 倍(0.3)。未知バスのセンドは落ちる
        XCTAssertEqual(try peak(p), 0.3, accuracy: 0.01)
    }

    func testPreFaderSendIgnoresTrackVolume() throws {
        let p = try project(volume: 0.5) { t, p in
            p.mixerBuses = [MixerBus(id: "fx", name: "FX")]
            t.busSends = [BusSend(busId: "fx", level: 1, preFader: true)]
        }
        // 本線 0.5 + プリフェーダーのセンド 1.0 = 1.5 倍(0.3)。ポストなら 0.5 + 0.5 = 0.2
        XCTAssertEqual(try peak(p), 0.3, accuracy: 0.01)
    }

    func testAutomationReplacesTrackVolumeInsteadOfMultiplying() throws {
        let p = try project(volume: 0.5) { t, _ in
            t.trackAutomation = [TrackAutomation.volumeKey: [Keyframe(t: 0, v: 1), Keyframe(t: 1, v: 1)]]
        }
        // 置き換え: 1.0 倍(0.2)。乗算なら 0.1
        XCTAssertEqual(try peak(p), 0.2, accuracy: 0.01)
    }

    func testAutomationRampFollowsProjectTime() throws {
        let p = try project { t, _ in
            t.trackAutomation = [TrackAutomation.volumeKey: [Keyframe(t: 0, v: 0), Keyframe(t: 1, v: 1)]]
        }
        let out = tmp.appendingPathComponent("ramp.caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: out)
        let early = try AudioFixture.peak(out, from: 0.05, to: 0.2)
        let late = try AudioFixture.peak(out, from: 0.8, to: 0.95)
        XCTAssertLessThan(early, 0.06)
        XCTAssertGreaterThan(late, 0.14)
    }

    func testTrackFxLimiterCapsLayer() throws {
        let p = try project { t, _ in
            var fx = AudioFx(); fx.limiter = -20
            t.trackFx = fx
        }
        XCTAssertLessThan(try peak(p), 0.12)
    }

    func testCacheTokenChangesWithRouting() throws {
        var p = try project { t, p in
            p.mixerBuses = [MixerBus(id: "b1", name: "A", gain: 0.5)]
            t.outputBusId = "b1"
        }
        let a = MixerRouting.cacheToken(in: p)
        XCTAssertFalse(a.isEmpty)
        p.mixerBuses = [MixerBus(id: "b1", name: "A", gain: 0.6)]
        XCTAssertNotEqual(a, MixerRouting.cacheToken(in: p))
    }
}
