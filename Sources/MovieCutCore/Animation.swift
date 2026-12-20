import Foundation

// MARK: - イージング

/// キーフレームの「次のキーまでの動き方」。ファイルでは文字列("linear" / "easeIn" / "easeOut" / "easeInOut" / "hold" /
/// "bezier:0.25,0.1,0.25,1")で書く。読めない文字列は linear とみなす。
public enum Ease: Equatable, Hashable, Sendable, Codable {
    case linear, easeIn, easeOut, easeInOut
    /// 階段(次のキーに来るまで値を変えない)。
    case hold
    /// CSS の cubic-bezier と同じ(始点 (0,0)・終点 (1,1)、制御点 (c1x,c1y) (c2x,c2y))。c1x・c2x は 0〜1。
    case bezier(Double, Double, Double, Double)

    /// ファイルに書く文字列。
    public var token: String {
        switch self {
        case .linear: return "linear"
        case .easeIn: return "easeIn"
        case .easeOut: return "easeOut"
        case .easeInOut: return "easeInOut"
        case .hold: return "hold"
        case .bezier(let a, let b, let c, let d): return "bezier:\(Self.num(a)),\(Self.num(b)),\(Self.num(c)),\(Self.num(d))"
        }
    }

    /// 数を短く(1.0 → 1)。往復で値が変わらない最短の表記。
    private static func num(_ v: Double) -> String {
        v == v.rounded() && abs(v) < 1e9 ? String(Int(v)) : "\(v)"
    }

    /// 文字列から。読めなければ nil。
    public init?(token: String) {
        switch token {
        case "linear": self = .linear
        case "easeIn": self = .easeIn
        case "easeOut": self = .easeOut
        case "easeInOut": self = .easeInOut
        case "hold": self = .hold
        default:
            guard token.hasPrefix("bezier:") else { return nil }
            let nums = token.dropFirst("bezier:".count).split(separator: ",", omittingEmptySubsequences: false).map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard nums.count == 4, let a = nums[0], let b = nums[1], let c = nums[2], let d = nums[3],
                  [a, b, c, d].allSatisfy(\.isFinite) else { return nil }
            self = .bezier(min(max(a, 0), 1), b, min(max(c, 0), 1), d)
        }
    }

    public init(from decoder: Decoder) throws {
        let s = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = Ease(token: s) ?? .linear
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(token)
    }

    /// 進み具合 u(0〜1)を、動きの進み具合に直す。端(0 / 1)は必ず 0 / 1。hold は 1 になるまで 0。
    public func apply(_ u: Double) -> Double {
        if !(u > 0) { return 0 }
        if u >= 1 { return 1 }
        switch self {
        case .linear: return u
        case .hold: return 0
        case .easeIn: return Ease.cubicBezier(0.42, 0, 1, 1, u)
        case .easeOut: return Ease.cubicBezier(0, 0, 0.58, 1, u)
        case .easeInOut: return Ease.cubicBezier(0.42, 0, 0.58, 1, u)
        case .bezier(let a, let b, let c, let d): return Ease.cubicBezier(a, b, c, d, u)
        }
    }

    /// cubic-bezier としての制御点 (c1x, c1y, c2x, c2y)。linear は恒等ベジェ
    /// (1/3, 1/3, 2/3, 2/3) として表す。hold はベジェでは表さないので nil。
    public var bezierControlPoints: (Double, Double, Double, Double)? {
        switch self {
        case .linear: return (1.0 / 3, 1.0 / 3, 2.0 / 3, 2.0 / 3)
        case .easeIn: return (0.42, 0, 1, 1)
        case .easeOut: return (0, 0, 0.58, 1)
        case .easeInOut: return (0.42, 0, 0.58, 1)
        case .hold: return nil
        case .bezier(let a, let b, let c, let d): return (a, b, c, d)
        }
    }

