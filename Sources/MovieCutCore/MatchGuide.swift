import Foundation

// MARK: - 位置合わせガイド（マッチカット支援。仕様 06）
//
// 基準フレームから作ったガイド（線と被写体枠）をプロジェクトに持ち、別のクリップの被写体を
// 同じ位置・大きさに揃えるための純粋な型と計算。描画・書き出しには一切混ざらない
// （ガイドはプレビューの表示専用。G-05）。座標はすべて画面に対する割合（0〜1、原点は左上、y は下向き）。

/// ガイドの枠（基準側の被写体枠と、対象側の対象枠で共用）。中心と大きさ。
public struct MatchGuideBox: Codable, Equatable, Sendable {
    /// 中心の x（画面幅に対する割合）。
    public var cx: Double
    /// 中心の y（画面高さに対する割合）。
    public var cy: Double
    /// 幅（画面幅に対する割合）。
    public var w: Double
    /// 高さ（画面高さに対する割合）。
    public var h: Double

    /// 枠の最小の大きさ（0 除算と操作不能な小ささを避ける）。
    public static let minSize = 0.02

    public init(cx: Double = 0.5, cy: Double = 0.5, w: Double = 0.3, h: Double = 0.3) {
        self.cx = cx; self.cy = cy; self.w = w; self.h = h
    }

    /// 値を整えた枠（中心は 0〜1、大きさは最小〜1、有限でない値は既定に寄せる）。
    public var normalized: MatchGuideBox {
        func c(_ v: Double, _ d: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : d }
        func s(_ v: Double, _ d: Double) -> Double { v.isFinite ? min(max(v, Self.minSize), 1) : d }
        return MatchGuideBox(cx: c(cx, 0.5), cy: c(cy, 0.5), w: s(w, 0.3), h: s(h, 0.3))
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: ["cx", "cy", "w", "h"])
        cx = l.double("cx") ?? 0.5
        cy = l.double("cy") ?? 0.5
        w = l.double("w") ?? 0.3
        h = l.double("h") ?? 0.3
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(cx, forKey: AnyKey("cx"))
        try c.encode(cy, forKey: AnyKey("cy"))
        try c.encode(w, forKey: AnyKey("w"))
        try c.encode(h, forKey: AnyKey("h"))
    }
}

/// 位置合わせガイド一式（1 プロジェクトに 1 組。仕様 06 §6）。`Project.matchGuide` に持つ。
public struct MatchGuide: Codable, Equatable, Sendable {
    /// 基準にしたクリップの ID。クリップが消えてもガイド自体は使い続けられる（S-02。参照は目印だけ）。
    public var referenceClipId: String? = nil
    /// 基準フレームのプロジェクト時刻（秒）。
    public var referenceTime: Double = 0
    /// 基準フレームの静止画（JPEG の base64。登録時に最大幅 960 へ縮小したもの）。プロジェクト内に保持するので、
    /// 基準クリップが削除・未リンクでも基準の絵が出せる（G-01 / S-02）。無いときは書かない。
    public var imageBase64: String? = nil
    /// 縦線の位置（画面幅に対する割合）。最大 4 本。
    public var verticalLines: [Double] = []
    /// 横線の位置（画面高さに対する割合）。最大 4 本。
    public var horizontalLines: [Double] = []
    /// 被写体枠（合わせ先）。
    public var subjectBox: MatchGuideBox = MatchGuideBox()

    /// 線の最大本数（縦・横それぞれ。仕様 G-02）。
    public static let maxLines = 4
    /// 知らないキー（保持して書き戻す）。
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["referenceClipId", "referenceTime", "imageBase64", "verticalLines", "horizontalLines", "subjectBox"]

    public init() {}

    /// 値を整えたガイド（線は有限値だけ・0〜1・昇順・最大本数まで、時刻は有限の 0 以上、枠は `normalized`）。
    public var normalized: MatchGuide {
        var g = self
        func lines(_ v: [Double]) -> [Double] {
            Array(v.filter { $0.isFinite }.map { min(max($0, 0), 1) }.sorted().prefix(Self.maxLines))
        }
        g.verticalLines = lines(verticalLines)
        g.horizontalLines = lines(horizontalLines)
        g.referenceTime = referenceTime.isFinite ? max(0, referenceTime) : 0
        if let img = imageBase64, img.isEmpty { g.imageBase64 = nil }
        g.subjectBox = subjectBox.normalized
        return g
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        referenceClipId = l.string("referenceClipId")
        referenceTime = l.double("referenceTime") ?? 0
        imageBase64 = l.string("imageBase64")
        verticalLines = l.value("verticalLines") ?? []
        horizontalLines = l.value("horizontalLines") ?? []
        subjectBox = l.value("subjectBox") ?? MatchGuideBox()
        extra = l.extra()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
        try c.encodeIfPresent(referenceClipId, forKey: AnyKey("referenceClipId"))
        try c.encode(referenceTime, forKey: AnyKey("referenceTime"))
        try c.encodeIfPresent(imageBase64, forKey: AnyKey("imageBase64"))
        if !verticalLines.isEmpty { try c.encode(verticalLines, forKey: AnyKey("verticalLines")) }
        if !horizontalLines.isEmpty { try c.encode(horizontalLines, forKey: AnyKey("horizontalLines")) }
        try c.encode(subjectBox, forKey: AnyKey("subjectBox"))
    }
}

