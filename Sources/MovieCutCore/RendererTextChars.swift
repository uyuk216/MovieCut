import Foundation
import CoreGraphics

/// 単位ごとに動かす描き方の指定(入場・退場・ループのずらし分)。
struct CharAnimSpec {
    /// 入場(ずらしあり)。
    var inAnim: TextAnim? = nil
    /// 退場(ずらしあり)。
    var outAnim: TextAnim? = nil
    /// ループ(ずらしあり)。
    var loopAnim: TextAnim? = nil
    /// クリップの頭からの秒。
    var rel: Double
    /// クリップの終わりまでの残り秒。
    var relEnd: Double = .infinity
    /// 呼び出し側の濃さ(フェード・トランジションと全体の動きの合成)。文字ごとの濃さに掛ける。
    var baseAlpha: Double = 1
}

extension Renderer {
    /// 縦書きの文字、または 1 文字ずつ動いている文字を描く。位置は全文字ぶんで決めるので、文字が増えても動かない。
    /// 動いていない縦書きは、全体の輪郭をひとまとめにして 1 枚のビットマップにし、横書きと同じようにキャッシュする。
    func drawTextChars(_ text: String, x: Double, y: Double, size: Double, color: String, font: String, outline: String, ctx: CGContext,
                       cacheable: Bool, style: TextStyle?, visible: Int?, charAnim: CharAnimSpec?, markupRubies: [MarkupRuby] = []) {
        let fillC = parseHexColor(color) ?? parseHexColor("#ffffff")!
        let outC = parseHexColor(outline) ?? parseHexColor("#000000")!
        let f = TextCache.font(name: font, size: size, bold: style?.boldOrDefault ?? true, weight: style?.weightValue)
        let spacing = style?.letterSpacingOrDefault ?? 0
        let lineHeight = style?.lineHeightOrDefault ?? TextStyle.defaultLineHeight
        let align = style?.alignOrDefault ?? .center
        let vertical = style?.verticalOrDefault ?? false

        // 配置(文字ごとの輪郭と、ctx を移す点)
        var items: [(ch: PlacedChar, origin: CGPoint)] = []
        let boxW: Double, boxH: Double
        if vertical {
            // ルビがあるときは、読みを置く分だけ列の間隔を広げる(textBlockSize と同じ実効値)
            let vLineHeight = markupRubies.isEmpty ? lineHeight : Renderer.verticalEffectiveLineHeight(style, rubies: markupRubies)
            let lay = VerticalText.layout(text, font: f, size: size, spacing: spacing, lineHeight: vLineHeight, align: align)
            items = lay.chars.map { ($0, CGPoint(x: x, y: y)) }
            boxW = lay.width; boxH = lay.height
        } else {
            let italic = style?.italicOrDefault ?? false
            let lines = TextAnimMath.splitLines(text) // CRLF: 行末の "\r" は単位割り当ての数え方に合わせ落とす
            let pitch = size * lineHeight
            let widths = lines.map { TextCache.layout(f, font: font, line: $0, spacing: spacing, italic: italic).width }
            let blockW = widths.max() ?? 0
            var index = 0
            for (i, ln) in lines.enumerated() {
                let yy = y + (Double(i) - Double(lines.count - 1) / 2) * pitch
                let baseline = yy + (f.ascent - f.descent) / 2
                let ox: Double
                switch align {
                case .center: ox = x - widths[i] / 2
                case .left: ox = x - blockW / 2
                case .right: ox = x + blockW / 2 - widths[i]
                }
                let parts = f.perCharLayout(ln, spacing: spacing, italic: italic).chars
                for p in parts {
                    let bb = p.boundingBoxOfPath
                    let cx = (bb.isNull || bb.isInfinite) ? 0 : bb.midX
                    items.append((PlacedChar(path: p, center: CGPoint(x: cx, y: (f.ascent - f.descent) / 2), index: index), CGPoint(x: ox, y: baseline)))
                    index += 1
                }
            }
            boxW = blockW; boxH = Double(lines.count) * pitch
        }
        Renderer.drawTextBox(style?.box, x: x, y: y, blockW: boxW, blockH: boxH, ctx: ctx)

        // 動いている: 単位ごとに、遅れ・拡大・濃さ・ずれを付けて直接描く
        if let ca = charAnim {
            // 単位の割り当て(縦書きは文字単位だけ。横書きは付け先ごとに表を作る)
            let charCount = items.count
            func table(_ a: TextAnim?) -> [Int]? {
                guard !vertical, let a, let u = a.staggerUnit else { return nil }
                return TextAnimMath.unitIndices(text: text, unit: u)
            }
            let inTable = table(ca.inAnim), outTable = table(ca.outAnim), loopTable = table(ca.loopAnim)
            func unitIndex(_ table: [Int]?, _ charIndex: Int) -> Int { table?[charIndex] ?? charIndex }
            func unitTotal(_ table: [Int]?) -> Int { (table?.max() ?? -1) + 1 }
            for it in items {
                if let v = visible, it.ch.index >= v { continue }
                guard !it.ch.path.isEmpty else { continue }
                var alpha = 1.0, scale = 1.0, dx = 0.0, dy = 0.0, hidden = false
                if let a = ca.inAnim {
                    let r = TextAnimMath.unitState(a, unitIndex: unitIndex(inTable, it.ch.index), rel: ca.rel, size: size)
                    if r.hidden { hidden = true }
                    alpha *= r.state.alpha; scale *= r.state.scale; dx += r.state.dx; dy += r.state.dy
                }
                if let a = ca.outAnim {
                    let r = TextAnimMath.unitStateOut(a, unitIndex: unitIndex(outTable, it.ch.index), unitCount: outTable != nil ? unitTotal(outTable) : charCount, relEnd: ca.relEnd, size: size)
                    if r.hidden { hidden = true }
                    alpha *= r.state.alpha; scale *= r.state.scale; dx += r.state.dx; dy += r.state.dy
                }
                if let a = ca.loopAnim {
                    let s = TextAnimMath.loopUnitState(a, unitIndex: unitIndex(loopTable, it.ch.index), rel: ca.rel, size: size)
                    alpha *= s.alpha; scale *= s.scale; dx += s.dx; dy += s.dy
                }
                if hidden { continue }
                ctx.saveGState()
                if alpha != 1 || ca.baseAlpha != 1 { ctx.setAlpha(CGFloat(ca.baseAlpha * alpha)) }
                ctx.translateBy(x: CGFloat(it.origin.x + dx), y: CGFloat(it.origin.y + dy))
                if scale != 1 {
                    // 文字の中心を基準に拡大(中心は y 上向きの値なので、ctx では符号を反転)
                    ctx.translateBy(x: CGFloat(it.ch.center.x), y: CGFloat(-it.ch.center.y))
                    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                    ctx.translateBy(x: CGFloat(-it.ch.center.x), y: CGFloat(it.ch.center.y))
                }
                Renderer.paintLine((it.ch.path, 0), f, size: size, fill: fillC, outline: outC, ctx: ctx, style: style)
                ctx.restoreGState()
            }
            return
        }

        // 動いていない縦書き: 見える文字の輪郭を 1 つにまとめて、ビットマップにキャッシュして貼る
        let all = CGMutablePath()
        for it in items {
            if let v = visible, it.ch.index >= v { continue }
            if !it.ch.path.isEmpty { all.addPath(it.ch.path) }
        }
        // 縦書きのルビ: 読みを親文字の列の右側に縦に並べる
        if vertical, !markupRubies.isEmpty {
            var vIndex: [Int: Int] = [:]
            var vc = 0
            for (i, ch) in text.enumerated() { if !TextAnimMath.isLineBreak(ch) { vIndex[i] = vc; vc += 1 } }
            var byIndex: [Int: PlacedChar] = [:]
            for it in items { byIndex[it.ch.index] = it.ch }
            for r in markupRubies {
                guard let vs = vIndex[r.start], let ve = vIndex[r.end - 1], let first = byIndex[vs], let last = byIndex[ve] else { continue }
                if let v = visible, vs >= v { continue }
                let rsize = size * r.sizeRatio
                guard rsize > 0 else { continue }
                let rf = TextCache.font(name: r.fontName ?? font, size: rsize, bold: r.bold ?? (style?.boldOrDefault ?? true))
                let rx = first.center.x + size / 2 + rsize / 2 + size * 0.08
                let cyMid = (first.center.y + last.center.y) / 2
                let reading = Array(r.reading)
                for (k, rch) in reading.enumerated() {
                    let cy = cyMid + (Double(reading.count - 1) / 2 - Double(k)) * rsize
                    let g = VerticalText.glyph(rch, font: rf, size: rsize)
                    guard !g.path.isEmpty else { continue }
                    let t: CGAffineTransform
                    if g.upright {
                        t = CGAffineTransform(translationX: CGFloat(rx - g.advance / 2), y: CGFloat(cy - (rf.ascent - rf.descent) / 2))
                    } else {
                        t = CGAffineTransform(translationX: CGFloat(rx), y: CGFloat(cy + rsize / 2))
                    }
                    var tt = t
                    if let moved = g.path.copy(using: &tt) { all.addPath(moved) }
                }
            }
        }
        guard !all.isEmpty else { return }
        let line = (path: all as CGPath, width: boxW)
        let ix = floor(x), iy = floor(y)
        let fx = x - ix, fy = y - iy
        let k = cacheable ? 1.0 : min(4, max(1, Double(hypot(ctx.ctm.a, ctx.ctm.b))))
        let lineStyle: TextStyle? = (style?.affectsLine ?? false) ? style : nil
        let build = { Renderer.rasterizeLine(line, f, size: size, fill: fillC, outline: outC, fx: fx, fy: fy, style: lineStyle, k: k) }
        var key = "V|\(font)|\(size)|\(text)|\(visible ?? -1)|\(color)|\(outline)|\(fx)|\(fy)|\(lineHeight)|\(align.rawValue)|\(spacing)|\(style?.boldOrDefault ?? true)|\(lineStyle?.lineKey ?? "")"
        if vertical, !markupRubies.isEmpty { key += "|RB" + markupRubies.map { "\($0.start),\($0.end),\($0.reading),\($0.sizeRatio),\($0.fontName ?? "-"),\($0.bold == nil ? "-" : ($0.bold! ? "1" : "0"))" }.joined(separator: ";") }
        if let bm = cacheable ? TextCache.bitmap(key: key, build: build) : build() {
            drawCG(ctx, bm.image, CGRect(x: ix + bm.x, y: iy + bm.y, width: Double(bm.image.width) / bm.k, height: Double(bm.image.height) / bm.k))
        }
    }

