import Foundation

// MARK: - 文字の装飾(B1)

/// 文字クリップ(と字幕)の装飾。どの項目も任意で、無いものは既定どおりに描く。ファイルには設定した項目だけを書く。
/// px の値はキャンバスの画素そのまま(文字の大きさ `fontSize` と同じ扱い)。
public struct TextStyle: Codable, Equatable, Sendable {
    /// 影。色・ずれ(右下が正)・ぼかし・濃さ。
    public struct Shadow: Codable, Equatable, Sendable {
        public var color: String = "#000000"
        public var dx: Double = 4
        public var dy: Double = 4
        public var blur: Double = 6
        public var opacity: Double = 0.7
        public init() {}
        public init(color: String = "#000000", dx: Double = 4, dy: Double = 4, blur: Double = 6, opacity: Double = 0.7) {
            self.color = color; self.dx = dx; self.dy = dy; self.blur = blur; self.opacity = opacity
        }
        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: [])
            self.init(color: l.string("color") ?? "#000000", dx: l.double("dx") ?? 4, dy: l.double("dy") ?? 4, blur: l.double("blur") ?? 6, opacity: l.double("opacity") ?? 0.7)
            self = normalized
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            try c.encode(color, forKey: AnyKey("color")); try c.encode(dx, forKey: AnyKey("dx")); try c.encode(dy, forKey: AnyKey("dy"))
            try c.encode(blur, forKey: AnyKey("blur")); try c.encode(opacity, forKey: AnyKey("opacity"))
        }
        public var normalized: Shadow {
            var s = self
            s.dx = TextStyle.clamp(dx, -200...200, 4); s.dy = TextStyle.clamp(dy, -200...200, 4)
            s.blur = TextStyle.clamp(blur, 0...100, 6); s.opacity = TextStyle.clamp(opacity, 0...1, 0.7)
            if parseHexColor(color) == nil { s.color = "#000000" }
            return s
        }
    }

    /// 文字の後ろの箱。色・濃さ・左右/上下の余白・角の丸み。
    public struct Box: Codable, Equatable, Sendable {
        public var color: String = "#000000"
        public var opacity: Double = 0.6
        public var paddingX: Double = 24
        public var paddingY: Double = 12
        public var cornerRadius: Double = 12
        /// 行ごとの帯にする(各行の文字幅 + 余白の帯を行ごとに描く)。未設定 = ブロック全体に 1 枚(従来どおり)。
        public var perLine: Bool?
        public init() {}
        public init(color: String = "#000000", opacity: Double = 0.6, paddingX: Double = 24, paddingY: Double = 12, cornerRadius: Double = 12, perLine: Bool? = nil) {
            self.color = color; self.opacity = opacity; self.paddingX = paddingX; self.paddingY = paddingY; self.cornerRadius = cornerRadius; self.perLine = perLine
        }
        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: [])
            self.init(color: l.string("color") ?? "#000000", opacity: l.double("opacity") ?? 0.6, paddingX: l.double("paddingX") ?? 24,
                      paddingY: l.double("paddingY") ?? 12, cornerRadius: l.double("cornerRadius") ?? 12, perLine: l.bool("perLine"))
            self = normalized
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            try c.encode(color, forKey: AnyKey("color")); try c.encode(opacity, forKey: AnyKey("opacity"))
            try c.encode(paddingX, forKey: AnyKey("paddingX")); try c.encode(paddingY, forKey: AnyKey("paddingY")); try c.encode(cornerRadius, forKey: AnyKey("cornerRadius"))
            // perLine は入れ子の中へ書かない(旧アプリは Box の未知キーを捨てるため)。TextStyle 直下の `boxPerLine` に書く。
        }
        public var perLineOrDefault: Bool { perLine ?? false }
        public var normalized: Box {
            var b = self
            if perLine == false { b.perLine = nil }  // 既定の値は書かない
            b.opacity = TextStyle.clamp(opacity, 0...1, 0.6)
            b.paddingX = TextStyle.clamp(paddingX, 0...400, 24); b.paddingY = TextStyle.clamp(paddingY, 0...400, 12)
            b.cornerRadius = TextStyle.clamp(cornerRadius, 0...400, 12)
            if parseHexColor(color) == nil { b.color = "#000000" }
            return b
        }
    }

    /// グラデーションの塗り。角度は 0° = 左 → 右、90° = 上 → 下。
    public struct Gradient: Codable, Equatable, Sendable {
        public var color1: String = "#ffffff"
        public var color2: String = "#ff7043"
        public var angle: Double = 90
        public init() {}
        public init(color1: String = "#ffffff", color2: String = "#ff7043", angle: Double = 90) {
            self.color1 = color1; self.color2 = color2; self.angle = angle
        }
        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: [])
            self.init(color1: l.string("color1") ?? "#ffffff", color2: l.string("color2") ?? "#ff7043", angle: l.double("angle") ?? 90)
            self = normalized
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            try c.encode(color1, forKey: AnyKey("color1")); try c.encode(color2, forKey: AnyKey("color2")); try c.encode(angle, forKey: AnyKey("angle"))
        }
        public var normalized: Gradient {
            var g = self
            g.angle = TextStyle.clamp(angle, -360...360, 90)
            if parseHexColor(color1) == nil { g.color1 = "#ffffff" }
            if parseHexColor(color2) == nil { g.color2 = "#ff7043" }
            return g
        }
    }

    /// 外縁(二重縁取りの外側の線)。縁取りの外に、色の帯を 1 本足す。`width` は文字の大きさに対する、縁取りの外に見える帯の太さ(0.04 = 大きさの 4%)。
    public struct Outer: Codable, Equatable, Sendable {
        public static let defaultWidth = 0.04
        /// 帯の太さの上限。縁取り(大きさの 0.11)と合わせても、文字の枠の余白(大きさの 0.2)に収まる。
        public static let maxWidth = 0.08
        public var color: String = "#000000"
        public var width: Double = 0.04
        public init() {}
        public init(color: String = "#000000", width: Double = 0.04) {
            self.color = color; self.width = width
        }
        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: [])
            self.init(color: l.string("color") ?? "#000000", width: l.double("width") ?? Self.defaultWidth)
            self = normalized
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            try c.encode(color, forKey: AnyKey("color")); try c.encode(width, forKey: AnyKey("width"))
        }
        /// 描くときの帯の太さ(範囲に収めた値)。描画と余白の計算は必ずこちらを使う。
        public var widthOrDefault: Double { TextStyle.clamp(width, 0...Self.maxWidth, Self.defaultWidth) }
        public var normalized: Outer {
            var o = self
            o.width = widthOrDefault
            if parseHexColor(color) == nil { o.color = "#000000" }
            return o
        }
    }

    /// 押し出し(立体シャドウ)。文字の形を `angle` の向きへ `length` だけ少しずつずらして重ね、斜めに伸びる立体的な影にする。
    /// 通常の影 `Shadow`(ぼかしのドロップシャドウ)とは別項目で、両方付けられる。
    /// `angle` は画面の向き(0° = 右、90° = 下。`Gradient` と同じ)、`length` は文字の大きさに対する長さ(0.1 = 大きさの 10%)。
    public struct Extrude: Codable, Equatable, Sendable {
        public static let defaultAngle = 45.0
        public static let defaultLength = 0.1
        /// 長さの上限。余白(`TextStyle.lineOverflow`)へ足すので、収まる範囲ならよい。
        public static let maxLength = 0.4
        public var color: String = "#000000"
        public var angle: Double = 45
        public var length: Double = 0.1
        public init() {}
        public init(color: String = "#000000", angle: Double = 45, length: Double = 0.1) {
            self.color = color; self.angle = angle; self.length = length
        }
        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: [])
            self.init(color: l.string("color") ?? "#000000", angle: l.double("angle") ?? Self.defaultAngle, length: l.double("length") ?? Self.defaultLength)
            self = normalized
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            try c.encode(color, forKey: AnyKey("color")); try c.encode(angle, forKey: AnyKey("angle")); try c.encode(length, forKey: AnyKey("length"))
        }
        /// 描くときの長さ(範囲に収めた値)。描画と余白の計算は必ずこちらを使う。
        public var lengthOrDefault: Double { TextStyle.clamp(length, 0...Self.maxLength, Self.defaultLength) }
        public var normalized: Extrude {
            var e = self
            e.angle = TextStyle.clamp(angle, -360...360, Self.defaultAngle)
            e.length = lengthOrDefault
            if parseHexColor(color) == nil { e.color = "#000000" }
            return e
        }
    }

    /// 中点ストレッチ(装飾文字 第2弾)。基準点(`anchorX` / `anchorY`、文字の枠に対する割合、画面の向きで 0 = 左/上)から
    /// の距離に応じて字形を放射状に伸ばす変形。強さが正で外へ伸び、負で内へ縮む。0 = 変形しない。
    public struct Stretch: Codable, Equatable, Sendable {
        /// 強さの範囲。負の側は −0.5 まで(それより小さいと倍率が距離に対して単調でなくなり、字形が折り返して潰れる)。
        public static let strengthRange: ClosedRange<Double> = -0.5...1
        public static let defaultAnchor = 0.5
        public static let defaultStrength = 0.3
        public var anchorX: Double = 0.5
        public var anchorY: Double = 0.5
        public var strength: Double = 0.3
        public init() {}
        public init(anchorX: Double = 0.5, anchorY: Double = 0.5, strength: Double = 0.3) {
            self.anchorX = anchorX; self.anchorY = anchorY; self.strength = strength
        }
        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: [])
            self.init(anchorX: l.double("anchorX") ?? Self.defaultAnchor, anchorY: l.double("anchorY") ?? Self.defaultAnchor, strength: l.double("strength") ?? Self.defaultStrength)
            self = normalized
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            try c.encode(anchorX, forKey: AnyKey("anchorX")); try c.encode(anchorY, forKey: AnyKey("anchorY")); try c.encode(strength, forKey: AnyKey("strength"))
        }
        /// 描くときの強さ(範囲に収めた値)。
        public var strengthOrDefault: Double { TextStyle.clamp(strength, Self.strengthRange, Self.defaultStrength) }
        public var normalized: Stretch {
            var s = self
            s.anchorX = TextStyle.clamp(anchorX, 0...1, Self.defaultAnchor)
            s.anchorY = TextStyle.clamp(anchorY, 0...1, Self.defaultAnchor)
            s.strength = strengthOrDefault
            return s
        }
    }

    public enum Align: String, CaseIterable, Sendable {
        case left, center, right
        public var label: String { switch self { case .left: return "左"; case .center: return "中央"; case .right: return "右" } }
    }

    /// 文字の太さ(ウェイト)。値は CoreText のウェイト値(kCTFontWeightTrait 相当)。
    public enum FontWeight: String, CaseIterable, Sendable {
        case thin, light, regular, medium, semibold, bold, heavy, black
        public var value: Double {
            switch self {
            case .thin: return -0.6
            case .light: return -0.4
            case .regular: return 0.0
            case .medium: return 0.23
            case .semibold: return 0.3
            case .bold: return 0.4
            case .heavy: return 0.56
            // 較正: 最も近い太さの面を選ぶ方式のため、Black 面のトレイト値のばらつきに合わせて 0.8 にしている。
            // Rounded Mplus 1c は Bold=0.4 / ExtraBold=0.6 / Black=0.8(実測)。ヒラギノ W8/W9 や Helvetica Neue CondensedBlack は 0.62。
            // 0.62 だと Rounded Mplus 1c で ExtraBold(0.6) に落ちるが、0.8 なら 0.62 の面しか無いフォントでも最重量の面に届く。
            case .black: return 0.8
            }
        }
        public var label: String {
            switch self {
            case .thin: return "細字"
            case .light: return "軽め"
            case .regular: return "標準"
            case .medium: return "中太"
            case .semibold: return "やや太"
            case .bold: return "太字"
            case .heavy: return "極太"
            case .black: return "黒"
            }
        }
    }

    public var shadow: Shadow?
    public var box: Box?
    public var gradient: Gradient?
    /// 外縁(縁取りのさらに外の色の帯)。未設定 = なし(従来の描画と同じ)。
    public var outer: Outer?
    /// 外縁の 2 段目以降(内側から順に、`outer` のさらに外へ)。旧アプリでも `outer`(1 段目)は出るよう、1 段目は `outer` に残して別キーで持つ。未設定 = なし。
    public var outers: [Outer]?
    /// 縁取りの太さ(文字の大きさに対する、線の全幅。0.22 = 大きさの 22%)。未設定 = 0.22(従来どおり)。
    public var outlineWidth: Double?
    /// 押し出し(立体シャドウ)。未設定 = なし。
    public var extrude: Extrude?
    /// 中点ストレッチ(基準点へ向けて字形を伸ばす変形)。未設定 = なし。
    public var stretch: Stretch?
    /// 字間(px)。未設定 = 0。
    public var letterSpacing: Double?
    /// 行間(文字の大きさに対する倍率)。未設定 = 1.2。
    public var lineHeight: Double?
    /// 行の揃え。未設定 = 中央。
    public var align: String?
    /// 太字。未設定 = 太字(従来どおり。書体に太字が無ければ疑似ボールド)。false = 標準の太さ。
    public var bold: Bool?
    /// 太さ(`FontWeight` の rawValue。align と同じく文字列で持つ)。未設定 = 自動(従来どおり `bold` で決まる)。
    /// 設定したときはその太さで固定し、`bold` は描画の解決では無視する(疑似ボールドも使わない)。
    public var weight: String?
    /// 斜体(斜めに傾ける)。未設定 = しない。
    public var italic: Bool?
    /// カラオケ字幕(話している部分の色つけ)。未設定 = しない。文字クリップの装飾の一部なので、保存したスタイルにも入る。
    public var highlight: Highlight?
    /// 縦書き(右の列から左へ。列の中は上から下)。未設定 = 横書き。
    public var vertical: Bool?
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["shadow", "box", "gradient", "outer", "outers", "outlineWidth", "extrude", "boxPerLine", "stretch", "letterSpacing", "lineHeight", "align", "bold", "weight", "italic", "highlight", "vertical"]
    public static let defaultLineHeight = 1.2
    /// 縁取りの太さの既定(従来の固定値)。
    public static let defaultOutlineWidth = 0.22
    /// 縁取りの太さの範囲。上限 0.4 = 線の外側へ 0.2(文字の枠の余白の大きさ)。
    public static let outlineWidthRange: ClosedRange<Double> = 0.04...0.4
    /// 多重縁取り(`outer` + `outers`)の段数の上限(合計。`outers` は `maxOuters` 段まで)。
    public static let maxOuters = 3
    /// 外縁の帯の太さの合計の上限。縁取りの外側(最大 0.2)と合わせても大きさの 0.4 で、
    /// 文字の枠の余白(0.2)を超えた分は `lineOverflow` で作業範囲へ足す(従来の `outer` 1 段は 0.19 以内で、足さない)。
    public static let maxBandTotal = 0.2

    public init() {}

    static func clamp(_ v: Double, _ r: ClosedRange<Double>, _ def: Double) -> Double {
        guard v.isFinite else { return def }
        return min(max(v, r.lowerBound), r.upperBound)
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        shadow = l.value("shadow"); box = l.value("box"); gradient = l.value("gradient"); outer = l.value("outer")
        outers = l.value("outers"); outlineWidth = l.double("outlineWidth"); extrude = l.value("extrude"); stretch = l.value("stretch")
        letterSpacing = l.double("letterSpacing"); lineHeight = l.double("lineHeight"); align = l.string("align")
        bold = l.bool("bold"); weight = l.string("weight"); italic = l.bool("italic")
        highlight = l.value("highlight")
        vertical = l.bool("vertical")
        extra = l.extra()
        // 行ごとの帯は TextStyle 直下の `boxPerLine` に保存する(箱の中のキーは旧アプリで消えるため)。
        if let raw: JSONValue = l.value("boxPerLine"), raw != .null {
            if let on = l.bool("boxPerLine"), box != nil { if on { box?.perLine = true } } else { extra["boxPerLine"] = raw }
        }
        // 読めなかった項目は捨てずに、そのまま書き戻す
        for key in ["shadow", "box", "gradient", "outer", "outers", "outlineWidth", "extrude", "stretch", "letterSpacing", "lineHeight", "align", "bold", "weight", "italic", "highlight", "vertical"] {
            guard let raw: JSONValue = l.value(key), raw != .null else { continue }
            let ok: Bool
            switch key {
            case "shadow": ok = shadow != nil
            case "box": ok = box != nil
            case "gradient": ok = gradient != nil
            case "outer": ok = outer != nil
            case "outers": ok = outers != nil
            case "outlineWidth": ok = outlineWidth != nil
            case "extrude": ok = extrude != nil
            case "stretch": ok = stretch != nil
            case "letterSpacing": ok = letterSpacing != nil
            case "lineHeight": ok = lineHeight != nil
            case "align": ok = align != nil
            case "bold": ok = bold != nil
            case "weight": ok = weight != nil
            case "highlight": ok = highlight != nil
            case "vertical": ok = vertical != nil
            default: ok = italic != nil
            }
            if !ok { extra[key] = raw }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
        try c.encodeIfPresent(shadow, forKey: AnyKey("shadow"))
        try c.encodeIfPresent(box, forKey: AnyKey("box"))
        try c.encodeIfPresent(gradient, forKey: AnyKey("gradient"))
        try c.encodeIfPresent(outer, forKey: AnyKey("outer"))
        try c.encodeIfPresent(outers, forKey: AnyKey("outers"))
        try c.encodeIfPresent(outlineWidth, forKey: AnyKey("outlineWidth"))
        try c.encodeIfPresent(extrude, forKey: AnyKey("extrude"))
        if box?.perLine == true { try c.encode(true, forKey: AnyKey("boxPerLine")) }
        try c.encodeIfPresent(stretch, forKey: AnyKey("stretch"))
        try c.encodeIfPresent(letterSpacing, forKey: AnyKey("letterSpacing"))
        try c.encodeIfPresent(lineHeight, forKey: AnyKey("lineHeight"))
        try c.encodeIfPresent(align, forKey: AnyKey("align"))
        try c.encodeIfPresent(bold, forKey: AnyKey("bold"))
        try c.encodeIfPresent(weight, forKey: AnyKey("weight"))
        try c.encodeIfPresent(italic, forKey: AnyKey("italic"))
        try c.encodeIfPresent(highlight, forKey: AnyKey("highlight"))
        try c.encodeIfPresent(vertical, forKey: AnyKey("vertical"))
    }

    /// 何も設定していない(知らない項目も無い)。
    public var isEmpty: Bool {
        shadow == nil && box == nil && gradient == nil && outer == nil && outers == nil && outlineWidth == nil && extrude == nil && stretch == nil && letterSpacing == nil && lineHeight == nil && align == nil && bold == nil && weight == nil && italic == nil && highlight == nil && vertical == nil && extra.isEmpty
    }

    public var letterSpacingOrDefault: Double { Self.clamp(letterSpacing ?? 0, -50...200, 0) }
    public var lineHeightOrDefault: Double { Self.clamp(lineHeight ?? Self.defaultLineHeight, 0.6...3, Self.defaultLineHeight) }
    public var alignOrDefault: Align { align.flatMap(Align.init(rawValue:)) ?? .center }
    public var boldOrDefault: Bool { bold ?? true }
    /// 太さの指定(未設定・読めない文字列は nil = 自動)。
    public var weightValue: FontWeight? { weight.flatMap(FontWeight.init(rawValue:)) }
    public var italicOrDefault: Bool { italic ?? false }
    public var verticalOrDefault: Bool { vertical ?? false }
    /// 描くときの縁取りの太さ(範囲に収めた値)。
    public var outlineWidthOrDefault: Double { Self.clamp(outlineWidth ?? Self.defaultOutlineWidth, Self.outlineWidthRange, Self.defaultOutlineWidth) }

    /// `outers` のうち描くもの(段数と、`outer` と合わせた太さの合計を上限に収めた写し)。
    private var trimmedOuters: [Outer] {
        var left = Self.maxBandTotal - (outer?.widthOrDefault ?? 0)
        var out: [Outer] = []
        for o in (outers ?? []).prefix(Self.maxOuters) {
            var n = o.normalized
            n.width = min(n.width, max(0, left)); left -= n.width
            out.append(n)
        }
        return out
    }
    /// 縁取りの外の帯(内側から順に。`outer` が 1 段目、`outers` が 2 段目以降)。描画と余白の計算は必ずこちらを使う。
    public var bands: [Outer] { (outer.map { [$0.normalized] } ?? []) + trimmedOuters }

    /// 1 行の画素(影・グラデーション・字形)に関わる設定がある(行のビットマップを別の道で作る)。箱・揃え・行間は行の絵に関係しない。
    var affectsLine: Bool {
        (shadow?.opacity ?? 0) > 0 || gradient != nil || outer != nil || outers != nil || outlineWidth != nil || extrude != nil || (stretch?.strengthOrDefault ?? 0) != 0 || letterSpacingOrDefault != 0 || italicOrDefault || !boldOrDefault || weightValue != nil
    }

    /// 行のビットマップのキャッシュ鍵に足す文字列(`affectsLine` に関わる項目だけ)。
    var lineKey: String {
        var s = "\(letterSpacingOrDefault)|\(italicOrDefault)|\(boldOrDefault)"
        if let sh = shadow { s += "|s\(sh.color),\(sh.dx),\(sh.dy),\(sh.blur),\(sh.opacity)" }
        if let g = gradient { s += "|g\(g.color1),\(g.color2),\(g.angle)" }
        if let o = outer { s += "|o\(o.color),\(o.widthOrDefault)" }
        if outers != nil { s += "|O" + trimmedOuters.map { "\($0.color),\($0.widthOrDefault)" }.joined(separator: ";") }
        if outlineWidth != nil { s += "|W\(outlineWidthOrDefault)" }
        if let e = extrude { s += "|x\(e.color),\(e.angle),\(e.lengthOrDefault)" }
        if let t = stretch, t.strengthOrDefault != 0 { s += "|t\(t.anchorX),\(t.anchorY),\(t.strengthOrDefault)" }
        if let w = weightValue { s += "|w\(w.rawValue)" }
        return s
    }

    /// 範囲に収めた写し。
    public var normalized: TextStyle {
        var s = self
        s.shadow = shadow?.normalized; s.box = box?.normalized; s.gradient = gradient?.normalized; s.outer = outer?.normalized
        // 段数と各段の範囲だけ収める(合計の切り詰めは描画 `bands` だけ。ここで切ると、スライダーを戻しても戻らない)
        if outers != nil {
            var list = Array(outers!.prefix(Self.maxOuters)).map { $0.normalized }
            if s.outer == nil, !list.isEmpty { s.outer = list.removeFirst() }  // outer が無く outers だけ: 先頭を 1 段目へ
            s.outers = list.isEmpty ? nil : list
        }
        s.extrude = extrude?.normalized
        s.stretch = stretch?.normalized
        if let w = outlineWidth { s.outlineWidth = Self.clamp(w, Self.outlineWidthRange, Self.defaultOutlineWidth) }
        if let v = letterSpacing { s.letterSpacing = Self.clamp(v, -50...200, 0) }
        if let v = lineHeight { s.lineHeight = Self.clamp(v, 0.6...3, Self.defaultLineHeight) }
        if let a = align, Align(rawValue: a) == nil { s.align = nil }
        if let w = weight, FontWeight(rawValue: w) == nil { s.weight = nil }
        s.highlight = highlight?.normalized
        if vertical == false { s.vertical = nil }  // 既定の値は書かない
        return s
    }

    /// 文字の枠の外へ描きがはみ出す大きさ(影・箱)。プレビューの取っ手や、エフェクトの作業範囲の余白に使う。
    public var overflow: Double {
        var m = 0.0
        if let sh = shadow, sh.opacity > 0 { m = max(m, max(abs(sh.dx), abs(sh.dy)) + sh.blur * 2) }
        if let b = box { m = max(m, max(b.paddingX, b.paddingY)) }
        return m
    }

    /// 文字の大きさ `size` に対して、縁取り・外縁の帯・押し出しが、文字の枠の余白(大きさの 0.2)を超えてはみ出す分(px)。
    /// 既定の縁取り + 外縁 1 段(最大 0.19)は余白に収まるので 0。エフェクトの作業範囲の余白へ足す。
    public func lineOverflow(size: Double) -> Double {
        var half = size * (outlineWidthOrDefault / 2 + bands.reduce(0) { $0 + $1.widthOrDefault })
        // 疑似ボールドの extra/2(大きさの 1/64 まで。フォントが取れないので上限で見積もる)。新項目があるときだけ足し、従来の作業範囲は変えない
        if outlineWidth != nil || outers != nil || extrude != nil { half += size / 64 }
        return max(0, half - size * 0.2) + (extrude?.lengthOrDefault ?? 0) * size
    }
}

