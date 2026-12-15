import Foundation

// 当てはめ(仕様12): 土台映像の中の「ここに映像を当てる」場所(当てはめ先)と、
// そこへ割り当てる素材(当てる素材)のデータモデルと、形の計算。
//
// 既存部品との関係(2026-12-11 実コード確認):
// - 平面トラッキング(`PlanarTrack` / `PlanarTracking`)とコーナーピン描画
//   (`FrameGeometry.cornerPin`)は既にある。ただし開始四角形は中央固定で、
//   自動検出・手動四隅調整・複数領域・素材割り当てが無かった。
// - ここでは当てはめ先を土台クリップ側(`Clip.screenFitRegions`)に複数持ち、
//   当てる素材は同一プロジェクト内のクリップ参照(`assignedClipId`)で指す。
//   描画は当てる素材クリップの描画位置で変形して描く(`Renderer` 参照)ので、
//   レイヤーの前後関係・不透明度・エフェクトは素材クリップのものがそのまま効く。
// - 座標は土台クリップ基準の正規化座標(0〜1・左上原点)。`PlanePoint` を共用する。
//   時刻は土台クリップの頭からの秒。
// - 保存形式は Windows と共通(キー名は台帳 PROGRESS.md に明記)。
//   知らないキーは `extra` に保持して書き戻す(既存の作法)。

/// 当てはめ先の形の種類。
public enum ScreenFitShapeKind: String, Codable, Sendable, CaseIterable {
    case quad      // 四角(四隅。左上・右上・右下・左下)
    case polygon   // 多角形(3点以上)
    case mesh      // メッシュ(格子。meshCols × meshRows 点、行優先)
    case ellipse   // 丸・楕円(2点: 中心と、中心+(横半径, 縦半径))
    case contour   // 任意の輪郭(3点以上の輪郭点列。辺・輪郭のあるものならどんな形でも)
}

/// 形のキーフレーム。`t` は土台クリップの頭からの秒。
public struct ScreenFitShapeKeyframe: Codable, Equatable, Sendable {
    public var t: Double
    public var points: [PlanePoint]
    public init(t: Double, points: [PlanePoint]) { self.t = t; self.points = points }
}

/// 当てはめ先1つ。調整値(仕様12 §10)はすべてここに持ち、保存・書き出しで再現する。
/// 既定値と同じものはファイルに書かない(触らなければキーが増えない)。
public struct ScreenFitRegion: Equatable, Sendable, Identifiable {
    public var id: String
    /// 名前(「テレビ」「スマホ1」など)。
    public var name: String
    public var shapeKind: ScreenFitShapeKind
    public var shapeKeyframes: [ScreenFitShapeKeyframe]
    /// メッシュの格子数(shapeKind == .mesh のとき)。
    public var meshCols: Int?
    public var meshRows: Int?
    /// 当てる素材(同一プロジェクト内のクリップ id)。未割り当ては nil。
    public var assignedClipId: String?
    /// 収め方: "fill"(画面いっぱい・切り抜き) / "fit"(全体を収める)。
    public var fitMode: String
    /// 四角の方式: "perspective"(奥行きに合わせる) / "flat"(見え方そのまま収める)。仕様12 §9。
    public var quadMode: String
    /// 丸・曲面の方式: "clip"(形にくり抜く) / "wrap"(曲がりに合わせて巻く)。仕様12 §8。
    public var curveMode: String
    /// 巻きの強さ(0=平ら、1=強く巻く)。既定 0.5。
    public var curveStrength: Double?
    /// 余白の見せ方: "transparent"(透明) / "color"(背景色) / "blur"(ぼかし)。
    public var marginMode: String
    /// 余白の背景色("#rrggbb")。既定は黒。
    public var marginColor: String?
    /// 余白の幅(領域に対する割合 0〜0.4)。既定 0。
    public var margin: Double?
    /// くり抜き・輪郭の縁のぼかし(領域に対する割合 0〜0.2)。既定 0。
    public var feather: Double?
    /// 不透明度(0〜1)。既定 1。素材クリップ側の不透明度に掛ける。
    public var opacity: Double?
    /// 明るさ(-1〜1)。既定 0。
    public var brightness: Double?
    /// 色味を土台映像に寄せる強さ(0〜1)。既定 0。
    public var tintStrength: Double?
    /// 反射・映り込みの強さ(0〜1)。既定 0。
    public var reflection: Double?
    /// 位置の微調整(領域に対する割合)。既定 0。
    public var adjustX: Double?
    public var adjustY: Double?
    /// 拡大の微調整。既定 1。
    public var adjustScale: Double?
    /// 回転の微調整(度)。既定 0。
    public var adjustRotation: Double?
    /// 追従の滑らかさ(0=そのまま、1=強く滑らかに)。既定 0.3。
    public var trackingSmoothness: Double?
    /// 当てる素材の開始位置のずらし(秒)。既定 0。
    public var sourceOffset: Double?
    /// 当てる素材の再生速度の倍率。既定 1。
    public var sourceSpeed: Double?
    /// 追従 ON/OFF。既定 true。OFF のときは最初のキーフレームの形で固定する。
    public var trackingEnabled: Bool
    /// 表示/非表示。既定 true。非表示の領域は描かず、素材も浮かせない。
    public var visible: Bool
    /// 追従で見失った時刻(土台クリップの頭からの秒)。見失い以降は最後の形で止める。
    public var lostAt: Double?
    /// 輪郭の間引き(0〜1)。既定 0.3。大きいほど点が減って大まかな形になる。
    /// 検出時の点列に効き、保存される点列そのものは間引き後のもの。
    public var contourSimplify: Double?
    /// 輪郭の滑らかさ(0〜1)。既定 0。描画と輪郭表示で点列を均す強さ。
    public var contourSmooth: Double?
    /// 当てはめ先の種類: "shape"(形・輪郭) / "face"(顔)。既定 "shape"。
    /// 顔のとき shapeKind は quad で、点列は顔の回転矩形の4点(傾き込み)。
    public var anchorKind: String = "shape"
    /// 顔の範囲: "full"(顔全体) / "eyes"(目元) / "mouth"(口元) /
    /// "upper"(上半分) / "lower"(下半分)。既定 "full"。anchorKind == "face" のときだけ効く。
    public var faceRange: String = "full"
    /// 顔への当て方: "material"(素材を当てる) / "mosaic"(モザイク) / "blur"(ぼかし)。
    /// 既定 "material"。モザイク・ぼかしは当てる素材なしで土台のその範囲に掛ける。
    public var faceEffect: String = "material"
    /// 検出元: "native"(OS機能) / "manual"(手動) / 外部AIの名前。仕様12 §11。
    /// 検出元によらず同じデータとして編集・保存できる。
    public var detectionSource: String?
    /// 知らないキー(保持して書き戻す)。
    public var extra: [String: JSONValue] = [:]