    /// 区間の進み具合 `u` (0<u<1) の位置で分割した、左片・右片の部分 Ease。
    ///
    /// 元のベジェを「x = u になる媒介変数位置」で de Casteljau 分割し、左右の
    /// 部分曲線を [0,1] に引き直すと再び cubic-bezier になり、左片は
    /// `E(w·u)/E(u)`、右片は `(E(u + w·(1−u)) − E(u)) / (1 − E(u))` と厳密に
    /// 一致する (C6 案 A・ラウンド9)。引き直し後の x 制御点が既存の `bezier:`
    /// トークンの範囲 (0〜1) に収まる限り、ファイル形式の変更は要らない。
    /// linear / hold はそのまま返す。`E(u)` が 0 や 1 に張り付く退化ケース
    /// (引き直しの分母が 0) では nil を返し、呼び出し側は現行作法に留める。
    public func subdivided(at u: Double) -> (left: Ease, right: Ease)? {
        if self == .linear { return (.linear, .linear) }
        if self == .hold { return (.hold, .hold) }
        guard let (x1, y1, x2, y2) = bezierControlPoints, u > 0, u < 1 else { return nil }
        let s = Ease.cubicBezierParameter(x1, x2, u)
        func lerp(_ a: Double, _ b: Double) -> Double { a + (b - a) * s }
        // de Casteljau: P0=(0,0), P1=(x1,y1), P2=(x2,y2), P3=(1,1)
        let q0x = lerp(0, x1), q0y = lerp(0, y1)
        let q1x = lerp(x1, x2), q1y = lerp(y1, y2)
        let q2x = lerp(x2, 1), q2y = lerp(y2, 1)
        let r0x = lerp(q0x, q1x), r0y = lerp(q0y, q1y)
        let r1x = lerp(q1x, q2x), r1y = lerp(q1y, q2y)
        let sx = lerp(r0x, r1x), sy = lerp(r0y, r1y)  // = (u, E(u))
        guard sx > 0, sx < 1, sy > 0, sy < 1 else { return nil }
        let lx1 = q0x / sx, lx2 = r0x / sx
        let rx1 = (r1x - sx) / (1 - sx), rx2 = (q2x - sx) / (1 - sx)
        // 引き直し後の x 制御点が [0,1] をはみ出すベジェ (x の進みが極端に
        // 偏る曲線) は、ファイルの `bezier:` トークンで表し切れない (読み込みで
        // 0〜1 に丸められ、保存・再読込で形が変わる)。そういう区間は部分区間化
        // せず、現行作法のままにする (例: bezier(0.9, 0.1, 0.1, 0.9))。
        // y 制御点は元々範囲外があり得る (行き過ぎる Ease) ので制限しない。
        let tol = 1e-12
        guard lx1 >= -tol, lx1 <= 1 + tol, lx2 >= -tol, lx2 <= 1 + tol,
              rx1 >= -tol, rx1 <= 1 + tol, rx2 >= -tol, rx2 <= 1 + tol else { return nil }
        func cx(_ v: Double) -> Double { min(max(v, 0), 1) }
        let left = Ease.bezier(cx(lx1), q0y / sy, cx(lx2), r0y / sy)
        let right = Ease.bezier(cx(rx1), (r1y - sy) / (1 - sy),
                                cx(rx2), (q2y - sy) / (1 - sy))
        return (left, right)
    }

    /// 進み具合の積分 ∫₀ᵘ apply(w) dw(速度ランプの積分に使う)。linear は u²/2、hold は 0(区間の終わりまで 0 のまま)。
    /// ベジェは `cubicBezierIntegral` で解析的に積分する。
    public func integral(_ u: Double) -> Double {
        if !(u > 0) { return 0 }
        let x = min(u, 1)
        switch self {
        case .linear: return x * x / 2
        case .hold: return 0
        case .easeIn: return Self.cubicBezierIntegral(0.42, 0, 1, 1, upTo: x)
        case .easeOut: return Self.cubicBezierIntegral(0, 0, 0.58, 1, upTo: x)
        case .easeInOut: return Self.cubicBezierIntegral(0.42, 0, 0.58, 1, upTo: x)
        case .bezier(let a, let b, let c, let d): return Self.cubicBezierIntegral(a, b, c, d, upTo: x)
        }
    }

