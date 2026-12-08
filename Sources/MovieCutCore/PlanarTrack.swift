import Foundation

// 平面トラッキング(第7波 項目4の仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: 平面(パースペクティブ)トラッキングは無かった(`planar|perspective` 該当なし)。
//   既存は矩形の追跡(`ObjectTrack`：位置と大きさのみ)で、台形変形(疑似パース)は無い。
// - 考え方: 平面の4隅を追い、時刻ごとの四角形(quad)として保存する。貼り付け側は、
//   基準の四角形→その時刻の四角形のホモグラフィで画像を変形する(コーナーピン)。
//   4点対応からのホモグラフィ計算と、四角形の補間・検証は純粋関数でここに置く。
//   Vision での隅の計測と描画への配線は Claude の統合時に行う。
// - 座標は TrackRect と同じ正規化座標(0〜1・左上原点)。
// - 文字まわりには触らない。

/// 平面の 1 点(正規化座標)。
public struct PlanePoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) { self.x = x; self.y = y }

    public var isFinite: Bool { x.isFinite && y.isFinite }
}

/// 平面の四角形(左上・右上・右下・左下の順)。
public struct PlanarQuad: Codable, Equatable, Sendable {
    /// 4点。足りなければ無効。
    public var corners: [PlanePoint]

    public init(corners: [PlanePoint]) { self.corners = corners }

    public init(topLeft: PlanePoint, topRight: PlanePoint, bottomRight: PlanePoint, bottomLeft: PlanePoint) {
        self.corners = [topLeft, topRight, bottomRight, bottomLeft]
    }

    /// 矩形からの四角形(台形変形の前の姿)。
    public init(_ r: TrackRect) {
        self.corners = [
            PlanePoint(x: r.x, y: r.y),
            PlanePoint(x: r.x + r.w, y: r.y),
            PlanePoint(x: r.x + r.w, y: r.y + r.h),
            PlanePoint(x: r.x, y: r.y + r.h),
        ]
    }

    /// 有効か(4点・有限・面積が正で、角が潰れていない)。
    public var isValid: Bool {
        guard corners.count == 4, corners.allSatisfy({ $0.isFinite }) else { return false }
        // 角が重なっていると面積があっても4点対応が作れない(ホモグラフィが解けない)
        for i in 0..<4 {
            for j in (i + 1)..<4 {
                let dx = corners[i].x - corners[j].x, dy = corners[i].y - corners[j].y
                if dx * dx + dy * dy <= 1e-18 { return false }
            }
        }
        guard PlanarMath.area(of: self) > 1e-9 else { return false }
        // 平面を斜めから見た四角形は凸のまま。ねじれた(蝶ネクタイ)・へこんだ四角形は追跡の取り違えとして無効にする
        var sign = 0.0
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4], c = corners[(i + 2) % 4]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if abs(cross) <= 1e-12 { return false }   // 3点が一直線(ホモグラフィが解けない)
            if sign == 0 { sign = cross } else if sign * cross < 0 { return false }
        }
        return true
    }

    /// 範囲に収めたもの(位置は画面の少し外まで。TrackRect.normalized と同じ考え方)。
    public var normalized: PlanarQuad {
        func c(_ v: Double) -> Double { v.isFinite ? min(max(v, -1), 2) : 0 }
        return PlanarQuad(corners: corners.map { PlanePoint(x: c($0.x), y: c($0.y)) })
    }
}

/// 平面の追跡の 1 サンプル。`t` は追従クリップの頭からの秒。見失った時刻は `quad == nil`。
public struct PlanarTrackSample: Codable, Equatable, Sendable {
    public var t: Double
    public var quad: PlanarQuad?

    public init(t: Double, quad: PlanarQuad?) { self.t = t; self.quad = quad }
}

/// 平面の追跡結果(クリップに保存される)。開始四角形を基準に、4隅の動きを表す。
public struct PlanarTrack: Codable, Equatable, Sendable {
    /// 追跡元のクリップ(`Clip.id`)。
    public var sourceClipId: String
    /// 追跡を始めた四角形(基準)。
    public var startQuad: PlanarQuad
    /// サンプル列(時刻順)。
    public var samples: [PlanarTrackSample] = []
    /// 見失いで打ち切った時刻(追従クリップの頭からの秒)。最後まで追えたら nil。
    /// 見失い以降のサンプル・キーフレームは作らない。ファイルに書くのは値があるときだけ。
    public var lostAt: Double? = nil

