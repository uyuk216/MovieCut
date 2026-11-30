import Foundation
import CoreText
import CoreGraphics

// MARK: - 文字ごとの装飾の描画(装飾文字 第2弾)
//
// 統括が上限待ちの間に書いた下書き。Claude Code のレビュー・修正を経るまで本番扱いしないこと。
//
// `Clip.charDecor`(文字装飾スパン)が付いた文字の描画。通常経路(`drawText`)から、タグ無し・横書き・
// 文字アニメ無しのときにだけ呼ばれる(ルビと同じ位置づけの制限: この経路ではルビは出ない)。
//
// 描く順序(台帳の設計判断どおり):
// 配置(perCharLayout) → 文字ごとの変形(傾け・拡大・回転) → 中点ストレッチ →
// 装飾の描画(帯は呼び出し前に drawTextBackground で描かれる → 押し出し・多重縁取り・縁取り → 塗り)。
// 装飾は「全文字の縁取りを先に、塗りを後に」のパス分けにする(回転した文字どうしが重なっても、
// 後ろの文字の縁が前の文字の塗りを隠さない)。
// ビットマップのキャッシュは使わない(変形後の形が位置に依存するため)。静止画の書き出しでは
// 毎コマ描き直しになるので、本実装では行ビットマップ化の検討が要る(レビュー観点)。