// MARK: - ずれの表示と補正の計算

/// 対象枠と基準（被写体枠）のずれ・補正の純粋計算（UI にも Undo にも依存しない）。
public enum MatchGuideMath {
    /// ずれの表示値（仕様 A-02）。
    public struct Offset: Equatable, Sendable {
        /// 中心のずれ x（画面幅に対する %。対象 − 基準）。
        public var dxPercent: Double
        /// 中心のずれ y（画面高さに対する %。対象 − 基準）。
        public var dyPercent: Double
        /// 大きさの比率（対象 ÷ 基準、幅基準）。
        public var sizeRatio: Double
    }

    /// 対象枠が被写体枠からどれだけずれているか。
    public static func offset(target: MatchGuideBox, guide: MatchGuideBox) -> Offset {
        let t = target.normalized, g = guide.normalized
        return Offset(dxPercent: (t.cx - g.cx) * 100, dyPercent: (t.cy - g.cy) * 100,
                      sizeRatio: g.w > 0 ? t.w / g.w : 1)
    }

    /// 補正後のクリップ中心・拡大率。
    public struct Correction: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var scale: Double
    }

    /// 対象枠が被写体枠に一致するようにする補正値。クリップの変形は「中心 + 拡大率 × 素材内の位置」で
    /// 決まるため、素材内のある点（対象枠の中心）は中心と拡大率に対して一次に動く。その関係から
    /// 新しい中心を逆算する。回転は素材内の位置の写し方に含まれるだけで、補正では触らない（A-04）。
    /// 対象枠の幅が 0 以下・値が有限でないときは nil（補正できない）。
    public static func correction(clipX: Double, clipY: Double, clipScale: Double,
                                  target: MatchGuideBox, guide: MatchGuideBox) -> Correction? {
        // 幅 0 の対象枠では被写体の大きさを測れないので、整える前の値で弾く
        guard target.w.isFinite, target.w > 0 else { return nil }
        let t = target.normalized, g = guide.normalized
        guard [clipX, clipY, clipScale].allSatisfy(\.isFinite), clipScale > 0 else { return nil }
        let r = g.w / t.w   // 拡大率の倍率（対象の幅 → 基準の幅）
        guard r.isFinite, r > 0 else { return nil }
        return Correction(x: g.cx - r * (t.cx - clipX),
                          y: g.cy - r * (t.cy - clipY),
                          scale: clipScale * r)
    }
}

// MARK: - クリップへの適用

/// ガイドへの合わせ込みをクリップへ適用する編集計算。
public enum MatchGuideEditing {
    /// 対象枠が被写体枠に一致するよう、クリップの位置・拡大率をプロジェクト時刻 `t` で補正する（A-03）。
    /// キーフレームがある項目はその時刻のキーを対象にし（無ければその時刻にキーを足す）、
    /// キーが無い項目は静的な値を書き換える（A-05）。回転・傾き・歪みには触らない（A-04）。
    /// 時刻がクリップの範囲外・補正が計算できないときは false で、クリップは変えない。
    @discardableResult
    public static func align(_ clip: inout Clip, to guide: MatchGuide, targetBox: MatchGuideBox, atProjectTime t: Double) -> Bool {
        let local = t - clip.start
        guard local.isFinite, local >= -1e-9, local <= clip.duration + 1e-9 else { return false }
        let at = min(max(local, 0), clip.duration)
        let x0 = Animation.value(of: "x", in: clip, at: at)
        let y0 = Animation.value(of: "y", in: clip, at: at)
        let s0 = Animation.value(of: "scale", in: clip, at: at)
        guard let corr = MatchGuideMath.correction(clipX: x0, clipY: y0, clipScale: s0, target: targetBox, guide: guide.subjectBox) else { return false }
        setValue(&clip, key: "x", value: Animation.clamp("x", corr.x, in: clip), at: at)
        setValue(&clip, key: "y", value: Animation.clamp("y", corr.y, in: clip), at: at)
        setValue(&clip, key: "scale", value: Animation.clamp("scale", corr.scale, in: clip), at: at)
        return true
    }

    /// 項目の値を時刻 `at`（クリップの頭からの秒）へ書く。キーがあればキー列へ、無ければ静的な値へ。
    private static func setValue(_ clip: inout Clip, key: String, value: Double, at: Double) {
        if Animation.isAnimated(key, in: clip) {
            var list = clip.keyframes[key] ?? []
            if let i = list.firstIndex(where: { abs($0.t - at) < 1e-9 }) {
                list[i] = Keyframe(t: list[i].t, v: value, ease: list[i].ease)
            } else {
                list.append(Keyframe(t: at, v: value))
            }
            clip.keyframes[key] = Animation.normalized(list)
        } else {
            clip.setStaticValue(value, of: key)
        }
    }
}