    public init(sourceClipId: String, startQuad: PlanarQuad, samples: [PlanarTrackSample] = [], lostAt: Double? = nil) {
        self.sourceClipId = sourceClipId; self.startQuad = startQuad; self.samples = samples; self.lostAt = lostAt
    }

    public var hasValidSamples: Bool { samples.contains { $0.quad?.isValid == true } }

    /// 分割(BC4-01): オブジェクト追跡と同じ規則。見失い時刻も振り分ける
    /// (見失いが左側にあるなら、右側は追跡が成立していないので nil)。
    public func split(at cut: Double) -> (left: PlanarTrack?, right: PlanarTrack?) {
        var l = self
        l.samples = samples.filter { $0.t <= cut }
        var r = self
        r.samples = samples.filter { $0.t >= cut }.map { PlanarTrackSample(t: $0.t - cut, quad: $0.quad) }
        if let lost = lostAt {
            if lost < cut { return (l.samples.isEmpty ? nil : l, nil) }
            if lost > cut { l.lostAt = nil }
            r.lostAt = lost - cut
        }
        return (l.samples.isEmpty ? nil : l, r.samples.isEmpty ? nil : r)
    }

    /// 頭トリム(頭が d 進む): サンプルと見失い時刻を -d する。頭より前は落とす。
    /// 見失いが新しい頭より前なら、残りは全て見失い後なのでサンプルは空にする。
    public func shiftedByHead(_ d: Double) -> PlanarTrack {
        var o = self
        o.samples = samples.map { PlanarTrackSample(t: $0.t - d, quad: $0.quad) }.filter { $0.t >= 0 }
        if let lost = lostAt {
            o.lostAt = max(0, lost - d)
            o.samples = o.samples.filter { $0.t <= o.lostAt! }
        }
        return o
    }

    /// 見失いで打ち切られた結果か。
    public var isLost: Bool { lostAt != nil }

    /// 最初の有効な四角形(基準。無ければ開始四角形)。
    public var referenceQuad: PlanarQuad {
        samples.first { $0.quad?.isValid == true }?.quad ?? startQuad
    }

    /// 検出の無い区間をまたいで補間してよい最大の間隔(秒)。`ObjectTrack.maxGap` と同じ考え方。
    public static let maxGap = 1.0

    /// 時刻・値の整え(読み込み時)。見失い時刻がある結果は、その時刻以降のサンプルを持たない形に揃える。
    public var normalized: PlanarTrack {
        var o = self
        o.startQuad = startQuad.normalized
        o.samples = samples.filter { $0.t.isFinite && $0.t >= 0 }
            .map { PlanarTrackSample(t: $0.t, quad: $0.quad.flatMap { $0.isValid ? $0.normalized : nil }) }
            .sorted { $0.t < $1.t }
        if let l = o.lostAt {
            if l.isFinite && l >= 0 {
                o.samples = o.samples.filter { $0.t < l }
            } else {
                o.lostAt = nil
            }
        }
        return o
    }

    /// 時刻 t での四角形。前後のサンプルを線形補間する(`ObjectTrack.rect(at:)` と同じ規則)。
    /// 前後の間隔が maxGap の 2 倍以内なら補間、それを超えるときは近い側の端から maxGap 以内だけ端の値を保ち、
    /// 外は nil。有効な検出が無い・見失い(lostAt)以降も nil。
    public func quad(at t: Double) -> PlanarQuad? {
        guard t.isFinite else { return nil }
        if let l = lostAt, t >= l { return nil }
        let valid = samples.filter { $0.quad?.isValid == true }.sorted { $0.t < $1.t }
        guard !valid.isEmpty else { return nil }
        let before = valid.last { $0.t <= t }
        let after = valid.first { $0.t >= t }
        switch (before, after) {
        case let (b?, a?) where b.t == a.t:
            return b.quad
        case let (b?, a?):
            if a.t - b.t <= 2 * Self.maxGap, let p = b.quad, let q = a.quad {
                return PlanarMath.interpolate(p, q, k: (t - b.t) / (a.t - b.t))
            }
            if t - b.t <= Self.maxGap { return b.quad }
            if a.t - t <= Self.maxGap { return a.quad }
            return nil
        case let (b?, nil):
            return t - b.t <= Self.maxGap ? b.quad : nil
        case let (nil, a?):
            return a.t - t <= Self.maxGap ? a.quad : nil
        default:
            return nil
        }
    }
}