    public init(id: String, name: String, shapeKind: ScreenFitShapeKind,
                shapeKeyframes: [ScreenFitShapeKeyframe], meshCols: Int? = nil, meshRows: Int? = nil,
                assignedClipId: String? = nil, fitMode: String = "fill",
                quadMode: String = "perspective", curveMode: String = "clip",
                marginMode: String = "transparent", trackingEnabled: Bool = true,
                visible: Bool = true, detectionSource: String? = nil) {
        self.id = id; self.name = name; self.shapeKind = shapeKind
        self.shapeKeyframes = shapeKeyframes; self.meshCols = meshCols; self.meshRows = meshRows
        self.assignedClipId = assignedClipId; self.fitMode = fitMode
        self.quadMode = quadMode; self.curveMode = curveMode; self.marginMode = marginMode
        self.trackingEnabled = trackingEnabled; self.visible = visible
        self.detectionSource = detectionSource
    }

    // 既定値つきの読み出し
    public var curveStrengthOrDefault: Double { curveStrength ?? 0.5 }
    public var marginColorOrDefault: String { marginColor ?? "#000000" }
    public var marginOrDefault: Double { margin ?? 0 }
    public var featherOrDefault: Double { feather ?? 0 }
    public var opacityOrDefault: Double { opacity ?? 1 }
    public var brightnessOrDefault: Double { brightness ?? 0 }
    public var tintStrengthOrDefault: Double { tintStrength ?? 0 }
    public var reflectionOrDefault: Double { reflection ?? 0 }
    public var adjustXOrDefault: Double { adjustX ?? 0 }
    public var adjustYOrDefault: Double { adjustY ?? 0 }
    public var adjustScaleOrDefault: Double { adjustScale ?? 1 }
    public var adjustRotationOrDefault: Double { adjustRotation ?? 0 }
    public var trackingSmoothnessOrDefault: Double { trackingSmoothness ?? 0.3 }
    public var sourceOffsetOrDefault: Double { sourceOffset ?? 0 }
    public var sourceSpeedOrDefault: Double { sourceSpeed ?? 1 }
    public var contourSimplifyOrDefault: Double { contourSimplify ?? 0.3 }
    public var contourSmoothOrDefault: Double { contourSmooth ?? 0 }
    public var isFace: Bool { anchorKind == "face" }
    /// 素材なしで土台へ掛ける顔の効果(モザイク/ぼかし)か。
    public var isFaceEffectOnly: Bool { isFace && (faceEffect == "mosaic" || faceEffect == "blur") }
    public var meshColsOrDefault: Int { meshCols ?? 4 }
    public var meshRowsOrDefault: Int { meshRows ?? 4 }

    /// 形として使える点の数か。
    public func pointsAreValid(_ points: [PlanePoint]) -> Bool {
        guard points.allSatisfy({ $0.isFinite }) else { return false }
        switch shapeKind {
        case .quad:
            return PlanarQuad(corners: points).isValid
        case .polygon, .contour:
            return points.count >= 3 && abs(ScreenFitMath.polygonArea(points)) > 1e-9
        case .mesh:
            return points.count == meshColsOrDefault * meshRowsOrDefault && points.count >= 4
        case .ellipse:
            guard points.count == 2 else { return false }
            // 半径の符号は問わない(中心の左上へドラッグした丸も同じ楕円)。
            // Windows 版 pointsAreValid の fabs 判定とそろえる。
            let rx = points[1].x - points[0].x, ry = points[1].y - points[0].y
            return abs(rx) > 1e-6 && abs(ry) > 1e-6
        }
    }

    public var hasValidShape: Bool { shapeKeyframes.contains { pointsAreValid($0.points) } }

    /// 値の整え(読み込み・保存の前)。範囲外は抑える。幾何学的に無効な
    /// キーフレーム(角を対辺の向こうへドラッグした四角など)は落とさず保持し、
    /// 描画側のガード(`pointsAreValid`)で描かない。落とすと、Windows で保持した
    /// 形が Mac で開いて保存しただけで消える(両 OS で「保持する」にそろえた)。
    /// 非有限の時刻・点だけは保存できないので落とす。
    public var normalized: ScreenFitRegion {
        var r = self
        func clamp(_ v: Double?, _ range: ClosedRange<Double>) -> Double? {
            guard let v, v.isFinite else { return nil }
            return min(max(v, range.lowerBound), range.upperBound)
        }
        r.curveStrength = clamp(r.curveStrength, 0...1)
        r.margin = clamp(r.margin, 0...0.4)
        r.feather = clamp(r.feather, 0...0.2)
        r.opacity = clamp(r.opacity, 0...1)
        r.brightness = clamp(r.brightness, -1...1)
        r.tintStrength = clamp(r.tintStrength, 0...1)
        r.reflection = clamp(r.reflection, 0...1)
        r.adjustX = clamp(r.adjustX, -1...1)
        r.adjustY = clamp(r.adjustY, -1...1)
        r.adjustScale = clamp(r.adjustScale, 0.1...10)
        r.adjustRotation = clamp(r.adjustRotation, -180...180)
        r.trackingSmoothness = clamp(r.trackingSmoothness, 0...1)
        r.contourSimplify = clamp(r.contourSimplify, 0...1)
        r.contourSmooth = clamp(r.contourSmooth, 0...1)
        if !["shape", "face"].contains(r.anchorKind) { r.anchorKind = "shape" }
        if !["full", "eyes", "mouth", "upper", "lower"].contains(r.faceRange) { r.faceRange = "full" }
        if !["material", "mosaic", "blur"].contains(r.faceEffect) { r.faceEffect = "material" }
        r.sourceOffset = clamp(r.sourceOffset, -3600...3600)
        r.sourceSpeed = clamp(r.sourceSpeed, 0.05...20)
        if r.shapeKind == .mesh {
            r.meshCols = min(max(r.meshColsOrDefault, 2), 12)
            r.meshRows = min(max(r.meshRowsOrDefault, 2), 12)
        }
        if !["fill", "fit"].contains(r.fitMode) { r.fitMode = "fill" }
        if !["perspective", "flat"].contains(r.quadMode) { r.quadMode = "perspective" }
        if !["clip", "wrap"].contains(r.curveMode) { r.curveMode = "clip" }
        if !["transparent", "color", "blur"].contains(r.marginMode) { r.marginMode = "transparent" }
        if let l = r.lostAt, !(l.isFinite && l >= 0) { r.lostAt = nil }
        r.shapeKeyframes = r.shapeKeyframes
            .filter { $0.t.isFinite && $0.t >= 0 && $0.points.allSatisfy(\.isFinite) }
            .map { kf in
                ScreenFitShapeKeyframe(t: kf.t, points: kf.points.map {
                    PlanePoint(x: min(max($0.x, -1), 2), y: min(max($0.y, -1), 2))
                })
            }
            .sorted { $0.t < $1.t }
        return r
    }

