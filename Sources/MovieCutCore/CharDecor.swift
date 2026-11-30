import Foundation

// MARK: - 文字ごとの装飾スパン(装飾文字 第2弾)
//
// 統括が上限待ちの間に書いた下書き。Claude Code のレビュー・修正を経るまで本番扱いしないこと。
//
// 文字クリップの本文のうち、指定した文字列に当たる部分へ、文字単位の色・変形(回転・拡大・傾け)を付ける。
// - 置き場はクリップ(`Clip.charDecor`)。空のときはファイルに書かない(古いファイルはそのまま開ける)。
// - span は「対象の文字列」だけを持ち、位置は描くときに本文から前から順に探して決める(`resolve`)。
// ルビ(`RubyText`)と同じ流儀で、本文を少し直しても位置がずれにくい。文字位置を数値で持つ方式は、
// 本文の編集でずれる・ずれた先が無言で別の文字に当たるため採らない(設計判断は台帳に記録)。
// - 色は塗りの色だけを変える。縁取りの色・太さ・押し出し・帯はクリップ全体の装飾(`TextStyle`)のまま。
// - 描画は横書きの通常経路だけ(縦書き・文字ごとのアニメーション・タグ付きの文では使わない。第1弾の帯と同じ制限)。
// - span が重なった場合は、先に書いた span が勝つ(位置決めもルビと同じく前から順)。

/// 文字装飾スパン 1 件(対象文字列 → 色・変形)。
public struct CharStyleSpan: Codable, Equatable, Sendable {
/// 対象の文字列(本文の中の文字列。1 文字だけでも、続きの文字列でもよい)。
public var base: String
/// 塗りの色("#rrggbb")。未設定 = クリップの文字色のまま。
public var color: String?
/// 回転(度、画面で時計回りが正)。未設定 = 0。
public var rotation: Double?
/// 拡大縮小(倍率、1 = そのまま)。未設定 = 1。
public var scale: Double?
/// 傾け(度、x 方向のずらし。正で右へ倒れる)。未設定 = 0。
public var skew: Double?

public init(base: String, color: String? = nil, rotation: Double? = nil, scale: Double? = nil, skew: Double? = nil) {
self.base = base; self.color = color; self.rotation = rotation; self.scale = scale; self.skew = skew
}

/// 何か 1 つでも装飾が付いているか(対象文字列だけの span は無意味なので、解決時に捨てる)。
public var hasEffect: Bool { color != nil || rotation != nil || scale != nil || skew != nil}

/// 描くときの回転(範囲に収めた値)。
public var rotationOrDefault: Double { TextStyle.clamp(rotation ?? 0, -180...180, 0)}
/// 描くときの拡大縮小(範囲に収めた値)。
public var scaleOrDefault: Double { TextStyle.clamp(scale ?? 1, 0.1...4, 1)}
/// 描くときの傾け(範囲に収めた値)。
public var skewOrDefault: Double { TextStyle.clamp(skew ?? 0, -60...60, 0)}
/// 描くときの色(読めない色は nil = クリップの文字色)。
public var colorOrNil: String? {
guard let c = color, parseHexColor(c) != nil else { return nil}
return c
}
/// 変形があるか(色だけの span は配置を変えない)。
public var hasTransform: Bool { rotationOrDefault != 0 || scaleOrDefault != 1 || skewOrDefault != 0}
}

public enum CharDecor {
/// 位置を決めたスパン(Character 単位の範囲)。
public struct Resolved: Equatable, Sendable {
public var start: Int
/// 終わり(この位置は含まない)。
public var end: Int
public var span: CharStyleSpan
public init(start: Int, end: Int, span: CharStyleSpan) {
self.start = start; self.end = end; self.span = span
}
}

/// span を本文の前から順に探して位置を決める。`RubyText.resolve` と同じ規則:
/// 見つからない span、対象が空の span、装飾が何も無い span は捨てる。探す位置は前に決まった span の後ろから
/// (同じ文字列が何度も出ても、span の並び順に対応する現れ方へ 1 つずつ割り当てる)。
public static func resolve(_ spans: [CharStyleSpan], in text: String) -> [Resolved] {
let chars = Array(text)
var out: [Resolved] = []
var cursor = 0
for span in spans {
let base = Array(span.base)
guard !base.isEmpty, span.hasEffect, base.count <= chars.count - cursor else { continue}
var found: Int?
var i = cursor
while i + base.count <= chars.count {
if chars[i..<(i + base.count)].elementsEqual(base) { found = i; break}
i += 1
}
guard let s = found else { continue}
out.append(Resolved(start: s, end: s + base.count, span: span))
cursor = s + base.count
}
return out
}

/// `index` 番目(Character 単位、改行を含む通し番号)の文字に当たる span。無ければ nil。
public static func span(_ resolved: [Resolved], at index: Int) -> CharStyleSpan? {
resolved.first { index >= $0.start && index < $0.end}?.span
}
}