extension Renderer {
/// 文字装飾スパン付きの文字を描く。`resolved` は本文全体で位置決め済みのスパン。
func drawTextDecor(_ text: String, x: Double, y: Double, size: Double, color: String, font: String, outline: String, ctx: CGContext,
style: TextStyle?, visible: Int?, resolved: [CharDecor.Resolved]) {
let lines = text.components(separatedBy: "\n")
let fillC = parseHexColor(color) ?? parseHexColor("#ffffff")!
let outC = parseHexColor(outline) ?? parseHexColor("#000000")!
let f = TextCache.font(name: font, size: size, bold: style?.boldOrDefault ?? true, weight: style?.weightValue)
let spacing = style?.letterSpacingOrDefault ?? 0, italic = style?.italicOrDefault ?? false
let pitch = size * (style?.lineHeightOrDefault ?? TextStyle.defaultLineHeight)
let full = lines.map { TextCache.layout(f, font: font, line: $0, spacing: spacing, italic: italic)}
let blockW = full.map(\.width).max() ?? 0
let align = style?.alignOrDefault ?? .center
Renderer.drawTextBackground(style, x: x, y: y, widths: full.map(\.width), blockW: blockW, pitch: pitch, align: align, ctx: ctx)

var shownCounter = 0 // 改行を除いた通し番号(visible の判定用)
var globalBase = 0 // 改行を含む通し番号の、この行の開始位置
for (i, ln) in lines.enumerated() {
defer { globalBase += ln.count + 1}
if ln.isEmpty { continue}
let yy = y + (Double(i) - Double(lines.count - 1) / 2) * pitch
let baseline = yy + (f.ascent - f.descent) / 2
let ox: Double
switch align {
case.center: ox = x - full[i].width / 2
case.left: ox = x - blockW / 2
case.right: ox = x + blockW / 2 - full[i].width
}
let per = f.perCharLayout(ln, spacing: spacing, italic: italic)
// ストレッチの基準は、変形前の行の枠から決める(行ごとに 1 つ。多行のときは行ごとの近似)
let stretch = style?.stretch
let doStretch = (stretch?.strengthOrDefault ?? 0) != 0
var frame: (anchor: CGPoint, radius: Double) = (.zero, 0)
if doStretch, let st = stretch {
let union = CGMutablePath()
for p in per.chars where !p.isEmpty { union.addPath(p)}
frame = TextDeform.stretchFrame(union, anchorX: st.anchorX, anchorY: st.anchorY)
}
// 変形後の文字(パスと塗り色)を組み立てる
var chars: [(path: CGPath, fill: CGColor)] = []
var emoji: [(ch: Swift.Character, prefix: String)] = []
var prefix = ""
for (j, ch) in ln.enumerated() {
defer { prefix.append(ch)}
let gIdx = globalBase + j
if let lim = visible, shownCounter >= lim { shownCounter += 1; continue}
shownCounter += 1
var p = j < per.chars.count ? per.chars[j] : CGMutablePath()
if p.isEmpty {
// 輪郭の無い文字(絵文字)は CoreText で描く対象として控える
if ch.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation}) { emoji.append((ch, prefix))}
continue
}
let span = CharDecor.span(resolved, at: gIdx)
if let sp = span, sp.hasTransform {
let bb = p.boundingBoxOfPath
let center = CGPoint(x: bb.midX, y: bb.midY)
var t = TextDeform.charTransform(center: center, rotationDeg: sp.rotationOrDefault, scale: sp.scaleOrDefault, skewDeg: sp.skewOrDefault)
if let tp = p.copy(using: &t) { p = tp}
}
if doStretch {
p = TextDeform.stretch(p, anchor: frame.anchor, strength: stretch!.strengthOrDefault, radius: frame.radius)
}
let fill = span?.colorOrNil.flatMap { parseHexColor($0)} ?? fillC
chars.append((p, fill))
}
guard !chars.isEmpty || !emoji.isEmpty else { continue}

// 字形の座標(y 上向き)へ移して、縁取り → 塗りの順に描く
ctx.saveGState()
ctx.translateBy(x: CGFloat(ox), y: CGFloat(baseline))
ctx.scaleBy(x: 1, y: -1)
ctx.setLineJoin(.round)
var layer = false
if let sh = style?.shadow, sh.opacity > 0, let sc = parseHexColor(sh.color) {
ctx.setShadow(offset: CGSize(width: sh.dx, height: -sh.dy), blur: CGFloat(sh.blur), color: sc.copy(alpha: CGFloat(sh.opacity)))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)
layer = true
}
let extra = f.syntheticBoldExtra
// パス 1: 全文字の押し出し・帯・縁取り・白線(Renderer.strokeOutlines は paintLine と共用)
for c in chars {
Renderer.strokeOutlines(c.path, size: size, extra: extra, outline: outC, white: parseHexColor("#ffffff")!, ctx: ctx, style: style)
}
// パス 2: 全文字の塗り(グラデーションは文字をまとめて 1 回、単色は文字ごと)
if let g = style?.gradient, let c1 = parseHexColor(g.color1), let c2 = parseHexColor(g.color2),
let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [c1, c2] as CFArray, locations: [0, 1]) {
let union = CGMutablePath()
for c in chars { union.addPath(c.path)}
let bb = union.boundingBoxOfPath
let a = g.angle * .pi / 180
let dx = cos(a), dy = -sin(a)
let len = abs(bb.width * cos(a)) + abs(bb.height * sin(a))
let p0 = CGPoint(x: bb.midX - dx * len / 2, y: bb.midY - dy * len / 2)
let p1 = CGPoint(x: bb.midX + dx * len / 2, y: bb.midY + dy * len / 2)
ctx.saveGState(); ctx.addPath(union); ctx.clip()
ctx.drawLinearGradient(grad, start: p0, end: p1, options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
ctx.restoreGState()
// グラデーションのときは文字ごとの色指定を無視する(レビューで要判断)
} else {
for c in chars {
ctx.addPath(c.path)
ctx.setFillColor(c.fill); ctx.fillPath()
if extra > 0 {
ctx.addPath(c.path)
ctx.setLineWidth(CGFloat(extra)); ctx.setStrokeColor(c.fill); ctx.strokePath()
}
}
}
if layer { ctx.endTransparencyLayer()}
ctx.restoreGState()
// 絵文字は画面の座標で描く(通常経路と同じ扱い)
for e in emoji {
let w = e.prefix.isEmpty ? 0 : TextCache.layout(f, font: font, line: e.prefix, spacing: spacing, italic: italic).width
Renderer.drawColorGlyphs(String(e.ch), f: f, spacing: spacing, italic: italic, x: ox + w, baseline: baseline, ctx: ctx)
}
}
}
}