// MARK: - 編集

/// 文字の装飾の編集の純粋な計算。変えたときだけ true を返す(何も変わらない編集は Undo に登録しない)。
public enum TextStyleEditing {
    public static func supports(_ type: ClipType) -> Bool { type == .text || type == .voice }

    /// 装飾を書き換える。範囲に収め、空になったら項目ごと消す。
    @discardableResult
    public static func update(_ c: inout Clip, _ change: (inout TextStyle) -> Void) -> Bool {
        guard supports(c.type) else { return false }
        var s = c.textStyle ?? TextStyle()
        change(&s)
        s = s.normalized
        let new: TextStyle? = s.isEmpty ? nil : s
        guard new != c.textStyle else { return false }
        c.textStyle = new
        return true
    }

    @discardableResult
    public static func clear(_ c: inout Clip) -> Bool {
        guard c.textStyle != nil else { return false }
        c.textStyle = nil
        return true
    }

    /// 文字のアニメーションを設定する(kind が none なら外す)。
    @discardableResult
    public static func setAnim(_ c: inout Clip, kind: TextAnimKind, duration: Double? = nil, speed: Double? = nil) -> Bool {
        // 文字クリップと、字幕(ボイス)。字幕はその場に固定なので、スクロールは使えない。ループ専用の種類は入場に付けない
        guard !kind.isLoopOnly, c.type == .text || (c.type == .voice && !kind.isScroll) else { return false }
        let new: TextAnim?
        if kind == .none { new = nil } else {
            var a = c.textAnim ?? TextAnim(kind: kind.rawValue)
            a.kind = kind.rawValue
            if kind.isScroll { a.perChar = nil }
            if let d = duration { a.duration = TextAnim.clampDuration(d) }
            // 速さは既定の値なら書かない(任意項目)
            if let v = speed { let s = TextAnim.clampSpeed(v); a.speed = s == TextAnim.defaultSpeed ? nil : s }
            new = a
        }
        guard new != c.textAnim else { return false }
        c.textAnim = new
        return true
    }

