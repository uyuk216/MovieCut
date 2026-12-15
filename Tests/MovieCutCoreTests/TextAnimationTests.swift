import XCTest
@testable import MovieCutCore

/// 文字アニメーション拡張(入場・退場・ループ／単位ずらし／新種)の数値と保存形式の確認。
/// 仕様は ~/workspace/moviecut-specs/14-text-animation.md。
final class TextAnimationTests: XCTestCase {

    private func anim(_ kind: String, _ extra: [String: Any] = [:]) -> TextAnim {
        var d: [String: Any] = ["kind": kind]
        for (k, v) in extra { d[k] = v }
        return try! JSONDecoder().decode(TextAnim.self, from: JSONSerialization.data(withJSONObject: d))
    }

    private func dict(_ a: TextAnim) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as! [String: Any]
    }

    // MARK: 保存形式(新キーの往復・旧ファイル互換)

    func testNewKeysRoundTrip() throws {
        let a = anim("slide", ["duration": 0.8, "perChar": 0.05, "unit": "word", "direction": "right"])
        let back = try JSONDecoder().decode(TextAnim.self, from: JSONSerialization.data(withJSONObject: dict(a)))
        XCTAssertEqual(back, a)
        XCTAssertEqual(back.unit, "word")
        XCTAssertEqual(back.direction, "right")
        XCTAssertEqual(back.staggerUnit, .word)
        XCTAssertEqual(back.directionOrDefault, "right")
    }

    func testLegacyFileCompat() {
        // 旧ファイル: unit 無し + perChar 有り → 文字単位として読む
        let a = anim("fadeIn", ["perChar": 0.1])
        XCTAssertEqual(a.staggerUnit, .char)
        // 旧ファイル: unit 無し + perChar 無し → 全体
        let b = anim("fadeIn")
        XCTAssertNil(b.staggerUnit)
        // 既定(direction 無し)は「左から」
        XCTAssertEqual(b.directionOrDefault, "left")
        // 旧ファイルの dict は再保存しても同じ形(unit/direction は書かない)
        XCTAssertNil(dict(a)["unit"])
        XCTAssertNil(dict(a)["direction"])
    }

    func testClipOutLoopRoundTrip() throws {
        var c = Clip(); c.type = .text; c.start = 0; c.duration = 3
        c.text = "あいう"
        c.textAnimOut = anim("fadeIn", ["duration": 0.5])
        c.textAnimLoop = anim("sway", ["duration": 1.2])
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.textAnimOut?.kind, "fadeIn")
        XCTAssertEqual(back.textAnimLoop?.kind, "sway")
        // 未設定のクリップではキーを書かない
        var plain = Clip(); plain.type = .text; plain.start = 0; plain.duration = 3
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any])
        XCTAssertNil(obj["textAnimOut"])
        XCTAssertNil(obj["textAnimLoop"])
    }

    func testWrongTypeOutLoopIsPreserved() throws {
        // 型違いの値は未知キーとして保持され、再保存で消えない
        var pc = Clip(); pc.type = .text; pc.start = 0; pc.duration = 3
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(pc)) as? [String: Any])
        obj["textAnimOut"] = 42
        let c = try JSONDecoder().decode(Clip.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertNil(c.textAnimOut)
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as? [String: Any])
        XCTAssertEqual(back["textAnimOut"] as? Int, 42)
    }

    // MARK: 単位の割り当て

    func testUnitIndices() {
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ い う", unit: .word), [0, 0, 1, 1, 2])
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ\nい", unit: .line), [0, 1])
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ い", unit: .char), [0, 1, 2])
        XCTAssertEqual(TextAnimMath.unitCount(text: "あ い う", unit: .word), 3)
        XCTAssertEqual(TextAnimMath.unitCount(text: "", unit: .word), 0)
        // 句読点は直前の単語に付く
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ、 い", unit: .word), [0, 0, 0, 1])
    }

    func testUnitIndicesLineBreaksAndEdges() {
        // CRLF は改行として扱う(書記素クラスタ "\r\n" を1文字として数えない)
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ\r\nい", unit: .char), [0, 1])
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ\r\nい", unit: .line), [0, 1])
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ\r\nい", unit: .word), [0, 1])
        XCTAssertEqual(TextAnimMath.charCount(text: "あ\r\nい"), 2)
        // 単独の CR も改行
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ\rい", unit: .line), [0, 1])
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ\rい", unit: .char), [0, 1])
        // 空行も1行として数える(間隔が1つ入るのが仕様)
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ\n\nい", unit: .line), [0, 2])
        XCTAssertEqual(TextAnimMath.unitCount(text: "あ\n\nい", unit: .line), 3)
        // 末尾の改行は行を増やさない。先頭の空行は1行として数える
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ\n", unit: .line), [0])
        XCTAssertEqual(TextAnimMath.unitCount(text: "あ\n", unit: .line), 1)
        XCTAssertEqual(TextAnimMath.unitIndices(text: "\nあ", unit: .line), [1])
        // 文頭の区切りは独立した単位にせず、次の単語に付ける
        XCTAssertEqual(TextAnimMath.unitIndices(text: "、あ", unit: .word), [0, 0])
        XCTAssertEqual(TextAnimMath.unitIndices(text: "、、", unit: .word), [0, 0])
        XCTAssertEqual(TextAnimMath.unitCount(text: "、、", unit: .word), 1)
        XCTAssertEqual(TextAnimMath.unitIndices(text: " あ", unit: .word), [0, 0])
        XCTAssertEqual(TextAnimMath.unitIndices(text: "、あ い", unit: .word), [0, 0, 0, 1])
        // 改行直後の区切りは前の行の単語に付き、次の単語から新しい単位
        XCTAssertEqual(TextAnimMath.unitIndices(text: "あ\n、い", unit: .word), [0, 0, 1])
    }

    func testSplitLines() {
        // 行分割は CRLF・CR・LF をすべて改行として扱い、LF のみの従来挙動と一致する
        XCTAssertEqual(TextAnimMath.splitLines("あ\r\nい"), ["あ", "い"])
        XCTAssertEqual(TextAnimMath.splitLines("あ\rい"), ["あ", "い"])
        XCTAssertEqual(TextAnimMath.splitLines("あ\nい"), ["あ", "い"])
        XCTAssertEqual(TextAnimMath.splitLines("あ\n"), ["あ", ""])
        XCTAssertEqual(TextAnimMath.splitLines("あ\n\nい"), ["あ", "", "い"])
        XCTAssertEqual(TextAnimMath.splitLines(""), [""])
        // 縦書きの列数も改行の種類で変わらない
        let crlf = VerticalText.blockSize("あ\r\nい", size: 50, spacing: 0, lineHeight: 1.2)
        let lf = VerticalText.blockSize("あ\nい", size: 50, spacing: 0, lineHeight: 1.2)
        let cr = VerticalText.blockSize("あ\rい", size: 50, spacing: 0, lineHeight: 1.2)
        XCTAssertEqual(crlf, lf)
        XCTAssertEqual(cr, lf)
    }

    // MARK: 新しい種類の数値

    func testSlideOffsets() {
        let size = 100.0
        XCTAssertEqual(TextAnimMath.slideOffset(rel: 0, duration: 1, direction: "left", size: size).dx, -300, accuracy: 0.001)
        XCTAssertEqual(TextAnimMath.slideOffset(rel: 1, duration: 1, direction: "left", size: size).dx, 0, accuracy: 0.001)
        XCTAssertEqual(TextAnimMath.slideOffset(rel: 0, duration: 1, direction: "right", size: size).dx, 300, accuracy: 0.001)
        XCTAssertEqual(TextAnimMath.slideOffset(rel: 0, duration: 1, direction: "up", size: size).dy, -300, accuracy: 0.001)
        XCTAssertEqual(TextAnimMath.slideOffset(rel: 0, duration: 1, direction: "down", size: size).dy, 300, accuracy: 0.001)
        // 不明な方向は左から
        XCTAssertEqual(TextAnimMath.slideOffset(rel: 0, duration: 1, direction: "??", size: size).dx, -300, accuracy: 0.001)
    }

    func testBounceAndZoom() {
        XCTAssertEqual(TextAnimMath.bounceDy(rel: 0, duration: 1, size: 100), -200, accuracy: 0.001)
        XCTAssertEqual(TextAnimMath.bounceDy(rel: 1, duration: 1, size: 100), 0, accuracy: 0.001)
        XCTAssertEqual(TextAnimMath.zoomScale(rel: 0, duration: 1), 0.001, accuracy: 1e-9)
        XCTAssertEqual(TextAnimMath.zoomScale(rel: 1, duration: 1), 1, accuracy: 1e-9)
        // バウンスは途中で跳ねる(単調ではない)
        let mid = TextAnimMath.bounceDy(rel: 0.5, duration: 1, size: 100)
        XCTAssertLessThan(mid, 0)
    }

    func testSlideWholeState() {
        let a = anim("slide", ["duration": 1.0, "direction": "left"])
        let s0 = TextAnimMath.state(a, text: "あ", rel: 0, size: 100)
        XCTAssertTrue(s0.active)
        XCTAssertEqual(s0.dx, -300, accuracy: 0.001)
        let s1 = TextAnimMath.state(a, text: "あ", rel: 1.0, size: 100)
        XCTAssertFalse(s1.active)
    }

    // MARK: 退場(時間反転)

    func testExitIsTimeReversedEntrance() {
        let a = anim("fadeIn", ["duration": 0.6])
        // 退場の開始時点(relEnd=duration)は完全に見えている
        let out0 = TextAnimMath.stateOut(a, text: "あ", relEnd: 0.6, size: 100)
        XCTAssertFalse(out0.active)
        XCTAssertEqual(out0.alpha, 1, accuracy: 0.001)
        // 終わり際(relEnd=0)は消えている
        let out1 = TextAnimMath.stateOut(a, text: "あ", relEnd: 0, size: 100)
        XCTAssertTrue(out1.active)
        XCTAssertEqual(out1.alpha, 0, accuracy: 0.001)
        // 途中は入場を relEnd で引いた値
        let outMid = TextAnimMath.stateOut(a, text: "あ", relEnd: 0.3, size: 100)
        XCTAssertEqual(outMid.alpha, 0.5, accuracy: 0.001)
        // 範囲外は動かない
        XCTAssertFalse(TextAnimMath.stateOut(a, text: "あ", relEnd: 0.61, size: 100).active)
    }

    func testExitStaggerReversedOrder() {
        // 退場は最後の単位から消える: relEnd が小さいほど後の単位が進んでいる
        let a = anim("fadeIn", ["duration": 0.4, "perChar": 0.1])
        let r0 = TextAnimMath.unitStateOut(a, unitIndex: 0, unitCount: 3, relEnd: 0.55, size: 100)
        let r2 = TextAnimMath.unitStateOut(a, unitIndex: 2, unitCount: 3, relEnd: 0.55, size: 100)
        XCTAssertFalse(r0.hidden)
        XCTAssertFalse(r2.hidden)
        XCTAssertGreaterThan(r0.state.alpha, r2.state.alpha)
    }

    func testExitShakeStaysVisible() {
        // シェイクは入場でも「始まる前から見える」ので、退場が終わった単位も見えたまま
        let a = anim("shake", ["duration": 0.4, "perChar": 0.1])
        let r = TextAnimMath.unitStateOut(a, unitIndex: 2, unitCount: 3, relEnd: 0.05, size: 100)
        XCTAssertFalse(r.hidden)
        // フェードは終わった単位から消える
        let f = anim("fadeIn", ["duration": 0.4, "perChar": 0.1])
        let rf = TextAnimMath.unitStateOut(f, unitIndex: 2, unitCount: 3, relEnd: 0.05, size: 100)
        XCTAssertTrue(rf.hidden)
    }

    // MARK: ループ

    func testLoopStates() {
        let blink = anim("blink", ["duration": 1.0])
        // 点滅は表示(濃さ 1)から始まり、周期の半分で一番薄くなる(0.15)
        XCTAssertEqual(TextAnimMath.loopState(blink, rel: 0, size: 100).alpha, 1, accuracy: 0.001)
        XCTAssertEqual(TextAnimMath.loopState(blink, rel: 0.5, size: 100).alpha, 0.15, accuracy: 0.001)
        XCTAssertEqual(TextAnimMath.loopState(blink, rel: 0.6, size: 100).alpha, 0.32, accuracy: 0.001)
        // ループは active を立てない(キャッシュ方針)
        XCTAssertFalse(TextAnimMath.loopState(blink, rel: 0.1, size: 100).active)
        let sway = anim("sway", ["duration": 2.0])
        let s = TextAnimMath.loopState(sway, rel: 0.5, size: 100)
        XCTAssertGreaterThan(abs(s.dx), 0.001)
        let pulse = anim("pulse", ["duration": 2.0])
        XCTAssertEqual(TextAnimMath.loopState(pulse, rel: 0, size: 100).scale, 1, accuracy: 0.001)
    }

    func testLoopPeriodClamp() {
        XCTAssertEqual(TextAnim.clampPeriod(0.1), 0.4, accuracy: 1e-9)
        XCTAssertEqual(TextAnim.clampPeriod(100), 30, accuracy: 1e-9)
        XCTAssertEqual(anim("sway").periodOrDefault, 1.2, accuracy: 1e-9)
    }

    // MARK: 合成

    func testMergedComposition() {
        var s1 = TextAnimState(); s1.active = true; s1.alpha = 0.5; s1.dx = 10
        var s2 = TextAnimState(); s2.alpha = 0.5; s2.dx = 5; s2.visible = 3
        let m = TextAnimMath.merged([s1, s2])
        XCTAssertTrue(m.active)
        XCTAssertEqual(m.alpha, 0.25, accuracy: 1e-9)
        XCTAssertEqual(m.dx, 15, accuracy: 1e-9)
        XCTAssertEqual(m.visible, 3)
        // 空の合成は素通り
        XCTAssertFalse(TextAnimMath.merged([]).active)
    }

    // MARK: 編集レイヤー

    func testEditingPhaseGuards() {
        var c = Clip(); c.type = .text; c.start = 0; c.duration = 3
        // ループ専用の種類は入場に付けられない
        XCTAssertFalse(TextStyleEditing.setAnim(&c, phase: .entrance, kind: .sway))
        XCTAssertNil(c.textAnim)
        // ループには付けられる
        XCTAssertTrue(TextStyleEditing.setAnim(&c, phase: .loop, kind: .sway))
        XCTAssertEqual(c.textAnimLoop?.kind, "sway")
        // スクロールは退場に付けられない
        XCTAssertFalse(TextStyleEditing.setAnim(&c, phase: .exit, kind: .scrollUp))
        XCTAssertNil(c.textAnimOut)
        // 退場にフェードは付けられる
        XCTAssertTrue(TextStyleEditing.setAnim(&c, phase: .exit, kind: .fadeIn))
        XCTAssertEqual(c.textAnimOut?.kind, "fadeIn")
        // 単位・方向
        XCTAssertTrue(TextStyleEditing.setUnit(&c, phase: .exit, .word))
        XCTAssertTrue(TextStyleEditing.setAnim(&c, phase: .entrance, kind: .slide))
        XCTAssertTrue(TextStyleEditing.setDirection(&c, phase: .entrance, "down"))
        XCTAssertEqual(c.textAnim?.direction, "down")
    }

    func testMaxDisplacement() {
        XCTAssertEqual(anim("slide").maxDisplacement, 3, accuracy: 1e-9)
        XCTAssertEqual(anim("fadeIn").maxDisplacement, 0, accuracy: 1e-9)
        XCTAssertEqual(anim("sway").maxDisplacement, 0.05, accuracy: 1e-9)
    }
}
