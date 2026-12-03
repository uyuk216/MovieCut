import XCTest
import CoreGraphics
@testable import MovieCutCore

/// 装飾文字 第2弾 Opus レビュー指摘(B1〜B4・C1〜C12)の回帰テスト。
final class TextDecorReviewFixTests: XCTestCase {
    private let helper = TextDecorTests()

    private func render(_ c: Clip, w: Int = 600, h: Int = 300, t: Double = 0.5) throws -> TextDecorTests.Pixels {
        try helper.render(c, w: w, h: h, t: t)
    }

    private func textClip(_ text: String, size: Double = 120) -> Clip {
        var c = Clip()
        c.type = .text; c.start = 0; c.duration = 4; c.text = text; c.fontSize = size; c.x = 0.5; c.y = 0.5
        c.color = "#ffffff"; c.outline = "#000000"
        return c
    }

    private func isBg(_ r: Int, _ g: Int, _ b: Int) -> Bool { r < 60 && g > 200 && b < 60 }
    private func isBlue(_ r: Int, _ g: Int, _ b: Int) -> Bool { r < 100 && g < 100 && b > 150 }
    private func isWhite(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 200 && g > 200 && b > 200 }

    /// 2 枚の絵で、`ignore` に当たる画素を除いて、色が違う画素の数(1 チャンネルでも 24 以上違えば違い)。
    private func diffCount(_ a: TextDecorTests.Pixels, _ b: TextDecorTests.Pixels, ignore: (Int, Int, Int) -> Bool) -> Int {
        XCTAssertEqual(a.w, b.w); XCTAssertEqual(a.h, b.h)
        var n = 0
        for y in 0..<a.h { for x in 0..<a.w {
            let p = a.rgb(x, y), q = b.rgb(x, y)
            if ignore(p.r, p.g, p.b) || ignore(q.r, q.g, q.b) { continue }
            if abs(p.r - q.r) > 24 || abs(p.g - q.g) > 24 || abs(p.b - q.b) > 24 { n += 1 }
        }}
        return n
    }

    private func inkBounds(_ px: TextDecorTests.Pixels, where test: (Int, Int, Int) -> Bool) -> (minX: Int, maxX: Int, minY: Int, maxY: Int)? {
        var b: (minX: Int, maxX: Int, minY: Int, maxY: Int)?
        for y in 0..<px.h { for x in 0..<px.w {
            let c = px.rgb(x, y)
            if test(c.r, c.g, c.b) {
                if let o = b { b = (min(o.minX, x), max(o.maxX, x), min(o.minY, y), max(o.maxY, y)) } else { b = (x, x, y, y) }
            }
        }}
        return b
    }

    // MARK: B1

    func testB1ColorOnlySpanKeepsLayersOfOtherChars() throws {
        // 押し出し + 多重縁取りでも、色だけの span は他の文字(と層の重なり)を変えない
        var c = textClip("あいう", size: 100)
        var st = TextStyle()
        st.extrude = TextStyle.Extrude(color: "#ff00ff", angle: 45, length: 0.2)
        st.outer = TextStyle.Outer(color: "#ff0000", width: 0.04)
        st.outers = [TextStyle.Outer(color: "#0000ff", width: 0.03)]
        c.textStyle = st
        let plain = try render(c)
        c.charDecor = [CharStyleSpan(base: "い", color: "#00ffff")]
        let spanned = try render(c)
        let cyan: (Int, Int, Int) -> Bool = { r, g, b in r < 80 && g > 200 && b > 200 }
        let n = diffCount(plain, spanned, ignore: cyan)
        let ink = plain.count { r, g, b in !(r < 60 && g > 200 && b < 60) }
        XCTAssertLessThan(Double(n), Double(ink) * 0.01, "色だけの span で、他の文字の画素が変わる(\(n) / \(ink))")
    }

    // MARK: B2

    func testB2GradientWithSyntheticBoldKeepsUncoloredChars() throws {
        // 疑似ボールドになるフォントを探す(無ければ検証できない)
        var synthFont: String?
        for name in ["Helvetica Neue", "Hiragino Maru Gothic ProN", "Rounded Mplus 1c", "Zapfino", "Apple Chancery", "Hiragino Mincho ProN"] where synthFont == nil {
            if TextFont(name: name, size: 48, bold: true).synthetic { synthFont = name }
        }
        guard let font = synthFont else { throw XCTSkip("疑似ボールドになるフォントがこの環境に無い") }
        var c = textClip("あいう", size: 100)
        c.font = font
        var st = TextStyle()
        st.gradient = TextStyle.Gradient(color1: "#ff0000", color2: "#ff0000", angle: 0)
        c.textStyle = st
        let plain = try render(c)
        c.charDecor = [CharStyleSpan(base: "い", color: "#0000ff")]
        let spanned = try render(c)
        let n = diffCount(plain, spanned, ignore: { r, g, b in r < 100 && g < 100 && b > 150 })
        let ink = plain.count { r, g, b in !(r < 60 && g > 200 && b < 60) }
        XCTAssertLessThan(Double(n), Double(ink) * 0.01, "疑似ボールドの太らせ分が、色の無い文字から抜ける(\(n) / \(ink))")
    }