    /// 1 文字ずつ動かす間隔(秒)を設定する(nil で全体が一度に動く状態へ戻す)。アニメーションが無い・スクロールのときは何もしない。
    @discardableResult
    public static func setPerChar(_ c: inout Clip, _ interval: Double?) -> Bool {
        guard c.type == .text || c.type == .voice, var a = c.textAnim, let k = a.known, k != .none, !k.isScroll else { return false }
        a.perChar = interval.map { TextAnim.clampPerChar($0) }
        guard a != c.textAnim else { return false }
        c.textAnim = a
        return true
    }

    // MARK: 退場・ループ・単位・方向

    /// 付け先ごとのアニメーションを読む。
    public static func anim(_ c: Clip, phase: TextAnimPhase) -> TextAnim? {
        switch phase {
        case .entrance: return c.textAnim
        case .exit: return c.textAnimOut
        case .loop: return c.textAnimLoop
        }
    }

    private static func setAnimField(_ c: inout Clip, phase: TextAnimPhase, _ v: TextAnim?) {
        switch phase {
        case .entrance: c.textAnim = v
        case .exit: c.textAnimOut = v
        case .loop: c.textAnimLoop = v
        }
    }

    /// 種類の付け先ごとの可否(スクロールは入場だけ、ループ専用の種類はループだけ)。
    public static func kindAllowed(_ kind: TextAnimKind, phase: TextAnimPhase, type: ClipType) -> Bool {
        if kind == .none { return true }
        switch phase {
        case .entrance:
            guard !kind.isLoopOnly else { return false }
            return type == .text || (type == .voice && !kind.isScroll)
        case .exit:
            guard !kind.isLoopOnly, !kind.isScroll else { return false }
            return type == .text || type == .voice
        case .loop:
            guard kind.isLoopOnly else { return false }
            return type == .text || type == .voice
        }
    }

