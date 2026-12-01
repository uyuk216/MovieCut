import Foundation

// ローリングシャッター補正とレンズプロファイル補正(第7波 項目5の仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: 両方とも無かった。既存は手ぶれ補正(`Clip.stabilize`／`stabilizeRoll`)だけで、
//   読み出しの歪み(ローリングシャッター)とレンズの歪み補正は無い。
// - 考え方: クリップに補正の設定を持たせる。ローリングシャッターは「1コマの動き×走査線の位置」で
//   ずらし量を決める純粋関数、レンズは半径方向の歪み係数 k1・k2 と歪みの中心で、
//   歪ませる／直すの両方向を純粋関数で置く。動きの取得と描画への配線は Claude の統合時に行う。
// - 座標は正規化座標(0〜1)。歪み係数は正規化座標での半径で測る。
// - 文字まわりには触らない。

/// ローリングシャッター補正の設定。
public struct RollingShutterCorrection: Codable, Equatable, Sendable {
    /// 補正の強さ(0〜1)。未設定・0 はオフ。
    public var strength: Double? = nil
    /// 読み出しの向き("topToBottom" / "bottomToTop")。未知の文字列はそのまま残し、上から下として扱う。
    public var direction: String = "topToBottom"
    public var extra: [String: JSONValue] = [:]

    public enum Direction: String, Codable, Sendable { case topToBottom, bottomToTop }

    static let knownKeys: Set<String> = ["strength", "direction"]

    public init() {}
    public init(strength: Double? = nil, direction: String = "topToBottom") {
        self.strength = strength
        self.direction = direction
    }

    /// 補正の強さ(0〜1)。未設定・有限でない値は 0。
    public var strengthOrDefault: Double {
        guard let s = strength, s.isFinite else { return 0 }
        return min(max(s, 0), 1)
    }

    /// 解消した読み出しの向き。未知の文字列は上から下。
    public var resolvedDirection: Direction {
        Direction(rawValue: direction) ?? .topToBottom
    }

    /// 補正が効くか(強さが 0 より大きい)。
    public var isActive: Bool { strengthOrDefault > 0 }

    /// 走査線 y(0〜height)でのずらし量。1コマの動き(motion)を、走査線の進み具合だけかける。
    /// 読み出しが下から上なら上下を逆にする。強さ 0・高さ 0 以下は (0, 0)。
    public func offset(atLine y: Double, height: Double, motion: (dx: Double, dy: Double)) -> (dx: Double, dy: Double) {
        guard isActive, height > 0 else { return (0, 0) }
        let f = min(max(y / height, 0), 1)
        let k = (resolvedDirection == .topToBottom ? f : 1 - f) * strengthOrDefault
        return (motion.dx * k, motion.dy * k)
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        strength = l.double("strength")
        direction = l.string("direction") ?? direction
        extra = l.extra()
        if strength == nil, let raw: JSONValue = l.value("strength") { extra["strength"] = raw }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra {
            if k == "strength" && strength != nil { continue }
            try c.encode(v, forKey: AnyKey(k))
        }
        try c.encodeIfPresent(strength, forKey: AnyKey("strength"))
        try c.encode(direction, forKey: AnyKey("direction"))
    }
}

/// レンズプロファイル補正の設定(半径方向の歪み)。
public struct LensCorrection: Codable, Equatable, Sendable {
    /// レンズプロファイルの名前(例 "Sony FE 24-70mm F2.8 GM")。プロファイル DB はこの版では作らず、名前だけの表示用。
    public var profileName: String? = nil
    /// 半径方向の歪み係数 k1(樽型は負・糸巻き型は正の向き。未設定は 0)。
    public var k1: Double? = nil
    /// 半径方向の歪み係数 k2(未設定は 0)。
    public var k2: Double? = nil
    /// 歪みの中心 x(正規化座標。未設定は 0.5)。
    public var centerX: Double? = nil
    /// 歪みの中心 y(正規化座標。未設定は 0.5)。
    public var centerY: Double? = nil
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["profileName", "k1", "k2", "centerX", "centerY"]

