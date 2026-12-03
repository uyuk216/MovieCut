import Foundation
import CoreGraphics

// MARK: - 文字ごとの装飾スパン(装飾文字 第2弾)
//
// 文字クリップの本文のうち、指定した文字列に当たる部分へ、文字単位の色・変形(回転・拡大・傾け)を付ける。
// - 置き場はクリップ(`Clip.charDecor`)。空のときはファイルに書かない(古いファイルはそのまま開ける)。
// - span は「対象の文字列」だけを持ち、位置は描くときに本文から前から順に探して決める(`resolve`)。
//   ルビ(`RubyText`)と同じ流儀で、本文を少し直しても位置がずれにくい。文字位置を数値で持つ方式は、
//   本文の編集でずれる・ずれた先が無言で別の文字に当たるため採らない。
// - 色は塗りの色だけを変える。縁取りの色・太さ・押し出し・帯はクリップ全体の装飾(`TextStyle`)のまま。
// - 描画は横書きの通常経路だけ(縦書き・文字ごとのアニメーション・タグ付きの文では使わない。docs/装飾文字スタイル.md)。
// - span どうしは重ならない: 位置決めは前の span の終わりより後ろだけを探すので、
//   「本文の前の方にある文字列を後ろの span で指定する」「同じ文字を 2 つの span で指す」は、後のほうの span が無効になる。
//   無効な span は描かれず、インスペクタに「見つからない／前の指定と重なる」と出す(`diagnose`)。

/// 文字装飾スパン 1 件(対象文字列 → 色・変形)。
public struct CharStyleSpan: Codable, Equatable, Sendable {
    /// 対象の文字列(本文の中の文字列。1 文字だけでも、続きの文字列でもよい。改行は含められない)。
    public var base: String
    /// 塗りの色("#rrggbb")。未設定 = クリップの文字色のまま。
    public var color: String?
    /// 回転(度、画面で時計回りが正)。未設定 = 0。
    public var rotation: Double?
    /// 拡大縮小(倍率、1 = そのまま)。未設定 = 1。
    public var scale: Double?
    /// 傾け(度、x 方向のずらし。正で上が右へ倒れる)。未設定 = 0。
    public var skew: Double?
    /// 知らないキー(将来の項目)。読み込みで捨てずに、そのまま書き戻す。
    public var extra: [String: JSONValue] = [:]

    public static let rotationRange: ClosedRange<Double> = -180...180
    public static let scaleRange: ClosedRange<Double> = 0.1...4
    public static let skewRange: ClosedRange<Double> = -60...60

    public init(base: String, color: String? = nil, rotation: Double? = nil, scale: Double? = nil, skew: Double? = nil) {
        self.base = base; self.color = color; self.rotation = rotation; self.scale = scale; self.skew = skew
    }

    private static let knownKeys: Set<String> = ["base", "color", "rotation", "scale", "skew"]

    /// 型違いの項目があるときは throw する(その 1 件だけが読めない扱いになり、`Clip` が元の値のまま保持する)。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        base = try c.decode(String.self, forKey: AnyKey("base"))
        color = try c.decodeIfPresent(String.self, forKey: AnyKey("color"))
        rotation = try c.decodeIfPresent(Double.self, forKey: AnyKey("rotation"))
        scale = try c.decodeIfPresent(Double.self, forKey: AnyKey("scale"))
        skew = try c.decodeIfPresent(Double.self, forKey: AnyKey("skew"))
        extra = Lenient(c: c, known: Self.knownKeys).extra()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra where !Self.knownKeys.contains(k) { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(base, forKey: AnyKey("base"))
        try c.encodeIfPresent(color, forKey: AnyKey("color"))
        try c.encodeIfPresent(rotation, forKey: AnyKey("rotation"))
        try c.encodeIfPresent(scale, forKey: AnyKey("scale"))
        try c.encodeIfPresent(skew, forKey: AnyKey("skew"))
    }

    /// 何か 1 つでも装飾が付いているか(対象文字列だけの span は無意味なので、解決時に捨てる)。
    public var hasEffect: Bool { colorOrNil != nil || rotationOrDefault != 0 || scaleOrDefault != 1 || skewOrDefault != 0 }