    /// 付け先を指定してアニメーションを設定する(kind が none なら外す)。ループの長さは周期として範囲に収める。
    @discardableResult
    public static func setAnim(_ c: inout Clip, phase: TextAnimPhase, kind: TextAnimKind, duration: Double? = nil, speed: Double? = nil) -> Bool {
        guard kindAllowed(kind, phase: phase, type: c.type) else { return false }
        let new: TextAnim?
        if kind == .none { new = nil } else {
            var a = anim(c, phase: phase) ?? TextAnim(kind: kind.rawValue)
            a.kind = kind.rawValue
            if kind.isScroll { a.perChar = nil }
            if let d = duration { a.duration = phase == .loop ? TextAnim.clampPeriod(d) : TextAnim.clampDuration(d) }
            if let v = speed { let s = TextAnim.clampSpeed(v); a.speed = s == TextAnim.defaultSpeed ? nil : s }
            new = a
        }
        guard new != anim(c, phase: phase) else { return false }
        setAnimField(&c, phase: phase, new)
        return true
    }

    /// 付け先を指定して、ずらしの間隔(秒)を設定する(nil で全体が一度に動く状態へ戻す)。
    @discardableResult
    public static func setPerChar(_ c: inout Clip, phase: TextAnimPhase, _ interval: Double?) -> Bool {
        guard c.type == .text || c.type == .voice, var a = anim(c, phase: phase), let k = a.known, k != .none, !k.isScroll else { return false }
        a.perChar = interval.map { TextAnim.clampPerChar($0) }
        guard a != anim(c, phase: phase) else { return false }
        setAnimField(&c, phase: phase, a)
        return true
    }

    /// ずらしの単位を設定する(nil で単位キーを消す = perChar があれば文字単位の扱い)。
    @discardableResult
    public static func setUnit(_ c: inout Clip, phase: TextAnimPhase, _ unit: TextAnimUnit?) -> Bool {
        guard c.type == .text || c.type == .voice, var a = anim(c, phase: phase), let k = a.known, k != .none, !k.isScroll else { return false }
        a.unit = unit?.rawValue
        guard a != anim(c, phase: phase) else { return false }
        setAnimField(&c, phase: phase, a)
        return true
    }

    /// スライドの方向を設定する(nil で方向キーを消す = 左から)。
    @discardableResult
    public static func setDirection(_ c: inout Clip, phase: TextAnimPhase, _ direction: String?) -> Bool {
        guard c.type == .text || c.type == .voice, var a = anim(c, phase: phase), a.known == .slide else { return false }
        a.direction = direction
        guard a != anim(c, phase: phase) else { return false }
        setAnimField(&c, phase: phase, a)
        return true
    }

    /// 縦書きの切り替え(文字クリップと字幕)。
    @discardableResult
    public static func setVertical(_ c: inout Clip, _ on: Bool) -> Bool {
        update(&c) { $0.vertical = on ? true : nil }
    }
}

// MARK: - 文字のアニメーション

public enum TextAnimKind: String, CaseIterable, Sendable {
    case none, typewriter, pop, shake, fadeIn, slide, bounce, zoom, scrollUp, scrollLeft, blink, sway, pulse

    public var label: String {
        switch self {
        case .none: return "なし"
        case .typewriter: return "タイプライター"
        case .pop: return "ポップ"
        case .shake: return "シェイク"
        case .fadeIn: return "フェードイン"
        case .slide: return "スライド"
        case .bounce: return "バウンス"
        case .zoom: return "ズーム"
        case .scrollUp: return "スクロール（上へ）"
        case .scrollLeft: return "スクロール（左へ）"
        case .blink: return "点滅"
        case .sway: return "揺れ"
        case .pulse: return "鼓動"
        }
    }

    /// クレジット(上へ流す)・テロップ帯(左へ流す)。長さではなく速さで動き、クリップの終わりまで流れ続ける。
    public var isScroll: Bool { self == .scrollUp || self == .scrollLeft }
    /// ループ専用の種類(入場・退場には使わない)。
    public var isLoopOnly: Bool { self == .blink || self == .sway || self == .pulse }
}

/// アニメーションの付け先(入場・退場・ループ)。
public enum TextAnimPhase: Sendable {
    case entrance, exit, loop
}

/// ずらして動かすときの単位。perChar(単位ごとの遅れ)と組み合わせて使う。
public enum TextAnimUnit: String, CaseIterable, Sendable {
    case char, word, line