    // MARK: B3

    func testB3EnlargedCharKeepsFillOverNeighborLineOutline() throws {
        // 2 行目が空(空白)の絵を基準に、上の行の拡大した文字の塗りの「内側」が、下の行の縁取りで隠されない
        var c = textClip("あ\n い", size: 100)
        c.charDecor = [CharStyleSpan(base: "あ", scale: 3)]
        var ref = c; ref.text = "あ\n  "
        let two = try render(c, w: 800, h: 700)
        let one = try render(ref, w: 800, h: 700)
        var checked = 0, hidden = 0
        let r = 8
        for y in r..<(one.h - r) { for x in r..<(one.w - r) {
            let p = one.rgb(x, y)
            guard isWhite(p.r, p.g, p.b) else { continue }
            var interior = true
            outer: for dy in stride(from: -r, through: r, by: 4) { for dx in stride(from: -r, through: r, by: 4) {
                let q = one.rgb(x + dx, y + dy)
                if !isWhite(q.r, q.g, q.b) { interior = false; break outer }
            }}
            guard interior else { continue }
            checked += 1
            let q = two.rgb(x, y)
            if !isWhite(q.r, q.g, q.b) { hidden += 1 }
        }}
        XCTAssertGreaterThan(checked, 1000)
        XCTAssertEqual(hidden, 0, "上の行の塗りが、下の行の縁取りに隠されている")
    }

    // MARK: B4

    func testB4StretchStrengthClampsToMinusHalf() {
        XCTAssertEqual(TextStyle.Stretch(strength: -1).normalized.strength, -0.5)
        XCTAssertEqual(TextStyle.Stretch(strength: -1).strengthOrDefault, -0.5)
        XCTAssertEqual(TextStyle.Stretch(strength: -0.3).normalized.strength, -0.3)
        XCTAssertEqual(TextStyle.Stretch.strengthRange, -0.5...1)
    }

    func testB4NegativeStretchDoesNotCollapseGlyph() throws {
        var c = textClip("あいう", size: 100)
        let plain = try render(c).count { r, g, b in !isBg(r, g, b) }
        var st = TextStyle(); st.stretch = TextStyle.Stretch(anchorX: 0.5, anchorY: 0.5, strength: -1)
        c.textStyle = st
        let shrunk = try render(c).count { r, g, b in !isBg(r, g, b) }
        XCTAssertLessThan(shrunk, plain)
        XCTAssertGreaterThan(Double(shrunk), Double(plain) * 0.3, "強さ −1 でも字形が潰れない(\(shrunk) / \(plain))")
    }

    // MARK: C1

    func testC1SpanTransformTimesStretchStaysInsideContentBounds() throws {
        for strength in [0.3, 0.6, 1.0] {
            var c = textClip("あいう", size: 80)
            var st = TextStyle()
            st.stretch = TextStyle.Stretch(anchorX: 1, anchorY: 1, strength: strength)
            st.shadow = TextStyle.Shadow()
            c.textStyle = st
            c.charDecor = [CharStyleSpan(base: "あ", rotation: 45, scale: 2)]
            var p = Project(); p.width = 1600; p.height = 900; p.bg = "#00ff00"; p.characters = []
            var tr = Track(name: "L1"); tr.clips = [c]; p.tracks = [tr]
            let r = Renderer(project: p, assets: RenderAssets())
            let bounds = try XCTUnwrap(r.contentBounds(c, pose: ClipPose(c, at: 0.5), t: 0.5))
            let px = try render(c, w: 1600, h: 900)
            let ink = try XCTUnwrap(inkBounds(px, where: { r, g, b in !isBg(r, g, b) }))
            XCTAssertGreaterThanOrEqual(Double(ink.minX), bounds.minX, "strength \(strength)")
            XCTAssertLessThanOrEqual(Double(ink.maxX), bounds.maxX, "strength \(strength)")
            XCTAssertGreaterThanOrEqual(Double(ink.minY), bounds.minY, "strength \(strength)")
            XCTAssertLessThanOrEqual(Double(ink.maxY), bounds.maxY, "strength \(strength)")
        }
    }