    /// 描くときの回転(範囲に収めた値)。
    public var rotationOrDefault: Double { TextStyle.clamp(rotation ?? 0, Self.rotationRange, 0) }
    /// 描くときの拡大縮小(範囲に収めた値)。
    public var scaleOrDefault: Double { TextStyle.clamp(scale ?? 1, Self.scaleRange, 1) }
    /// 描くときの傾け(範囲に収めた値)。
    public var skewOrDefault: Double { TextStyle.clamp(skew ?? 0, Self.skewRange, 0) }
    /// 描くときの色(読めない色は nil = クリップの文字色)。
    public var colorOrNil: String? {
        guard let c = color, parseHexColor(c) != nil else { return nil }
        return c
    }
    /// 変形があるか(色だけの span は配置を変えない)。
    public var hasTransform: Bool { rotationOrDefault != 0 || scaleOrDefault != 1 || skewOrDefault != 0 }

    /// 範囲に収め、既定と同じ値は未設定へ戻す(編集のあとの正規形)。
    public var normalized: CharStyleSpan {
        var s = self
        s.color = colorOrNil
        s.rotation = rotationOrDefault == 0 ? nil : rotationOrDefault
        s.scale = scaleOrDefault == 1 ? nil : scaleOrDefault
        s.skew = skewOrDefault == 0 ? nil : skewOrDefault
        return s
    }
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

    /// span 1 件の位置決めの結果(インスペクタの表示用)。
    public enum Status: Equatable, Sendable {
        /// 本文の `start`(0 始まり、Character 単位)から `count` 文字に当たる。
        case applied(start: Int, count: Int)
        /// 本文に無い(対象が空・改行を含む場合も)。
        case notFound
        /// 本文にはあるが、前の span の範囲より前にしかない(= 前の span と重なる、または順序が逆)。
        case beforePrevious
        /// 対象はあるが、色も変形も付いていない。
        case noEffect
    }

    /// span を本文の前から順に探して位置を決める。`RubyText.resolve` と同じ規則:
    /// 見つからない span、対象が空の span、装飾が何も無い span は捨てる。探す位置は前に決まった span の後ろから
    /// (同じ文字列が何度も出ても、span の並び順に対応する現れ方へ 1 つずつ割り当てる)。
    public static func resolve(_ spans: [CharStyleSpan], in text: String) -> [Resolved] {
        var out: [Resolved] = []
        for (span, st) in zip(spans, diagnose(spans, in: text)) {
            if case .applied(let s, let n) = st { out.append(Resolved(start: s, end: s + n, span: span)) }
        }
        return out
    }

    /// 各 span の位置決めの結果(`spans` と同じ並び)。`resolve` はこの結果の `.applied` だけを返す。
    public static func diagnose(_ spans: [CharStyleSpan], in text: String) -> [Status] {
        let chars = characters(of: text)
        var cursor = 0
        return spans.map { span in
            let base = Array(span.base)
            guard !base.isEmpty, !base.contains("\n") else { return .notFound }
            guard span.hasEffect else { return .noEffect }
            if let s = find(base, in: chars, from: cursor) {
                cursor = s + base.count
                return .applied(start: s, count: base.count)
            }
            return find(base, in: chars, from: 0) == nil ? .notFound : .beforePrevious
        }
    }

    /// 通し番号の数え方に使う文字の並び。`\r\n`(Swift では 1 文字)は改行 `\n` 1 つとして数える
    /// (描画は `\n` で行を分けるので、行末の `\r` を数えない描画側と揃える)。
    public static func characters(of text: String) -> [Swift.Character] {
        Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
    }

    private static func find(_ base: [Swift.Character], in chars: [Swift.Character], from: Int) -> Int? {
        guard base.count <= chars.count - from else { return nil }
        var i = from
        while i + base.count <= chars.count {
            if chars[i..<(i + base.count)].elementsEqual(base) { return i }
            i += 1
        }
        return nil
    }

    /// `index` 番目(Character 単位、改行を含む通し番号)の文字に当たる span。無ければ nil。
    public static func span(_ resolved: [Resolved], at index: Int) -> CharStyleSpan? {
        resolved.first { index >= $0.start && index < $0.end }?.span
    }

    /// 色だけを外した位置決め結果(カラオケの重ね描きを、色は塗り替えたまま回転した文字と同じ位置へ描くため)。
    public static func withoutColors(_ resolved: [Resolved]) -> [Resolved] {
        resolved.map { r in var r = r; r.span.color = nil; return r }
    }

