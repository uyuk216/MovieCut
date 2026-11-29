import XCTest
@testable import MovieCutCore

/// V7 拍パルス・シェイクの自動生成(純粋な計算)。
final class BeatKeyframeTests: XCTestCase {
    private func clip(start: Double = 0, dur: Double = 4, type: ClipType = .image) -> Clip {
        var c = Clip(); c.id = "a"; c.type = type; c.start = start; c.duration = dur
        c.src = "/tmp/none.png"
        return c
    }
    /// 120 BPM = 0.5 秒ごと。
    private var grid120: BeatGrid { BeatGrid(bpm: 120, beats: (0..<8).map { Double($0) * 0.5 }, confidence: 0.9) }

    // MARK: 拍パルス

    func testPulseKeysPeakOnBeatAndReturnBetween() {
        var c = clip(start: 10, dur: 4)
        let beats = BeatKeyframes.relativeBeats(projectTimes: BeatDetector.projectTimes(grid120, clip: c), clip: c)
        XCTAssertEqual(beats, [0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5])
        guard case .applied = BeatKeyframes.applyPulse(to: &c, beats: beats, options: .init(strength: 0.2)) else { return XCTFail() }
        for b in beats {
            XCTAssertEqual(Animation.value(of: "scale", in: c, at: b), 1.2, accuracy: 1e-9, "拍 \(b) で最大")
            XCTAssertEqual(Animation.value(of: "scale", in: c, at: b + 0.25), 1, accuracy: 1e-9, "中点で元に戻る")
            if b > 0 { XCTAssertEqual(Animation.value(of: "scale", in: c, at: b - 0.04), 1, accuracy: 1e-9, "拍の手前は元の値") }
        }
        // 拍の途中は元と最大のあいだ
        let mid = Animation.value(of: "scale", in: c, at: 0.1)
        XCTAssertTrue(mid > 1 && mid < 1.2)
        let ks = c.keyframes["scale"]!
        XCTAssertEqual(ks, ks.sorted { $0.t < $1.t })
        XCTAssertTrue(ks.allSatisfy { $0.t >= 0 && $0.t <= c.duration })
        XCTAssertNil(c.keyframes["rotation"]); XCTAssertNil(c.keyframes["opacity"])
    }

    /// 拍が開始のごく近く(丸めると 0 になる位置)でも、キーの時刻が重複しない。
    func testPulseBeatJustAfterStartHasNoDuplicateKeyTimes() {
        var c = clip()
        BeatKeyframes.applyPulse(to: &c, beats: [1e-7, 1], options: .init(strength: 0.2, rotationDegrees: 3, opacityDip: 0.3))
        for key in ["scale", "rotation", "opacity"] {
            let ts = c.keyframes[key]!.map(\.t)
            XCTAssertEqual(ts.count, Set(ts).count, "\(key) に重複した時刻")
            XCTAssertEqual(ts, ts.sorted())
        }
        XCTAssertEqual(Animation.value(of: "scale", in: c, at: 0), 1.2, accuracy: 1e-9, "頭の拍が勝つ")
    }

    /// 速度変更・逆再生でも、拍はタイムライン基準なのでキーは拍に合う。
    func testPulseKeysAlignOnSpeedChangedAndReversedClips() {
        for (speed, reverse) in [(2.0, false), (0.5, false), (1.0, true), (2.0, true)] {
            var c = clip(start: 10, dur: 2)
            c.speed = speed; c.reverse = reverse
            let beats = BeatKeyframes.relativeBeats(projectTimes: [10.5, 11, 11.5], clip: c)
            XCTAssertEqual(beats, [0.5, 1, 1.5])
            guard case .applied = BeatKeyframes.applyPulse(to: &c, beats: beats, options: .init(strength: 0.2)) else { return XCTFail() }
            for b in beats {
                XCTAssertEqual(Animation.value(of: "scale", in: c, at: b), 1.2, accuracy: 1e-9, "speed \(speed) reverse \(reverse) 拍 \(b)")
            }
            XCTAssertEqual(Animation.value(of: "scale", in: c, at: 0.25), 1, accuracy: 1e-9)
        }
    }