    public var label: String {
        switch self {
        case .char: return "1文字ずつ"
        case .word: return "単語ごと"
        case .line: return "行ごと"
        }
    }
}

/// 文字クリップの頭から `duration` 秒かけて動くアニメーション(スクロールは速さで、クリップの終わりまで)。知らない種類は文字列のまま残し、描くときは何もしない。
public struct TextAnim: Codable, Equatable, Sendable {
    public var kind: String
    public var duration: Double?
    /// スクロールの速さ(画面の高さ・幅に対する割合 / 秒)。無ければ既定値。スクロールの種類だけ使う。
    public var speed: Double?
    /// 1 文字ずつ動かすときの、文字ごとの遅れ(秒)。無ければ全体が一度に動く。スクロールでは使わない。
    public var perChar: Double?
    /// ずらしの単位("char" | "word" | "line")。無ければ、perChar があるとき "char"(従来どおり)。
    public var unit: String?
    /// スライドの来る方向("left" | "right" | "up" | "down")。無ければ "left"。slide 以外では使わない。
    public var direction: String?
    public var extra: [String: JSONValue] = [:]
    static let knownKeys: Set<String> = ["kind", "duration", "speed", "perChar", "unit", "direction"]
    public static let defaultDuration = 1.0
    public static let defaultSpeed = 0.1

    public init(kind: String, duration: Double? = nil, speed: Double? = nil) { self.kind = kind; self.duration = duration; self.speed = speed }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        kind = l.string("kind") ?? "none"
        duration = l.double("duration")
        speed = l.double("speed")
        perChar = l.double("perChar")
        unit = l.string("unit")
        direction = l.string("direction")
        extra = l.extra()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(kind, forKey: AnyKey("kind"))
        try c.encodeIfPresent(duration, forKey: AnyKey("duration"))
        try c.encodeIfPresent(speed, forKey: AnyKey("speed"))
        try c.encodeIfPresent(perChar, forKey: AnyKey("perChar"))
        try c.encodeIfPresent(unit, forKey: AnyKey("unit"))
        try c.encodeIfPresent(direction, forKey: AnyKey("direction"))
    }

    public var known: TextAnimKind? { TextAnimKind(rawValue: kind) }
    public var durationOrDefault: Double { Self.clampDuration(duration ?? Self.defaultDuration) }
    public var speedOrDefault: Double { Self.clampSpeed(speed ?? Self.defaultSpeed) }
    /// 1 文字ずつ動かす間隔(秒)。nil = 全体が一度に。
    public var perCharOrNil: Double? {
        guard let v = perChar, v.isFinite, !(known?.isScroll ?? false), known != .none else { return nil }
        return Self.clampPerChar(v)
    }
    public static let defaultPerChar = 0.08
    public static func clampPerChar(_ v: Double) -> Double { TextStyle.clamp(v, 0.01...1, defaultPerChar) }
    public static func clampDuration(_ d: Double) -> Double { TextStyle.clamp(d, 0.1...30, defaultDuration) }
    public static func clampSpeed(_ v: Double) -> Double { TextStyle.clamp(v, 0.01...1, defaultSpeed) }

    /// ずらしの単位(文字列が正しいときだけ)。知らない文字列は nil(全体または文字単位として扱う)。
    public var unitOrNil: TextAnimUnit? { unit.flatMap { TextAnimUnit(rawValue: $0) } }
    /// 実際にずらす単位。perChar(単位ごとの遅れ)が無ければ nil = 全体が一度に動く。
    public var staggerUnit: TextAnimUnit? {
        guard perCharOrNil != nil else { return nil }
        return unitOrNil ?? .char
    }
    /// スライドの来る方向。キー無し・知らない値は "left"(左から)。
    public var directionOrDefault: String {
        guard let d = direction, ["left", "right", "up", "down"].contains(d) else { return "left" }
        return d
    }
    /// ループの周期(秒)。duration を流用するが、下限は点滅の光過敏への配慮で入場の長さより大きく取る。
    public static let defaultPeriod = 1.2
    public static func clampPeriod(_ v: Double) -> Double { TextStyle.clamp(v, 0.4...30, defaultPeriod) }
    public var periodOrDefault: Double { Self.clampPeriod(duration ?? Self.defaultPeriod) }
    /// 動きで基準位置からずれる最大量(フォントサイズ比)。描画範囲の余白を決めるのに使う。
    public var maxDisplacement: Double {
        switch known {
        case .slide: return 3
        case .bounce: return 2
        case .shake: return 0.08
        case .sway: return 0.05
        default: return 0
        }
    }
}

/// ある時刻でのアニメーションの状態。
public struct TextAnimState: Equatable, Sendable {
    /// 見せる文字数(改行を除く)。nil = 全部。
    public var visible: Int?
    public var scale = 1.0
    /// 文字全体の濃さ(フェードイン)。1 = そのまま。
    public var alpha = 1.0
    public var dx = 0.0
    public var dy = 0.0
    /// スクロールによる位置のずれ(キャンバスの幅・高さに対する割合。基準の位置へ足す)。
    public var shiftX = 0.0
    public var shiftY = 0.0
    /// まだ動いている(描画のキャッシュを使えない)。
    public var active = false
}

/// アニメーションの計算(画面にも描画にも依存しない)。`rel` はクリップの頭からの秒。
public enum TextAnimMath {
    /// タイプライター: 時間に比例して文字を出す。`duration` 秒で全部。
    public static func visibleCount(total: Int, rel: Double, duration: Double) -> Int {
        guard total > 0 else { return 0 }
        guard duration > 0, rel.isFinite else { return total }
        let u = min(max(rel / duration, 0), 1)
        if u >= 1 { return total }
        // Double(total) は Int.max で 2^63 へ丸まるため、変換前に total 未満へ抑える
        return Int(min(Double(total) * u, Double(total - 1)).rounded(.down))
    }

    /// ポップ: 0.6 倍から始まり、60% の時点で 1.1 倍まで膨らみ(ゆっくり止まる)、1 倍に落ち着く。
    public static func popScale(rel: Double, duration: Double) -> Double {
        guard duration > 0, rel.isFinite else { return 1 }
        let u = min(max(rel / duration, 0), 1)
        func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
        func easeInOut(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
        if u < 0.6 { return 0.6 + 0.5 * easeOut(u / 0.6) }
        return 1.1 - 0.1 * easeInOut((u - 0.6) / 0.4)
    }

    /// シェイク: 30 コマ/秒の刻みごとに決まった(乱数ではない)ずれ。振れ幅は終わりに向けて 0 になる。
    public static func shakeOffset(rel: Double, duration: Double, amplitude: Double, salt charSalt: UInt64 = 0) -> (dx: Double, dy: Double) {
        guard duration > 0, rel.isFinite, rel >= 0, rel < duration else { return (0, 0) }
        let n = (rel * 30).rounded(.down)
        let amp = amplitude * max(0, 1 - n / 30 / duration)  // 振れ幅も刻みごと(同じ刻みは同じ絵)
        let step = UInt64(bitPattern: Int64(n)) &+ charSalt &* 0x2545_F491_4F6C_DD1D
        func unit(_ salt: UInt64) -> Double {
            var z = (step &+ 0x9E37_79B9_7F4A_7C15) &* (salt | 1)
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z % 20_001) / 10_000 - 1  // −1…1
        }
        return (amp * unit(0x1234_5671), amp * unit(0x7654_3211))
    }

    /// スライド: direction の側から定位置へ滑り込む( easeOutCubic )。距離はフォントサイズの 3 倍。
    public static func slideOffset(rel: Double, duration: Double, direction: String, size: Double) -> (dx: Double, dy: Double) {
        guard duration > 0, rel.isFinite else { return (0, 0) }
        let u = min(max(rel / duration, 0), 1)
        let rest = pow(1 - u, 3) * size * 3
        switch direction {
        case "right": return (rest, 0)
        case "up": return (0, -rest)
        case "down": return (0, rest)
        default: return (-rest, 0)  // left
        }
    }

    public static func easeOutBounce(_ x: Double) -> Double {
        let n1 = 7.5625, d1 = 2.75
        if x < 1 / d1 { return n1 * x * x }
        if x < 2 / d1 { let y = x - 1.5 / d1; return n1 * y * y + 0.75 }
        if x < 2.5 / d1 { let y = x - 2.25 / d1; return n1 * y * y + 0.9375 }
        let y = x - 2.625 / d1; return n1 * y * y + 0.984375
    }