    /// x = u になる媒介変数 σ(0〜1)。`cubicBezier` と同じ解き方(ニュートン法、だめなら二分法)。
    public static func cubicBezierParameter(_ x1: Double, _ x2: Double, _ x: Double) -> Double {
        if !(x > 0) { return 0 }
        if x >= 1 { return 1 }
        func bez(_ p1: Double, _ p2: Double, _ s: Double) -> Double {
            let m = 1 - s
            return 3 * m * m * s * p1 + 3 * m * s * s * p2 + s * s * s
        }
        func slope(_ p1: Double, _ p2: Double, _ s: Double) -> Double {
            let m = 1 - s
            return 3 * m * m * p1 + 6 * m * s * (p2 - p1) + 3 * s * s * (1 - p2)
        }
        var s = x
        for _ in 0..<8 {
            let err = bez(x1, x2, s) - x
            if abs(err) < 1e-9 { return s }
            let d = slope(x1, x2, s)
            if abs(d) < 1e-6 { break }
            s -= err / d
            if s < 0 || s > 1 { break }
        }
        var lo = 0.0, hi = 1.0
        s = x
        for _ in 0..<60 {
            let v = bez(x1, x2, s)
            if abs(v - x) < 1e-9 { break }
            if v < x { lo = s } else { hi = s }
            s = (lo + hi) / 2
        }
        return s
    }

    /// ∫₀^x y dx の閉じた形。x(σ)・y(σ) はどちらも B(σ) = 3p1 σ + (3p2 − 6p1) σ² + (3p1 − 3p2 + 1) σ³ という
    /// 3 次多項式なので、∫ y(σ) x'(σ) dσ は 6 次までの多項式の積分になる(σ は `cubicBezierParameter` で求める)。
    public static func cubicBezierIntegral(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, upTo x: Double) -> Double {
        if !(x > 0) { return 0 }
        let s = cubicBezierParameter(x1, x2, min(x, 1))
        let ax = 3 * x1, bx = 3 * x2 - 6 * x1, cx = 3 * x1 - 3 * x2 + 1
        let ay = 3 * y1, by = 3 * y2 - 6 * y1, cy = 3 * y1 - 3 * y2 + 1
        // y(σ) x'(σ) の係数(σ¹〜σ⁵)。x'(σ) = ax + 2bx σ + 3cx σ²
        let d0 = ax, d1 = 2 * bx, d2 = 3 * cx
        let c1 = ay * d0
        let c2 = ay * d1 + by * d0
        let c3 = ay * d2 + by * d1 + cy * d0
        let c4 = by * d2 + cy * d1
        let c5 = cy * d2
        let s2 = s * s, s3 = s2 * s, s4 = s3 * s, s5 = s4 * s, s6 = s5 * s
        return c1 * s2 / 2 + c2 * s3 / 3 + c3 * s4 / 4 + c4 * s5 / 5 + c5 * s6 / 6
    }

    /// CSS の cubic-bezier(x1, y1, x2, y2): x = u になる媒介変数を解いて、そのときの y を返す。
    /// ニュートン法(傾きが小さすぎるときは二分法)で 1e-7 以内まで解く。
    public static func cubicBezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double) -> Double {
        if !(x > 0) { return 0 }
        if x >= 1 { return 1 }
        // B(s) = 3(1-s)^2 s p1 + 3(1-s) s^2 p2 + s^3
        func bez(_ p1: Double, _ p2: Double, _ s: Double) -> Double {
            let m = 1 - s
            return 3 * m * m * s * p1 + 3 * m * s * s * p2 + s * s * s
        }
        func slope(_ p1: Double, _ p2: Double, _ s: Double) -> Double {
            let m = 1 - s
            return 3 * m * m * p1 + 6 * m * s * (p2 - p1) + 3 * s * s * (1 - p2)
        }
        var s = x
        for _ in 0..<8 {
            let err = bez(x1, x2, s) - x
            if abs(err) < 1e-9 { return bez(y1, y2, s) }
            let d = slope(x1, x2, s)
            if abs(d) < 1e-6 { break }
            s -= err / d
            if s < 0 || s > 1 { break }
        }
        var lo = 0.0, hi = 1.0
        s = x
        for _ in 0..<60 {
            let v = bez(x1, x2, s)
            if abs(v - x) < 1e-9 { break }
            if v < x { lo = s } else { hi = s }
            s = (lo + hi) / 2
        }
        return bez(y1, y2, s)
    }

    /// インスペクタの選択肢(曲線の指定は bezier を直接ファイルに書く)。
    public static let presets: [(label: String, ease: Ease)] = [
        ("一定", .linear), ("ゆっくり始まる", .easeIn), ("ゆっくり終わる", .easeOut), ("ゆっくり始まって終わる", .easeInOut), ("階段（止める）", .hold),
    ]
}

// MARK: - キーフレーム

