import XCTest
@testable import MovieCutCore

/// 位置合わせガイド（マッチカット支援。仕様 06）の Core テスト。
/// G-01〜G-05 は App 側の表示・書き出しの話なので、ここでは保存（S-01〜S-03）と
/// ずれ表示・補正の計算（A-01〜A-05 の土台）を固定する。
final class MatchGuideTests: XCTestCase {

    private func sampleGuide() -> MatchGuide {
        var g = MatchGuide()
        g.referenceClipId = "clipA"
        g.referenceTime = 12.5
        g.imageBase64 = "aGVsbG8="   // "hello"
        g.verticalLines = [0.25, 0.75]
        g.horizontalLines = [0.5]
        g.subjectBox = MatchGuideBox(cx: 0.5, cy: 0.45, w: 0.3, h: 0.55)
        return g
    }

    // MARK: 保存と互換（S-01〜S-03）

    func testGuideRoundTripThroughProject() throws {
        var p = Project()
        p.matchGuide = sampleGuide()
        let data = try p.encoded()
        let json = String(data: data, encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("\"matchGuide\""), "ガイドがあるときだけキーが書かれる")
        let back = try Project.decode(from: data)
        XCTAssertEqual(back.matchGuide, sampleGuide())
    }

    func testNoGuideWritesNoKey() throws {
        let p = Project()
        let data = try p.encoded()
        let json = String(data: data, encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("matchGuide"), "未設定のプロジェクトは従来と完全一致（キーを書かない）")
        let back = try Project.decode(from: data)
        XCTAssertNil(back.matchGuide)
    }

    func testGuideSurvivesReferenceClipRemoval() throws {
        // S-02: 基準クリップを消しても、ガイド（静止画・線・枠）はそのまま残る
        var p = Project()
        var t = Track(name: "映像")
        var c = Clip(); c.id = "clipA"; c.type = .video; c.start = 10; c.duration = 5
        t.clips = [c]
        p.tracks = [t]
        p.matchGuide = sampleGuide()
        p.tracks[0].clips.removeAll()
        let back = try Project.decode(from: p.encoded())
        XCTAssertEqual(back.matchGuide, sampleGuide())
        XCTAssertEqual(back.matchGuide?.imageBase64, "aGVsbG8=")
    }

    func testBrokenGuideTypeIsSalvagedNotDropped() throws {
        // S-03: matchGuide が型違い（文字列）でも、捨てずに書き戻される
        var p = Project()
        let data = try p.encoded()
        var root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        root["matchGuide"] = "broken"
        let broken = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        let back = try Project.decode(from: broken)
        XCTAssertNil(back.matchGuide)
        let rewritten = String(data: try back.encoded(), encoding: .utf8) ?? ""
        XCTAssertTrue(rewritten.contains("\"matchGuide\""), "型違いの値は extra 経由で書き戻される")
        XCTAssertTrue(rewritten.contains("broken"))
    }

    func testUnknownKeysInsideGuideAreKept() throws {
        var p = Project()
        p.matchGuide = sampleGuide()
        let data = try p.encoded()
        var root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var g = root["matchGuide"] as! [String: Any]
        g["futureGuideKey"] = "keep-me"
        root["matchGuide"] = g
        let withFuture = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        let back = try Project.decode(from: withFuture)
        XCTAssertNotNil(back.matchGuide)
        let rewritten = String(data: try back.encoded(), encoding: .utf8) ?? ""
        XCTAssertTrue(rewritten.contains("futureGuideKey"), "ガイド内の未知キーも書き戻される")
        XCTAssertTrue(rewritten.contains("keep-me"))
    }

    func testGuideNormalizationCapsLines() {
        var g = MatchGuide()
        g.verticalLines = [0.9, 0.1, 0.5, 0.3, 0.7, 0.2]   // 6 本 → 4 本まで、昇順
        g.horizontalLines = [-1, 0.5, 2]                       // 範囲外は 0〜1 に収める
        let n = g.normalized
        XCTAssertEqual(n.verticalLines, [0.1, 0.2, 0.3, 0.5])
        XCTAssertEqual(n.horizontalLines, [0, 0.5, 1])
    }