    /// バウンス: 上(フォントサイズの 2 倍)から落ちて跳ねる。終わりでは 0。
    public static func bounceDy(rel: Double, duration: Double, size: Double) -> Double {
        guard duration > 0, rel.isFinite else { return 0 }
        let u = min(max(rel / duration, 0), 1)
        return -size * 2 * (1 - easeOutBounce(u))
    }

    /// ズームの拡大率(0 ではなく下限 0.001 から。変換行列が潰れないように)。
    public static func zoomScale(rel: Double, duration: Double) -> Double {
        guard duration > 0, rel.isFinite else { return 1 }
        let u = min(max(rel / duration, 0), 1)
        return max(0.001, 1 - pow(1 - u, 3))
    }

    // MARK: 1 文字ずつ

    /// 局所時刻 r(その単位が動き始めてからの秒)での状態。r < 0 は「まだ始まっていない」。
    static func evalLocal(_ a: TextAnim, r: Double, size: Double, salt: UInt64) -> (state: TextAnimState, hidden: Bool) {
        var s = TextAnimState()
        guard let kind = a.known, kind != .none, !kind.isScroll, !kind.isLoopOnly else { return (s, false) }
        let d = a.durationOrDefault
        if r < 0 { return (s, kind != .shake) }
        guard r < d else { return (s, false) }
        s.active = true
        switch kind {
        case .typewriter: break
        case .pop: s.scale = popScale(rel: r, duration: d)
        case .fadeIn: s.alpha = min(max(r / d, 0), 1)
        case .shake:
            let o = shakeOffset(rel: r, duration: d, amplitude: size * 0.08, salt: salt)
            s.dx = o.dx; s.dy = o.dy
        case .slide:
            let o = slideOffset(rel: r, duration: d, direction: a.directionOrDefault, size: size)
            s.dx = o.dx; s.dy = o.dy
        case .bounce: s.dy = bounceDy(rel: r, duration: d, size: size)
        case .zoom:
            s.scale = zoomScale(rel: r, duration: d)
            s.alpha = min(max(r / d, 0), 1)
        case .none, .scrollUp, .scrollLeft, .blink, .sway, .pulse: s.active = false
        }
        return (s, false)
    }

    /// 1 文字ずつ動かす設定のとき、全文字が動き終わるまでの秒(長さ + (文字数 − 1) × 間隔)。
    public static func perCharTotal(_ a: TextAnim, count: Int) -> Double {
        guard let g = a.perCharOrNil, a.known != nil else { return a.durationOrDefault }
        // count - 1 は Int.min で溢れる。1 以下は間隔ぶんを足さない
        return a.durationOrDefault + (count > 1 ? Double(count - 1) : 0) * g
    }

    /// 1 文字ずつの動きがまだ続いている(描画のキャッシュを使えない)。
    public static func perCharActive(_ a: TextAnim, count: Int, rel: Double) -> Bool {
        guard a.perCharOrNil != nil, let k = a.known, k != .none, !k.isScroll, rel.isFinite else { return false }
        return rel < perCharTotal(a, count: count)
    }

    /// `index` 番目(0 始まり、改行を除く)の文字の、時刻 rel での状態。文字ごとに間隔ぶん遅れて始まる。
    /// 始まる前は(シェイク以外)見えない。`visible` は使わず、見えるかどうかを `hidden` で返す。
    public static func charState(_ a: TextAnim, index: Int, rel: Double, size: Double) -> (state: TextAnimState, hidden: Bool) {
        guard let g = a.perCharOrNil else { return (TextAnimState(), false) }
        return evalLocal(a, r: rel - Double(index) * g, size: size, salt: UInt64(index + 1))
    }

    // MARK: 単位(単語・行)ずらし

    static func isWordSeparator(_ ch: Swift.Character) -> Bool {
        ch == " " || ch == "　" || "、。・！？!?".contains(String(ch))
    }

    /// 改行とみなす文字。CRLF は Swift では1つの書記素クラスタになり "\n" とは一致しないため、
    /// "\r" 単体と "\r\n" も改行として扱う。単位割り当てと描画側の数え方で共通の判定にする。
    static func isLineBreak(_ ch: Swift.Character) -> Bool {
        ch == "\n" || ch == "\r" || ch == "\r\n"
    }

    /// 改行を除いた文字の数。表を使わない経路(縦書きの窓判定、タイプライターの総数)用。
    public static func charCount(text: String) -> Int {
        text.filter { !isLineBreak($0) }.count
    }

    /// 改行(CRLF・CR・LF)で行に分ける。単位割り当て・描画・大きさ計算で共通の行分割。
    public static func splitLines(_ text: String) -> [String] {
        var lines: [String] = [""]
        for ch in text {
            if isLineBreak(ch) { lines.append("") } else { lines[lines.count - 1].append(ch) }
        }
        return lines
    }

    /// 改行を除いた文字ごとに、属する単位の番号を返す(文字の並び順と同じ長さ)。
    /// word: 空白と句読点が区切りで、区切り文字は直前の単語に含める。直前の単語が
    /// 無い(文頭)場合は次の単語に含める。line: 改行で区切り、空行も1行として数える。
    public static func unitIndices(text: String, unit: TextAnimUnit) -> [Int] {
        var out: [Int] = []
        switch unit {
        case .char:
            var i = 0
            for ch in text where !isLineBreak(ch) { out.append(i); i += 1 }
        case .line:
            var line = 0
            for ch in text {
                if isLineBreak(ch) { line += 1 } else { out.append(line) }
            }
        case .word:
            var word = 0
            var boundary = false
            var started = false
            for ch in text {
                if isLineBreak(ch) { boundary = true; continue }
                if isWordSeparator(ch) { out.append(word); boundary = true; continue }
                if boundary {
                    if started { word += 1 }
                    boundary = false
                }
                started = true
                out.append(word)
            }
        }
        return out
    }

    /// 単位の総数(空の文は 0)。
    public static func unitCount(text: String, unit: TextAnimUnit) -> Int {
        (unitIndices(text: text, unit: unit).max() ?? -1) + 1
    }

    /// 単位ずらしのとき、全単位が動き終わるまでの秒(長さ + (単位数 − 1) × 間隔)。
    public static func unitTotal(_ a: TextAnim, unitCount: Int) -> Double {
        guard let g = a.perCharOrNil, a.known != nil else { return a.durationOrDefault }
        return a.durationOrDefault + (unitCount > 1 ? Double(unitCount - 1) : 0) * g
    }

    /// 単位ずらしの動きがまだ続いている(描画のキャッシュを使えない)。
    public static func unitActive(_ a: TextAnim, unitCount: Int, rel: Double) -> Bool {
        guard a.perCharOrNil != nil, let k = a.known, k != .none, !k.isScroll, !k.isLoopOnly, rel.isFinite else { return false }
        return rel < unitTotal(a, unitCount: unitCount)
    }

    /// `unitIndex` 番目の単位の、時刻 rel での状態(入場)。
    public static func unitState(_ a: TextAnim, unitIndex: Int, rel: Double, size: Double) -> (state: TextAnimState, hidden: Bool) {
        guard let g = a.perCharOrNil else { return (TextAnimState(), false) }
        return evalLocal(a, r: rel - Double(unitIndex) * g, size: size, salt: UInt64(unitIndex + 1))
    }

    /// 退場の単位ごとの状態。最後の単位から先に消える(時間反転どおり)。
    /// `relEnd` はクリップの終わりまでの残り秒。
    public static func unitStateOut(_ a: TextAnim, unitIndex: Int, unitCount: Int, relEnd: Double, size: Double) -> (state: TextAnimState, hidden: Bool) {
        let s = TextAnimState()
        guard a.perCharOrNil != nil, let kind = a.known, kind != .none, !kind.isScroll, !kind.isLoopOnly else { return (s, false) }
        let d = a.durationOrDefault
        // 時間反転: 入場で i 番目に現れた単位は、退場では relEnd − i×間隔 を入場の時刻として引く(最後の単位から消える)
        let relIn = relEnd - Double(unitIndex) * (a.perCharOrNil ?? 0)
        if relIn >= d { return (s, false) }   // まだその単位の退場が始まっていない(表示中)
        // 終わった単位の扱いは evalLocal に任せる(シェイクは終わっても見えたまま。他は消える)
        return evalLocal(a, r: relIn, size: size, salt: UInt64(unitIndex + 1))
    }