/// 1 つのキー。`t` はクリップの頭からの秒(クリップを動かしてもそのまま)、`v` は値。
/// `ease` は「このキーから次のキーまで」の動き方。
public struct Keyframe: Equatable, Codable, Sendable {
    public var t: Double
    public var v: Double
    public var ease: Ease

    public init(t: Double, v: Double, ease: Ease = .linear) {
        self.t = t; self.v = v; self.ease = ease
    }

    enum CodingKeys: String, CodingKey { case t, v, ease }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        t = (try? c.decodeIfPresent(Double.self, forKey: .t)) ?? 0
        v = (try? c.decodeIfPresent(Double.self, forKey: .v)) ?? 0
        ease = (try? c.decodeIfPresent(Ease.self, forKey: .ease)) ?? .linear
        if !t.isFinite { t = 0 }
        if !v.isFinite { v = 0 }
    }

    /// ease が linear のときは書かない。
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(t, forKey: .t)
        try c.encode(v, forKey: .v)
        if ease != .linear { try c.encode(ease, forKey: .ease) }
    }
}

// MARK: - 評価

/// アニメーションできる項目の名前と、値の評価(UI にも Undo にも依存しない純粋な関数)。
public enum Animation {
    /// 画像・動画・文字のクリップで動かせる項目。
    public static let transformKeys = ["x", "y", "scale", "rotation", "opacity"]
    /// ぼかし範囲のクリップで動かせる項目。
    public static let blurRegionKeys = ["x", "y", "w", "h", "strength"]
    /// 音量(音声・ボイス・動画)。値は倍率(1 = 等倍、0〜2)。
    public static let volumeKey = "volume"
    /// パン(音声・ボイス・動画のクリップ)。値は −1(左いっぱい)〜 1(右いっぱい)、0 = 中央。音量の次に並べる。
    public static let panKey = "pan"

    /// そのクリップの種類で動かせる項目(クリップごとのぼかし "blur" を持つ画像・動画・文字は blur も)。
    /// メッシュ/パペット変形があるクリップは、格子点・ピンの項目(`WarpKey`)も含む(音量の前に入れる)。
    public static func keys(for clip: Clip) -> [String] {
        var base: [String]
        switch clip.type {
        case .blur: base = blurRegionKeys
        case .visualizer: base = ["x", "y", "w", "h"]
        case .shape: base = ["x", "y", "w", "h", "rotation", "opacity"]
        case .adjustment: base = ["opacity"] + clip.effectKeys
        case .video: base = transformKeys + ["blur"] + clip.effectKeys + [volumeKey, panKey]
        case .image, .text, .compound, .tachie: base = transformKeys + ["blur"] + clip.effectKeys
        case .audio, .voice: base = clip.isFreeze ? [] : [volumeKey, panKey]
        default: base = []
        }
        let wk = clip.warpAnimatableKeys
        if !wk.isEmpty {
            if let vi = base.firstIndex(of: volumeKey) { base.insert(contentsOf: wk, at: vi) } else { base.append(contentsOf: wk) }
        }
        return base
    }

    /// キー列を時刻順にし、同じ時刻(1e-9 以内)は後のものを残す。
    public static func normalized(_ keys: [Keyframe]) -> [Keyframe] {
        var sorted = keys.filter { $0.t.isFinite && $0.v.isFinite }
        // 安定ソート(同じ時刻は元の並びのまま)
        sorted = sorted.enumerated().sorted { a, b in a.element.t != b.element.t ? a.element.t < b.element.t : a.offset < b.offset }.map(\.element)
        var out: [Keyframe] = []
        for k in sorted {
            if let l = out.last, abs(l.t - k.t) < 1e-9 { out[out.count - 1] = k } else { out.append(k) }
        }
        return out
    }

