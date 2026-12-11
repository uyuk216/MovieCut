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
    public var meshColsOrDefault: Int { meshCols ?? 4 }
    public var meshRowsOrDefault: Int { meshRows ?? 4 }

    /// 形として使える点の数か。
    public func pointsAreValid(_ points: [PlanePoint]) -> Bool {
        guard points.allSatisfy({ $0.isFinite }) else { return false }
        switch shapeKind {
        case .quad:
            return PlanarQuad(corners: points).isValid
        case .polygon:
            return points.count >= 3 && abs(ScreenFitMath.polygonArea(points)) > 1e-9
        case .mesh:
            return points.count == meshColsOrDefault * meshRowsOrDefault && points.count >= 4
        case .ellipse:
            guard points.count == 2 else { return false }
            let rx = points[1].x - points[0].x, ry = points[1].y - points[0].y
            return rx > 1e-6 && ry > 1e-6
        }
    }

    public var hasValidShape: Bool { shapeKeyframes.contains { pointsAreValid($0.points) } }

    /// 値の整え(読み込み・保存の前)。範囲外は抑え、壊れたキーフレームは落とす。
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
            .filter { $0.t.isFinite && $0.t >= 0 && r.pointsAreValid($0.points) }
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

    static let knownKeys: Set<String> = [
        "id", "name", "shapeKind", "shapeKeyframes", "meshCols", "meshRows",
        "assignedClipId", "fitMode", "quadMode", "curveMode", "curveStrength",
        "marginMode", "marginColor", "margin", "feather", "opacity", "brightness",
        "tintStrength", "reflection", "adjustX", "adjustY", "adjustScale",
        "adjustRotation", "trackingSmoothness", "sourceOffset", "sourceSpeed",
        "trackingEnabled", "visible", "lostAt", "detectionSource",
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
            for region in base.screenFitRegions ?? [] where region.assignedClipId == clipId {
                out.append((base, region))
            }
        }
        return out
    }
}