    /// 退場の単位ずらしがまだ続いている。
    public static func unitOutActive(_ a: TextAnim, unitCount: Int, relEnd: Double) -> Bool {
        guard a.perCharOrNil != nil, let k = a.known, k != .none, !k.isScroll, !k.isLoopOnly, relEnd.isFinite else { return false }
        return relEnd < unitTotal(a, unitCount: unitCount)
    }

    // MARK: 退場・ループ・合成

    /// 退場の全体の状態。入場の状態を relEnd(終わりまでの残り秒)で引く時間反転。
    public static func stateOut(_ a: TextAnim, text: String, relEnd: Double, size: Double) -> TextAnimState {
        guard let kind = a.known, kind != .none, !kind.isScroll, !kind.isLoopOnly else { return TextAnimState() }
        return state(a, text: text, rel: relEnd, size: size)
    }

    /// ループの全体の状態。active は立てない(ビットマップのまま、貼り付け変換で済ませるため)。
    public static func loopState(_ a: TextAnim, rel: Double, size: Double) -> TextAnimState {
        var s = TextAnimState()
        guard let kind = a.known, kind.isLoopOnly, rel.isFinite, rel >= 0 else { return s }
        let period = a.periodOrDefault
        switch kind {
        case .blink:
            let p = rel.truncatingRemainder(dividingBy: period) / period
            let tri = p < 0.5 ? p * 2 : (1 - p) * 2
            s.alpha = 1 - 0.85 * tri
        case .sway:
            s.dx = sin(2 * Double.pi * rel / period) * size * 0.05
        case .pulse:
            s.scale = 1 + 0.08 * sin(2 * Double.pi * rel / period)
        default: break
        }
        return s
    }

    /// ループの単位ごとの状態(位相を単位ごとにずらす)。再描画が要るので active を立てる。
    public static func loopUnitState(_ a: TextAnim, unitIndex: Int, rel: Double, size: Double) -> TextAnimState {
        var s = loopState(a, rel: rel + Double(unitIndex) * (a.perCharOrNil ?? 0), size: size)
        if a.known?.isLoopOnly == true, rel.isFinite, rel >= 0 { s.active = true }
        return s
    }

    /// 状態の合成(alpha・scale は掛け算、ずれは足し算、visible は小さい方、active はどれか1つでも)。
    public static func merged(_ list: [TextAnimState]) -> TextAnimState {
        var s = TextAnimState()
        for o in list {
            s.alpha *= o.alpha
            s.scale *= o.scale
            s.dx += o.dx; s.dy += o.dy
            s.shiftX += o.shiftX; s.shiftY += o.shiftY
            if let v = o.visible { s.visible = s.visible.map { min($0, v) } ?? v }
            s.active = s.active || o.active
        }
        return s
    }

    public static func state(_ a: TextAnim, text: String, rel: Double, size: Double) -> TextAnimState {
        guard let kind = a.known, kind != .none else { return TextAnimState() }
        var s = TextAnimState()
        if kind.isScroll {
            // 基準の位置(0.5 ぶん下・右の外)から、速さで流れる。長さは使わず、クリップの終わりまで続く
            guard rel.isFinite, rel >= 0 else { return s }
            s.active = true
            let offset = 0.5 - a.speedOrDefault * rel
            if kind == .scrollUp { s.shiftY = offset } else { s.shiftX = offset }
            return s
        }
        let d = a.durationOrDefault
        guard rel < d else { return s }
        s.active = true
        switch kind {
        case .typewriter:
            s.visible = visibleCount(total: charCount(text: text), rel: rel, duration: d)
        case .pop:
            s.scale = popScale(rel: rel, duration: d)
        case .fadeIn:
            s.alpha = min(max(rel / d, 0), 1)
        case .shake:
            let o = shakeOffset(rel: rel, duration: d, amplitude: size * 0.08)
            s.dx = o.dx; s.dy = o.dy
        case .slide:
            let o = slideOffset(rel: rel, duration: d, direction: a.directionOrDefault, size: size)
            s.dx = o.dx; s.dy = o.dy
        case .bounce: s.dy = bounceDy(rel: rel, duration: d, size: size)
        case .zoom:
            s.scale = zoomScale(rel: rel, duration: d)
            s.alpha = min(max(rel / d, 0), 1)
        case .none, .scrollUp, .scrollLeft, .blink, .sway, .pulse:
            s.active = false
        }
        return s
    }
}

// MARK: - 保存したスタイル

/// 「見た目」: 色・縁の色・書体と、文字の装飾。大きさと文字そのものは含まない。
public struct TextLook: Codable, Equatable, Sendable {
    public var color: String?
    public var outline: String?
    public var font: String?
    public var style: TextStyle?
    /// 吹き出し(B-2)。無いときは吹き出しを外す(装飾と同じく丸ごと入れ替え)。
    public var bubble: Bubble?
    /// 登場アニメーション(フェードイン・タイプライター・ポップなど)。無いときは今のアニメーションを変えない。
    public var anim: TextAnim?
    /// 退場アニメーション。無いときは今の退場を変えない。
    public var animOut: TextAnim?
    /// ループアニメーション。無いときは今のループを変えない。
    public var animLoop: TextAnim?
    public init(color: String? = nil, outline: String? = nil, font: String? = nil, style: TextStyle? = nil, bubble: Bubble? = nil, anim: TextAnim? = nil, animOut: TextAnim? = nil, animLoop: TextAnim? = nil) {
        self.color = color; self.outline = outline; self.font = font; self.style = style; self.bubble = bubble; self.anim = anim; self.animOut = animOut; self.animLoop = animLoop
    }

    /// クリップの、いまの見た目。
    public init(of c: Clip) {
        self.init(color: c.color, outline: c.outline, font: c.font, style: c.textStyle, bubble: c.bubble, anim: c.textAnim, animOut: c.textAnimOut, animLoop: c.textAnimLoop)
    }

    /// クリップへ当てる(色・縁は上書き、書体は指定があるときだけ、装飾は丸ごと入れ替え)。変えたときだけ true。
    @discardableResult
    public func apply(to c: inout Clip) -> Bool {
        guard c.type == .text else { return false }
        let before = c
        c.color = color; c.outline = outline
        if let f = font { c.font = f }
        let s = style?.normalized
        c.textStyle = (s?.isEmpty ?? true) ? nil : s
        c.bubble = bubble?.normalized
        if let a = anim { c.textAnim = a }
        if let a = animOut { c.textAnimOut = a }
        if let a = animLoop { c.textAnimLoop = a }
        return c != before
    }
}

public struct SavedTextStyle: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var look: TextLook
    public init(id: String, name: String, look: TextLook) { self.id = id; self.name = name; self.look = look }
    public var isBuiltin: Bool { id.hasPrefix(TextStyleLibrary.builtinPrefix) }
}

/// アプリ全体の文字スタイル(組み込み 18 つ(うちアニメ付きタイトル 7 つ) + 保存したもの)。保存先は UserDefaults(JSON)。壊れていたら空として扱う。
public enum TextStyleLibrary {
    public static let defaultsKey = "textStyles.v1"
    public static let builtinPrefix = "builtin."
    public static let maxUserStyles = 100