    /// 時刻 t(土台クリップの頭からの秒)での形の点列。
    /// キーフレーム間は線形補間。範囲の外・見失い以降は端の形で止める(浮かせない)。
    /// 追従 OFF のときは最初のキーフレームの形。使える形が無ければ nil。
    public func shapePoints(at t: Double) -> [PlanePoint]? {
        let keys = normalized.shapeKeyframes
        guard let first = keys.first else { return nil }
        if !trackingEnabled { return first.points }
        guard t.isFinite else { return first.points }
        let tt = lostAt.map { min(t, $0) } ?? t
        if tt <= first.t { return first.points }
        guard let last = keys.last else { return first.points }
        if tt >= last.t { return last.points }
        for i in 1..<keys.count where keys[i].t >= tt {
            let a = keys[i - 1], b = keys[i]
            guard a.points.count == b.points.count, b.t > a.t else { return b.points }
            let k = (tt - a.t) / (b.t - a.t)
            return zip(a.points, b.points).map {
                PlanePoint(x: $0.x + ($1.x - $0.x) * k, y: $0.y + ($1.y - $0.y) * k)
            }
        }
        return last.points
    }

    /// 見失い状態か(時刻 t が見失い以降)。
    public func isLost(at t: Double) -> Bool {
        guard let lostAt else { return false }
        return t >= lostAt
    }

    /// 頭トリム(頭が d 進む): キーフレームを -d する。新しい頭より前になるキーフレームは落とす
    /// (`ObjectMask.shiftedByHead` と同じ約束)。見失い時刻も同じくずらし、頭より前なら 0 にする
    /// (その場合は新しい頭ですでに見失っている)。
    public func shiftedByHead(_ d: Double) -> ScreenFitRegion {
        var r = self
        r.shapeKeyframes = shapeKeyframes
            .map { ScreenFitShapeKeyframe(t: $0.t - d, points: $0.points) }
            .filter { $0.t >= 0 }
        if let l = lostAt { r.lostAt = max(0, l - d) }
        return r
    }

    /// 分割(切れ目 cut): 左は cut 以下のキーフレーム、右は cut 以上を -cut して持つ
    /// (`ObjectMask.split` と同じ振り分け)。見失い時刻も振り分ける
    /// (右側は、切れ目ですでに見失っていたら 0 = 頭から見失い)。
    public func split(at cut: Double) -> (left: ScreenFitRegion, right: ScreenFitRegion) {
        var l = self, r = self
        l.shapeKeyframes = shapeKeyframes.filter { $0.t <= cut }
        r.shapeKeyframes = shapeKeyframes.filter { $0.t >= cut }
            .map { ScreenFitShapeKeyframe(t: $0.t - cut, points: $0.points) }
        l.lostAt = lostAt.flatMap { $0 <= cut ? $0 : nil }
        r.lostAt = lostAt.map { max(0, $0 - cut) }
        return (l, r)
    }

    static let knownKeys: Set<String> = [
        "id", "name", "shapeKind", "shapeKeyframes", "meshCols", "meshRows",
        "assignedClipId", "fitMode", "quadMode", "curveMode", "curveStrength",
        "marginMode", "marginColor", "margin", "feather", "opacity", "brightness",
        "tintStrength", "reflection", "adjustX", "adjustY", "adjustScale",
        "adjustRotation", "trackingSmoothness", "sourceOffset", "sourceSpeed",
        "trackingEnabled", "visible", "lostAt", "detectionSource",
        "contourSimplify", "contourSmooth", "anchorKind", "faceRange", "faceEffect",
    ]
}

extension ScreenFitRegion: Codable {
    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        let kind = ScreenFitShapeKind(rawValue: l.string("shapeKind") ?? "quad") ?? .quad
        self.init(
            id: l.string("id") ?? newId(),
            name: l.string("name") ?? "当てはめ先",
            shapeKind: kind,
            shapeKeyframes: l.value("shapeKeyframes") ?? [],
            meshCols: l.int("meshCols"), meshRows: l.int("meshRows"),
            assignedClipId: l.string("assignedClipId"),
            fitMode: l.string("fitMode") ?? "fill",
            quadMode: l.string("quadMode") ?? "perspective",
            curveMode: l.string("curveMode") ?? "clip",
            marginMode: l.string("marginMode") ?? "transparent",
            trackingEnabled: l.bool("trackingEnabled") ?? true,
            visible: l.bool("visible") ?? true,
            detectionSource: l.string("detectionSource"))
        curveStrength = l.double("curveStrength")
        marginColor = l.string("marginColor")
        margin = l.double("margin")
        feather = l.double("feather")
        opacity = l.double("opacity")
        brightness = l.double("brightness")
        tintStrength = l.double("tintStrength")
        reflection = l.double("reflection")
        adjustX = l.double("adjustX")
        adjustY = l.double("adjustY")
        adjustScale = l.double("adjustScale")
        adjustRotation = l.double("adjustRotation")
        trackingSmoothness = l.double("trackingSmoothness")
        sourceOffset = l.double("sourceOffset")
        sourceSpeed = l.double("sourceSpeed")
        lostAt = l.double("lostAt")
        contourSimplify = l.double("contourSimplify")
        contourSmooth = l.double("contourSmooth")
        anchorKind = l.string("anchorKind") ?? "shape"
        faceRange = l.string("faceRange") ?? "full"
        faceEffect = l.string("faceEffect") ?? "material"
        extra = l.extra()
        self = normalized
    }

    public func encode(to encoder: Encoder) throws {
        let r = normalized
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in r.extra { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(r.id, forKey: AnyKey("id"))
        try c.encode(r.name, forKey: AnyKey("name"))
        try c.encode(r.shapeKind.rawValue, forKey: AnyKey("shapeKind"))
        try c.encode(r.shapeKeyframes, forKey: AnyKey("shapeKeyframes"))
        try c.encodeIfPresent(r.meshCols, forKey: AnyKey("meshCols"))
        try c.encodeIfPresent(r.meshRows, forKey: AnyKey("meshRows"))
        try c.encodeIfPresent(r.assignedClipId, forKey: AnyKey("assignedClipId"))
        try c.encode(r.fitMode, forKey: AnyKey("fitMode"))
        // 既定と同じ調整値は書かない(触らなければキーが増えない)
        if r.quadMode != "perspective" { try c.encode(r.quadMode, forKey: AnyKey("quadMode")) }
        if r.curveMode != "clip" { try c.encode(r.curveMode, forKey: AnyKey("curveMode")) }
        if let v = r.curveStrength, v != 0.5 { try c.encode(v, forKey: AnyKey("curveStrength")) }
        if r.marginMode != "transparent" { try c.encode(r.marginMode, forKey: AnyKey("marginMode")) }
        try c.encodeIfPresent(r.marginColor, forKey: AnyKey("marginColor"))
        if let v = r.margin, v != 0 { try c.encode(v, forKey: AnyKey("margin")) }
        if let v = r.feather, v != 0 { try c.encode(v, forKey: AnyKey("feather")) }
        if let v = r.opacity, v != 1 { try c.encode(v, forKey: AnyKey("opacity")) }
        if let v = r.brightness, v != 0 { try c.encode(v, forKey: AnyKey("brightness")) }
        if let v = r.tintStrength, v != 0 { try c.encode(v, forKey: AnyKey("tintStrength")) }
        if let v = r.reflection, v != 0 { try c.encode(v, forKey: AnyKey("reflection")) }
        if let v = r.adjustX, v != 0 { try c.encode(v, forKey: AnyKey("adjustX")) }
        if let v = r.adjustY, v != 0 { try c.encode(v, forKey: AnyKey("adjustY")) }
        if let v = r.adjustScale, v != 1 { try c.encode(v, forKey: AnyKey("adjustScale")) }
        if let v = r.adjustRotation, v != 0 { try c.encode(v, forKey: AnyKey("adjustRotation")) }
        if let v = r.trackingSmoothness, v != 0.3 { try c.encode(v, forKey: AnyKey("trackingSmoothness")) }
        if let v = r.sourceOffset, v != 0 { try c.encode(v, forKey: AnyKey("sourceOffset")) }
        if let v = r.sourceSpeed, v != 1 { try c.encode(v, forKey: AnyKey("sourceSpeed")) }
        if !r.trackingEnabled { try c.encode(false, forKey: AnyKey("trackingEnabled")) }
        if !r.visible { try c.encode(false, forKey: AnyKey("visible")) }
        try c.encodeIfPresent(r.lostAt, forKey: AnyKey("lostAt"))
        try c.encodeIfPresent(r.detectionSource, forKey: AnyKey("detectionSource"))
        if let v = r.contourSimplify, v != 0.3 { try c.encode(v, forKey: AnyKey("contourSimplify")) }
        if let v = r.contourSmooth, v != 0 { try c.encode(v, forKey: AnyKey("contourSmooth")) }
        if r.anchorKind != "shape" { try c.encode(r.anchorKind, forKey: AnyKey("anchorKind")) }
        if r.faceRange != "full" { try c.encode(r.faceRange, forKey: AnyKey("faceRange")) }
        if r.faceEffect != "material" { try c.encode(r.faceEffect, forKey: AnyKey("faceEffect")) }
    }
}