/// ホモグラフィ(4点対応)と四角形の計算。純粋関数で、画像に触れない。
public enum PlanarMath {
    /// 四角形の面積(符号付き多角形面積の絶対値)。潰れた四角形は 0 に近い。
    public static func area(of q: PlanarQuad) -> Double {
        guard q.corners.count == 4 else { return 0 }
        var s = 0.0
        for i in 0..<4 {
            let a = q.corners[i], b = q.corners[(i + 1) % 4]
            s += a.x * b.y - b.x * a.y
        }
        return abs(s) / 2
    }

    /// 4点対応からホモグラフィ(3x3、h[2][2] = 1)を解く。対応が潰れているときは nil。
    /// src の点を dst へ写す。DLT で 8 未知数をガウス消去で解く。
    public static func homography(from src: PlanarQuad, to dst: PlanarQuad) -> [[Double]]? {
        guard src.isValid, dst.isValid else { return nil }
        // 未知数 h00..h21 (h22 = 1)。各対応で2式。
        var a = [[Double]](repeating: [Double](repeating: 0, count: 8), count: 8)
        var b = [Double](repeating: 0, count: 8)
        for i in 0..<4 {
            let s = src.corners[i], d = dst.corners[i]
            // x' = (h00 x + h01 y + h02) / (h20 x + h21 y + 1)
            // → h00 x + h01 y + h02 - x' h20 x - x' h21 y = x'
            a[2 * i] = [s.x, s.y, 1, 0, 0, 0, -d.x * s.x, -d.x * s.y]
            b[2 * i] = d.x
            a[2 * i + 1] = [0, 0, 0, s.x, s.y, 1, -d.y * s.x, -d.y * s.y]
            b[2 * i + 1] = d.y
        }
        guard let h = solve(a, b) else { return nil }
        return [[h[0], h[1], h[2]], [h[3], h[4], h[5]], [h[6], h[7], 1]]
    }

    /// ホモグラフィで点を写す。分母が 0 に近い・非有限のときは nil。
    public static func apply(_ h: [[Double]], to p: PlanePoint) -> PlanePoint? {
        guard h.count == 3, h.allSatisfy({ $0.count == 3 }) else { return nil }
        let w = h[2][0] * p.x + h[2][1] * p.y + h[2][2]
        guard w.isFinite, abs(w) > 1e-9 else { return nil }
        let x = (h[0][0] * p.x + h[0][1] * p.y + h[0][2]) / w
        let y = (h[1][0] * p.x + h[1][1] * p.y + h[1][2]) / w
        guard x.isFinite, y.isFinite else { return nil }
        return PlanePoint(x: x, y: y)
    }

    /// 四角形の全点をホモグラフィで写す。1点でも写せなければ nil。
    public static func apply(_ h: [[Double]], to q: PlanarQuad) -> PlanarQuad? {
        var out: [PlanePoint] = []
        for p in q.corners {
            guard let r = apply(h, to: p) else { return nil }
            out.append(r)
        }
        return PlanarQuad(corners: out)
    }

    /// 2つの四角形の間を線形補間する(k = 0 で a、1 で b)。点の数が違うときは nil。
    public static func interpolate(_ a: PlanarQuad, _ b: PlanarQuad, k: Double) -> PlanarQuad? {
        guard a.corners.count == 4, b.corners.count == 4 else { return nil }
        let t = min(max(k, 0), 1)
        return PlanarQuad(corners: zip(a.corners, b.corners).map {
            PlanePoint(x: $0.x + ($1.x - $0.x) * t, y: $0.y + ($1.y - $0.y) * t)
        })
    }

    /// ガウス消去(部分ピボットつき)。解けなければ nil。
    static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        var m = a, v = b
        let n = b.count
        guard m.count == n, m.allSatisfy({ $0.count == n }) else { return nil }
        for col in 0..<n {
            var piv = col
            for r in col..<n where abs(m[r][col]) > abs(m[piv][col]) { piv = r }
            guard abs(m[piv][col]) > 1e-12 else { return nil }
            if piv != col { m.swapAt(piv, col); v.swapAt(piv, col) }
            for r in (col + 1)..<n {
                let f = m[r][col] / m[col][col]
                if f == 0 { continue }
                for c in col..<n { m[r][c] -= f * m[col][c] }
                v[r] -= f * v[col]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for i in (0..<n).reversed() {
            var s = v[i]
            for j in (i + 1)..<n { s -= m[i][j] * x[j] }
            guard abs(m[i][i]) > 1e-12 else { return nil }
            x[i] = s / m[i][i]
        }
        guard x.allSatisfy({ $0.isFinite }) else { return nil }
        return x
    }
}