    /// キー列の `t`(クリップの頭からの秒)での値。キーが無ければ nil。最初より前・最後より後は端の値のまま。
    public static func interpolate(_ keys: [Keyframe], at t: Double) -> Double? {
        guard !keys.isEmpty else { return nil }
        // ほとんどは整列済み・重複なしなので、確かめて速い道を通る
        var ks = keys
        var ordered = true
        for i in 1..<max(1, ks.count) where !(ks[i - 1].t < ks[i].t) { ordered = false; break }
        if !ordered { ks = normalized(keys) }
        guard let first = ks.first, let last = ks.last else { return nil }
        if ks.count == 1 || t <= first.t { return first.v }
        if t >= last.t { return last.v }
        // t を挟む 2 つのキー
        var i = 0
        while i + 1 < ks.count - 1 && ks[i + 1].t <= t { i += 1 }
        let a = ks[i], b = ks[i + 1]
        let span = b.t - a.t
        guard span > 0 else { return b.v }
        let k = a.ease.apply((t - a.t) / span)
        let d = b.v - a.v
        // 差が溢れる巨大な値同士では、重み付きの平均で有限に保つ(通常の値では従来と同一)
        return d.isFinite ? a.v + d * k : a.v * (1 - k) + b.v * k
    }

    /// クリップの `key` の、クリップ内の時刻 `t`(頭からの秒)での値。キーが無い項目は、いまの設定値(未設定は既定値)。
    /// 位置(x / y)は、経路モード(`positionPath == "spline"`)のときだけ空間モーションパスで引く。
    public static func value(of key: String, in clip: Clip, at t: Double) -> Double {
        if key == "x" || key == "y", clip.positionPath == "spline" {
            let p = position(in: clip, at: t)
            return key == "x" ? p.x : p.y
        }
        return axisValue(of: key, in: clip, at: t)
    }

    /// 軸別の従来評価(経路モードを介さない)。
    private static func axisValue(of key: String, in clip: Clip, at t: Double) -> Double {
        if !clip.keyframes.isEmpty, let ks = clip.keyframes[key], let v = interpolate(ks, at: t) { return v }
        return clip.staticValue(of: key)
    }

    /// クリップの位置(x, y)を対で引く。経路モードのときは x / y のキー列を時刻つき制御点とみなして
    /// `MotionPathSampler` で引き、それ以外は従来の軸別評価と完全に同じ。
    /// 描画側は x と y を別々に `value` で引くより、こちらで対に引く方がサンプラーを1回で済ませられる。
    public static func position(in clip: Clip, at t: Double) -> (x: Double, y: Double) {
        if clip.positionPath == "spline", let sampler = motionPathSampler(in: clip), let p = sampler.sample(at: t) {
            return p
        }
        return (axisValue(of: "x", in: clip, at: t), axisValue(of: "y", in: clip, at: t))
    }


    /// 経路表示用の折れ線の 1 点（クリップの頭からの秒と、その時刻の位置）。
    public struct MotionPathSample: Equatable, Sendable {
        public var t: Double
        public var x: Double
        public var y: Double
        public init(t: Double, x: Double, y: Double) { self.t = t; self.x = x; self.y = y }
    }

    /// 経路モードのクリップの制御点列（フレーム跨ぎキャッシュ経由のサンプラーから）。
    /// 経路モードでない／制御点が作れないクリップでは nil。
    public static func motionPathControlPoints(in clip: Clip) -> [PathControlPoint]? {
        guard clip.positionPath == "spline", let s = motionPathSampler(in: clip) else { return nil }
        return s.points
    }

    /// 経路表示用の折れ線サンプル列（第2段 UI・経路表示）。
    ///
    /// 表示の不変条件（仕様で確定）: 制御点は必ず含む（端点を含む）。間引きは
    /// 制御点と制御点の間の内側サンプルに対してだけ行い、内側サンプルの総数は
    /// `maxInteriorSamples` 以下に収める（制御点はこの数に含めない）。制御点の
    /// 位置はサンプラーの端点一致に頼らず、制御点の値をそのまま置く。
    /// 区間ごとの既定は両端含み `samplesPerSegment` 点。制御点が 2 つ未満では nil。
    public static func motionPathSamples(in clip: Clip, samplesPerSegment: Int = 16,
                                         maxInteriorSamples: Int = 512) -> [MotionPathSample]? {
        guard clip.positionPath == "spline", let s = motionPathSampler(in: clip),
              s.points.count >= 2 else { return nil }
        let pts = s.points
        let segCount = pts.count - 1
        var interior = max(0, samplesPerSegment - 1)
        if interior * segCount > maxInteriorSamples {
            interior = maxInteriorSamples / segCount
        }
        var out: [MotionPathSample] = []
        out.reserveCapacity(pts.count + interior * segCount)
        for i in 0..<segCount {
            let a = pts[i], b = pts[i + 1]
            out.append(MotionPathSample(t: a.t, x: a.x, y: a.y))
            if interior > 0 {
                for k in 1...interior {
                    let t = a.t + (b.t - a.t) * Double(k) / Double(interior + 1)
                    if let p = s.sample(at: t) {
                        out.append(MotionPathSample(t: t, x: p.x, y: p.y))
                    }
                }
            }
        }
        let last = pts[pts.count - 1]
        out.append(MotionPathSample(t: last.t, x: last.x, y: last.y))
        return out
    }

