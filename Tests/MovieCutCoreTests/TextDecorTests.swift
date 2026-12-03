import XCTest
import CoreGraphics
@testable import MovieCutCore

/// 装飾文字 第2弾(文字装飾スパン・中点ストレッチ・パス変形)のテスト。モデル・位置決め・編集・変形・描画の画素。
final class TextDecorTests: XCTestCase {

    // MARK: - モデル: Clip.charDecor の保存

    func testCharDecorRoundTrip() throws {
        var c = Clip()
        c.type = .text
        c.text = "あいうえお"
        c.charDecor = [
        CharStyleSpan(base: "あ", color: "#0000ff"),
        CharStyleSpan(base: "うえ", rotation: 15, scale: 1.2, skew: -10),
        ]
        let data = try JSONEncoder().encode(c)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"charDecor\""), json)
        let back = try JSONDecoder().decode(Clip.self, from: data)
        XCTAssertEqual(back.charDecor, c.charDecor)
    }

    func testCharDecorEmptyIsOmitted() throws {
        var c = Clip()
        c.type = .text
        c.text = "あ"
        let data = try JSONEncoder().encode(c)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("charDecor"))
    }

    func testCharDecorWrongTypeIsPreservedInExtra() throws {
        var c = Clip()
        c.type = .text
        c.text = "あ"
        c.charDecor = [CharStyleSpan(base: "あ", color: "#0000ff")]
        let data = try JSONEncoder().encode(c)
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        obj["charDecor"] = 42 // 型の違う値に差し替える
        let broken = try JSONSerialization.data(withJSONObject: obj)
        let back = try JSONDecoder().decode(Clip.self, from: broken)
        XCTAssertTrue(back.charDecor.isEmpty)
        XCTAssertNotNil(back.extra["charDecor"], "読めない値は捨てずに書き戻す")
        // 書き戻しでも残る
        let again = try JSONEncoder().encode(back)
        XCTAssertTrue(String(decoding: again, as: UTF8.self).contains("charDecor"))
    }

    // MARK: - モデル: 位置決め(RubyText と同じ規則)

    func testResolveBasic() {
        let spans = [CharStyleSpan(base: "あ", color: "#0000ff"), CharStyleSpan(base: "うえ", rotation: 10)]
        let r = CharDecor.resolve(spans, in: "あいうえお")
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0].start, 0); XCTAssertEqual(r[0].end, 1)
        XCTAssertEqual(r[1].start, 2); XCTAssertEqual(r[1].end, 4)
        XCTAssertEqual(CharDecor.span(r, at: 0)?.color, "#0000ff")
        XCTAssertNil(CharDecor.span(r, at: 1))
        XCTAssertEqual(CharDecor.span(r, at: 3)?.rotation, 10)
    }

    func testResolveSequentialDuplicates() {
        // 同じ文字列が 2 回出たら、span の並び順に 1 つずつ当たる
        let spans = [CharStyleSpan(base: "あ", color: "#ff0000"), CharStyleSpan(base: "あ", color: "#0000ff")]
        let r = CharDecor.resolve(spans, in: "あきあ")
        XCTAssertEqual(r.map(\.start), [0, 2])
        XCTAssertEqual(CharDecor.span(r, at: 2)?.color, "#0000ff")
    }

    func testResolveSkipsMissingAndEmpty() {
        let spans = [
        CharStyleSpan(base: "ん", color: "#ff0000"), // 本文に無い
        CharStyleSpan(base: "", color: "#ff0000"), // 対象が空
        CharStyleSpan(base: "あ"), // 装飾が何も無い
        CharStyleSpan(base: "い", scale: 2),
        ]
        let r = CharDecor.resolve(spans, in: "あい")
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].start, 1)
    }

    func testSpanClamps() {
        let s = CharStyleSpan(base: "あ", rotation: 999, scale: 100, skew: -999)
        XCTAssertEqual(s.rotationOrDefault, 180)
        XCTAssertEqual(s.scaleOrDefault, 4)
        XCTAssertEqual(s.skewOrDefault, -60)
        XCTAssertNil(CharStyleSpan(base: "あ", color: "red").colorOrNil) // 色として読めない
        XCTAssertEqual(CharStyleSpan(base: "あ", color: "#00ff00").colorOrNil, "#00ff00")
    }

    // MARK: - TextStyle.stretch

    func testStretchRoundTripAndKey() throws {
        var s = TextStyle()
        s.stretch = TextStyle.Stretch(anchorX: 0.5, anchorY: 0, strength: 0.5)
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(TextStyle.self, from: data)
        XCTAssertEqual(back.stretch?.anchorY, 0)
        XCTAssertEqual(back.stretch?.strength, 0.5)
        XCTAssertTrue(s.affectsLine)
        XCTAssertTrue(s.lineKey.contains("|t"))
        // 強さ 0 は変形しないので、行の絵には関わらない
        var z = TextStyle()
        z.stretch = TextStyle.Stretch(strength: 0)
        XCTAssertFalse(z.affectsLine)
    }

    func testStretchNormalizedClamps() {
        let n = TextStyle.Stretch(anchorX: 2, anchorY: -1, strength: 5).normalized
        XCTAssertEqual(n.anchorX, 1); XCTAssertEqual(n.anchorY, 0); XCTAssertEqual(n.strength, 1)
    }

    // MARK: - パス変形

    private func rectPath() -> CGPath {
        CGPath(rect: CGRect(x: 0, y: 0, width: 100, height: 50), transform: nil)
    }

    func testStretchZeroIsIdentity() {
        let p = rectPath()
        let out = TextDeform.stretch(p, anchor: CGPoint(x: 50, y: 25), strength: 0, radius: 60)
        XCTAssertEqual(out.boundingBoxOfPath, p.boundingBoxOfPath)
    }

    func testStretchPositiveExpands() {
        let p = rectPath()
        let anchor = CGPoint(x: 50, y: 25)
        let radius = Double(hypot(100.0, 50.0)) / 2
        let out = TextDeform.stretch(p, anchor: anchor, strength: 0.5, radius: radius)
        XCTAssertGreaterThan(out.boundingBoxOfPath.width, 100)
        XCTAssertGreaterThan(out.boundingBoxOfPath.height, 50)
        let back = TextDeform.stretch(p, anchor: anchor, strength: -0.3, radius: radius)
        XCTAssertLessThan(back.boundingBoxOfPath.width, 100)
    }

    func testSubdividedHasNoCurves() {
        // 曲線を含むパス(円)を細分化すると、直線だけになる
        let circle = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 80, height: 80), transform: nil)
        let flat = TextDeform.subdivided(circle, maxSegment: 4)
        var sawCurve = false, points = 0
        flat.applyWithBlock { el in
            if el.pointee.type == .addCurveToPoint || el.pointee.type == .addQuadCurveToPoint { sawCurve = true}
            points += 1
        }
        XCTAssertFalse(sawCurve)
        XCTAssertGreaterThan(points, 12)
        // 枠は元の円とほぼ同じ
        XCTAssertEqual(flat.boundingBoxOfPath.width, 80, accuracy: 1)
    }

    func testCharTransformScaleKeepsCenter() {
        let p = rectPath()
        var t = TextDeform.charTransform(center: CGPoint(x: 50, y: 25), rotationDeg: 0, scale: 2, skewDeg: 0)
        let out = p.copy(using: &t)!
        XCTAssertEqual(out.boundingBoxOfPath.width, 200, accuracy: 0.01)
        XCTAssertEqual(out.boundingBoxOfPath.midX, 50, accuracy: 0.01)
        XCTAssertEqual(out.boundingBoxOfPath.midY, 25, accuracy: 0.01)
    }

    // MARK: - 描画(画素)

    struct Pixels {
        let w: Int, h: Int
        var d: [UInt8]
        func rgb(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) { let i = (y * w + x) * 4; return (Int(d[i]), Int(d[i + 1]), Int(d[i + 2]))}
        func count(where test: (Int, Int, Int) -> Bool) -> Int {
            var n = 0
            for y in 0..<h { for x in 0..<w { let c = rgb(x, y); if test(c.r, c.g, c.b) { n += 1}}}
            return n
        }
    }

    func render(_ clip: Clip, w: Int = 600, h: Int = 300, t: Double = 0.5) throws -> Pixels {
        var p = Project()
        p.width = w; p.height = h; p.bg = "#00ff00"; p.characters = []
        var tr = Track(name: "L1"); tr.clips = [clip]
        p.tracks = [tr]
        let img = try XCTUnwrap(Renderer(project: p, assets: RenderAssets()).renderImage(t: t))
        var d = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let c = CGContext(data: &d, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return Pixels(w: img.width, h: img.height, d: d)
    }

    func testRenderSpanColorAppears() throws {
        var c = Clip()
        c.type = .text; c.start = 0; c.duration = 4; c.text = "あい"; c.fontSize = 120; c.x = 0.5; c.y = 0.5
        c.color = "#ffffff"; c.outline = "#000000"
        c.charDecor = [CharStyleSpan(base: "あ", color: "#0000ff")]
        let px = try render(c)
        let blue = px.count { r, g, b in r < 60 && g < 60 && b > 200}
        let white = px.count { r, g, b in r > 200 && g > 200 && b > 200}
        XCTAssertGreaterThan(blue, 100, "スパンの青が出る")
        XCTAssertGreaterThan(white, 100, "スパン外は白のまま")
    }

    func testRenderStretchExpandsInk() throws {
        func ink(_ style: TextStyle?) throws -> Int {
            var c = Clip()
            c.type = .text; c.start = 0; c.duration = 4; c.text = "あ"; c.fontSize = 120; c.x = 0.5; c.y = 0.5
            c.color = "#ffffff"; c.outline = "#000000"; c.textStyle = style
            let px = try render(c)
            return px.count { r, g, b in !(r < 60 && g > 200 && b < 60)} // 背景(緑)以外
        }
        var st = TextStyle()
        st.stretch = TextStyle.Stretch(anchorX: 0.5, anchorY: 0.5, strength: 0.6)
        let plain = try ink(nil)
        let stretched = try ink(st)
        XCTAssertGreaterThan(stretched, plain, "ストレッチで字の面積が増える")
    }

    // MARK: - 位置決めの診断・編集

    func testDiagnoseStatuses() {
        let spans = [
        CharStyleSpan(base: "う", color: "#ff0000"), // 2 文字目以降の「う」(位置 2)
        CharStyleSpan(base: "あ", color: "#ff0000"), // 前の span より前にしかない
        CharStyleSpan(base: "ん", color: "#ff0000"), // 本文に無い
        CharStyleSpan(base: "え"), // 装飾なし
        CharStyleSpan(base: "お", scale: 2),
        ]
        let st = CharDecor.diagnose(spans, in: "あいうえお")
        XCTAssertEqual(st, [.applied(start: 2, count: 1), .beforePrevious, .notFound, .noEffect, .applied(start: 4, count: 1)])
        XCTAssertEqual(CharDecor.resolve(spans, in: "あいうえお").map(\.start), [2, 4], "resolve は applied だけ")
        XCTAssertEqual(CharDecor.diagnose([CharStyleSpan(base: "あ\nい", color: "#ff0000")], in: "あ\nい"), [.notFound], "改行を含む対象は指定できない")
    }

    func testSpanNormalizedDropsDefaults() {
        let n = CharStyleSpan(base: "あ", color: "#ff0000", rotation: 0, scale: 1, skew: 0).normalized
        XCTAssertNil(n.rotation); XCTAssertNil(n.scale); XCTAssertNil(n.skew)
        XCTAssertEqual(CharStyleSpan(base: "あ", rotation: 999).normalized.rotation, 180)
        XCTAssertFalse(CharStyleSpan(base: "あ", color: "red").hasEffect, "読めない色だけの span は何も変えない")
    }

    func testEditingAddInsertsInTextOrder() {
        var c = Clip(); c.type = .text; c.text = "あいうえお"
        XCTAssertEqual(CharDecorEditing.add(&c, base: "うえ"), 0)
        XCTAssertEqual(CharDecorEditing.add(&c, base: "あ"), 0, "本文で前にあるものは前へ差し込まれる")
        XCTAssertEqual(CharDecorEditing.add(&c, base: "お"), 2)
        XCTAssertEqual(c.charDecor.map(\.base), ["あ", "うえ", "お"])
        XCTAssertEqual(CharDecor.resolve(c.charDecor, in: c.text!).count, 3, "差し込んだ結果、全部が有効")
        // 同じ文字を足すと、まだ当たっていない次の出現へ
        var d = Clip(); d.type = .text; d.text = "ああ"
        CharDecorEditing.add(&d, base: "あ"); CharDecorEditing.add(&d, base: "あ")
        XCTAssertEqual(CharDecor.resolve(d.charDecor, in: d.text!).map(\.start), [0, 1])
        // 本文に無い文字列は末尾へ足す(無効のまま残る)
        XCTAssertEqual(CharDecorEditing.add(&c, base: "ん"), 3)
        XCTAssertEqual(CharDecor.diagnose(c.charDecor, in: c.text!).last, .notFound)
        XCTAssertNil(CharDecorEditing.add(&c, base: ""))
        XCTAssertNil(CharDecorEditing.add(&c, base: "あ\nい"))
    }

    func testEditingUpdateReportsChangeOnly() {
        var c = Clip(); c.type = .text; c.text = "あい"
        XCTAssertTrue(CharDecorEditing.update(&c) { $0 = [CharStyleSpan(base: "あ", rotation: 400, scale: 1)] })
        XCTAssertEqual(c.charDecor, [CharStyleSpan(base: "あ", rotation: 180)], "範囲に収め、既定値は未設定へ")
        XCTAssertFalse(CharDecorEditing.update(&c) { $0[0].scale = 1 }, "何も変わらない編集は false")
        XCTAssertTrue(CharDecorEditing.update(&c) { $0.append(CharStyleSpan(base: "")) } == false, "対象が空の span は捨てられ、結果は変わらない")
        var img = Clip(); img.type = .image
        XCTAssertFalse(CharDecorEditing.update(&img) { $0 = [CharStyleSpan(base: "あ", scale: 2)] }, "文字クリップ以外は対象外")
        var many = Clip(); many.type = .text
        _ = CharDecorEditing.update(&many) { $0 = (0..<50).map { _ in CharStyleSpan(base: "あ", scale: 2) } }
        XCTAssertEqual(many.charDecor.count, CharDecorEditing.maxSpans)
    }

    func testOverflowGrowsWithTransform() {
        XCTAssertEqual(CharDecor.overflow([], size: 100), 0)
        XCTAssertEqual(CharDecor.overflow([CharStyleSpan(base: "あ", color: "#ff0000")], size: 100), 0, "色だけは配置を変えない")
        XCTAssertGreaterThan(CharDecor.overflow([CharStyleSpan(base: "あ", rotation: 45)], size: 100), 0, "回転で角が枠の外へ出る")
        let big = CharDecor.overflow([CharStyleSpan(base: "あ", scale: 3)], size: 100)
        XCTAssertGreaterThan(big, CharDecor.overflow([CharStyleSpan(base: "あ", scale: 1.5)], size: 100))
        XCTAssertGreaterThan(CharDecor.overflow([CharStyleSpan(base: "あ", skew: 40)], size: 100), 0)
    }

    // MARK: - 変形の向き・基準

    func testCharTransformRotationIsClockwiseOnScreen() {
        // 字形の座標は y 上向き。中心の右の点を時計回りに 90° 回すと、画面で中心の真下(= y が小さい側)へ来る
        let t = TextDeform.charTransform(center: CGPoint(x: 10, y: 10), rotationDeg: 90, scale: 1, skewDeg: 0)
        let q = CGPoint(x: 20, y: 10).applying(t)
        XCTAssertEqual(q.x, 10, accuracy: 1e-6); XCTAssertEqual(q.y, 0, accuracy: 1e-6)
    }

    func testCharTransformSkewKeepsCenterAndLeansTopRight() {
        let c = CGPoint(x: 50, y: 40)
        let t = TextDeform.charTransform(center: c, rotationDeg: 0, scale: 1, skewDeg: 45)
        let mid = c.applying(t)
        XCTAssertEqual(mid.x, c.x, accuracy: 1e-6); XCTAssertEqual(mid.y, c.y, accuracy: 1e-6)
        let top = CGPoint(x: 50, y: 50).applying(t) // 中心の上(y 上向きで +10)
        XCTAssertEqual(top.x, 60, accuracy: 1e-6, "正の傾きで上が右へ倒れる")
    }

    func testCharTransformOrderIsSkewScaleRotate() {
        // 傾け → 拡大 → 回転 → 中心へ戻す。(中心の上 10)を 45° 傾け・2 倍・90° 回転 → (傾け: x+10, 拡大: (20, 20) → 回転: 時計回りで (20,-20)) + 中心
        let c = CGPoint(x: 5, y: 5)
        let t = TextDeform.charTransform(center: c, rotationDeg: 90, scale: 2, skewDeg: 45)
        let q = CGPoint(x: 5, y: 15).applying(t)
        XCTAssertEqual(q.x, 5 + 20, accuracy: 1e-5); XCTAssertEqual(q.y, 5 - 20, accuracy: 1e-5)
    }

    func testBlockStretchFrameUsesWholeBlock() {
        // 2 行(上の行は幅 100、下の行は幅 50)。基準 (0.5, 0) = ブロックの上端中央
        let l1 = CGPath(rect: CGRect(x: 0, y: 0, width: 100, height: 40), transform: nil)
        let l2 = CGPath(rect: CGRect(x: 0, y: 0, width: 50, height: 40), transform: nil)
        // 画面座標: 行 1 は基準線 y = 40(輪郭の上端 = 0)、行 2 は基準線 y = 100(輪郭の上端 = 60)。ox: 0 と 25
        let fr = try! XCTUnwrap(TextDeform.blockStretchFrame(lines: [(l1, 0, 40), (l2, 25, 100)], anchorX: 0.5, anchorY: 0))
        XCTAssertEqual(fr.anchor.x, 50, accuracy: 1e-6); XCTAssertEqual(fr.anchor.y, 0, accuracy: 1e-6)
        XCTAssertEqual(fr.radius, Double(hypot(100.0, 100.0)) / 2, accuracy: 1e-6, "枠は 100 x 100(2 行ぶん)")
        // 行 2 の局所座標では、基準点は行の外(上)にある: x = 50 - 25、y = 基準線 100 - 0
        let la = TextDeform.localAnchor(fr.anchor, ox: 25, baseline: 100)
        XCTAssertEqual(la.x, 25, accuracy: 1e-6); XCTAssertEqual(la.y, 100, accuracy: 1e-6)
        XCTAssertNil(TextDeform.blockStretchFrame(lines: [(CGMutablePath(), 0, 0)], anchorX: 0.5, anchorY: 0.5))
    }

    // MARK: - 描画(画素)

    private func isBg(_ r: Int, _ g: Int, _ b: Int) -> Bool { r < 60 && g > 200 && b < 60 }

    private func inkBounds(_ px: Pixels, where test: (Int, Int, Int) -> Bool) -> (minX: Int, maxX: Int, minY: Int, maxY: Int)? {
        var b: (minX: Int, maxX: Int, minY: Int, maxY: Int)?
        for y in 0..<px.h { for x in 0..<px.w {
                let c = px.rgb(x, y)
                if test(c.r, c.g, c.b) {
                    if let o = b { b = (min(o.minX, x), max(o.maxX, x), min(o.minY, y), max(o.maxY, y)) } else { b = (x, x, y, y) }
                }
        }}
        return b
    }

    private func textClip(_ text: String, size: Double = 120) -> Clip {
        var c = Clip()
        c.type = .text; c.start = 0; c.duration = 4; c.text = text; c.fontSize = size; c.x = 0.5; c.y = 0.5
        c.color = "#ffffff"; c.outline = "#000000"
        return c
    }

    /// 白い塗りだけの画素(縁は黒、背景は緑)。
    private func isWhite(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 200 && g > 200 && b > 200 }

    func testRenderRotationSignIsClockwiseOnScreen() throws {
        // 「L」は縦棒が左、足が下。時計回りに 90° 回すと、棒が上・足が左になり、インクは左上に寄る(反時計回りなら右下に寄る)
        var c = textClip("L", size: 160)
        c.charDecor = [CharStyleSpan(base: "L", rotation: 90)]
        let px = try render(c)
        let b = try XCTUnwrap(inkBounds(px, where: { r, g, bb in isWhite(r, g, bb) }))
        let midX = (b.minX + b.maxX) / 2, midY = (b.minY + b.maxY) / 2
        func white(inQuadrant left: Bool, top: Bool) -> Int {
            var n = 0
            for y in b.minY...b.maxY { for x in b.minX...b.maxX where (x < midX) == left && (y < midY) == top {
                    let c = px.rgb(x, y); if isWhite(c.r, c.g, c.b) { n += 1 }
            }}
            return n
        }
        XCTAssertGreaterThan(white(inQuadrant: true, top: true), white(inQuadrant: false, top: false) * 2, "時計回り 90°: インクは左上に寄る")
    }

    func testRenderRotationChangesInk() throws {
        // 「I」(縦長の棒)を 90° 回すと横長になる
        var c = textClip("I", size: 160)
        let before = try XCTUnwrap(inkBounds(try render(c), where: { r, g, b in isWhite(r, g, b) }))
        c.charDecor = [CharStyleSpan(base: "I", rotation: 90)]
        let after = try XCTUnwrap(inkBounds(try render(c), where: { r, g, b in isWhite(r, g, b) }))
        XCTAssertGreaterThan(before.maxY - before.minY, before.maxX - before.minX)
        XCTAssertGreaterThan(after.maxX - after.minX, after.maxY - after.minY)
    }

    func testRenderScaleSpanEnlargesOnlyTarget() throws {
        var c = textClip("II")
        let base = try XCTUnwrap(inkBounds(try render(c), where: { r, g, b in isWhite(r, g, b) }))
        c.charDecor = [CharStyleSpan(base: "I", scale: 2)] // 最初の「I」だけ 2 倍
        let big = try XCTUnwrap(inkBounds(try render(c), where: { r, g, b in isWhite(r, g, b) }))
        XCTAssertGreaterThan(big.maxY - big.minY, Int(Double(base.maxY - base.minY) * 1.6))
    }

    func testRenderWithoutSpanMatchesPlainRendering() throws {
        // 互換: 本文に当たらない span・装飾の無い span は、従来経路と同じ絵になる
        var plain = textClip("あい")
        let a = try render(plain)
        plain.charDecor = [CharStyleSpan(base: "ん", color: "#0000ff"), CharStyleSpan(base: "あ")]
        let b = try render(plain)
        XCTAssertEqual(a.d, b.d)
    }

    func testRenderUntransformedSpanKeepsLayoutOfPlainPath() throws {
        // 色だけの span は配置・形を変えない(従来経路と同じ位置にインクがある)
        var plain = textClip("あい")
        let a = try XCTUnwrap(inkBounds(try render(plain), where: { r, g, b in !isBg(r, g, b) }))
        plain.charDecor = [CharStyleSpan(base: "あ", color: "#0000ff")]
        let b = try XCTUnwrap(inkBounds(try render(plain), where: { r, g, b in !isBg(r, g, b) }))
        XCTAssertEqual(a.minX, b.minX); XCTAssertEqual(a.maxX, b.maxX); XCTAssertEqual(a.minY, b.minY); XCTAssertEqual(a.maxY, b.maxY)
    }

    func testRenderGradientAndSpanColorCoexist() throws {
        // 優先順位: 文字ごとの色 > グラデーション。グラデーションは色の付いていない文字だけ
        var c = textClip("あい")
        var st = TextStyle()
        st.gradient = TextStyle.Gradient(color1: "#ff0000", color2: "#ff0000", angle: 0)
        c.textStyle = st
        c.charDecor = [CharStyleSpan(base: "あ", color: "#0000ff")]
        let px = try render(c)
        let blue = px.count { r, g, b in r < 60 && g < 60 && b > 200 }
        let red = px.count { r, g, b in r > 200 && g < 60 && b < 60 }
        XCTAssertGreaterThan(blue, 100, "スパンの青が、グラデーションの上でも出る")
        XCTAssertGreaterThan(red, 100, "色の無い文字はグラデーション")
        // 青は左の文字(あ)、赤は右の文字(い)に出る。縁取りの内側の白線は塗りではないので数えない
        let b = try XCTUnwrap(inkBounds(px, where: { r, g, bb in r < 60 && g < 60 && bb > 200 }))
        let rd = try XCTUnwrap(inkBounds(px, where: { r, g, bb in r > 200 && g < 60 && bb < 60 }))
        XCTAssertLessThan(b.maxX, rd.maxX)
        XCTAssertLessThan((b.minX + b.maxX) / 2, (rd.minX + rd.maxX) / 2)
    }

    func testRenderMultilineStretchUsesBlockFrame() throws {
        // 2 行の文字で、基準点を「上端」に置く。ブロック基準なら、上の行(基準点に近い)より下の行のほうが大きく動く。
        // 行ごと基準だと、どちらの行も同じ比率で動く
        var c = textClip("一\n一", size: 100)
        var st = TextStyle(); st.stretch = TextStyle.Stretch(anchorX: 0.5, anchorY: 0, strength: 0.8)
        func rowExtent(_ c: Clip) throws -> (top: Int, bottom: Int) {
            let b = try XCTUnwrap(inkBounds(try render(c), where: { r, g, bb in isWhite(r, g, bb) }))
            return (b.minY, b.maxY)
        }
        let plain = try rowExtent(c)
        c.textStyle = st
        let s = try rowExtent(c)
        XCTAssertLessThan(abs(s.top - plain.top), abs(s.bottom - plain.bottom), "基準点(上端)に近い側ほど動かない")
        XCTAssertGreaterThan(s.bottom, plain.bottom, "下端は外へ伸びる")
    }

    func testRenderStretchNormalPathCacheKeyFollowsBlock() throws {
        // 同じ 1 行でも、ブロック(行数)が違えば基準点が違うので、絵も違う(キャッシュで使い回されない)
        var one = textClip("一", size: 100)
        var st = TextStyle(); st.stretch = TextStyle.Stretch(anchorX: 0.5, anchorY: 1, strength: 0.8)
        one.textStyle = st
        var two = textClip("一\n一", size: 100); two.textStyle = st
        let a = try XCTUnwrap(inkBounds(try render(one), where: { r, g, b in isWhite(r, g, b) }))
        let b = try XCTUnwrap(inkBounds(try render(two), where: { r, g, bb in isWhite(r, g, bb) }))
        XCTAssertGreaterThan(b.maxY - b.minY, a.maxY - a.minY)
    }

    func testRenderStretchStaysInsideContentBounds() throws {
        var c = textClip("あいう", size: 100)
        let none = Renderer(project: Project(), assets: RenderAssets())
        let pose = ClipPose(c, at: 0.5)
        let plain = try XCTUnwrap(none.contentBounds(c, pose: pose, t: 0.5))
        var st = TextStyle(); st.stretch = TextStyle.Stretch(anchorX: 0, anchorY: 0, strength: 1)
        c.textStyle = st
        let stretched = try XCTUnwrap(none.contentBounds(c, pose: ClipPose(c, at: 0.5), t: 0.5))
        XCTAssertGreaterThan(stretched.width, plain.width, "ストレッチで外へ伸びる分、作業範囲が広がる")
        // 縮む向きは枠の内側へ入るだけなので広げない
        st.stretch = TextStyle.Stretch(anchorX: 0, anchorY: 0, strength: -1)
        c.textStyle = st
        let shrunk = try XCTUnwrap(none.contentBounds(c, pose: ClipPose(c, at: 0.5), t: 0.5))
        XCTAssertEqual(shrunk.width, plain.width, accuracy: 0.001)
        // 回転・拡大の span でも広がる
        var d = textClip("あいう", size: 100)
        d.charDecor = [CharStyleSpan(base: "あ", rotation: 30, scale: 3)]
        let sp = try XCTUnwrap(none.contentBounds(d, pose: ClipPose(d, at: 0.5), t: 0.5))
        XCTAssertGreaterThan(sp.width, plain.width)
    }

    func testRenderSpanOverflowInkInsideContentBoundsWithEffect() throws {
        // 作業範囲(エフェクト付き)の中に、回転・拡大した文字が切れずに収まる: 影つき(別経路)ではなくインクの端が範囲内か
        var c = textClip("あ", size: 100)
        c.charDecor = [CharStyleSpan(base: "あ", rotation: 45, scale: 2)]
        let r = Renderer(project: { var p = Project(); p.width = 600; p.height = 300; return p }(), assets: RenderAssets())
        let bounds = try XCTUnwrap(r.contentBounds(c, pose: ClipPose(c, at: 0.5), t: 0.5))
        let ink = try XCTUnwrap(inkBounds(try render(c), where: { r, g, b in !isBg(r, g, b) }))
        XCTAssertLessThanOrEqual(Double(ink.minX), bounds.maxX); XCTAssertGreaterThanOrEqual(Double(ink.minX), bounds.minX)
        XCTAssertGreaterThanOrEqual(Double(ink.minY), bounds.minY); XCTAssertLessThanOrEqual(Double(ink.maxY), bounds.maxY)
        XCTAssertGreaterThanOrEqual(Double(ink.maxX), bounds.minX); XCTAssertLessThanOrEqual(Double(ink.maxX), bounds.maxX)
    }

    func testRenderRubyIsKeptOnDecorPath() throws {
        // 装飾経路でもルビは出る(読みのぶんインクが増える)
        var c = textClip("漢字", size: 100)
        c.charDecor = [CharStyleSpan(base: "字", color: "#0000ff")]
        let without = try render(c).count { r, g, b in !isBg(r, g, b) }
        c.ruby = [RubySpan(base: "漢", reading: "かん")]
        let with = try render(c).count { r, g, b in !isBg(r, g, b) }
        XCTAssertGreaterThan(with, without + 200)
    }

    func testRenderKaraokeOverlayFollowsTransformedGlyphs() throws {
        // カラオケで全部の色が付いたあと、回転した文字の上に、重ね描きの色が同じ位置で乗る(元の色の白が残らない)
        var c = textClip("あ", size: 160)
        var st = TextStyle(); var hl = Highlight(); hl.color = "#ff0000"; hl.times = [0]; st.highlight = hl
        c.textStyle = st
        c.charDecor = [CharStyleSpan(base: "あ", color: "#0000ff", rotation: 30)]
        let px = try render(c, t: 1)
        let red = px.count { r, g, b in r > 200 && g < 60 && b < 60 }
        let white = px.count { r, g, b in isWhite(r, g, b) }
        let blue = px.count { r, g, b in r < 60 && g < 60 && b > 200 }
        XCTAssertGreaterThan(red, 200)
        XCTAssertEqual(blue, 0, "重ね描きは span の色を外して、カラオケの色で塗る")
        // 比べる対象: 同じカラオケを span 無しの通常経路で描いたときの白(縁取りの内側の白線)。回転した文字の上でもそれより増えない
        var plainClip = c; plainClip.charDecor = []
        let plainWhite = try render(plainClip, t: 1).count { r, g, b in isWhite(r, g, b) }
        XCTAssertLessThan(white, Int(Double(plainWhite) * 1.2), "回転した文字の上にも、カラオケの色が同じ位置で乗る(元の色が残らない)")
    }

    func testDecorPathRenderCostIsBounded() throws {
        // 装飾経路はキャッシュしない。複数行・変形つきの 1 コマを描く時間の目安(debug ビルドでの上限を緩く取る)。記録は docs へ。
        var c = textClip("装飾文字の\n第二弾を\n試す", size: 100)
        var st = TextStyle(); st.stretch = TextStyle.Stretch(strength: 0.3); st.outers = nil
        c.textStyle = st
        c.charDecor = [CharStyleSpan(base: "装", rotation: 10, scale: 1.2), CharStyleSpan(base: "弾", color: "#ff0000", skew: 10)]
        _ = try render(c) // ウォームアップ
        let start = Date()
        let n = 10
        for _ in 0..<n { _ = try render(c) }
        let per = Date().timeIntervalSince(start) / Double(n)
        print("decor-render-ms-per-frame:", Int(per * 1000))
        XCTAssertLessThan(per, 1.0, "1 コマ 1 秒を超えない(書き出しで使えない遅さにならない)")
    }
}

