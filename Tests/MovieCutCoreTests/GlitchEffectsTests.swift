import XCTest
import CoreGraphics
import CoreImage
@testable import MovieCutCore

/// RGBずらし・グリッチの検証。画素ごとに色が違う非対称パターンにかけ、ずれた画素を数値で確認する。
final class GlitchEffectsTests: XCTestCase {
    static let w = 40, h = 30
    let helper = MirrorEffectTests()

    func src() -> CGImage { helper.patternImage() }

    func run(_ kind: EffectKind, _ values: [String: Double], time: Double = 0) -> [UInt8] {
        let s = src()
        let fx = [ResolvedEffect(kind: kind, values: values, color: "#000000", time: time)]
        let bounds = CGRect(x: 0, y: 0, width: s.width, height: s.height)
        let out = EffectPipeline.apply(CIImage(cgImage: s), effects: fx, bounds: bounds, scale: 1)
        return helper.rgba(EffectPipeline.makeImage(out, from: bounds)!)
    }

    func ch(_ d: [UInt8], _ x: Int, _ y: Int, _ k: Int) -> Int {
        let cx = min(max(x, 0), Self.w - 1), cy = min(max(y, 0), Self.h - 1)
        return Int(d[(cy * Self.w + cx) * 4 + k])
    }

    // MARK: 仕様

    func testRegisteredWithLabelAndParams() {
        XCTAssertEqual(EffectKind.rgbShift.label, "RGBずらし")
        XCTAssertEqual(EffectKind.rgbShift.params.map(\.key), ["amount", "direction"])
        XCTAssertEqual(EffectKind.rgbShift.spec("amount")?.defaultValue, 0)
        XCTAssertEqual(EffectKind.glitch.label, "グリッチ")
        XCTAssertEqual(EffectKind.glitch.params.map(\.key), ["amount", "bands", "seed"])
        for k in ["RGBずらし", "グリッチ", "ずれ量（px）", "帯の数", "シード", "水平", "垂直"] { XCTAssertTrue(L10n.hasEnglish(k), k) }
        XCTAssertEqual(RGBShift.direction(value: 1), .vertical)
        XCTAssertEqual(RGBShift.direction(value: .nan), .horizontal)
    }

    // MARK: RGBずらし