    /// フレーム跨ぎサンプラーキャッシュ(評価の集約点で共有する、セッション内のみ)。
    static let samplerCache = MotionPathSamplerCache()

    private static func motionPathSampler(in clip: Clip) -> MotionPathSampler? {
        samplerCache.sampler(for: clip) { buildMotionPathSampler(in: clip) }
    }

    /// x / y のキー列から経路の制御点列を作る。制御点の時刻は両軸のキー時刻の和集合で、
    /// もう一方の軸の値はその時刻の軸別評価(キーが無ければ設定値)を使う。
    /// 区間のイージングは、その時刻にキーがある軸のものを優先する(x を先に見る)。
    /// 読む Clip フィールドは keyframes["x"] / keyframes["y"] と staticValue("x") / ("y") だけ
    /// (キャッシュの指紋がこの2系統を網羅していること。増やすときは指紋にも足す)。
    /// テストから直接構築と比較できるよう internal にしている。
    static func buildMotionPathSampler(in clip: Clip) -> MotionPathSampler? {
        let xs = normalized(clip.keyframes["x"] ?? [])
        let ys = normalized(clip.keyframes["y"] ?? [])
        if xs.isEmpty && ys.isEmpty { return nil }
        // 和集合: 全キー時刻をソートし、1e-9 以内の近接は先勝ちで1つにまとめる(Windows と同じ)
        var times: [Double] = []
        for t in (xs + ys).map({ $0.t }).sorted() {
            if let last = times.last, abs(last - t) < 1e-9 { continue }
            times.append(t)
        }
        func ease(at time: Double) -> Ease {
            func key(at time: Double, in list: [Keyframe]) -> Keyframe? {
                list.first { abs($0.t - time) < 1e-9 }
            }
            if let k = key(at: time, in: xs) { return k.ease }
            if let k = key(at: time, in: ys) { return k.ease }
            // 和集合の時刻はどちらかの軸のキー時刻なので通常ここには来ない。保険として区間のものを使う
            func segmentEase(in list: [Keyframe]) -> Ease? {
                guard list.count >= 2 else { return nil }
                var e: Ease? = nil
                for k in list where k.t <= time + 1e-9 { e = k.ease }
                return e
            }
            return segmentEase(in: xs) ?? segmentEase(in: ys) ?? .linear
        }
        let points = times.map { time in
            PathControlPoint(
                t: time,
                x: xs.isEmpty ? clip.staticValue(of: "x") : (interpolate(xs, at: time) ?? clip.staticValue(of: "x")),
                y: ys.isEmpty ? clip.staticValue(of: "y") : (interpolate(ys, at: time) ?? clip.staticValue(of: "y")),
                ease: ease(at: time))
        }
        let sampler = MotionPathSampler(points: points)
        return sampler.isEmpty ? nil : sampler
    }

    /// その項目にキーがあるか。
    public static func isAnimated(_ key: String, in clip: Clip) -> Bool {
        guard !clip.keyframes.isEmpty else { return false }
        return !(clip.keyframes[key]?.isEmpty ?? true)
    }

    /// 項目ごとの値の範囲(キーの値・直接操作で使う。x, y は画面の外へ出す動きのため広い)。
    public static func range(of key: String, type: ClipType) -> ClosedRange<Double> {
        if WarpKey.parse(key) != nil { return MeshWarp.positionRange }
        switch key {
        case "x", "y": return type == .blur ? 0...1 : -2...3
        case "w", "h": return 0...1
        case "scale": return 0.05...20
        case "rotation": return -3600...3600
        case "opacity": return 0...1
        case "blur", "strength": return 0...300
        case "volume": return 0...2
        case "pan": return -1...1
        default: return -1e9...1e9
        }
    }