    /// 回転・拡大・傾けで、文字の枠の外へはみ出す大きさの見積もり(px、`size` = 文字の大きさ)。作業範囲の余白へ足す。
    /// 1 文字の枠(`size` 四方)の中心まわりの外接円で数える。見える文字だけが無い span・変形の無い span は 0。
    /// `italic` が true のときは、字形がもともと傾いている(約 12°)ぶんを傾けへ足して見積もる。
    public static func overflow(_ spans: [CharStyleSpan], size: Double, italic: Bool = false) -> Double {
        var m = 0.0
        let italicSkew = italic ? tan(12 * Double.pi / 180) : 0
        for s in spans where s.hasEffect && s.hasTransform {
            // 傾けで横へ伸びる分は、傾けた後の対角で見積もる(rotation は外接円で吸収)
            let skewW = 1 + abs(tan(s.skewOrDefault * .pi / 180)) + italicSkew
            let radius = size * s.scaleOrDefault * 0.5 * (skewW * skewW + 1).squareRoot()
            m = max(m, radius - size * 0.5)
        }
        return max(0, m)
    }
}

// MARK: - 編集

/// 文字装飾スパンの編集の純粋な計算(インスペクタ・テストが使う)。変えたときだけ true を返す(何も変わらない編集は Undo に登録しない)。
public enum CharDecorEditing {
    /// 装飾の無い span にも位置を取らせるための写し(位置決めのためだけの仮の色。保存はしない)。
    static func placed(_ spans: [CharStyleSpan]) -> [CharStyleSpan] {
        spans.map { s in
            var s = s
            if !s.hasEffect { s.color = "#000000" }
            return s
        }
    }

    /// インスペクタの一覧の行の鍵(編集中だけ安定。ファイルには書かない)。
    /// 位置が決まる span は本文の開始位置(スライダーで装飾が付いても位置は変わらない)、決まらない span は対象文字列と同じ対象の中での順番。
    /// 添字にしないので、追加・削除で行がずれても、スライダーや色ピッカーの状態が別の span へ引き継がれない。
    public static func rowKeys(_ spans: [CharStyleSpan], in text: String) -> [String] {
        var seen: [String: Int] = [:]
        return zip(spans, CharDecor.diagnose(placed(spans), in: text)).map { span, st in
            if case .applied(let s, _) = st { return "s\(s)" }
            let n = seen[span.base, default: 0]
            seen[span.base] = n + 1
            return "u\(span.base)#\(n)"
        }
    }

    public static func supports(_ type: ClipType) -> Bool { type == .text }
    /// span の数の上限(インスペクタが長くなりすぎないように)。
    public static let maxSpans = 32

    /// スパンの並びを書き換える。範囲に収め、対象が空・改行入りの span は捨て、既定と同じ値は未設定へ戻す。
    @discardableResult
    public static func update(_ c: inout Clip, _ change: (inout [CharStyleSpan]) -> Void) -> Bool {
        guard supports(c.type) else { return false }
        var list = c.charDecor
        change(&list)
        list = list.filter { !$0.base.isEmpty && !$0.base.contains("\n") }.prefix(maxSpans).map(\.normalized)
        guard list != c.charDecor else { return false }
        c.charDecor = list
        return true
    }

    /// 対象文字列を足す。前の span と重ならないよう、本文の並びどおりの場所へ差し込む
    /// (最初の出現が既存の span の範囲なら、次の出現へ)。本文に無ければ末尾へ足す(インスペクタに「見つからない」と出る)。
    /// 足した span の位置(`c.charDecor` の添字)を返す。足せなければ nil。
    @discardableResult
    public static func add(_ c: inout Clip, base: String, color: String? = "#ffd400") -> Int? {
        guard supports(c.type), !base.isEmpty, !base.contains("\n"), c.charDecor.count < maxSpans else { return nil }
        let new = CharStyleSpan(base: base, color: color).normalized
        // 無効な span(本文に無い)は並びの末尾へ寄せない: 今ある並びのまま、有効な span の間へ差し込む。
        // 装飾の無い span(.noEffect)も位置を占めるものとして数える(あとで装飾を付けると位置を取るので、同じ文字を指す span を重ねて足せないようにする)。
        let st = CharDecor.diagnose(placed(c.charDecor), in: c.text ?? "")
        let occupied: [(Int, Int)] = st.compactMap { if case .applied(let s, let n) = $0 { return (s, s + n) } else { return nil } }
        let chars = CharDecor.characters(of: c.text ?? "")
        let b = Array(base)
        var at: Int?
        var i = 0
        while i + b.count <= chars.count {
            if chars[i..<(i + b.count)].elementsEqual(b), !occupied.contains(where: { i < $0.1 && i + b.count > $0.0 }) { at = i; break }
            i += 1
        }
        var index = c.charDecor.count
        if let p = at {
            // 差し込み先: 位置が自分より後ろの、最初の有効な span の手前
            for (k, s) in st.enumerated() { if case .applied(let s0, _) = s, s0 > p { index = k; break } }
        }
        c.charDecor.insert(new, at: index)
        return index
    }
}