/// 自動検出の候補(画面らしい四角形)。検出元によらず同じ形で扱う(仕様12 §11)。
public struct ScreenFitCandidate: Equatable, Sendable, Identifiable {
    public var id: String
    /// 四隅(左上・右上・右下・左下、正規化・左上原点)。
    public var quad: PlanarQuad
    /// 信頼度(0〜1)。分からない検出元は 0.5。
    public var confidence: Double
    /// 検出元("native" / 外部AIの名前)。
    public var source: String
    public init(id: String, quad: PlanarQuad, confidence: Double, source: String) {
        self.id = id; self.quad = quad; self.confidence = confidence; self.source = source
    }
}

/// 任意輪郭の自動認識の候補。points は輪郭点列(正規化・左上原点、間引き済み)。
public struct ScreenFitContourCandidate: Equatable, Sendable, Identifiable {
    public var id: String
    public var points: [PlanePoint]
    /// 信頼度(0〜1)。Vision の輪郭検出は信頼度を返さないので、面積と閉じ具合から付けた目安。
    public var confidence: Double
    public var source: String
    public init(id: String, points: [PlanePoint], confidence: Double, source: String) {
        self.id = id; self.points = points; self.confidence = confidence; self.source = source
    }
}

/// 顔の自動認識の候補。points は顔の回転矩形の4点(左上・右上・右下・左下、傾き込み)。
public struct ScreenFitFaceCandidate: Equatable, Sendable, Identifiable {
    public var id: String
    public var points: [PlanePoint]
    public var confidence: Double
    public var source: String
    /// 顔の傾き(ラジアン)。取れなければ nil。
    public var roll: Double?
    public init(id: String, points: [PlanePoint], confidence: Double, source: String, roll: Double? = nil) {
        self.id = id; self.points = points; self.confidence = confidence
        self.source = source; self.roll = roll
    }
}

