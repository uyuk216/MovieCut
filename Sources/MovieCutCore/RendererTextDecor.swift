import Foundation
import CoreText
import CoreGraphics

// MARK: - 文字ごとの装飾の描画(装飾文字 第2弾)
//
// `Clip.charDecor`(文字装飾スパン)が付いた文字の描画。通常経路(`drawText`)から、タグ無し・横書き・
// 文字アニメ無しのときにだけ呼ばれる(縦書き・文字アニメ・タグ付きの文は従来の経路のまま。docs/装飾文字スタイル.md)。
//
// 描く順序:
//   配置(perCharLayout) → 文字ごとの変形(傾け → 拡大 → 回転、文字の中心基準) → 中点ストレッチ(ブロック全体の枠基準) →
//   帯の背景(drawTextBackground) → 影の層(ブロック全体で 1 枚)の中で、全行の [押し出し → 多重縁取り → 縁取り → 内側の白線](行ごとに全文字を
//   1 本のパスにまとめて 1 回)→ 全行の塗り → ルビ・絵文字。
// 縁の太さは変形に追従させない(輪郭を変形したあとに一定の線幅で描く)。
// 縁取りを先・塗りを後のパス分けにするのは、回転・拡大した文字どうしが(隣の行へはみ出した場合も)重なっても、後ろの縁が前の塗りを隠さないため。
//
// 塗りの優先順位: 文字ごとの色(span の color)> グラデーション > クリップの文字色。
// グラデーションは「文字ごとの色が付いていない文字」だけに塗り(枠は行全体の変形後の全文字で取る)、色を付けた文字は単色のまま。
//
// ビットマップのキャッシュは使わない(文字ごとの変形後の形が毎コマ同じとは限らず、キーが span 全体に依存するため)。
// 負荷は `TextDecorTests.testDecorPathRenderCostIsBounded` で測っている(docs/装飾文字スタイル.md「制限」)。

