import XCTest
import CoreGraphics
@testable import MovieCutCore

/// 装飾文字 第2弾の仮コード用テスト雛形(文字装飾スパン・中点ストレッチ・パス変形)。
/// 統括の下書き。Claude Code のレビューで、不足する観点(描画の画素確認など)を足すこと。
final class TextDecorDraftTests: XCTestCase {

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

// MARK: - 描画の煙テスト(画素の細部は本実装で詰める)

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

func render(_ clip: Clip, w: Int = 600, h: Int = 300) throws -> Pixels {
var p = Project()
p.width = w; p.height = h; p.bg = "#00ff00"; p.characters = []
var tr = Track(name: "L1"); tr.clips = [clip]
p.tracks = [tr]
let img = try XCTUnwrap(Renderer(project: p, assets: RenderAssets()).renderImage(t: 0.5))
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
}