/// 形の計算(純粋関数)。描画・検出・テストで共用する。
public enum ScreenFitMath {
    /// 多角形の符号付き面積。
    public static func polygonArea(_ points: [PlanePoint]) -> Double {
        guard points.count >= 3 else { return 0 }
        var s = 0.0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            s += a.x * b.y - b.x * a.y
        }
        return s / 2
    }

    /// 点列の外接矩形(正規化座標)。
    public static func bounds(of points: [PlanePoint]) -> (minX: Double, minY: Double, maxX: Double, maxY: Double)? {
        guard let first = points.first else { return nil }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        return (minX, minY, maxX, maxY)
    }

    /// 点が多角形の中にあるか(境界上は中とみなす)。
    public static func pointInPolygon(_ p: PlanePoint, _ polygon: [PlanePoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x = a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)
                if p.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// 候補の並び替えと重複除去。画面らしいもの(信頼度・大きさ・16:9や4:3に近い縦横比)を前に。
    public static func rankCandidates(_ candidates: [ScreenFitCandidate]) -> [ScreenFitCandidate] {
        func score(_ c: ScreenFitCandidate) -> Double {
            guard c.quad.isValid, let b = bounds(of: c.quad.corners) else { return -1 }
            let w = b.maxX - b.minX, h = b.maxY - b.minY
            guard w > 0.03, h > 0.03 else { return -1 }
            let area = PlanarMath.area(of: c.quad)
            let aspect = w / h
            let aspectScore = max(0, 1 - min(abs(log(aspect / (16.0 / 9.0))), abs(log(aspect / (4.0 / 3.0))))) 
            return c.confidence * 2 + min(area, 0.8) + aspectScore * 0.5
        }
        let sorted = candidates.filter { score($0) >= 0 }.sorted { score($0) > score($1) }
        var kept: [ScreenFitCandidate] = []
        for c in sorted {
            let duplicate = kept.contains { k in
                zip(k.quad.corners, c.quad.corners).allSatisfy {
                    abs($0.x - $1.x) < 0.03 && abs($0.y - $1.y) < 0.03
                }
            }
            if !duplicate { kept.append(c) }
        }
        // ベゼル外形のように他の候補をすっぽり含む候補は、含まれる側(画面面)より後ろへ回す。
        // 面積比が小さい小窓などは対象にしない(ベゼルの縁は薄く、画面面は外形の半分以上ある)。
        var passes = 0
        var moved = true
        while moved && passes <= kept.count * kept.count {
            moved = false
            passes += 1
            for i in kept.indices {
                let outer = kept[i].quad
                let outerArea = PlanarMath.area(of: outer)
                if let j = ((i + 1)..<kept.count).first(where: {
                    let inner = kept[$0].quad
                    let innerArea = PlanarMath.area(of: inner)
                    return innerArea >= outerArea * 0.5 && innerArea < outerArea
                        && inner.corners.allSatisfy { pointInPolygon($0, outer.corners) }
                }) {
                    // 外側を内側の直後へ下げて、間にある無関係な候補の順序は保つ
                    let outerCandidate = kept.remove(at: i)
                    kept.insert(outerCandidate, at: j)
                    moved = true
                    break
                }
            }
        }
        return Array(kept.prefix(8))
    }

    /// 領域の中の位置(0〜1)から、素材の読み位置(0〜1)を決める。
    /// 余白・収め方(fill/fit)・位置/拡大/回転の微調整を含む。
    /// 余白の中など素材が無い場所は nil(呼び出し側が余白の見せ方で埋める)。
    public static func sourceUV(regionU: Double, regionV: Double,
                                sourceAspect: Double, regionAspect: Double,
                                region: ScreenFitRegion) -> (u: Double, v: Double)? {
        guard sourceAspect > 0, regionAspect > 0, regionU.isFinite, regionV.isFinite else { return nil }
        // 微調整: 拡大・回転は中心まわり、位置はずらし。絵を右へ動かす = 読み位置を左へ。
        var u = regionU - region.adjustXOrDefault
        var v = regionV - region.adjustYOrDefault
        let scale = max(region.adjustScaleOrDefault, 0.01)
        u = 0.5 + (u - 0.5) / scale
        v = 0.5 + (v - 0.5) / scale
        let rot = region.adjustRotationOrDefault * Double.pi / 180
        if rot != 0 {
            let cosR = cos(-rot), sinR = sin(-rot)
            let du = u - 0.5, dv = v - 0.5
            u = 0.5 + du * cosR - dv * sinR
            v = 0.5 + du * sinR + dv * cosR
        }
        // 余白: 内側だけに素材を置く
        let m = min(region.marginOrDefault, 0.4)
        if m > 0 {
            u = (u - m) / (1 - 2 * m)
            v = (v - m) / (1 - 2 * m)
        }
        if region.fitMode == "fit" {
            // 全体を収める: 素材の縦横比を保ち、余った側は余白(nil)
            if sourceAspect > regionAspect {
                let occupy = regionAspect / sourceAspect   // 高さの占有率
                v = 0.5 + (v - 0.5) / occupy
            } else {
                let occupy = sourceAspect / regionAspect   // 幅の占有率
                u = 0.5 + (u - 0.5) / occupy
            }
            guard u >= 0, u <= 1, v >= 0, v <= 1 else { return nil }
            return (u, v)
        }
        // 画面いっぱい: 領域の縦横比に合わせて素材を切り抜く
        if sourceAspect > regionAspect {
            let width = regionAspect / sourceAspect
            u = 0.5 + (u - 0.5) * width
        } else {
            let height = sourceAspect / regionAspect
            v = 0.5 + (v - 0.5) * height
        }
        guard u >= -0.001, u <= 1.001, v >= -0.001, v <= 1.001 else { return nil }
        return (min(max(u, 0), 1), min(max(v, 0), 1))
    }

    /// 曲面に巻く読み位置。dx, dy は楕円の中心からのずれ(-1〜1)。
    /// 円柱/球面では端ほど素材が圧縮されて見えるので、読み位置は asin で進む。
    /// strength 0 で平ら(くり抜きと同じ)、1 で完全に巻く。
    public static func wrapUV(dx: Double, dy: Double, strength: Double) -> (u: Double, v: Double) {
        let k = min(max(strength, 0), 1)
        let cx = min(max(dx, -1), 1), cy = min(max(dy, -1), 1)
        let flatU = 0.5 + cx / 2, flatV = 0.5 + cy / 2
        let wrapU = 0.5 + asin(cx) / Double.pi
        let wrapV = 0.5 + asin(cy) / Double.pi
        return (flatU + (wrapU - flatU) * k, flatV + (wrapV - flatV) * k)
    }

    /// 多角形の三角形分割(耳切り)。頂点の添字の三つ組を返す。失敗したら扇形分割。
    public static func triangulate(_ points: [PlanePoint]) -> [(Int, Int, Int)] {
        let n = points.count
        guard n >= 3 else { return [] }
        if n == 3 { return [(0, 1, 2)] }
        // 向きをそろえる(面積が正 = 反時計回りとして扱う。画面座標では上下が逆でも一貫すればよい)
        var idx = Array(0..<n)
        if polygonArea(points) < 0 { idx.reverse() }
        func cross(_ a: PlanePoint, _ b: PlanePoint, _ c: PlanePoint) -> Double {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        func inTriangle(_ p: PlanePoint, _ a: PlanePoint, _ b: PlanePoint, _ c: PlanePoint) -> Bool {
            cross(a, b, p) >= -1e-12 && cross(b, c, p) >= -1e-12 && cross(c, a, p) >= -1e-12
        }
        var tris: [(Int, Int, Int)] = []
        var guardCount = 0
        while idx.count > 3, guardCount < n * n * 4 {
            guardCount += 1
            var clipped = false
            for i in idx.indices {
                let prev = idx[(i + idx.count - 1) % idx.count]
                let cur = idx[i]
                let next = idx[(i + 1) % idx.count]
                let a = points[prev], b = points[cur], c = points[next]
                guard cross(a, b, c) > 1e-12 else { continue }   // へこんだ角は耳でない
                let hasInside = idx.contains { j in
                    j != prev && j != cur && j != next && inTriangle(points[j], a, b, c)
                }
                if hasInside { continue }
                tris.append((prev, cur, next))
                idx.remove(at: i)
                clipped = true
                break
            }
            if !clipped { break }
        }
        if idx.count == 3 {
            tris.append((idx[0], idx[1], idx[2]))
            return tris
        }
        // 失敗時は扇形分割(凸なら正しい)
        return (1..<(n - 1)).map { (0, $0, $0 + 1) }
    }

    /// 三角形の中の点の重み(重心座標)。外なら nil。
    public static func barycentric(_ p: PlanePoint, _ a: PlanePoint, _ b: PlanePoint, _ c: PlanePoint)
        -> (wa: Double, wb: Double, wc: Double)? {
        let d = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
        guard abs(d) > 1e-12 else { return nil }
        let wa = ((b.y - c.y) * (p.x - c.x) + (c.x - b.x) * (p.y - c.y)) / d
        let wb = ((c.y - a.y) * (p.x - c.x) + (a.x - c.x) * (p.y - c.y)) / d
        let wc = 1 - wa - wb
        guard wa >= -1e-9, wb >= -1e-9, wc >= -1e-9 else { return nil }
        return (wa, wb, wc)
    }

    // MARK: 任意輪郭

    /// 輪郭点列の間引き(Douglas–Peucker、閉じた輪郭として扱う)。
    /// amount 0 でほぼそのまま(上限点数までの等間隔間引きだけ)、1 で大まかな形。
    /// 返る点数は 3〜maxPoints。検出の生点列(数百〜千点超)を保存・追従できる数にする。
    public static func simplifyContour(_ points: [PlanePoint], amount: Double,
                                       maxPoints: Int = 64) -> [PlanePoint] {
        // 連続する重複点を落とす
        var pts: [PlanePoint] = []
        for p in points where p.isFinite {
            if let last = pts.last, hypot(p.x - last.x, p.y - last.y) < 1e-6 { continue }
            pts.append(p)
        }
        if pts.count > 1, let f = pts.first, let l = pts.last,
           hypot(f.x - l.x, f.y - l.y) < 1e-6 { pts.removeLast() }
        guard pts.count >= 3 else { return pts }
        let k = min(max(amount, 0), 1)
        // 許容誤差: 0 で 0.0005、0.3(既定)で約 0.004、1 で 0.03(正規化座標)
        var epsilon = 0.0005 + pow(k, 1.6) * 0.03
        var result = douglasPeuckerClosed(pts, epsilon: epsilon)
        // 上限を超えたら許容誤差を上げてやり直す
        var tries = 0
        while result.count > maxPoints, tries < 12 {
            epsilon *= 1.6
            result = douglasPeuckerClosed(pts, epsilon: epsilon)
            tries += 1
        }
        if result.count > maxPoints {
            result = resampleContour(result, count: maxPoints)
        }
        return result.count >= 3 ? result : pts
    }

    /// 閉じた輪郭の Douglas–Peucker。直径に近い2点を起点に2本の鎖へ割って各々間引く。
    static func douglasPeuckerClosed(_ pts: [PlanePoint], epsilon: Double) -> [PlanePoint] {
        let n = pts.count
        guard n > 3 else { return pts }
        // 重心から最も遠い点と、そこから最も遠い点を割れ目にする
        let cx = pts.map(\.x).reduce(0, +) / Double(n)
        let cy = pts.map(\.y).reduce(0, +) / Double(n)
        var a = 0, best = -1.0
        for i in pts.indices {
            let d = hypot(pts[i].x - cx, pts[i].y - cy)
            if d > best { best = d; a = i }
        }
        var b = a; best = -1
        for i in pts.indices {
            let d = hypot(pts[i].x - pts[a].x, pts[i].y - pts[a].y)
            if d > best { best = d; b = i }
        }
        guard a != b else { return pts }
        func chain(_ from: Int, _ to: Int) -> [PlanePoint] {
            var out: [PlanePoint] = []
            var i = from
            while true {
                out.append(pts[i])
                if i == to { break }
                i = (i + 1) % n
            }
            return out
        }
        let first = douglasPeucker(chain(a, b), epsilon: epsilon)
        let second = douglasPeucker(chain(b, a), epsilon: epsilon)
        // 両端が重なるので、2本目の両端を落としてつなぐ
        return first + Array(second.dropFirst().dropLast())
    }

    static func douglasPeucker(_ pts: [PlanePoint], epsilon: Double) -> [PlanePoint] {
        guard pts.count > 2 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true; keep[pts.count - 1] = true
        var stack: [(Int, Int)] = [(0, pts.count - 1)]
        while let (lo, hi) = stack.popLast() {
            guard hi > lo + 1 else { continue }
            let a = pts[lo], b = pts[hi]
            let dx = b.x - a.x, dy = b.y - a.y
            let len = hypot(dx, dy)
            var far = -1, farDist = epsilon
            for i in (lo + 1)..<hi {
                let d = len < 1e-12
                    ? hypot(pts[i].x - a.x, pts[i].y - a.y)
                    : abs(dy * pts[i].x - dx * pts[i].y + b.x * a.y - b.y * a.x) / len
                if d > farDist { farDist = d; far = i }
            }
            if far >= 0 {
                keep[far] = true
                stack.append((lo, far)); stack.append((far, hi))
            }
        }
        return zip(pts, keep).filter { $0.1 }.map { $0.0 }
    }

    /// 輪郭を弧長で等間隔に取り直す(追従の代表点や点数上限に使う)。
    public static func resampleContour(_ points: [PlanePoint], count: Int) -> [PlanePoint] {
        guard points.count >= 3, count >= 3 else { return points }
        var lengths: [Double] = []
        var total = 0.0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            let d = hypot(b.x - a.x, b.y - a.y)
            lengths.append(d); total += d
        }
        guard total > 1e-12 else { return points }
        var out: [PlanePoint] = []
        var seg = 0, segStart = 0.0
        for k in 0..<count {
            let target = total * Double(k) / Double(count)
            while seg < points.count - 1, segStart + lengths[seg] < target {
                segStart += lengths[seg]; seg += 1
            }
            let a = points[seg], b = points[(seg + 1) % points.count]
            let f = lengths[seg] > 1e-12 ? min(max((target - segStart) / lengths[seg], 0), 1) : 0
            out.append(PlanePoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
        }
        return out
    }

    /// 輪郭の滑らかさ(Chaikin の角切り)。amount 0 でそのまま、1 で強く丸める。
    /// 点数は増やさない(保存点列と描画の対応を保つため、同じ点数を返す)。
    public static func smoothContour(_ points: [PlanePoint], amount: Double) -> [PlanePoint] {
        let k = min(max(amount, 0), 1)
        guard points.count >= 3, k > 0 else { return points }
        // 近傍平均との混ぜ。強さで繰り返し回数を変える
        var pts = points
        let rounds = k < 0.34 ? 1 : (k < 0.67 ? 2 : 3)
        let w = 0.06 + 0.16 * k   // 両隣への重み(強すぎると尖った形が潰れる)
        for _ in 0..<rounds {
            let n = pts.count
            pts = (0..<n).map { i in
                let prev = pts[(i + n - 1) % n], cur = pts[i], next = pts[(i + 1) % n]
                return PlanePoint(x: cur.x * (1 - 2 * w) + (prev.x + next.x) * w,
                                  y: cur.y * (1 - 2 * w) + (prev.y + next.y) * w)
            }
        }
        return pts
    }

    /// 輪郭から推定した四隅(最小面積の外接回転矩形。左上・右上・右下・左下)。
    /// 「奥行きに合わせる」を任意輪郭へ使うときの透視先。近似であることに注意。
    public static func estimatedQuad(of points: [PlanePoint]) -> [PlanePoint]? {
        let hull = convexHull(points)
        guard hull.count >= 3 else {
            guard let b = bounds(of: points) else { return nil }
            return [PlanePoint(x: b.minX, y: b.minY), PlanePoint(x: b.maxX, y: b.minY),
                    PlanePoint(x: b.maxX, y: b.maxY), PlanePoint(x: b.minX, y: b.maxY)]
        }
        var best: (area: Double, corners: [PlanePoint])?
        for i in hull.indices {
            let a = hull[i], b = hull[(i + 1) % hull.count]
            let angle = atan2(b.y - a.y, b.x - a.x)
            let cosA = cos(-angle), sinA = sin(-angle)
            var minX = Double.greatestFiniteMagnitude, minY = Double.greatestFiniteMagnitude
            var maxX = -Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
            for p in hull {
                let x = p.x * cosA - p.y * sinA, y = p.x * sinA + p.y * cosA
                minX = min(minX, x); minY = min(minY, y)
                maxX = max(maxX, x); maxY = max(maxY, y)
            }
            let area = (maxX - minX) * (maxY - minY)
            if best == nil || area < best!.area {
                let cosB = cos(angle), sinB = sin(angle)
                func back(_ x: Double, _ y: Double) -> PlanePoint {
                    PlanePoint(x: x * cosB - y * sinB, y: x * sinB + y * cosB)
                }
                best = (area, [back(minX, minY), back(maxX, minY), back(maxX, maxY), back(minX, maxY)])
            }
        }
        guard var corners = best?.corners else { return nil }
        // 左上から時計回りにそろえる(重心まわりの角度順にして、左上を先頭へ)
        let cx = corners.map(\.x).reduce(0, +) / 4, cy = corners.map(\.y).reduce(0, +) / 4
        corners.sort { atan2($0.y - cy, $0.x - cx) < atan2($1.y - cy, $1.x - cx) }
        // atan2 昇順は左上(-135°付近)から始まる並びになるよう回す
        if let start = corners.indices.min(by: { corners[$0].x + corners[$0].y < corners[$1].x + corners[$1].y }) {
            corners = Array(corners[start...] + corners[..<start])
        }
        // 画面座標(y下)では角度昇順が時計回り。左上→右上→右下→左下になっているか面積の符号で確かめる
        if polygonArea(corners) < 0 { corners = [corners[0], corners[3], corners[2], corners[1]] }
        return corners
    }

    /// 凸包(Andrew の単調鎖)。反時計回り・始点の重複なし。
    public static func convexHull(_ points: [PlanePoint]) -> [PlanePoint] {
        let pts = points.filter { $0.isFinite }.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard pts.count >= 3 else { return pts }
        func cross(_ o: PlanePoint, _ a: PlanePoint, _ b: PlanePoint) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [PlanePoint] = [], upper: [PlanePoint] = []
        for p in pts {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 {
                lower.removeLast()
            }
            lower.append(p)
        }
        for p in pts.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 {
                upper.removeLast()
            }
            upper.append(p)
        }
        lower.removeLast(); upper.removeLast()
        return lower + upper
    }

    /// 輪郭候補の並び替えと重複除去。面積が小さすぎる・画面ほぼ全体のものは落とし、
    /// 信頼度と面積で並べる。
    public static func rankContourCandidates(_ candidates: [ScreenFitContourCandidate])
        -> [ScreenFitContourCandidate] {
        func score(_ c: ScreenFitContourCandidate) -> Double {
            guard c.points.count >= 3 else { return -1 }
            let area = abs(polygonArea(c.points))
            guard area > 0.002, area < 0.92 else { return -1 }
            return c.confidence * 2 + min(area, 0.6)
        }
        let sorted = candidates.filter { score($0) >= 0 }.sorted { score($0) > score($1) }
        var kept: [ScreenFitContourCandidate] = []
        for c in sorted {
            guard let cb = bounds(of: c.points) else { continue }
            let duplicate = kept.contains { k in
                guard let kb = bounds(of: k.points) else { return false }
                return abs(kb.minX - cb.minX) < 0.02 && abs(kb.minY - cb.minY) < 0.02
                    && abs(kb.maxX - cb.maxX) < 0.02 && abs(kb.maxY - cb.maxY) < 0.02
            }
            if !duplicate { kept.append(c) }
        }
        return Array(kept.prefix(8))
    }

    // MARK: 顔

    /// 顔の回転矩形4点から、顔の範囲(faceRange)の四角形を取り出す。
    /// 顔矩形の中の位置(横 u・縦 v、どちらも 0〜1)を双線形で写すので傾きに沿う。
    /// 範囲の目安: 目元は縦 0.28〜0.52、口元は 0.62〜0.90(顔検出枠の一般的な位置)。
    public static func faceRangeQuad(points: [PlanePoint], range: String) -> [PlanePoint]? {
        guard points.count == 4 else { return nil }
        let (u0, v0, u1, v1): (Double, Double, Double, Double)
        switch range {
        case "eyes": (u0, v0, u1, v1) = (0.04, 0.28, 0.96, 0.52)
        case "mouth": (u0, v0, u1, v1) = (0.10, 0.62, 0.90, 0.90)
        case "upper": (u0, v0, u1, v1) = (0, 0, 1, 0.5)
        case "lower": (u0, v0, u1, v1) = (0, 0.5, 1, 1)
        default: return points   // full
        }
        func at(_ u: Double, _ v: Double) -> PlanePoint {
            let top = PlanePoint(x: points[0].x + (points[1].x - points[0].x) * u,
                                 y: points[0].y + (points[1].y - points[0].y) * u)
            let bottom = PlanePoint(x: points[3].x + (points[2].x - points[3].x) * u,
                                    y: points[3].y + (points[2].y - points[3].y) * u)
            return PlanePoint(x: top.x + (bottom.x - top.x) * v,
                              y: top.y + (bottom.y - top.y) * v)
        }
        return [at(u0, v0), at(u1, v0), at(u1, v1), at(u0, v1)]
    }

    /// 顔の枠(正規化・左上原点)と傾きから回転矩形の4点を作る。
    /// roll はラジアン(正で顔が時計回りに傾く想定。Vision の roll は左下原点基準なので
    /// 呼び出し側で符号を合わせて渡す)。
    public static func faceQuad(rect: CGRect, roll: Double) -> [PlanePoint] {
        let cx = Double(rect.midX), cy = Double(rect.midY)
        let hw = Double(rect.width) / 2, hh = Double(rect.height) / 2
        let cosR = cos(roll), sinR = sin(roll)
        return [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)].map { (dx, dy) in
            PlanePoint(x: cx + dx * cosR - dy * sinR, y: cy + dx * sinR + dy * cosR)
        }
    }
}

