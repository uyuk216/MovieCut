import Foundation

// MARK: - 空間モーションパス（経路サンプリング）

/// 経路の制御点。`t` はクリップの頭からの秒、`x` / `y` は通常の位置キー（Animation の "x" / "y"）と同じ値。
/// `ease` は「この点から次の点まで」の動き方で、Keyframe.ease と同じ意味。
public struct PathControlPoint: Equatable, Sendable {
    public var t: Double
    public var x: Double
    public var y: Double
    public var ease: Ease

    public init(t: Double, x: Double, y: Double, ease: Ease = .linear) {
        self.t = t; self.x = x; self.y = y; self.ease = ease
    }
}

/// 制御点列を通る滑らかな経路（Catmull-Rom）上の位置を、時刻から引く純粋計算。
///
/// 意味論（仕様 spec-motion-path-draft）:
/// - 経路は全制御点を通る Catmull-Rom スプライン。両端は端点の複製で補う
/// - 区間 i の中では、生の進行度 u にその区間の Ease を適用した値を「区間の弧長に対する割合」として使う
///   （＝緩急は既存イージングが支配し、経路の形はスプラインが支配する）
/// - 経路でないクリップは従来の軸別補間のまま。ここは経路モードのときだけ使う
///
/// 弧長テーブルは init で作り切る（制御点が変わったら作り直す）。サンプリングは毎フレーム走るため、
/// sample の中ではテーブルの逆引き＋区間内の微調整だけを行う。
public struct MotionPathSampler: Sendable {
    /// 正規化済みの制御点（時刻昇順・同時刻は後勝ち・非有限は除外）。
    public let points: [PathControlPoint]
    /// 区間ごとの弧長テーブル。segments[i] は区間 i の刻み点の累積弦長（先頭は 0、末尾が区間の全長）。
    private let segments: [[Double]]
    /// テーブルの刻み数（区間あたり）。
    private static let subdivisions = 128

    public init(points raw: [PathControlPoint]) {
        // Animation.normalized と同じ流儀（安定ソート、同時刻は後ろを残す）
        var sorted = raw.filter { $0.t.isFinite && $0.x.isFinite && $0.y.isFinite }
        sorted = sorted.enumerated().sorted { a, b in
            a.element.t != b.element.t ? a.element.t < b.element.t : a.offset < b.offset
        }.map(\.element)
        var pts: [PathControlPoint] = []
        for p in sorted {
            if let l = pts.last, abs(l.t - p.t) < 1e-9 { pts[pts.count - 1] = p } else { pts.append(p) }
        }
        points = pts
        if pts.count >= 2 {
            segments = (0..<(pts.count - 1)).map { Self.arcTable(pts, segment: $0) }
        } else {
            segments = []
        }
    }

    public var isEmpty: Bool { points.isEmpty }

    /// 弧長テーブルと制御点の概算メモリ(バイト)。サンプラーキャッシュの総量上限の計算に使う。
    public var estimatedTableBytes: Int {
        segments.reduce(0) { $0 + $1.count } * MemoryLayout<Double>.size + points.count * MemoryLayout<PathControlPoint>.stride
    }