    func testC1OverflowCountsItalicSkew() {
        let s = [CharStyleSpan(base: "あ", scale: 2)]
        XCTAssertGreaterThan(CharDecor.overflow(s, size: 100, italic: true), CharDecor.overflow(s, size: 100))
    }

    // MARK: C2

    private func clipJSON(_ charDecor: Any) throws -> Data {
        var c = Clip(); c.type = .text; c.text = "あいう"
        let data = try JSONEncoder().encode(c)
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        obj["charDecor"] = charDecor
        return try JSONSerialization.data(withJSONObject: obj)
    }

    func testC2OneBadElementKeepsOthersAndSurvivesEditing() throws {
        let data = try clipJSON([
            ["base": "あ", "color": "#0000ff"],
            ["base": "い", "rotation": "10"], // 型違い
            ["base": "う", "scale": 2, "future": "x"], // 未知キー
        ])
        var c = try JSONDecoder().decode(Clip.self, from: data)
        XCTAssertEqual(c.charDecor.map(\.base), ["あ", "う"], "型違いの 1 要素だけが落ちる")
        XCTAssertEqual(c.charDecor[1].extra["future"], .string("x"))
        XCTAssertNotNil(c.extra["charDecor"])
        // UI から span を足して保存しても、元の生の値が消えない
        _ = CharDecorEditing.update(&c) { $0[0].color = "#ff0000" }
        let json = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        XCTAssertTrue(json.contains("\"rotation\":\"10\""), json)
        XCTAssertTrue(json.contains("\"future\":\"x\""), json)
        let back = try JSONDecoder().decode(Clip.self, from: try JSONEncoder().encode(c))
        XCTAssertEqual(back.charDecor, c.charDecor)
        XCTAssertNotNil(back.extra["charDecor"])
    }

    func testC2NonArrayValueSurvivesAddingSpan() throws {
        var c = try JSONDecoder().decode(Clip.self, from: try clipJSON(42))
        XCTAssertTrue(c.charDecor.isEmpty)
        XCTAssertNotNil(CharDecorEditing.add(&c, base: "あ"))
        let json = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        XCTAssertTrue(json.contains("42"), json)
        XCTAssertTrue(json.contains("\"base\":\"あ\""), json)
    }

    // MARK: C3 / C4

    func testC3DiagnoseCountsCRLFAsOneNewline() {
        let st = CharDecor.diagnose([CharStyleSpan(base: "い", color: "#0000ff")], in: "あ\r\nい")
        XCTAssertEqual(st, [.applied(start: 2, count: 1)])
    }

    func testC3CRLFSecondLineSpanLandsOnSecondLine() throws {
        var c = textClip("あ\r\nい", size: 100)
        c.charDecor = [CharStyleSpan(base: "い", color: "#0000ff")]
        let px = try render(c)
        let blue = try XCTUnwrap(inkBounds(px, where: { r, g, b in isBlue(r, g, b) }))
        XCTAssertGreaterThan(blue.minY, 150, "青は 2 行目(下の行)に出る")
        let n = px.count { r, g, b in isBlue(r, g, b) }
        XCTAssertGreaterThan(n, 100)
    }

    func testC4CounterDigitsAreNotDecorated() throws {
        var c = textClip("あ", size: 100)
        c.counter = TextCounter(from: 5, to: 5, format: "ss")
        c.charDecor = [CharStyleSpan(base: "5", color: "#0000ff")] // 本文に無い(カウンターの数字)
        let px = try render(c)
        XCTAssertEqual(px.count { r, g, b in isBlue(r, g, b) }, 0)
    }

    // MARK: C5

    func testC5GradientFrameIgnoresColoredChars() throws {
        var c = textClip("あいう", size: 100)
        var st = TextStyle()
        st.gradient = TextStyle.Gradient(color1: "#ff0000", color2: "#ffff00", angle: 0)
        c.textStyle = st
        c.charDecor = [CharStyleSpan(base: "う", skew: 0.01)] // 色の無い(ほぼ変形無しの)span: 枠は全文字
        let ref = try render(c)
        c.charDecor = [CharStyleSpan(base: "う", color: "#0000ff", skew: 0.01)]
        let colored = try render(c)
        // 「あい」(左 2/3)の画素は変わらない
        let b = try XCTUnwrap(inkBounds(ref, where: { r, g, b in !isBg(r, g, b) }))
        let limit = b.minX + (b.maxX - b.minX) * 6 / 10
        var diff = 0
        for y in 0..<ref.h { for x in 0..<limit {
            let p = ref.rgb(x, y), q = colored.rgb(x, y)
            if abs(p.r - q.r) > 24 || abs(p.g - q.g) > 24 || abs(p.b - q.b) > 24 { diff += 1 }
        }}
        XCTAssertEqual(diff, 0, "端の文字に色を付けても、他の文字のグラデーションは変わらない")
    }