    func testRGBShiftHorizontalMovesOnlyRedAndBlue() {
        let s = helper.rgba(src()), d = 5
        let o = run(.rgbShift, ["amount": Double(d), "direction": 0])
        for y in 0..<Self.h { for x in 0..<Self.w {
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 0) - ch(s, x - d, y, 0)), 1, "赤は右へ \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 1) - ch(s, x, y, 1)), 1, "緑は固定 \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 2) - ch(s, x + d, y, 2)), 1, "青は左へ \(x),\(y)")
            XCTAssertEqual(ch(o, x, y, 3), 255)
        } }
    }

    func testRGBShiftVerticalMovesOnlyRedAndBlue() {
        let s = helper.rgba(src()), d = 4
        let o = run(.rgbShift, ["amount": Double(d), "direction": 1])
        for y in 0..<Self.h { for x in 0..<Self.w {
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 0) - ch(s, x, y + d, 0)), 1, "赤は上へ(画面) \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 1) - ch(s, x, y, 1)), 1, "緑は固定 \(x),\(y)")
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, 2) - ch(s, x, y - d, 2)), 1, "青は下へ(画面) \(x),\(y)")
        } }
    }

    func testRGBShiftZeroIsIdentity() {
        XCTAssertTrue(EffectPipeline.isIdentity(.rgbShift) { $0 == "amount" ? 0 : 0 })
        let s = helper.rgba(src())
        XCTAssertEqual(run(.rgbShift, ["amount": 0, "direction": 0]), s)
        XCTAssertEqual(run(.rgbShift, ["amount": 0, "direction": 1]), s)
    }

    // MARK: グリッチ

    func testGlitchDeterministicSameTime() {
        let v: [String: Double] = ["amount": 8, "bands": 6, "seed": 3]
        XCTAssertEqual(run(.glitch, v, time: 1.25), run(.glitch, v, time: 1.25))
        XCTAssertNotEqual(run(.glitch, v, time: 1.25), run(.glitch, v, time: 1.5), "時刻が違えば帯のずれも変わる")
        XCTAssertNotEqual(run(.glitch, v, time: 1.25), run(.glitch, ["amount": 8, "bands": 6, "seed": 4], time: 1.25), "seed が違えば変わる")
        XCTAssertEqual(GlitchEffect.shifts(bands: 6, maxShift: 8, seed: 3, tick: 75), GlitchEffect.shifts(bands: 6, maxShift: 8, seed: 3, tick: 75))
        XCTAssertEqual(GlitchEffect.tick(atClipTime: 1.25), 75)
        XCTAssertEqual(GlitchEffect.tick(atClipTime: 3.0 / 60), 3, "刻みの境界で 1 つ手前に落ちない")
    }

    func testGlitchZeroIsIdentity() {
        XCTAssertTrue(EffectPipeline.isIdentity(.glitch) { _ in 0 })
        XCTAssertEqual(run(.glitch, ["amount": 0, "bands": 8, "seed": 1], time: 2), helper.rgba(src()))
    }

    func testGlitchBandsShiftByTheirOwnAmount() {
        let s = helper.rgba(src()), bands = 5, amount = 9.0, time = 0.7
        let dx = GlitchEffect.shifts(bands: bands, maxShift: amount, seed: 11, tick: GlitchEffect.tick(atClipTime: time))
        XCTAssertTrue(dx.contains { $0 != 0 })
        XCTAssertTrue(dx.allSatisfy { abs($0) <= 9 })
        let edges = GlitchEffect.rowEdges(height: Self.h, bands: bands)
        XCTAssertEqual(edges, [0, 6, 12, 18, 24, 30])
        let o = run(.glitch, ["amount": amount, "bands": Double(bands), "seed": 11], time: time)
        for i in 0..<bands { for y in edges[i]..<edges[i + 1] { for x in 0..<Self.w { for k in 0..<4 {
            XCTAssertLessThanOrEqual(abs(ch(o, x, y, k) - ch(s, x - dx[i], y, k)), 1, "帯\(i) 行\(y) 列\(x)")
        } } } }
    }

    func testGlitchTransparentHolesNotCreated() {
        let o = run(.glitch, ["amount": 30, "bands": 10, "seed": 5], time: 0.3)
        for i in stride(from: 3, to: o.count, by: 4) { XCTAssertEqual(o[i], 255) }
    }

    func testNoEffectClipPixelsUnchanged() {
        let s = src()
        let bounds = CGRect(x: 0, y: 0, width: s.width, height: s.height)
        let out = EffectPipeline.apply(CIImage(cgImage: s), effects: [], bounds: bounds, scale: 1)
        XCTAssertEqual(helper.rgba(EffectPipeline.makeImage(out, from: bounds)!), helper.rgba(s))
    }

    // MARK: 保存・復元・キーフレーム・時刻

    func testSaveRestoreRoundTripAndKeyframe() throws {
        var clip = Clip(); clip.type = .image; clip.src = "/a.png"
        var a = Effect(.rgbShift); a.params = ["amount": 12, "direction": 1]
        var g = Effect(.glitch); g.params = ["amount": 40, "bands": 16, "seed": 77]
        clip.effects = [a, g]
        clip.keyframes["fx.1.amount"] = [Keyframe(t: 0, v: 0), Keyframe(t: 1, v: 100)]
        var p = Project(); p.tracks = [Track(name: "t")]; p.tracks[0].clips = [clip]
        let p2 = try Project.decode(from: try p.encoded())
        XCTAssertEqual(p, p2)
        let r = p2.allClips[0]
        XCTAssertEqual(r.effects[0].kind, "rgbShift"); XCTAssertEqual(r.effects[0].params["amount"], 12); XCTAssertEqual(r.effects[0].params["direction"], 1)
        XCTAssertEqual(r.effects[1].kind, "glitch"); XCTAssertEqual(r.effects[1].params["bands"], 16); XCTAssertEqual(r.effects[1].params["seed"], 77)
        let mid = EffectPipeline.resolve(r, atClipTime: 0.5)
        XCTAssertEqual(mid.count, 2)
        XCTAssertEqual(mid[1].v("amount"), 50, accuracy: 1e-9)
        XCTAssertEqual(mid[1].time, 0.5, "グリッチには解決時の時刻が入る")
        XCTAssertEqual(mid[0].time, 0, "他のエフェクトは時刻を持たない(キャッシュの鍵を変えない)")
    }
}