    // MARK: ずれ表示（A-02）

    func testOffsetMath() {
        let guide = MatchGuideBox(cx: 0.5, cy: 0.5, w: 0.3, h: 0.5)
        let target = MatchGuideBox(cx: 0.6, cy: 0.4, w: 0.45, h: 0.75)
        let o = MatchGuideMath.offset(target: target, guide: guide)
        XCTAssertEqual(o.dxPercent, 10, accuracy: 1e-9)
        XCTAssertEqual(o.dyPercent, -10, accuracy: 1e-9)
        XCTAssertEqual(o.sizeRatio, 1.5, accuracy: 1e-9)
    }

    // MARK: 補正（A-03 / A-04）

    func testCorrectionAlignsTargetToGuide() {
        // クリップ中心 (0.4, 0.6)、拡大 1。対象枠の中心 (0.6, 0.4)・幅 0.45 を、基準 (0.5, 0.5)・幅 0.3 へ
        let corr = MatchGuideMath.correction(clipX: 0.4, clipY: 0.6, clipScale: 1,
                                             target: MatchGuideBox(cx: 0.6, cy: 0.4, w: 0.45, h: 0.75),
                                             guide: MatchGuideBox(cx: 0.5, cy: 0.5, w: 0.3, h: 0.5))
        let c = try! XCTUnwrap(corr)
        XCTAssertEqual(c.scale, 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(c.x, 0.5 - (2.0 / 3.0) * 0.2, accuracy: 1e-9)
        XCTAssertEqual(c.y, 0.5 - (2.0 / 3.0) * (-0.2), accuracy: 1e-9)
        // 補正後の対象枠中心が基準の中心に一致すること（一次の関係で検算）
        let r = c.scale / 1.0
        XCTAssertEqual(c.x + r * (0.6 - 0.4), 0.5, accuracy: 1e-9)
        XCTAssertEqual(c.y + r * (0.4 - 0.6), 0.5, accuracy: 1e-9)
    }

    func testCorrectionRejectsDegenerateTarget() {
        XCTAssertNil(MatchGuideMath.correction(clipX: 0.5, clipY: 0.5, clipScale: 1,
                                               target: MatchGuideBox(cx: 0.5, cy: 0.5, w: 0, h: 0.5),
                                               guide: MatchGuideBox()))
        XCTAssertNil(MatchGuideMath.correction(clipX: .nan, clipY: 0.5, clipScale: 1,
                                               target: MatchGuideBox(), guide: MatchGuideBox()))
    }

    func testAlignStaticClip() {
        var clip = Clip(); clip.type = .video; clip.start = 10; clip.duration = 5
        clip.x = 0.4; clip.y = 0.6; clip.scale = 1; clip.rotation = 30
        var guide = MatchGuide()
        guide.subjectBox = MatchGuideBox(cx: 0.5, cy: 0.5, w: 0.3, h: 0.5)
        let ok = MatchGuideEditing.align(&clip, to: guide,
                                         targetBox: MatchGuideBox(cx: 0.6, cy: 0.4, w: 0.45, h: 0.75),
                                         atProjectTime: 12)
        XCTAssertTrue(ok)
        XCTAssertEqual(clip.scale ?? 0, 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(clip.x ?? 0, 0.5 - (2.0 / 3.0) * 0.2, accuracy: 1e-9)
        XCTAssertEqual(clip.y ?? 0, 0.5 + (2.0 / 3.0) * 0.2, accuracy: 1e-9)
        XCTAssertEqual(clip.rotation, 30, "回転には触らない（A-04）")
        XCTAssertTrue(clip.keyframes.isEmpty, "キーが無い項目は静的な値のまま")
        // 補正後にずれが 0 になる（対象枠は補正後の描画で基準へ移る）
        let after = MatchGuideBox(cx: (clip.x ?? 0) + (clip.scale ?? 1) * (0.6 - 0.4),
                                  cy: (clip.y ?? 0) + (clip.scale ?? 1) * (0.4 - 0.6),
                                  w: 0.45 * (clip.scale ?? 1), h: 0.75 * (clip.scale ?? 1))
        let o = MatchGuideMath.offset(target: after, guide: guide.subjectBox)
        XCTAssertEqual(o.dxPercent, 0, accuracy: 1e-7)
        XCTAssertEqual(o.dyPercent, 0, accuracy: 1e-7)
        XCTAssertEqual(o.sizeRatio, 1, accuracy: 1e-7)
    }

    func testAlignKeyframedClipWritesKeyAtTime() {
        // A-05: x と scale にキーがある。y は静的。時刻 12（クリップ内 2 秒）のキーだけが補正される
        var clip = Clip(); clip.type = .video; clip.start = 10; clip.duration = 10
        clip.x = 0.4; clip.y = 0.6; clip.scale = 1
        clip.keyframes = [
            "x": [Keyframe(t: 0, v: 0.4), Keyframe(t: 5, v: 0.8)],
            "scale": [Keyframe(t: 0, v: 1), Keyframe(t: 5, v: 2)],
        ]
        var guide = MatchGuide()
        guide.subjectBox = MatchGuideBox(cx: 0.5, cy: 0.5, w: 0.3, h: 0.5)
        // クリップ内 2 秒での animated 値: x = 0.4 + (0.8-0.4)*(2/5) = 0.56、scale = 1.4
        let ok = MatchGuideEditing.align(&clip, to: guide,
                                         targetBox: MatchGuideBox(cx: 0.7, cy: 0.5, w: 0.42, h: 0.7),
                                         atProjectTime: 12)
        XCTAssertTrue(ok)
        let xk = clip.keyframes["x"] ?? []
        XCTAssertEqual(xk.count, 3, "2 秒にキーが足される")
        XCTAssertEqual(xk.map(\.t), [0, 2, 5])
        // 補正: r = 0.3/0.42 = 5/7。新しい x(2) = 0.5 - (5/7)*(0.7-0.56) = 0.4
        XCTAssertEqual(xk[1].v, 0.4, accuracy: 1e-9)
        XCTAssertEqual(xk[0].v, 0.4, "他の時刻のキーは変えない")
        XCTAssertEqual(xk[2].v, 0.8, "他の時刻のキーは変えない")
        let sk = clip.keyframes["scale"] ?? []
        XCTAssertEqual(sk.count, 3)
        XCTAssertEqual(sk[1].v, 1.4 * 5.0 / 7.0, accuracy: 1e-9)
        XCTAssertNil(clip.keyframes["y"], "y はキーが無いので静的な値のまま")
        // y の補正: 0.5 - (5/7) * (0.5 - 0.6) = 0.5 + (5/7) * 0.1（被写体が基準の中心へ来るよう中心が動く）
        XCTAssertEqual(clip.y ?? 0, 0.5 + (5.0 / 7.0) * 0.1, accuracy: 1e-9)
        // その時刻での値で対象枠を移すと基準に一致する
        let nx = Animation.value(of: "x", in: clip, at: 2)
        let ns = Animation.value(of: "scale", in: clip, at: 2)
        XCTAssertEqual(nx + ns / 1.4 * (0.7 - 0.56), 0.5, accuracy: 1e-9)
    }

    func testAlignOutsideClipRangeFails() {
        var clip = Clip(); clip.type = .video; clip.start = 10; clip.duration = 5
        clip.x = 0.4
        let before = clip
        XCTAssertFalse(MatchGuideEditing.align(&clip, to: MatchGuide(), targetBox: MatchGuideBox(), atProjectTime: 20))
        XCTAssertEqual(clip, before, "範囲外ではクリップを変えない")
    }
}