    func testPulseStrengthChangesPeak() {
        var a = clip(), b = clip()
        BeatKeyframes.applyPulse(to: &a, beats: [1], options: .init(strength: 0.1))
        BeatKeyframes.applyPulse(to: &b, beats: [1], options: .init(strength: 0.5))
        XCTAssertEqual(Animation.value(of: "scale", in: a, at: 1), 1.1, accuracy: 1e-9)
        XCTAssertEqual(Animation.value(of: "scale", in: b, at: 1), 1.5, accuracy: 1e-9)
    }

    func testPulseUsesStaticScaleAsRest() {
        var c = clip(); c.scale = 0.5
        BeatKeyframes.applyPulse(to: &c, beats: [1], options: .init(strength: 0.2))
        XCTAssertEqual(Animation.value(of: "scale", in: c, at: 0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(Animation.value(of: "scale", in: c, at: 1), 0.6, accuracy: 1e-9)
        XCTAssertEqual(Animation.value(of: "scale", in: c, at: 3), 0.5, accuracy: 1e-9)
    }

    func testPulseNeverWritesOutsideClip() {
        var c = clip(start: 10, dur: 2)
        // クリップの前後・ちょうど終わりの拍は捨てる(終わりは範囲の外)
        let beats = BeatKeyframes.relativeBeats(projectTimes: [9, 9.99, 10, 10.9, 11.99, 12, 13], clip: c)
        XCTAssertEqual(beats.count, 3)
        BeatKeyframes.applyPulse(to: &c, beats: beats)
        XCTAssertTrue(c.keyframes["scale"]!.allSatisfy { $0.t >= 0 && $0.t <= 2 })
        // 生の入力に範囲外が混じっても書かない
        var d = clip(dur: 2)
        BeatKeyframes.applyPulse(to: &d, beats: [-1, 0.5, 2, 5])
        XCTAssertTrue(d.keyframes["scale"]!.allSatisfy { $0.t >= 0 && $0.t <= 2 })
        XCTAssertEqual(Animation.value(of: "scale", in: d, at: 0.5), 1.15, accuracy: 1e-9)
    }

    func testPulseRotationAlternatesAndOpacityDips() {
        var c = clip(); c.opacity = 0.8
        BeatKeyframes.applyPulse(to: &c, beats: [0.5, 1.5, 2.5], options: .init(strength: 0.1, rotationDegrees: 4, opacityDip: 0.5))
        XCTAssertEqual(Animation.value(of: "rotation", in: c, at: 0.5), 4, accuracy: 1e-9)
        XCTAssertEqual(Animation.value(of: "rotation", in: c, at: 1.5), -4, accuracy: 1e-9)
        XCTAssertEqual(Animation.value(of: "rotation", in: c, at: 1.0), 0, accuracy: 1e-9)
        XCTAssertEqual(Animation.value(of: "opacity", in: c, at: 0.5), 0.4, accuracy: 1e-9)
        XCTAssertEqual(Animation.value(of: "opacity", in: c, at: 1.0), 0.8, accuracy: 1e-9)
    }

    func testPulseNoBeatsAndUnsupported() {
        var c = clip()
        XCTAssertEqual(BeatKeyframes.applyPulse(to: &c, beats: []), .noBeats)
        XCTAssertTrue(c.keyframes.isEmpty)
        var a = clip(type: .audio)
        XCTAssertEqual(BeatKeyframes.applyPulse(to: &a, beats: [1]), .unsupported)
        XCTAssertTrue(a.keyframes.isEmpty)
    }

    func testMarkerBeatsFromProject() {
        var p = Project.new()
        p.markers = [Marker(time: 3, name: "b"), Marker(time: 1, name: "a"), Marker(time: 3.001, name: "dup"), Marker(time: 20, name: "far")]
        let c = clip(start: 2, dur: 4)
        XCTAssertEqual(BeatKeyframes.markerBeats(in: p, clip: c), [1])
    }

    // MARK: 既存キーとの関係

    func testPulseReplacesOnlyTargetPropertiesKeepsOthers() {
        var c = clip()
        c.keyframes["scale"] = [Keyframe(t: 0, v: 1), Keyframe(t: 4, v: 3)]   // 置き換える
        c.keyframes["x"] = [Keyframe(t: 0, v: 0.4), Keyframe(t: 4, v: 0.6)]   // 触らない
        c.keyframes["rotation"] = [Keyframe(t: 0, v: 10), Keyframe(t: 4, v: 20)]  // 回転を指定しないので触らない
        BeatKeyframes.applyPulse(to: &c, beats: [1, 2])
        XCTAssertEqual(Animation.value(of: "scale", in: c, at: 4), 1, accuracy: 1e-9, "古いズームのキーは残らない")
        XCTAssertEqual(c.keyframes["x"]?.map(\.v), [0.4, 0.6])
        XCTAssertEqual(c.keyframes["rotation"]?.map(\.v), [10, 20])
        // もう一度かけても同じ(冪等)
        let once = c
        BeatKeyframes.applyPulse(to: &c, beats: [1, 2])
        XCTAssertEqual(c, once)
    }

    // MARK: シェイク

    func testShakeIsDeterministic() {
        let o = BeatKeyframes.ShakeOptions(amplitude: 0.03, rotationDegrees: 2, frequency: 24, decay: .none, seed: 7)
        var a = clip(), b = clip()
        BeatKeyframes.applyShake(to: &a, options: o)
        BeatKeyframes.applyShake(to: &b, options: o)
        XCTAssertEqual(a.keyframes, b.keyframes)
        XCTAssertFalse(a.keyframes["x"]!.isEmpty)
        // 種が違えば別の列、x と y は連動しない
        var c = clip()
        BeatKeyframes.applyShake(to: &c, options: .init(amplitude: 0.03, rotationDegrees: 2, frequency: 24, decay: .none, seed: 8))
        XCTAssertNotEqual(a.keyframes["x"], c.keyframes["x"])
        XCTAssertNotEqual(a.keyframes["x"]?.map(\.v), a.keyframes["y"]?.map(\.v))
    }

    func testShakeStaysWithinAmplitudeAndClip() {
        var c = clip(dur: 3); c.x = 0.5; c.y = 0.5
        BeatKeyframes.applyShake(to: &c, options: .init(amplitude: 0.04, rotationDegrees: 3, frequency: 30, seed: 1))
        for k in c.keyframes["x"]! { XCTAssertEqual(k.v, 0.5, accuracy: 0.04 + 1e-9); XCTAssertTrue(k.t >= 0 && k.t <= 3) }
        for k in c.keyframes["y"]! { XCTAssertEqual(k.v, 0.5, accuracy: 0.04 + 1e-9) }
        for k in c.keyframes["rotation"]! { XCTAssertEqual(k.v, 0, accuracy: 3 + 1e-9) }
        // 1 秒あたり 30 キー(+ 頭の 1 つ)
        XCTAssertEqual(c.keyframes["x"]!.count, 91)
        // 振れていること
        XCTAssertTrue(c.keyframes["x"]!.contains { abs($0.v - 0.5) > 0.01 })
    }

    func testShakeDecayWeakensLaterHalf() {
        var c = clip(dur: 4)
        BeatKeyframes.applyShake(to: &c, options: .init(amplitude: 0.1, frequency: 30, decay: .linear, seed: 3))
        let ks = c.keyframes["x"]!
        func peak(_ r: ClosedRange<Double>) -> Double { ks.filter { r.contains($0.t) }.map { abs($0.v - 0.5) }.max() ?? 0 }
        func rest(_ k: Keyframe) -> Double { abs(k.v - 0.5) }
        XCTAssertLessThanOrEqual(peak(2...4), peak(0...2))
        XCTAssertEqual(rest(ks.last!), 0, accuracy: 1e-9, "終わりでは 0")
        // 一定ならこの比較は崩れうるが、各キーは線形の包絡線以内
        for k in ks { XCTAssertLessThanOrEqual(rest(k), 0.1 * (1 - k.t / 4) + 1e-9) }
    }

    func testShakeCustomRangeEndsAtRest() {
        var c = clip(dur: 4)
        XCTAssertEqual(BeatKeyframes.applyShake(to: &c, options: .init(amplitude: 0.05, frequency: 10, seed: 2), start: 1, end: 2).isApplied, true)
        let ks = c.keyframes["x"]!
        XCTAssertEqual(ks.first!.t, 1, accuracy: 1e-9)
        XCTAssertEqual(ks.last!.t, 2, accuracy: 1e-9)
        XCTAssertEqual(ks.last!.v, 0.5, accuracy: 1e-9)
    }

    func testShakeGuards() {
        var c = clip()
        XCTAssertEqual(BeatKeyframes.applyShake(to: &c, options: .init(amplitude: 0, rotationDegrees: 0)), .unsupported)
        XCTAssertTrue(c.keyframes.isEmpty)
        var long = clip(dur: 600)
        XCTAssertEqual(BeatKeyframes.applyShake(to: &long, options: .init(amplitude: 0.02, frequency: 60)), .tooManyKeys)
        XCTAssertTrue(long.keyframes.isEmpty)
        var au = clip(type: .audio)
        XCTAssertEqual(BeatKeyframes.applyShake(to: &au), .unsupported)
    }

    func testShakeReplacesExistingXYKeepsScale() {
        var c = clip()
        c.keyframes["x"] = [Keyframe(t: 0, v: 0.1), Keyframe(t: 4, v: 0.9)]
        c.keyframes["scale"] = [Keyframe(t: 0, v: 1), Keyframe(t: 4, v: 2)]
        BeatKeyframes.applyShake(to: &c, options: .init(amplitude: 0.01, frequency: 10, seed: 0))
        XCTAssertTrue(c.keyframes["x"]!.allSatisfy { abs($0.v - 0.5) <= 0.01 + 1e-9 })
        XCTAssertEqual(c.keyframes["scale"]?.map(\.v), [1, 2])
        XCTAssertNil(c.keyframes["rotation"])
    }

    // MARK: 保存・復元

    func testGeneratedKeysRoundTripThroughProjectFile() throws {
        var c = clip()
        BeatKeyframes.applyPulse(to: &c, beats: [0, 1, 2], options: .init(strength: 0.25, rotationDegrees: 2))
        BeatKeyframes.applyShake(to: &c, options: .init(amplitude: 0.02, frequency: 12, seed: 5))
        var p = Project.new()
        p.tracks[0].clips = [c]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("beatkf-\(UUID().uuidString).ymproj")
        defer { try? FileManager.default.removeItem(at: url) }
        try p.encoded().write(to: url)
        let back = try Project.load(from: url).tracks[0].clips[0]
        XCTAssertEqual(back.keyframes, c.keyframes)
        // 通常のキーフレームとして編集・削除できる
        var e = back
        KeyframeEditing.clearAll(&e, at: 0)
        XCTAssertTrue(e.keyframes.isEmpty)
    }

    func testPresetsApplyAndNeedBeatsFlag() {
        for p in BeatKeyframePreset.allCases {
            var c = clip()
            let r = p.apply(to: &c, beats: p.needsBeats ? [0.5, 1.5] : [])
            XCTAssertTrue(r.isApplied, p.rawValue)
        }
        var c = clip()
        XCTAssertEqual(BeatKeyframePreset.pulseMedium.apply(to: &c, beats: []), .noBeats)
    }
}

private extension BeatKeyframes.Result {
    var isApplied: Bool { if case .applied = self { return true } else { return false } }
}
