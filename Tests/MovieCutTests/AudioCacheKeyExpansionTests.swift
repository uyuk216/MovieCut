import XCTest
import MovieCutCore
@testable import MovieCut

/// A01: 再生ミックスのキャッシュ鍵は、ミキサーと同じ展開(入れ子・トラックミキサー・
/// チャンネル選択・無効化)を反映しなければならない。
final class AudioCacheKeyExpansionTests: XCTestCase {
    private let dates: (String) -> Date? = { _ in nil }

    private func audioClip(_ id: String, src: String = "/a.wav") -> Clip {
        var c = Clip(); c.id = id; c.type = .audio; c.src = src; c.start = 0; c.duration = 3
        return c
    }

    func testKeyChangesWhenNestedClipMoves() {
        var inner = Track(); inner.clips = [audioClip("n")]
        var comp = Clip(); comp.type = .compound; comp.start = 0; comp.duration = 3; comp.tracks = [inner]
        var top = Track(); top.clips = [comp]
        var p = Project(); p.tracks = [top]
        let k1 = AudioCacheKey.make(for: p, fileDate: dates)
        var inner2 = Track(); var moved = audioClip("n"); moved.start = 1; inner2.clips = [moved]
        var comp2 = comp; comp2.tracks = [inner2]
        var top2 = Track(); top2.clips = [comp2]
        var p2 = Project(); p2.tracks = [top2]
        XCTAssertNotEqual(k1, AudioCacheKey.make(for: p2, fileDate: dates), "複合内の音の移動で鍵が変わる")
    }

    /// マルチカムクリップ: 音声アングルを変えると鳴る素材が変わるので、鍵も変わる(書き出しとプレビューの食い違い防止)。
    private func multicamClip(audio: Int, sync: Double = 0.5, offset: Double = 1) -> Clip {
        func cam(_ src: String) -> Clip {
            var c = Clip(); c.id = src; c.type = .video; c.src = src; c.duration = 3; c.srcDuration = 10
            return c
        }
        let angles = [MulticamAngle(name: "カメラ1", clip: cam("/m/a.mp4"), syncOffset: 0),
                      MulticamAngle(name: "カメラ2", clip: cam("/m/b.mp4"), syncOffset: sync)]
        var c = Clip(); c.id = "mc"; c.type = .video; c.src = "/m/a.mp4"; c.start = 0; c.duration = 3; c.offset = offset; c.srcDuration = 10
        c.multicam = MulticamClipInfo(angles: angles, activeAngle: 0, audioAngle: audio)
        return c
    }

    func testKeyChangesWhenMulticamAudioAngleChanges() {
        var t0 = Track(); t0.clips = [multicamClip(audio: 0)]
        var p0 = Project(); p0.tracks = [t0]
        var t1 = Track(); t1.clips = [multicamClip(audio: 1)]
        var p1 = Project(); p1.tracks = [t1]
        XCTAssertNotEqual(AudioCacheKey.make(for: p0, fileDate: dates), AudioCacheKey.make(for: p1, fileDate: dates), "音声アングルを変えたら鍵が変わる")
        XCTAssertEqual(AudioCacheKey.make(for: p1, fileDate: dates), AudioCacheKey.make(for: p1, fileDate: dates))
    }

    func testKeyIgnoresMulticamClipWhoseAudioAngleCannotBeResolved() {
        // 音声アングルの素材が頭より前から足りない(解決できない)クリップは鳴らないので、鍵には入らない
        var t = Track(); t.clips = [multicamClip(audio: 1, sync: -0.5, offset: 0.2)]
        var p = Project(); p.tracks = [t]
        XCTAssertEqual(AudioCacheKey.make(for: p, fileDate: dates), AudioCacheKey.make(for: Project(), fileDate: dates))
    }

    func testKeyChangesWithTrackVolumeAndChannelModeAndDisable() {
        var t = Track(); t.clips = [audioClip("a")]
        var p = Project(); p.tracks = [t]
        let k0 = AudioCacheKey.make(for: p, fileDate: dates)

        var pVol = p; pVol.tracks[0].volume = 0.5
        XCTAssertNotEqual(k0, AudioCacheKey.make(for: pVol, fileDate: dates), "トラック音量で鍵が変わる")

        var pCh = p; pCh.tracks[0].clips[0].channelMode = .center
        XCTAssertNotEqual(k0, AudioCacheKey.make(for: pCh, fileDate: dates), "チャンネル選択で鍵が変わる")

        var pOff = p; pOff.tracks[0].clips[0].disabled = true
        XCTAssertNotEqual(k0, AudioCacheKey.make(for: pOff, fileDate: dates), "無効化で鍵が変わる")
    }

    /// 第6波 A-5: ランプで音程を保つを切り替えると描き方が変わるので、鍵も変わる。
    func testKeyChangesWithRampKeepPitch() {
        var c = audioClip("r"); c.speedRamp = [SpeedKey(t: 0, v: 1), SpeedKey(t: 3, v: 2)]
        var t = Track(); t.clips = [c]
        var p = Project(); p.tracks = [t]
        let k1 = AudioCacheKey.make(for: p, fileDate: dates)
        p.tracks[0].clips[0].rampKeepPitch = true
        XCTAssertNotEqual(k1, AudioCacheKey.make(for: p, fileDate: dates))
    }
}