    /// 時刻 `t`（クリップの頭からの秒）での経路上の位置。点が無ければ nil。
    /// 最初より前・最後より後は端の点のまま。t が NaN のときは最初の点を返す。
    public func sample(at t: Double) -> (x: Double, y: Double)? {
        guard let first = points.first, let last = points.last else { return nil }
        if points.count == 1 || !(t > first.t) { return (first.x, first.y) }
        if t >= last.t { return (last.x, last.y) }
        // 区間の探索は二分探索(ラウンド3で実測のうえ変更: sample 単体 約1.5µs/回・4点構成+sample 約3.2µs/回。
        // 線形探索でも実害は無い規模だが、制御点が多いクリップで効くため安い側に寄せる)
        var lo = 0, hi = points.count - 2
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if points[mid].t <= t { lo = mid } else { hi = mid - 1 }
        }
        let i = lo
        let a = points[i], b = points[i + 1]
        let span = b.t - a.t
        guard span > 0 else { return (b.x, b.y) }
        let e = a.ease.apply((t - a.t) / span)
        if e <= 0 { return (a.x, a.y) }
        if e >= 1 { return (b.x, b.y) }
        return pointInSegment(i, arcFraction: e)
    }

    // MARK: 曲線と弧長

    /// 区間 i の Catmull-Rom 上の点。s は 0〜1。p1→p2 が区間、p0・p3 は両隣（端は複製）。
    private func curvePoint(_ i: Int, _ s: Double) -> (x: Double, y: Double) {
        let p1 = points[i], p2 = points[i + 1]
        let p0 = i > 0 ? points[i - 1] : p1
        let p3 = i + 2 < points.count ? points[i + 2] : p2
        func cr(_ v0: Double, _ v1: Double, _ v2: Double, _ v3: Double) -> Double {
            0.5 * (2 * v1 + (-v0 + v2) * s + (2 * v0 - 5 * v1 + 4 * v2 - v3) * s * s
                   + (-v0 + 3 * v1 - 3 * v2 + v3) * s * s * s)
        }
        return (cr(p0.x, p1.x, p2.x, p3.x), cr(p0.y, p1.y, p2.y, p3.y))
    }

    /// 区間 i の弧長テーブル（刻み点の累積弦長）。
    private static func arcTable(_ pts: [PathControlPoint], segment i: Int) -> [Double] {
        // curvePoint はインスタンスメソッドなので、ここでは同じ式を直接使う
        let p1 = pts[i], p2 = pts[i + 1]
        let p0 = i > 0 ? pts[i - 1] : p1
        let p3 = i + 2 < pts.count ? pts[i + 2] : p2
        func pt(_ s: Double) -> (x: Double, y: Double) {
            func cr(_ v0: Double, _ v1: Double, _ v2: Double, _ v3: Double) -> Double {
                0.5 * (2 * v1 + (-v0 + v2) * s + (2 * v0 - 5 * v1 + 4 * v2 - v3) * s * s
                       + (-v0 + 3 * v1 - 3 * v2 + v3) * s * s * s)
            }
            return (cr(p0.x, p1.x, p2.x, p3.x), cr(p0.y, p1.y, p2.y, p3.y))
        }
        var cum: [Double] = [0]
        var prev = pt(0)
        var total = 0.0
        for k in 1...subdivisions {
            let cur = pt(Double(k) / Double(subdivisions))
            total += hypot(cur.x - prev.x, cur.y - prev.y)
            cum.append(total)
            prev = cur
        }
        return cum
    }

    /// 区間 i の弧長のうち、s までの長さ（テーブル区間の内側は弦の細分で測る）。
    private func arcLength(_ i: Int, upTo s: Double) -> Double {
        let table = segments[i]
        let n = Self.subdivisions
        if s <= 0 { return 0 }
        if s >= 1 { return table[n] }
        let pos = s * Double(n)
        let cell = min(Int(pos), n - 1)
        let s0 = Double(cell) / Double(n)
        var len = table[cell]
        var prev = curvePoint(i, s0)
        let steps = 8
        for k in 1...steps {
            let cur = curvePoint(i, s0 + (s - s0) * Double(k) / Double(steps))
            len += hypot(cur.x - prev.x, cur.y - prev.y)
            prev = cur
        }
        return len
    }

    /// 区間 i で、弧長割合 `e`（0〜1）の点を返す。
    private func pointInSegment(_ i: Int, arcFraction e: Double) -> (x: Double, y: Double) {
        let total = segments[i][Self.subdivisions]
        let a = points[i], b = points[i + 1]
        // 弧長 0 の区間（両端一致など）は始点で代表する
        guard total > 0 else { return (a.x, a.y) }
        let target = e * total
        // テーブルで当たりを付け(二分探索)、その範囲を二分法で詰める
        let table = segments[i]
        var blo = 0, bhi = Self.subdivisions
        while blo < bhi {
            let mid = (blo + bhi) / 2
            if table[mid] < target { blo = mid + 1 } else { bhi = mid }
        }
        let cell = min(max(blo - 1, 0), Self.subdivisions - 1)
        var lo = Double(cell) / Double(Self.subdivisions)
        var hi = Double(cell + 1) / Double(Self.subdivisions)
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if arcLength(i, upTo: mid) < target { lo = mid } else { hi = mid }
        }
        let p = curvePoint(i, (lo + hi) / 2)
        // 数値誤差で端をはみ出さないよう、区間の端では端点を正確に返す
        if e <= 0 { return (a.x, a.y) }
        if e >= 1 { return (b.x, b.y) }
        return p
    }
}