extension Renderer {
    /// 文字装飾スパン付きの文字を描く。`resolved` は本文全体で位置決め済みのスパン。
    func drawTextDecor(_ text: String, x: Double, y: Double, size: Double, color: String, font: String, outline: String, ctx: CGContext, cacheable: Bool,
                       style: TextStyle?, visible: Int?, resolved: [CharDecor.Resolved], ruby: [RubySpan], drawRuby: Bool = true) {
        let lines = text.components(separatedBy: "\n")
        let fillC = parseHexColor(color) ?? parseHexColor("#ffffff")!
        let outC = parseHexColor(outline) ?? parseHexColor("#000000")!
        let f = TextCache.font(name: font, size: size, bold: style?.boldOrDefault ?? true, weight: style?.weightValue)
        let spacing = style?.letterSpacingOrDefault ?? 0, italic = style?.italicOrDefault ?? false
        // ルビがあるときは、読みを置く余白ぶん行間を広げる(通常経路と同じ)
        let resolvedRuby = RubyText.resolve(ruby, in: text)
        let pitch = size * (style?.lineHeightOrDefault ?? TextStyle.defaultLineHeight) + (resolvedRuby.isEmpty ? 0 : size * RubyText.pitchReserveRatio)
        let full = lines.map { TextCache.layout(f, font: font, line: $0, spacing: spacing, italic: italic) }
        let blockW = full.map(\.width).max() ?? 0
        let align = style?.alignOrDefault ?? .center
        Renderer.drawTextBackground(style, x: x, y: y, widths: full.map(\.width), blockW: blockW, pitch: pitch, align: align, ctx: ctx)

        // 行ごとの配置(左端 x・基準線 y)と、変形前の文字の輪郭
        let per = lines.map { f.perCharLayout($0, spacing: spacing, italic: italic) }
        let origins: [(ox: Double, baseline: Double)] = lines.indices.map { i in
            let yy = y + (Double(i) - Double(lines.count - 1) / 2) * pitch
            let ox: Double
            switch align {
            case .center: ox = x - full[i].width / 2
            case .left: ox = x - blockW / 2
            case .right: ox = x + blockW / 2 - full[i].width
            }
            return (ox, yy + (f.ascent - f.descent) / 2)
        }
        // ストレッチの基準点・距離は、変形前の全文のブロック全体の枠で決める(文字送りや span の変形で動かない)
        let stretch = style?.stretch
        let doStretch = (stretch?.strengthOrDefault ?? 0) != 0
        var frame: (anchor: CGPoint, radius: Double)?
        if doStretch, let st = stretch {
            frame = TextDeform.blockStretchFrame(lines: lines.indices.map { i in
                let union = CGMutablePath()
                for p in per[i].chars where !p.isEmpty { union.addPath(p) }
                return (union, origins[i].ox, origins[i].baseline)
            }, anchorX: st.anchorX, anchorY: st.anchorY)
        }

        // 行ごとに、変形後の文字(パスと、文字ごとの色。色が無い文字は nil)を組み立てる。
        // 通し番号は diagnose と同じ数え方(`\r\n` は 1 文字 = 改行 1 つ)。行末の `\r` は番号に数えない。
        struct DecorLine {
            var ox: Double, baseline: Double
            var chars: [(path: CGPath, color: CGColor?)]
            var emoji: [(ch: Swift.Character, prefix: String)]
        }
        var built: [DecorLine] = []
        var shownCounter = 0 // 改行を除いた通し番号(visible の判定用)
        var globalBase = 0 // 改行を含む通し番号の、この行の開始位置
        for (i, ln) in lines.enumerated() {
            let crlf = i < lines.count - 1 && ln.last == "\r"
            defer { globalBase += ln.count - (crlf ? 1 : 0) + 1 }
            if ln.isEmpty { continue }
            let ox = origins[i].ox, baseline = origins[i].baseline
            let la = frame.map { TextDeform.localAnchor($0.anchor, ox: ox, baseline: baseline) }
            var chars: [(path: CGPath, color: CGColor?)] = []
            var emoji: [(ch: Swift.Character, prefix: String)] = []
            var prefix = ""
            for (j, ch) in ln.enumerated() {
                defer { prefix.append(ch) }
                let gIdx = globalBase + j
                if let lim = visible, shownCounter >= lim { shownCounter += 1; continue }
                shownCounter += 1
                var p = j < per[i].chars.count ? per[i].chars[j] : CGMutablePath()
                if p.isEmpty {
                    // 輪郭の無い文字(絵文字)は CoreText で描く対象として控える
                    if ch.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) { emoji.append((ch, prefix)) }
                    continue
                }
                let span = CharDecor.span(resolved, at: gIdx)
                if let sp = span, sp.hasTransform {
                    let bb = p.boundingBoxOfPath
                    var t = TextDeform.charTransform(center: CGPoint(x: bb.midX, y: bb.midY), rotationDeg: sp.rotationOrDefault, scale: sp.scaleOrDefault, skewDeg: sp.skewOrDefault)
                    if let tp = p.copy(using: &t) { p = tp }
                }
                if let st = stretch, let a = la, let fr = frame {
                    p = TextDeform.stretch(p, anchor: a, strength: st.strengthOrDefault, radius: fr.radius)
                }
                chars.append((p, span?.colorOrNil.flatMap { parseHexColor($0) }))
            }
            if !chars.isEmpty || !emoji.isEmpty { built.append(DecorLine(ox: ox, baseline: baseline, chars: chars, emoji: emoji)) }
        }