    /// クリップ込みの範囲(エフェクトの引数は、そのエフェクトの仕様の範囲)。
    public static func clamp(_ key: String, _ v: Double, in clip: Clip) -> Double {
        if let s = EffectKey.spec(key, in: clip) { return s.clamp(v) }
        return clamp(key, v, type: clip.type)
    }

    public static func clamp(_ key: String, _ v: Double, type: ClipType) -> Double {
        let r = range(of: key, type: type)
        guard v.isFinite else { return r.lowerBound }
        return min(max(v, r.lowerBound), r.upperBound)
    }

    /// クリップ込みの名前(エフェクトの引数は「エフェクト名 引数名」)。
    public static func label(of key: String, in clip: Clip) -> String {
        if let (i, p) = EffectKey.parse(key), clip.effects.indices.contains(i), let k = clip.effects[i].known, let s = k.spec(p) {
            return k.params.count > 1 ? "\(k.label) \(s.label)" : k.label
        }
        return label(of: key)
    }

    /// 画面に出す名前。
    public static func label(of key: String) -> String {
        if let (kind, axis) = WarpKey.parse(key) {
            let a = axis == .x ? "横" : "縦"
            switch kind {
            case .mesh(let i): return "メッシュ点\(i + 1) \(a)"
            case .pin(let i): return "ピン\(i + 1) \(a)"
            }
        }
        switch key {
        case "x": return "横位置"
        case "y": return "縦位置"
        case "scale": return "拡大"
        case "rotation": return "回転"
        case "opacity": return "不透明度"
        case "blur": return "ぼかし"
        case "w": return "幅"
        case "h": return "高さ"
        case "strength": return "ぼかしの強さ"
        case "volume": return "音量"
        case "pan": return "パン"
        default: return key
        }
    }

    // MARK: 編集に追従する

    /// 全部のキーの時刻をずらす(左端のトリム: 頭が d 進んだら −d)。
    public static func shifted(_ ks: [String: [Keyframe]], by d: Double) -> [String: [Keyframe]] {
        guard !ks.isEmpty, d != 0 else { return ks }
        return ks.mapValues { $0.map { Keyframe(t: $0.t + d, v: $0.v, ease: $0.ease) } }
    }

    /// 分割。`cut` はクリップの頭からの秒。両側とも、切れ目で値が途切れないよう境目のキーを足す。
    /// 右は時刻を −cut ずらす。境目のキーのイージングは、元の区間のものを引き継ぐ(直線・階段なら形も同じ。
    /// 曲線のときは、分けた後の区間の中で曲線が引き直されるので、境目の値だけが一致する)。
    public static func split(_ ks: [String: [Keyframe]], at cut: Double) -> (left: [String: [Keyframe]], right: [String: [Keyframe]]) {
        let eps = 1e-9
        var left: [String: [Keyframe]] = [:], right: [String: [Keyframe]] = [:]
        for (key, raw) in ks {
            let list = normalized(raw)
            guard !list.isEmpty, let vCut = interpolate(list, at: cut) else { continue }
            // 左: cut までのキー + (後ろにキーがあるなら)境目
            var l = list.filter { $0.t <= cut + eps }
            if list.contains(where: { $0.t > cut + eps }), !(l.last.map { abs($0.t - cut) < eps } ?? false) {
                l.append(Keyframe(t: cut, v: vCut))
            }
            // 右: cut 以降のキー(−cut ずらす) + 先頭に境目
            var r = list.filter { $0.t >= cut - eps }.map { Keyframe(t: $0.t - cut, v: $0.v, ease: $0.ease) }
            if !(r.first.map { abs($0.t) < eps } ?? false) {
                // 境目を含む区間のイージング(その前のキーのもの)
                let ease = list.last(where: { $0.t < cut - eps })?.ease ?? .linear
                r.insert(Keyframe(t: 0, v: vCut, ease: ease), at: 0)
            }
            left[key] = l
            right[key] = r
        }
        return (left, right)
    }

    /// 全項目のキーの時刻(重複なし・昇順)。
    public static func allKeyTimes(_ ks: [String: [Keyframe]], tolerance: Double = 1e-6) -> [Double] {
        var ts: [Double] = []
        for l in ks.values { for k in l { ts.append(k.t) } }
        ts.sort()
        var out: [Double] = []
        for t in ts { if let last = out.last, t - last <= tolerance { continue }; out.append(t) }
        return out
    }
}