/// 当てはめ先の編集(純粋関数)。UI・プレビュードラッグ・追従の焼き込みで共用する。
public enum ScreenFitEditing {
    /// 手動追加の既定の形(画面中央)。
    public static func defaultPoints(kind: ScreenFitShapeKind, meshCols: Int = 4, meshRows: Int = 4) -> [PlanePoint] {
        switch kind {
        case .quad:
            return [PlanePoint(x: 0.3, y: 0.3), PlanePoint(x: 0.7, y: 0.3),
                    PlanePoint(x: 0.7, y: 0.7), PlanePoint(x: 0.3, y: 0.7)]
        case .polygon:
            return (0..<6).map { i in
                let a = Double(i) / 6 * 2 * Double.pi - Double.pi / 2
                return PlanePoint(x: 0.5 + 0.22 * cos(a), y: 0.5 + 0.22 * sin(a))
            }
        case .mesh:
            let cols = min(max(meshCols, 2), 12), rows = min(max(meshRows, 2), 12)
            return (0..<(cols * rows)).map { i in
                PlanePoint(x: 0.3 + 0.4 * Double(i % cols) / Double(cols - 1),
                           y: 0.3 + 0.4 * Double(i / cols) / Double(rows - 1))
            }
        case .ellipse:
            return [PlanePoint(x: 0.5, y: 0.5), PlanePoint(x: 0.72, y: 0.72)]
        case .contour:
            // 不規則な丸みのある形(輪郭点の手動調整の出発点)
            return (0..<10).map { i in
                let a = Double(i) / 10 * 2 * Double.pi - Double.pi / 2
                let r = 0.22 + 0.04 * sin(Double(i) * 2.3)
                return PlanePoint(x: 0.5 + r * cos(a), y: 0.5 + r * sin(a))
            }
        }
    }