    /// 字幕(ボイスの文字)。画面下の中央、縦書きのときは右端に寄せる。文字クリップと同じアニメーション(1 文字ずつも)が使える。
    func drawSubtitle(_ c: Clip, t: Double, outline: String, ctx: CGContext, W: Double, H: Double) {
        let text = c.subtitleBody   // 字幕の文を優先(無ければ読み上げ文)。空なら字幕なし
        guard !text.isEmpty else { return }
        let size = c.fontSize ?? 64
        let style = c.textStyle
        // 文字制御タグがあるときは、タグを文字として数えない
        let animText = TextMarkup.plainIfTagged(text, baseSize: size, baseLetterSpacing: style?.letterSpacingOrDefault ?? 0)
        var x = W / 2, y = H * project.subtitleYOrDefault
        if style?.verticalOrDefault == true {
            let b = textBlockSize(text, size: size, font: c.fontOrDefault, style: style)
            x = W - max(size * 0.6, W * 0.03) - b.width / 2
            y = H / 2
        }
        var visible: Int?
        var charAnim: CharAnimSpec?
        var scale = 1.0, alpha = 1.0, dx = 0.0, dy = 0.0, moving = false
        let rel = t - c.start
        let relEnd = c.start + c.duration - t
        // ずらしのある動きは単位ごとに描く(字幕ではスクロールを使わない)。
        // 縦書きでは単位表を作らず文字単位に落ちるので、動きの窓の判定も文字数で数える
        let vertical = style?.verticalOrDefault ?? false
        func effUnitCount(_ u: TextAnimUnit) -> Int {
            vertical ? TextAnimMath.charCount(text: animText) : TextAnimMath.unitCount(text: animText, unit: u)
        }
        var spec = CharAnimSpec(rel: rel, relEnd: relEnd)
        var useChars = false
        if let a = c.textAnim, !(a.known?.isScroll ?? false), let u = a.staggerUnit, TextAnimMath.unitActive(a, unitCount: effUnitCount(u), rel: rel) { spec.inAnim = a; useChars = true }
        if let a = c.textAnimOut, let u = a.staggerUnit, TextAnimMath.unitOutActive(a, unitCount: effUnitCount(u), relEnd: relEnd) { spec.outAnim = a; useChars = true }
        if let a = c.textAnimLoop, a.known?.isLoopOnly == true, a.staggerUnit != nil { spec.loopAnim = a; useChars = true }
        // ずらしの無い動きは全体で合成する(位置は座標ではなく ctx の平行移動で受ける。キャッシュの鍵を保つため)
        var whole: [TextAnimState] = []
        if let a = c.textAnim, !(a.known?.isScroll ?? false), a.staggerUnit == nil { whole.append(TextAnimMath.state(a, text: animText, rel: rel, size: size)) }
        if let a = c.textAnimOut, a.staggerUnit == nil { whole.append(TextAnimMath.stateOut(a, text: animText, relEnd: relEnd, size: size)) }
        if let a = c.textAnimLoop, a.staggerUnit == nil { whole.append(TextAnimMath.loopState(a, rel: rel, size: size)) }
        let st = TextAnimMath.merged(whole)
        if st.active { moving = true }
        visible = st.visible; scale = st.scale; alpha = st.alpha; dx = st.dx; dy = st.dy
        if useChars {
            spec.baseAlpha = alpha
            charAnim = spec
            alpha = 1  // 濃さは文字ごとに掛ける(baseAlpha へ渡した)
        }
        ctx.saveGState()
        if alpha != 1 { ctx.setAlpha(CGFloat(alpha)) }
        if dx != 0 || dy != 0 { ctx.translateBy(x: CGFloat(dx), y: CGFloat(dy)) }
        if scale != 1 {
            ctx.translateBy(x: CGFloat(x), y: CGFloat(y)); ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale)); ctx.translateBy(x: CGFloat(-x), y: CGFloat(-y))
        }
        let animating = moving || charAnim != nil
        drawText(text, x: x, y: y, size: size, color: "#ffffff", font: c.fontOrDefault, outline: outline, ctx: ctx, cacheable: !animating, style: style, visible: visible, charAnim: charAnim, ruby: c.ruby, charDecor: c.charDecor)
        ctx.restoreGState()
    }
}