        // 字形の座標(y 上向き)で描く: 画面の (ox + px, baseline - py) へ = 全体を y 反転してから行ごとに (ox, -baseline) だけ動かす。
        // 影の透明レイヤーはブロック全体で 1 枚(縁取り・塗りを全行ぶん入れる)。
        ctx.saveGState()
        ctx.scaleBy(x: 1, y: -1)
        ctx.setLineJoin(.round)
        var layer = false
        if let sh = style?.shadow, sh.opacity > 0, let sc = parseHexColor(sh.color) {
            ctx.setShadow(offset: CGSize(width: sh.dx, height: -sh.dy), blur: CGFloat(sh.blur), color: sc.copy(alpha: CGFloat(sh.opacity)))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            layer = true
        }
        let extra = f.syntheticBoldExtra
        let white = parseHexColor("#ffffff")!
        // パス 1: 全行・全文字の押し出し・帯・縁取り・白線。1 行ぶんの全文字を 1 本のパスにまとめて 1 回だけ描く
        // (文字ごとに描くと、後の文字の縁取りが前の文字の内側の白線を隠す。通常経路の `paintLine` と同じ重なり方にする)
        for ln in built where !ln.chars.isEmpty {
            let all = CGMutablePath()
            for c in ln.chars { all.addPath(c.path) }
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(ln.ox), y: CGFloat(-ln.baseline))
            Renderer.strokeOutlines(all, size: size, extra: extra, outline: outC, white: white, ctx: ctx, style: style)
            ctx.restoreGState()
        }
        // パス 2: 全行の塗り。グラデーション(あれば)は色の付いていない文字をまとめて 1 回(太らせた線でも)、色の付いた文字と単色は文字ごと
        let gradient: CGGradient? = {
            guard let g = style?.gradient, let c1 = parseHexColor(g.color1), let c2 = parseHexColor(g.color2) else { return nil }
            return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [c1, c2] as CFArray, locations: [0, 1])
        }()
        for ln in built where !ln.chars.isEmpty {
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(ln.ox), y: CGFloat(-ln.baseline))
            if let grad = gradient, let g = style?.gradient {
                // 枠は行全体(変形後の全文字)で取る。色を付けた文字があっても、残りの文字のグラデーションの位置は変わらない
                let all = CGMutablePath(), plain = CGMutablePath()
                for c in ln.chars { all.addPath(c.path); if c.color == nil { plain.addPath(c.path) } }
                let bb = all.boundingBoxOfPath
                if !plain.isEmpty, !bb.isNull {
                    let a = g.angle * .pi / 180
                    let dx = cos(a), dy = -sin(a)
                    let len = abs(bb.width * cos(a)) + abs(bb.height * sin(a))
                    let p0 = CGPoint(x: bb.midX - dx * len / 2, y: bb.midY - dy * len / 2)
                    let p1 = CGPoint(x: bb.midX + dx * len / 2, y: bb.midY + dy * len / 2)
                    func paintGradient() { ctx.drawLinearGradient(grad, start: p0, end: p1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
                    ctx.saveGState(); ctx.addPath(plain); ctx.clip(); paintGradient(); ctx.restoreGState()
                    if extra > 0 {
                        // 疑似ボールドの太らせ分も、通常経路と同じくグラデーションで塗る
                        ctx.saveGState(); ctx.addPath(plain); ctx.setLineWidth(CGFloat(extra)); ctx.setLineJoin(.round)
                        ctx.replacePathWithStrokedPath(); ctx.clip(); paintGradient(); ctx.restoreGState()
                    }
                }
            }
            for c in ln.chars {
                // グラデーションで塗った文字は済み。色の付いた文字は、グラデーションの上から単色で塗る
                if gradient != nil && c.color == nil { continue }
                let fill = c.color ?? fillC
                ctx.addPath(c.path)
                ctx.setFillColor(fill); ctx.fillPath()
                if extra > 0 {
                    ctx.addPath(c.path)
                    ctx.setLineWidth(CGFloat(extra)); ctx.setStrokeColor(fill); ctx.strokePath()
                }
            }
            ctx.restoreGState()
        }
        if layer { ctx.endTransparencyLayer() }
        ctx.restoreGState()
        // 絵文字は画面の座標で描く(通常経路と同じ扱い)
        for ln in built {
            for e in ln.emoji {
                let w = e.prefix.isEmpty ? 0 : TextCache.layout(f, font: font, line: e.prefix, spacing: spacing, italic: italic).width
                Renderer.drawColorGlyphs(String(e.ch), f: f, spacing: spacing, italic: italic, x: ln.ox + w, baseline: ln.baseline, ctx: ctx)
            }
        }
        // ルビ: 読みは行の配置(変形前)に従う。文字ごとの回転・拡大には追従しない
        if drawRuby {
            drawRubyOverlay(resolvedRuby, lines: lines, visible: visible, x: x, y: y, pitch: pitch, f: f, full: full, blockW: blockW, align: align,
                            font: font, size: size, fill: fillC, outline: outC, ctx: ctx, cacheable: cacheable, style: style)
        }
    }
}