    public static func newRegion(kind: ScreenFitShapeKind, name: String, at t: Double,
                                 points: [PlanePoint]? = nil, detectionSource: String? = nil) -> ScreenFitRegion {
        ScreenFitRegion(id: newId(), name: name, shapeKind: kind,
                        shapeKeyframes: [ScreenFitShapeKeyframe(t: max(t, 0), points: points ?? defaultPoints(kind: kind))],
                        meshCols: kind == .mesh ? 4 : nil, meshRows: kind == .mesh ? 4 : nil,
                        detectionSource: detectionSource).normalized
    }

    /// 時刻 t の形の1点を動かす。追従中はその時刻にキーフレームを打って直し、
    /// 追従 OFF のときは固定の形(最初のキーフレーム)を直す。
    public static func settingPoint(_ region: ScreenFitRegion, index: Int, to point: PlanePoint,
                                    at t: Double, tolerance: Double) -> ScreenFitRegion {
        var r = region
        guard var points = r.shapePoints(at: t), points.indices.contains(index) else { return region }
        points[index] = PlanePoint(x: min(max(point.x, -1), 2), y: min(max(point.y, -1), 2))
        if !r.trackingEnabled {
            if r.shapeKeyframes.isEmpty {
                r.shapeKeyframes = [ScreenFitShapeKeyframe(t: 0, points: points)]
            } else {
                r.shapeKeyframes[0].points = points
            }
            return r.normalized
        }
        if let i = r.shapeKeyframes.firstIndex(where: { abs($0.t - t) <= tolerance }) {
            r.shapeKeyframes[i].points = points
        } else {
            r.shapeKeyframes.append(ScreenFitShapeKeyframe(t: max(t, 0), points: points))
        }
        // 手で直した時刻より先の見失いは、その時刻から追い直すまで解けないので残す
        return r.normalized
    }