    public static let builtins: [SavedTextStyle] = [
        SavedTextStyle(id: "builtin.standard", name: "標準", look: TextLook()),
        SavedTextStyle(id: "builtin.classic", name: "ゆっくり風", look: TextLook(
            color: "#ffffff", outline: "#000000", style: style { $0.shadow = .init(color: "#000000", dx: 4, dy: 4, blur: 4, opacity: 0.8) })),
        SavedTextStyle(id: "builtin.news", name: "ニュース帯", look: TextLook(
            color: "#ffffff", outline: "#0d2a6b", style: style { $0.box = .init(color: "#0d2a6b", opacity: 0.92, paddingX: 48, paddingY: 14, cornerRadius: 0) })),
        SavedTextStyle(id: "builtin.heading", name: "見出し", look: TextLook(
            color: "#ffffff", outline: "#3e2723", style: style {
                $0.gradient = .init(color1: "#fff176", color2: "#ff7043", angle: 90)
                $0.shadow = .init(color: "#000000", dx: 3, dy: 5, blur: 6, opacity: 0.6)
            })),
        SavedTextStyle(id: "builtin.bubble", name: "吹き出し風", look: TextLook(
            color: "#222222", outline: "#ffffff", style: nil,
            bubble: Bubble(shape: "rounded", fill: "#ffffff", stroke: "#222222", strokeWidth: 4, tail: true, tailX: 0.5, tailY: 0.92))),
        SavedTextStyle(id: "builtin.warning", name: "注意", look: TextLook(
            color: "#e53935", outline: "#ffffff", style: style {
                $0.bold = true
                $0.shadow = .init(color: "#000000", dx: 3, dy: 3, blur: 5, opacity: 0.7)
            })),
        SavedTextStyle(id: "builtin.fadein", name: "フェードイン", look: TextLook(anim: TextAnim(kind: TextAnimKind.fadeIn.rawValue, duration: 0.8))),
        SavedTextStyle(id: "builtin.typewriter", name: "タイプライター", look: TextLook(anim: TextAnim(kind: TextAnimKind.typewriter.rawValue, duration: 1.5))),
        SavedTextStyle(id: "builtin.pop", name: "ポップ", look: TextLook(anim: TextAnim(kind: TextAnimKind.pop.rawValue, duration: 0.5))),
        // 実況系の装飾文字。太い縁取り + 押し出し(斜め下) + 行ごとの帯
        SavedTextStyle(id: "builtin.jikkyo.big", name: "実況ビッグ", look: TextLook(
            color: "#ffffff", outline: "#000000", style: style {
                $0.outlineWidth = 0.3
                $0.extrude = .init(color: "#000000", angle: 45, length: 0.12)
                $0.box = .init(color: "#000000", opacity: 0.85, paddingX: 20, paddingY: 4, cornerRadius: 0, perLine: true)
            })),
        // 黄色い文字 + 白の縁 + 黒・白・黒の多重縁取り(下部字幕風)
        SavedTextStyle(id: "builtin.jikkyo.yellow", name: "実況イエロー", look: TextLook(
            color: "#ffe600", outline: "#ffffff", style: style {
                $0.outer = .init(color: "#000000", width: 0.035)
                $0.outers = [.init(color: "#ffffff", width: 0.015), .init(color: "#000000", width: 0.035)]
            })),
    ] + animatedTitles

    /// アニメ付きタイトルのテンプレート(見た目 + 登場アニメーションの組)。id は `builtin.title.` で始まる。
    public static let titlePrefix = "builtin.title."
    public static let animatedTitles: [SavedTextStyle] = [
        SavedTextStyle(id: titlePrefix + "pop", name: "タイトル・ポップ", look: TextLook(
            color: "#ffffff", outline: "#3e2723", style: style {
                $0.gradient = .init(color1: "#fff176", color2: "#ff7043", angle: 90)
                $0.shadow = .init(color: "#000000", dx: 3, dy: 5, blur: 6, opacity: 0.6)
            }, anim: TextAnim(kind: TextAnimKind.pop.rawValue, duration: 0.5))),
        SavedTextStyle(id: titlePrefix + "typewriter", name: "タイトル・タイプライター", look: TextLook(
            color: "#ffffff", outline: "#0d2a6b", style: style { $0.box = .init(color: "#0d2a6b", opacity: 0.92, paddingX: 48, paddingY: 14, cornerRadius: 0) },
            anim: TextAnim(kind: TextAnimKind.typewriter.rawValue, duration: 1.5))),
        SavedTextStyle(id: titlePrefix + "fade", name: "タイトル・フェード", look: TextLook(
            color: "#ffffff", outline: "#000000", style: style { $0.shadow = .init(color: "#000000", dx: 2, dy: 3, blur: 8, opacity: 0.7) },
            anim: TextAnim(kind: TextAnimKind.fadeIn.rawValue, duration: 1.2))),
        SavedTextStyle(id: titlePrefix + "shake", name: "タイトル・シェイク", look: TextLook(
            color: "#e53935", outline: "#ffffff", style: style {
                $0.bold = true
                $0.shadow = .init(color: "#000000", dx: 3, dy: 3, blur: 5, opacity: 0.7)
            }, anim: TextAnim(kind: TextAnimKind.shake.rawValue, duration: 1.0))),
        SavedTextStyle(id: titlePrefix + "credits", name: "タイトル・エンドロール", look: TextLook(
            color: "#ffffff", outline: "#000000", style: style { $0.shadow = .init(color: "#000000", dx: 2, dy: 2, blur: 4, opacity: 0.8) },
            anim: TextAnim(kind: TextAnimKind.scrollUp.rawValue, speed: 0.08))),
        SavedTextStyle(id: titlePrefix + "ticker", name: "タイトル・ニュース速報", look: TextLook(
            color: "#ffffff", outline: "#8b0000", style: style { $0.box = .init(color: "#b71c1c", opacity: 0.92, paddingX: 40, paddingY: 12, cornerRadius: 0) },
            anim: TextAnim(kind: TextAnimKind.scrollLeft.rawValue, speed: 0.12))),
        SavedTextStyle(id: titlePrefix + "bubblepop", name: "タイトル・吹き出しポップ", look: TextLook(
            color: "#222222", outline: "#ffffff", style: nil,
            bubble: Bubble(shape: "rounded", fill: "#ffffff", stroke: "#222222", strokeWidth: 4, tail: true, tailX: 0.5, tailY: 0.92),
            anim: TextAnim(kind: TextAnimKind.pop.rawValue, duration: 0.5))),
    ]

    private static func style(_ f: (inout TextStyle) -> Void) -> TextStyle {
        var s = TextStyle(); f(&s); return s.normalized
    }

    private struct Failable: Decodable {
        let value: SavedTextStyle?
        init(from decoder: Decoder) throws { value = try? SavedTextStyle(from: decoder) }
    }

    /// 保存したスタイルを読む。形が違う・壊れているものは捨てる(組み込みと同じ id・重複 id も捨てる)。
    public static func loadUser(from defaults: UserDefaults) -> [SavedTextStyle] {
        guard let data = defaults.data(forKey: defaultsKey), let list = try? JSONDecoder().decode([Failable].self, from: data) else { return [] }
        var seen = Set<String>()
        var out: [SavedTextStyle] = []
        for item in list.compactMap(\.value) where !item.id.isEmpty && !item.id.hasPrefix(builtinPrefix) && seen.insert(item.id).inserted {
            var s = item
            s.name = sanitizedName(s.name) ?? "スタイル"
            if let st = s.look.style?.normalized { s.look.style = st.isEmpty ? nil : st }
            out.append(s)
            if out.count >= maxUserStyles { break }
        }
        return out
    }

    /// 保存する。JSON にできなかったとき(数値が壊れているなど)は書かずに false を返す。
    @discardableResult
    public static func saveUser(_ list: [SavedTextStyle], to defaults: UserDefaults) -> Bool {
        guard let data = try? JSONEncoder().encode(list) else { return false }
        defaults.set(data, forKey: defaultsKey)
        return true
    }

    /// 名前を整える(前後の空白を除く、改行は空白に、40 文字まで)。空なら nil。
    public static func sanitizedName(_ s: String) -> String? {
        let t = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : String(t.prefix(40))
    }

    /// 組み込み + 保存したもの。
    public static func all(user: [SavedTextStyle]) -> [SavedTextStyle] { builtins + user }

    public static func find(_ id: String, user: [SavedTextStyle]) -> SavedTextStyle? { all(user: user).first { $0.id == id } }

    /// 末尾に足す(同じ名前があっても足せる)。足した id を返す。名前が空・上限なら nil。
    @discardableResult
    public static func add(_ list: inout [SavedTextStyle], name: String, look: TextLook) -> String? {
        guard let n = sanitizedName(name), list.count < maxUserStyles else { return nil }
        let id = "user." + newId()
        list.append(SavedTextStyle(id: id, name: n, look: look))
        return id
    }

    /// 名前を変える(組み込みは変えられない)。変えたときだけ true。
    @discardableResult
    public static func rename(_ list: inout [SavedTextStyle], id: String, to name: String) -> Bool {
        guard let n = sanitizedName(name), let i = list.firstIndex(where: { $0.id == id }), list[i].name != n else { return false }
        list[i].name = n
        return true
    }

    @discardableResult
    public static func delete(_ list: inout [SavedTextStyle], id: String) -> Bool {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return false }
        list.remove(at: i)
        return true
    }
}
