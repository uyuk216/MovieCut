import XCTest
import CoreGraphics
@testable import MovieCutCore

/// 装飾文字 第1弾: 縁取りの太さ・多重縁取り・押し出し・行ごとの帯・組み込みプリセット。
final class TextStyleDecorationTests: XCTestCase {
    struct Pixels {
        let w: Int, h: Int
        var d: [UInt8]
        func rgb(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) { let i = (y * w + x) * 4; return (Int(d[i]), Int(d[i + 1]), Int(d[i + 2])) }
        func centroid(where test: (Int, Int, Int) -> Bool) -> (x: Double, y: Double, n: Int)? {
            var sx = 0.0, sy = 0.0, n = 0
            for y in 0..<h { for x in 0..<w { let c = rgb(x, y); if test(c.r, c.g, c.b) { sx += Double(x); sy += Double(y); n += 1 } } }
            return n == 0 ? nil : (sx / Double(n), sy / Double(n), n)
        }
    }

    func render(_ clip: Clip, w: Int = 600, h: Int = 300, bg: String = "#00ff00") throws -> Pixels {
        var p = Project()
        p.width = w; p.height = h; p.bg = bg; p.characters = []
        var tr = Track(name: "L1"); tr.clips = [clip]
        p.tracks = [tr]
        let img = try XCTUnwrap(Renderer(project: p, assets: RenderAssets()).renderImage(t: 0.5))
        var d = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let c = CGContext(data: &d, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return Pixels(w: img.width, h: img.height, d: d)
    }

    func textClip(_ s: String, size: Double = 120, style: TextStyle? = nil) -> Clip {
        var c = Clip(); c.type = .text; c.start = 0; c.duration = 4; c.text = s; c.fontSize = size; c.x = 0.5; c.y = 0.5
        c.color = "#ffffff"; c.outline = "#ff0000"; c.textStyle = style
        return c
    }

    func isWhiteish(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 200 && g > 200 && b > 200 }
    func isGreen(_ r: Int, _ g: Int, _ b: Int) -> Bool { r < 60 && g > 200 && b < 60 }
    func isBlue(_ r: Int, _ g: Int, _ b: Int) -> Bool { r < 60 && g < 60 && b > 200 }
    func isBlack(_ r: Int, _ g: Int, _ b: Int) -> Bool { r + g + b < 60 }

    func colorRuns(_ px: Pixels, row y: Int, to x1: Int? = nil) -> [(name: String, length: Int)] {
        func name(_ r: Int, _ g: Int, _ b: Int) -> String? {
            if isBlack(r, g, b) { return "black" }
            if isWhiteish(r, g, b) { return "white" }
            if r > 200, g < 60, b < 60 { return "red" }
            if isBlue(r, g, b) { return "blue" }
            if isGreen(r, g, b) { return "green" }
            return nil
        }
        var runs: [(name: String, length: Int)] = []
        for x in 0..<(x1 ?? px.w) {
            let c = px.rgb(x, y)
            guard let n = name(c.r, c.g, c.b) else { continue }
            if runs.last?.name == n { runs[runs.count - 1].length += 1 } else { runs.append((n, 1)) }
        }
        return runs
    }

    /// 「I」の縦棒(白い部分の重心の行)。
    func stemRow(_ px: Pixels) throws -> Int { Int(try XCTUnwrap(px.centroid(where: isWhiteish)).y.rounded()) }

    func project(_ clip: Clip) -> Project {
        var p = Project(); p.width = 600; p.height = 300
        var tr = Track(name: "L1"); tr.clips = [clip]; p.tracks = [tr]
        return p
    }

    // MARK: 縁取りの太さ

    func testOutlineWidthChangesRedBandThickness() throws {
        func redRun(_ ow: Double?) throws -> Int {
            var st = TextStyle(); st.outlineWidth = ow
            let px = try render(textClip("I", style: st))
            let runs = colorRuns(px, row: try stemRow(px), to: 300)
            return try XCTUnwrap(runs.first { $0.name == "red" }).length
        }
        // 縁取りの帯(白の内側の線の外)の見える太さ = 大きさ × (全幅 − 0.1) / 2
        let thin = try redRun(0.15), def = try redRun(nil), thick = try redRun(0.4)
        XCTAssertTrue((2...9).contains(thin), "細い縁 \(thin)px")
        XCTAssertTrue((5...10).contains(def), "既定 \(def)px(120 × 0.06 ≒ 7.2)")
        XCTAssertTrue((16...24).contains(thick), "太い縁 \(thick)px(120 × 0.15 ≒ 18)")
        XCTAssertGreaterThan(thick, def + 8)
    }

    func testDefaultOutlineWidthIsPixelIdenticalToUnset() throws {
        var st = TextStyle(); st.outlineWidth = TextStyle.defaultOutlineWidth
        let a = try render(textClip("あいう\nabc", size: 48)), b = try render(textClip("あいう\nabc", size: 48, style: st))
        XCTAssertEqual(a.d, b.d, "既定と同じ値を明示しても見た目は変わらない")
        XCTAssertEqual(try render(textClip("I", style: TextStyle())).d, try render(textClip("I")).d)
    }

    // MARK: 多重縁取り

    func testMultiOuterBandsStackInOrder() throws {
        var st = TextStyle()
        st.outer = .init(color: "#000000", width: 0.04)
        st.outers = [.init(color: "#0000ff", width: 0.04)]
        let px = try render(textClip("I", style: st))
        let runs = colorRuns(px, row: try stemRow(px), to: 300)
        XCTAssertEqual(runs.map(\.name), ["green", "blue", "black", "red", "white"], "外側から 背景 → 2 段目(青)→ 1 段目(黒)→ 縁取り → 塗り")
        let blue = try XCTUnwrap(runs.first { $0.name == "blue" })
        XCTAssertTrue((2...8).contains(blue.length), "2 段目の帯 \(blue.length)px(120 × 0.04 ≒ 4.8)")
    }

    func testMaxBandsAreNotClippedAndTotalIsCapped() throws {
        var st = TextStyle()
        st.outlineWidth = TextStyle.outlineWidthRange.upperBound
        st.outer = .init(color: "#000000", width: 0.08)
        st.outers = [.init(color: "#0000ff", width: 0.08), .init(color: "#000000", width: 0.08), .init(color: "#0000ff", width: 0.08)]
        let n = st.normalized
        XCTAssertEqual(n.bands.map(\.widthOrDefault).reduce(0, +), TextStyle.maxBandTotal, accuracy: 1e-9, "帯の合計は上限で切る")
        XCTAssertEqual(n.outers?.count, TextStyle.maxOuters, "段数は上限(3)まで")
        XCTAssertEqual(n.outers?.map(\.width), [0.08, 0.08, 0.08], "保存値は切り詰めない(B)")
        let w = n.bands.dropFirst().map(\.width)
        XCTAssertEqual(w.count, 3)
        for (got, want) in zip(w, [0.08, 0.04, 0.0]) { XCTAssertEqual(got, want, accuracy: 1e-9, "描画の合計の上限(0.2)に合わせて、2 段目は 0.04 に縮み、3 段目は 0 になる") }
        let px = try render(textClip("I", style: st))
        let runs = colorRuns(px, row: try stemRow(px), to: 300)
        // 外側から: 背景 → 黒(縮んだ 0.04)→ 青(0.08)→ 黒(1 段目 0.08)→ 縁取り → 塗り。各帯が端で切れていない
        XCTAssertEqual(runs.map(\.name), ["green", "black", "blue", "black", "red", "white"])
        XCTAssertTrue((3...7).contains(runs[1].length), "最も外の帯 \(runs[1].length)px(0.04 × 120 ≒ 4.8)")
        XCTAssertTrue((7...12).contains(runs[2].length), "その内側の帯 \(runs[2].length)px(0.08 × 120 ≒ 9.6)")
    }

    func testLineOverflowIsZeroForLegacyStylesAndGrowsWithBands() {
        var st = TextStyle(); st.outer = .init(color: "#000000", width: TextStyle.Outer.maxWidth)
        XCTAssertEqual(st.lineOverflow(size: 100), 0, accuracy: 1e-9, "従来の縁取り + 外縁 1 段は余白に収まる(作業範囲は従来と同じ)")
        XCTAssertEqual(TextStyle().lineOverflow(size: 100), 0)
        var big = TextStyle(); big.outlineWidth = 0.4; big.outer = .init(color: "#000000", width: 0.08)
        big.outers = [.init(color: "#000000", width: 0.08), .init(color: "#000000", width: 0.04)]
        XCTAssertEqual(big.lineOverflow(size: 100), 20 + 100.0 / 64, accuracy: 1e-9, "半幅 0.2 + 0.2 = 0.4 のうち、余白 0.2 を超える分 + 疑似ボールドの上限 size/64")
        var ex = TextStyle(); ex.extrude = .init(color: "#000000", angle: 45, length: 0.3)
        XCTAssertEqual(ex.lineOverflow(size: 100), 30, accuracy: 1e-9)
    }

    // MARK: 押し出し

    func testExtrudeExtendsInDirectionWithoutGaps() throws {
        var st = TextStyle(); st.extrude = .init(color: "#0000ff", angle: 0, length: 0.3)
        let px = try render(textClip("I", style: st))
        let y = try stemRow(px)
        let runs = colorRuns(px, row: y, to: 400)
        XCTAssertEqual(runs.map(\.name), ["green", "red", "white", "red", "blue", "green"], "右へ押し出し: 縁取りの外側の右だけに青が伸びる")
        let blue = try XCTUnwrap(runs.first { $0.name == "blue" })
        XCTAssertTrue((30...40).contains(blue.length), "押し出しの長さ \(blue.length)px(120 × 0.3 = 36)")
        // 青の範囲に背景(緑)の隙間(縞)が無い
        let xs = (0..<400).filter { isBlue(px.rgb($0, y).r, px.rgb($0, y).g, px.rgb($0, y).b) }
        let (lo, hi) = (try XCTUnwrap(xs.first), try XCTUnwrap(xs.last))
        for x in lo...hi { let c = px.rgb(x, y); XCTAssertFalse(isGreen(c.r, c.g, c.b), "x=\(x) に隙間") }
    }

    func testExtrudeDownwardAndDiagonalHaveNoStripes() throws {
        var down = TextStyle(); down.extrude = .init(color: "#0000ff", angle: 90, length: 0.4)
        let base = try render(textClip("I"))
        let withEx = try render(textClip("I", style: down))
        func bottom(_ p: Pixels, _ f: (Int, Int, Int) -> Bool) -> Int { (0..<p.h).filter { y in (0..<p.w).contains { f(p.rgb($0, y).r, p.rgb($0, y).g, p.rgb($0, y).b) } }.max() ?? -1 }
        XCTAssertEqual(bottom(base, isBlue), -1, "押し出し無しには青が無い")
        XCTAssertGreaterThan(bottom(withEx, isBlue), bottom(withEx, isWhiteish) + 30, "下へ押し出し: 文字の下に青が伸びる")
        // 斜め(45°)でも、縦棒の中央の列で青の連なりに隙間が無い
        var diag = TextStyle(); diag.extrude = .init(color: "#0000ff", angle: 45, length: 0.4)
        let px = try render(textClip("I", style: diag))
        let c = try XCTUnwrap(px.centroid(where: isWhiteish))
        let col = Int(c.x.rounded()) + 30  // 縦棒の右側(押し出しの上)
        let ys = (0..<px.h).filter { isBlue(px.rgb(col, $0).r, px.rgb(col, $0).g, px.rgb(col, $0).b) }
        if let lo = ys.first, let hi = ys.last { for y in lo...hi { let p = px.rgb(col, y); XCTAssertFalse(isGreen(p.r, p.g, p.b), "y=\(y) に隙間") } }
        XCTAssertFalse(ys.isEmpty)
    }

    func testExtrudeCoexistsWithShadowAndIsInsideShadowShape() throws {
        var st = TextStyle()
        st.extrude = .init(color: "#0000ff", angle: 0, length: 0.2)
        st.shadow = .init(color: "#000000", dx: 0, dy: 40, blur: 0, opacity: 1)
        let px = try render(textClip("I", style: st))
        // 影は押し出しを含んだ形で下へずれる: 青の下にも黒がある
        let blue = try XCTUnwrap(px.centroid(where: isBlue))
        let col = Int(blue.x.rounded())
        var sawBlue = false, blackBelow = false
        for y in 0..<px.h {
            let c = px.rgb(col, y)
            if isBlue(c.r, c.g, c.b) { sawBlue = true }
            if sawBlue, isBlack(c.r, c.g, c.b) { blackBelow = true }
        }
        XCTAssertTrue(blackBelow, "押し出しの青の下に、同じ形の影(黒)が出る")
    }

    // MARK: 行ごとの帯

    func blackSpan(_ px: Pixels, row y: Int) -> Int? {
        let xs = (0..<px.w).filter { isBlack(px.rgb($0, y).r, px.rgb($0, y).g, px.rgb($0, y).b) }
        guard let lo = xs.first, let hi = xs.last else { return nil }
        return hi - lo
    }

    func bandWidths(text: String, perLine: Bool) throws -> (short: Int, long: Int) {
        var st = TextStyle(); st.box = .init(color: "#000000", opacity: 1, paddingX: 10, paddingY: 2, cornerRadius: 0, perLine: perLine ? true : nil)
        var c = textClip(text, size: 60, style: st); c.outline = "#000000"
        let px = try render(c)
        // 2 行の中心の行(帯の上端・下端より内側)。帯の左右の端で測る
        let cy = 150.0, pitch = 60 * TextStyle.defaultLineHeight
        let y1 = Int(cy - pitch / 2) , y2 = Int(cy + pitch / 2)
        return (try XCTUnwrap(blackSpan(px, row: y1 - 8)), try XCTUnwrap(blackSpan(px, row: y2 + 8)))
    }

    func testPerLineBandFollowsEachLinesWidth() throws {
        let per = try bandWidths(text: "A\nBBBBBBBB", perLine: true)
        XCTAssertLessThan(per.short + 100, per.long, "行ごと: 短い行の帯は細い(\(per))")
        let block = try bandWidths(text: "A\nBBBBBBBB", perLine: false)
        XCTAssertEqual(block.short, block.long, accuracy: 3, "従来: ブロック全体 1 枚で、行の幅は同じ(\(block))")
    }

    func testPerLineBandAlsoWorksOnTaggedText() throws {
        let per = try bandWidths(text: "<#ff0000>A</#>\nBBBBBBBB", perLine: true)
        XCTAssertLessThan(per.short + 100, per.long, "タグ付きの経路でも行ごとの帯(\(per))")
    }

    // MARK: 保存・読み戻し

    func testRoundTripOfNewFieldsAndUnknownKeys() throws {
        var st = TextStyle()
        st.outlineWidth = 0.3
        st.outer = .init(color: "#112233", width: 0.03)
        st.outers = [.init(color: "#445566", width: 0.02), .init(color: "#778899", width: 0.01)]
        st.extrude = .init(color: "#aabbcc", angle: 30, length: 0.15)
        st.box = .init(color: "#000000", opacity: 0.8, paddingX: 10, paddingY: 3, cornerRadius: 0, perLine: true)
        st.extra["future"] = .number(7)
        let data = try project(textClip("a", style: st)).encoded()
        let back = try Project.decode(from: data)
        XCTAssertEqual(back.tracks[0].clips[0].textStyle, st)
        XCTAssertEqual(try back.encoded(), data)
        // 旧形式(新しい項目なし)は、未指定のまま読める
        let old = try JSONDecoder().decode(TextStyle.self, from: Data(##"{"outer":{"color":"#000000","width":0.04},"box":{"opacity":0.5}}"##.utf8))
        XCTAssertNil(old.outers); XCTAssertNil(old.outlineWidth); XCTAssertNil(old.extrude); XCTAssertNil(old.box?.perLine)
        let text = String(decoding: try project(textClip("a", style: old)).encoded(), as: UTF8.self)
        for k in ["outers", "outlineWidth", "extrude", "perLine"] { XCTAssertFalse(text.contains("\"\(k)\""), "\(k) は未設定なら書かない") }
        // 新しい項目が読めない形のときは、捨てずに extra に残して書き戻す
        let bad = try JSONDecoder().decode(TextStyle.self, from: Data(#"{"extrude":"x","outers":5,"outlineWidth":"w"}"#.utf8))
        XCTAssertNil(bad.extrude); XCTAssertNil(bad.outers); XCTAssertNil(bad.outlineWidth)
        XCTAssertEqual(Set(bad.extra.keys), ["extrude", "outers", "outlineWidth"])
        XCTAssertFalse(bad.isEmpty)
    }

    // A: perLine は TextStyle 直下の boxPerLine に保存する(旧アプリの TextStyle.extra が保持する)
    func testPerLineSurvivesOldAppSaveViaBoxPerLineKey() throws {
        var st = TextStyle(); st.box = .init(color: "#000000", opacity: 0.8, paddingX: 10, paddingY: 3, cornerRadius: 0, perLine: true)
        let json = String(decoding: try JSONEncoder().encode(st), as: UTF8.self)
        XCTAssertTrue(json.contains("\"boxPerLine\""))
        let boxJSON = try XCTUnwrap(json.range(of: "\"box\":{")).upperBound
        XCTAssertFalse(json[boxJSON...].prefix(while: { $0 != "}" }).contains("perLine"), "箱の中には書かない")
        // 旧アプリ相当: boxPerLine を知らない読み手は、未知キーとして extra に持ち、そのまま書き戻す
        var old = try JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8))
        XCTAssertEqual(old["boxPerLine"], .bool(true))
        old["shadow"] = nil
        let resaved = try JSONEncoder().encode(old)
        XCTAssertEqual(try JSONDecoder().decode(TextStyle.self, from: resaved).box?.perLine, true)
        // 箱が無いときの boxPerLine は捨てず extra へ
        let orphan = try JSONDecoder().decode(TextStyle.self, from: Data(#"{"boxPerLine":true}"#.utf8))
        XCTAssertNil(orphan.box); XCTAssertNotNil(orphan.extra["boxPerLine"])
    }

    // B: 合計の切り詰めは保存に残さない(描画の bands だけ)
    func testBandTotalTrimIsNotStoredSoSliderRestores() {
        var c = textClip("a")
        XCTAssertTrue(TextStyleEditing.update(&c) { $0.outer = .init(color: "#000000", width: 0.04); $0.outers = [.init(color: "#111111", width: 0.08), .init(color: "#222222", width: 0.08)] })
        XCTAssertTrue(TextStyleEditing.update(&c) { $0.outer?.width = 0.08 })
        XCTAssertEqual(c.textStyle?.outers?[1].width, 0.08, "保存値は切り詰めない")
        XCTAssertEqual(c.textStyle?.bands.map(\.widthOrDefault).reduce(0, +) ?? 0, TextStyle.maxBandTotal, accuracy: 1e-9, "描画だけが合計 0.2 に収める")
        XCTAssertTrue(TextStyleEditing.update(&c) { $0.outer?.width = 0.04 })
        XCTAssertEqual(c.textStyle?.bands.map(\.widthOrDefault), [0.04, 0.08, 0.08])
    }

    // F: outer が無く outers だけなら、先頭を outer へ繰り上げる(描画は同じ)
    func testOutersOnlyPromotesFirstToOuter() throws {
        let s = try JSONDecoder().decode(TextStyle.self, from: Data(##"{"outers":[{"color":"#111111","width":0.03},{"color":"#222222","width":0.02}]}"##.utf8))
        let n = s.normalized
        XCTAssertEqual(n.outer?.color, "#111111"); XCTAssertEqual(n.outers?.count, 1)
        XCTAssertEqual(n.bands, s.bands)
    }

    func testNewFieldsAreClampedAndMakeStyleNonEmpty() throws {
        let s = try JSONDecoder().decode(TextStyle.self, from: Data(#"{"outlineWidth":9,"extrude":{"length":9,"angle":1000,"color":"zz"},"outers":[{"width":9},{"width":9},{"width":9},{"width":9},{"width":9}]}"#.utf8)).normalized
        XCTAssertEqual(s.outlineWidth, TextStyle.outlineWidthRange.upperBound)
        XCTAssertEqual(s.extrude?.length, TextStyle.Extrude.maxLength)
        XCTAssertEqual(s.extrude?.angle, 360)
        XCTAssertEqual(s.extrude?.color, "#000000")
        XCTAssertLessThanOrEqual(s.outers?.count ?? 0, TextStyle.maxOuters)
        XCTAssertLessThanOrEqual(s.bands.map(\.widthOrDefault).reduce(0, +), TextStyle.maxBandTotal + 1e-9)
        XCTAssertEqual(try JSONDecoder().decode(TextStyle.self, from: Data(#"{"outlineWidth":0}"#.utf8)).normalized.outlineWidth, TextStyle.outlineWidthRange.lowerBound)
        var only = TextStyle(); only.extrude = .init()
        XCTAssertFalse(only.isEmpty)
        var c = textClip("a")
        XCTAssertTrue(TextStyleEditing.update(&c) { $0.outlineWidth = 0.3 })
        XCTAssertTrue(TextStyleEditing.update(&c) { $0.outlineWidth = nil })
        XCTAssertNil(c.textStyle, "新しい項目だけでも編集でき、外せば項目ごと消える")
        var e = TextStyle(); e.outers = []
        XCTAssertNil(e.normalized.outers, "空の配列は書かない")
    }

    func testLineKeyAndAffectsLineCoverNewFields() {
        let base = TextStyle()
        XCTAssertFalse(base.affectsLine)
        var keys = Set<String>([base.lineKey])
        var a = TextStyle(); a.outlineWidth = 0.3
        var b = TextStyle(); b.outers = [.init(color: "#000000", width: 0.03)]
        var c = TextStyle(); c.extrude = .init()
        var d = c; d.extrude?.angle = 90
        for s in [a, b, c, d] { XCTAssertTrue(s.affectsLine); keys.insert(s.lineKey) }
        XCTAssertEqual(keys.count, 5, "新しい項目ごとに行ビットマップのキャッシュ鍵が変わる")
    }

    // MARK: プリセット

    func testJikkyoPresetsCarryNewFieldsAndApplyAndSave() throws {
        let big = try XCTUnwrap(TextStyleLibrary.builtins.first { $0.name == "実況ビッグ" })
        let yellow = try XCTUnwrap(TextStyleLibrary.builtins.first { $0.name == "実況イエロー" })
        XCTAssertTrue(big.isBuiltin && yellow.isBuiltin)
        let bs = try XCTUnwrap(big.look.style)
        XCTAssertNotNil(bs.outlineWidth); XCTAssertNotNil(bs.extrude); XCTAssertEqual(bs.box?.perLine, true)
        XCTAssertEqual(big.look.color, "#ffffff")
        XCTAssertEqual(bs.extrude?.angle, 45)
        let ys = try XCTUnwrap(yellow.look.style)
        XCTAssertNotNil(ys.outer); XCTAssertEqual(ys.outers?.count, 2)
        XCTAssertEqual(yellow.look.color, "#ffe600")
        for s in [bs, ys] { XCTAssertEqual(s.normalized, s) }
        // 通常の適用: 新項目ごとクリップへ入る
        var clip = textClip("a")
        XCTAssertTrue(big.look.apply(to: &clip))
        XCTAssertEqual(clip.textStyle?.extrude, bs.extrude)
        XCTAssertEqual(clip.textStyle?.box?.perLine, true)
        // 保存(見た目の取り込み → 保存 → 読み戻し)でも新項目が残る
        var list: [SavedTextStyle] = []
        TextStyleLibrary.add(&list, name: "mine", look: TextLook(of: clip))
        let suite = "mc-deco-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        TextStyleLibrary.saveUser(list, to: defaults)
        XCTAssertEqual(TextStyleLibrary.loadUser(from: defaults).first?.look.style?.extrude, bs.extrude)
        // 見た目: 実況ビッグは文字の下に黒の押し出しと、行ごとの帯が出る
        let px = try render(textClip("実況", size: 100, style: bs))
        XCTAssertNotNil(px.centroid(where: isWhiteish))
    }
}