    /// 輪郭点を1つ足す(index の点と次の点の間)。全キーフレームへ同じ位置に足して
    /// 点数をそろえる(補間が壊れないように)。輪郭・多角形用。
    public static func insertingPoint(_ region: ScreenFitRegion, after index: Int) -> ScreenFitRegion {
        var r = region
        guard r.shapeKind == .contour || r.shapeKind == .polygon else { return region }
        r.shapeKeyframes = r.shapeKeyframes.map { kf in
            guard kf.points.indices.contains(index), kf.points.count < 128 else { return kf }
            let a = kf.points[index], b = kf.points[(index + 1) % kf.points.count]
            var pts = kf.points
            pts.insert(PlanePoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), at: index + 1)
            return ScreenFitShapeKeyframe(t: kf.t, points: pts)
        }
        return r.normalized
    }

    /// 輪郭点を1つ消す。全キーフレームから同じ番号を消して点数をそろえる。3点未満にはしない。
    public static func removingPoint(_ region: ScreenFitRegion, index: Int) -> ScreenFitRegion {
        var r = region
        guard r.shapeKind == .contour || r.shapeKind == .polygon else { return region }
        r.shapeKeyframes = r.shapeKeyframes.map { kf in
            guard kf.points.count > 3, kf.points.indices.contains(index) else { return kf }
            var pts = kf.points
            pts.remove(at: index)
            return ScreenFitShapeKeyframe(t: kf.t, points: pts)
        }
        return r.normalized
    }

    /// 輪郭の細かさ(contourSimplify)を変えて点列を作り直す。
    /// いまの形を間引いて点数を決め、全キーフレームをその点数へ等間隔に取り直す
    /// (点数が時刻でばらつくと補間できないため)。手で直した点の位置は近似になる。
    public static func resimplifyingContour(_ region: ScreenFitRegion, amount: Double,
                                            at t: Double) -> ScreenFitRegion {
        var r = region
        r.contourSimplify = min(max(amount, 0), 1)
        guard r.shapeKind == .contour, let current = r.shapePoints(at: t) else { return r.normalized }
        let simplified = ScreenFitMath.simplifyContour(current, amount: amount)
        guard simplified.count >= 3 else { return r.normalized }
        r.shapeKeyframes = r.shapeKeyframes.map { kf in
            ScreenFitShapeKeyframe(t: kf.t,
                                   points: ScreenFitMath.resampleContour(kf.points, count: simplified.count))
        }
        return r.normalized
    }

    /// 追従結果を焼き込む。`from` より前のキーフレームは残し、それ以降を差し替える。
    public static func applyingTracking(_ region: ScreenFitRegion,
                                        samples: [(t: Double, points: [PlanePoint])],
                                        from: Double, lostAt: Double?) -> ScreenFitRegion {
        var r = region
        let kept = r.shapeKeyframes.filter { $0.t < from - 1e-9 }
        let added = samples.filter { $0.t >= from - 1e-9 }
            .map { ScreenFitShapeKeyframe(t: $0.t, points: $0.points) }
        guard !added.isEmpty else { return region }
        r.shapeKeyframes = kept + added
        r.lostAt = lostAt
        return r.normalized
    }
}

/// プロジェクトの中の当てはめの割り当て解決。
public enum ScreenFitAssignments {
    /// 素材クリップ id に割り当てられた領域の一覧(土台クリップつき)。
    /// 同じ素材を複数領域に当てることもできる(描画は領域ごとに描く)。
    public static func forClip(_ clipId: String, in project: Project) -> [(base: Clip, region: ScreenFitRegion)] {
        var out: [(base: Clip, region: ScreenFitRegion)] = []
        for base in project.allClips {
            for region in base.screenFitRegions ?? []
            where region.assignedClipId == clipId && !region.isFaceEffectOnly {
                out.append((base, region))
            }
        }
        return out
    }
}
