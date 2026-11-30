import Foundation
import CoreGraphics

// MARK: - 字形パスの変形(装飾文字 第2弾)
//
// 統括が上限待ちの間に書いた下書き。Claude Code のレビュー・修正を経るまで本番扱いしないこと。
//
// 中点ストレッチと、文字ごとの変形(回転・拡大・傾け)のための、パスの点変形ユーティリティ。
// - 回転・拡大・傾けは行列(`CGAffineTransform`)で足りる(曲線は曲線のまま変形できる)。
// - ストレッチは「基準点からの距離で倍率が変わる」変形なので行列では表せない。輪郭を短い直線へ
// 細分化してから、点を 1 つずつ動かす(棚卸しレポート2 の推奨方式)。

public enum TextDeform {
/// 輪郭を直線だけのパスへ作り替える。曲線は、区間の長さが `maxSegment` 以下になるよう等分して近似する。
/// 元のパスが既に直線だけなら、ほぼそのまま(点の並びは変わらない)。
public static func subdivided(_ path: CGPath, maxSegment: Double = 2) -> CGPath {
let out = CGMutablePath()
var current: CGPoint = .zero // 現在の点
var subStart: CGPoint = .zero // 部分パスの始点(close で戻る先)
path.applyWithBlock { el in
let e = el.pointee
switch e.type {
case.moveToPoint:
out.move(to: e.points[0])
current = e.points[0]; subStart = e.points[0]
case.addLineToPoint:
out.addLine(to: e.points[0])
current = e.points[0]
case.addQuadCurveToPoint:
let p0 = current, p1 = e.points[0], p2 = e.points[1]
let steps = stepsForQuad(p0, p1, p2, maxSegment: maxSegment)
for i in 1...steps {
out.addLine(to: quadPoint(p0, p1, p2, Double(i) / Double(steps)))
}
current = p2
case.addCurveToPoint:
let p0 = current, p1 = e.points[0], p2 = e.points[1], p3 = e.points[2]
let steps = stepsForCubic(p0, p1, p2, p3, maxSegment: maxSegment)
for i in 1...steps {
out.addLine(to: cubicPoint(p0, p1, p2, p3, Double(i) / Double(steps)))
}
current = p3
case.closeSubpath:
out.closeSubpath()
current = subStart
@unknown default:
break
}
}
return out
}

/// 中点ストレッチ。基準点 `anchor` からの距離に応じて倍率が変わる放射型の変形。
/// 倍率 = 1 + 強さ × (距離 / `radius`、上限 1)。`radius` は正規化の距離(パスの枠の対角の半分を想定)。
/// 強さが正で外へ伸び、負で内へ縮む。基準点そのものは動かない。
/// `anchor` は字形の座標(y 上向き)で渡す。
public static func stretch(_ path: CGPath, anchor: CGPoint, strength: Double, radius: Double) -> CGPath {
guard strength != 0, radius > 0, path.boundingBoxOfPath.isNull == false else { return path}
let flat = subdivided(path)
let out = CGMutablePath()
flat.applyWithBlock { el in
let e = el.pointee
switch e.type {
case.moveToPoint: out.move(to: map(e.points[0], anchor: anchor, strength: strength, radius: radius))
case.addLineToPoint: out.addLine(to: map(e.points[0], anchor: anchor, strength: strength, radius: radius))
case.closeSubpath: out.closeSubpath()
default: break // subdivided の出力は move/line/close だけ
}
}
return out
}

/// パスの枠から、ストレッチの基準点と正規化の距離を求める。
/// `anchorX` / `anchorY` は枠に対する割合(0〜1)。`anchorY` は画面の向き(0 = 上、1 = 下)で、
/// 字形の座標(y 上向き)へ直して返す。
public static func stretchFrame(_ path: CGPath, anchorX: Double, anchorY: Double) -> (anchor: CGPoint, radius: Double) {
let bb = path.boundingBoxOfPath
guard !bb.isNull,!bb.isInfinite, bb.width > 0 || bb.height > 0 else { return (.zero, 0)}
let ax = bb.minX + CGFloat(anchorX) * bb.width
let ay = bb.maxY - CGFloat(anchorY) * bb.height // 画面の上 = 字形座標の maxY
let radius = Double(hypot(bb.width, bb.height)) / 2
return (CGPoint(x: ax, y: ay), max(radius, 1))
}

/// 文字ごとの変形の行列。文字の中心 `center`(字形の座標)を基準に、傾け → 拡大 → 回転の順で掛ける。
/// 回転は画面で時計回りが正(字形の座標は y 上向きなので、符号を反転して画面の見た目に合わせる)。
public static func charTransform(center: CGPoint, rotationDeg: Double, scale: Double, skewDeg: Double) -> CGAffineTransform {
var t = CGAffineTransform(translationX: center.x, y: center.y)
if rotationDeg != 0 { t = t.rotated(by: CGFloat(-rotationDeg * .pi / 180))}
if scale != 1 { t = t.scaledBy(x: CGFloat(scale), y: CGFloat(scale))}
if skewDeg != 0 {
// x を固定し、y に応じて x をずらす(斜体と同じ向き。正で文字の上が右へ倒れる)
t = t.concatenating(CGAffineTransform(a: 1, b: 0, c: CGFloat(tan(skewDeg * .pi / 180)), d: 1, tx: 0, ty: 0))
}
t = t.translatedBy(x: -center.x, y: -center.y)
return t
}

// MARK: - 内部

private static func map(_ p: CGPoint, anchor: CGPoint, strength: Double, radius: Double) -> CGPoint {
let dx = Double(p.x - anchor.x), dy = Double(p.y - anchor.y)
let d = hypot(dx, dy)
guard d > 0 else { return p}
let f = 1 + strength * min(d / radius, 1)
return CGPoint(x: anchor.x + CGFloat(dx * f), y: anchor.y + CGFloat(dy * f))
}

private static func stepsForQuad(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, maxSegment: Double) -> Int {
// 制御点までの折れ線の長さで見積もる(曲線長のおおよその上限)
let len = Double(hypot(p1.x - p0.x, p1.y - p0.y) + hypot(p2.x - p1.x, p2.y - p1.y))
return min(64, max(1, Int((len / max(1, maxSegment)).rounded(.up))))
}

private static func stepsForCubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, maxSegment: Double) -> Int {
let len = Double(hypot(p1.x - p0.x, p1.y - p0.y) + hypot(p2.x - p1.x, p2.y - p1.y) + hypot(p3.x - p2.x, p3.y - p2.y))
return min(96, max(1, Int((len / max(1, maxSegment)).rounded(.up))))
}

private static func quadPoint(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ t: Double) -> CGPoint {
let u = 1 - t
return CGPoint(x: CGFloat(u * u * Double(p0.x) + 2 * u * t * Double(p1.x) + t * t * Double(p2.x)),
y: CGFloat(u * u * Double(p0.y) + 2 * u * t * Double(p1.y) + t * t * Double(p2.y)))
}

private static func cubicPoint(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: Double) -> CGPoint {
let u = 1 - t
let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
return CGPoint(x: CGFloat(a * Double(p0.x) + b * Double(p1.x) + c * Double(p2.x) + d * Double(p3.x)),
y: CGFloat(a * Double(p0.y) + b * Double(p1.y) + c * Double(p2.y) + d * Double(p3.y)))
}
}