    // MARK: C9

    func testC9KaraokeOverlayKeepsRubyLinePitch() throws {
        var c = textClip("あ\nい", size: 90)
        c.duration = 10
        var st = TextStyle(); var hl = Highlight(); hl.color = "#ff0000"; hl.times = [0, 0]; st.highlight = hl
        c.textStyle = st
        c.ruby = [RubySpan(base: "あ", reading: "か")]
        c.charDecor = [CharStyleSpan(base: "あ", color: "#0000ff"), CharStyleSpan(base: "い", color: "#0000ff", rotation: 20)]
        let px = try render(c, t: 1)
        let blue = px.count { r, g, b in isBlue(r, g, b) }
        XCTAssertLessThan(blue, 40, "重ね描きの行が、本流の行と同じ位置に乗る(青が残らない): \(blue)")
        XCTAssertGreaterThan(px.count { r, g, b in r > 200 && g < 60 && b < 60 }, 200)
    }

    // MARK: C7 / C8

    func testC7RowKeysAreStableAcrossAddAndEditing() {
        var c = Clip(); c.type = .text; c.text = "あいう"
        c.charDecor = [CharStyleSpan(base: "あ", color: "#ff0000"), CharStyleSpan(base: "う", color: "#0000ff")]
        let before = CharDecorEditing.rowKeys(c.charDecor, in: c.text ?? "")
        XCTAssertNotNil(CharDecorEditing.add(&c, base: "い"))
        let after = CharDecorEditing.rowKeys(c.charDecor, in: c.text ?? "")
        XCTAssertEqual(after, [before[0], "s1", before[1]], "途中への追加で、他の行の鍵が動かない")
        // 装飾の無い span に装飾が付いても鍵は同じ(スライダーを動かした瞬間に行が作り直されない)
        var d = Clip(); d.type = .text; d.text = "あいう"; d.charDecor = [CharStyleSpan(base: "い")]
        let k0 = CharDecorEditing.rowKeys(d.charDecor, in: d.text ?? "")
        _ = CharDecorEditing.update(&d) { $0[0].rotation = 10 }
        XCTAssertEqual(CharDecorEditing.rowKeys(d.charDecor, in: d.text ?? ""), k0)
    }

    func testC8AddSkipsOccurrenceHeldByNoEffectSpan() {
        var c = Clip(); c.type = .text; c.text = "あいあ"
        c.charDecor = [CharStyleSpan(base: "あ")] // 装飾の無い span も位置(最初の「あ」)を占める
        let idx = CharDecorEditing.add(&c, base: "あ")
        XCTAssertEqual(idx, 1)
        let st = CharDecor.diagnose(CharDecorEditing.placed(c.charDecor), in: c.text ?? "")
        XCTAssertEqual(st, [.applied(start: 0, count: 1), .applied(start: 2, count: 1)], "同じ文字に重ならない")
    }

    // MARK: C6 性能(押し出し・多行・ストレッチ)

    func testC6DecorPathCostWithExtrudeMultilineStretch() throws {
        var c = textClip("装飾文字の\n第二弾を\n試す", size: 100)
        var st = TextStyle()
        st.stretch = TextStyle.Stretch(strength: 0.3)
        st.extrude = TextStyle.Extrude(color: "#ff00ff", angle: 45, length: 0.3)
        st.outers = [TextStyle.Outer(color: "#0000ff", width: 0.04)]
        c.textStyle = st
        c.charDecor = [CharStyleSpan(base: "装", rotation: 10, scale: 1.2), CharStyleSpan(base: "弾", color: "#ff0000", skew: 10)]
        _ = try render(c)
        let start = Date()
        let n = 5
        for _ in 0..<n { _ = try render(c) }
        let per = Date().timeIntervalSince(start) / Double(n)
        print("decor-render-extrude-ms-per-frame:", Int(per * 1000))
        // debug ビルドの実測は約 1.6 秒/コマ(押し出し 0.3・3 行・ストレッチ・span 2 件。docs/装飾文字スタイル.md の C6)。1 秒の軽い条件のガードとは別に、桁が変わらないことだけ守る
        XCTAssertLessThan(per, 4.0)
    }
}