    public init() {}
    public init(profileName: String? = nil, k1: Double? = nil, k2: Double? = nil, centerX: Double? = nil, centerY: Double? = nil) {
        self.profileName = profileName
        self.k1 = k1
        self.k2 = k2
        self.centerX = centerX
        self.centerY = centerY
    }

    public var k1OrDefault: Double { (k1?.isFinite ?? false) ? k1! : 0 }
    public var k2OrDefault: Double { (k2?.isFinite ?? false) ? k2! : 0 }
    /// 歪みの中心(未設定は画面の中央)。
    public var centerOrDefault: PlanePoint {
        PlanePoint(x: (centerX?.isFinite ?? false) ? centerX! : 0.5,
                   y: (centerY?.isFinite ?? false) ? centerY! : 0.5)
    }

    /// 補正が効くか(係数が 0 でない)。名前だけでは効かない。
    public var isActive: Bool { k1OrDefault != 0 || k2OrDefault != 0 }

    /// 歪み係数。中心からの距離 r の点は、r * (1 + k1 r² + k2 r⁴) の距離へ移る。
    func factor(r2: Double) -> Double {
        1 + k1OrDefault * r2 + k2OrDefault * r2 * r2
    }

    /// 点を歪ませる(歪みの無い点→歪んだ点)。係数が 0 のときはそのまま。
    public func distort(_ p: PlanePoint) -> PlanePoint? {
        guard p.isFinite else { return nil }
        guard isActive else { return p }
        let c = centerOrDefault
        let dx = p.x - c.x, dy = p.y - c.y
        let f = factor(r2: dx * dx + dy * dy)
        guard f.isFinite else { return nil }
        return PlanePoint(x: c.x + dx * f, y: c.y + dy * f)
    }

    /// 点の歪みを直す(歪んだ点→歪みの無い点)。不動点の繰り返しで解く。収束しなければ nil。
    public func undistort(_ p: PlanePoint) -> PlanePoint? {
        guard p.isFinite else { return nil }
        guard isActive else { return p }
        let c = centerOrDefault
        var q = p
        for _ in 0..<40 {
            let dx = p.x - c.x, dy = p.y - c.y
            let rx = q.x - c.x, ry = q.y - c.y
            let f = factor(r2: rx * rx + ry * ry)
            guard f.isFinite, abs(f) > 1e-9 else { return nil }
            let next = PlanePoint(x: c.x + dx / f, y: c.y + dy / f)
            guard next.isFinite else { return nil }
            let done = abs(next.x - q.x) < 1e-12 && abs(next.y - q.y) < 1e-12
            q = next
            if done { break }
        }
        // 係数が極端だと不動点の繰り返しが発散・振動する。歪ませて元の点に戻らなければ解けなかったものとして nil
        guard let back = distort(q), abs(back.x - p.x) < 1e-6, abs(back.y - p.y) < 1e-6 else { return nil }
        return q
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        profileName = l.string("profileName")
        k1 = l.double("k1")
        k2 = l.double("k2")
        centerX = l.double("centerX")
        centerY = l.double("centerY")
        extra = l.extra()
        for (key, ok) in [("k1", k1 != nil), ("k2", k2 != nil), ("centerX", centerX != nil), ("centerY", centerY != nil)] where !ok {
            if let raw: JSONValue = l.value(key) { extra[key] = raw }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra {
            if (k == "k1" && k1 != nil) || (k == "k2" && k2 != nil) || (k == "centerX" && centerX != nil) || (k == "centerY" && centerY != nil) { continue }
            try c.encode(v, forKey: AnyKey(k))
        }
        try c.encodeIfPresent(profileName, forKey: AnyKey("profileName"))
        try c.encodeIfPresent(k1, forKey: AnyKey("k1"))
        try c.encodeIfPresent(k2, forKey: AnyKey("k2"))
        try c.encodeIfPresent(centerX, forKey: AnyKey("centerX"))
        try c.encodeIfPresent(centerY, forKey: AnyKey("centerY"))
    }
}
