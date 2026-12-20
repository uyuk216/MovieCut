import Foundation

// カメラトラッキング(3D解析)(第7波 項目9の仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: カメラトラッキング(3D解析)は無し(0件)。既存は矩形の追跡(`ObjectTrack`)と
//   平面トラッキング(`PlanarTrack`、第7波 項目4)のみで、3D のカメラ姿勢・3次元点は無い。
// - 考え方: 3D 解析の土台(型・保存形式・純粋ロジック)まで作る。ピンホールカメラモデル、
//   2 視点からの三角測量(中点法)、再投影誤差、カメラ姿勢の時系列。特徴点の検出・追跡
//   (Vision 等)と描画への配線は Claude の統合時に行う。平面トラッキングとは別物で、
//   こちらはカメラの動きそのものを 3D で復元する(被写体を貼る用途ではない)。
// - 座標: 画像は正規化座標(0〜1・左上原点、TrackRect と同じ)。カメラ空間は x が右・
//   y が下・z が前。焦点距離は画像幅(横)・画像高さ(縦)を 1 とした正規化値。
// - 文字まわりには触らない。

// MARK: - 3 次元ベクトル

/// 3 次元ベクトル。
public struct Vec3: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }

    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var normalized: Vec3 {
        let l = length
        guard l.isFinite, l > 0 else { return Vec3(x: 0, y: 0, z: 1) }
        return self / l
    }

    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(x: a.x * s, y: a.y * s, z: a.z * s) }
    public static func / (a: Vec3, s: Double) -> Vec3 { Vec3(x: a.x / s, y: a.y / s, z: a.z / s) }
    public static prefix func - (a: Vec3) -> Vec3 { Vec3(x: -a.x, y: -a.y, z: -a.z) }

    /// 内積。
    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
    /// 外積。
    public func cross(_ b: Vec3) -> Vec3 {
        Vec3(x: y * b.z - z * b.y, y: z * b.x - x * b.z, z: x * b.y - y * b.x)
    }
}

// MARK: - 3x3 行列

/// 3x3 行列(行優先の 9 要素)。回転行列に使う。
public struct Mat3: Codable, Equatable, Sendable {
    /// 行優先の 9 要素(必ず 9 件。足りなければ単位行列になる)。
    public var elements: [Double]

    public init(elements: [Double]) {
        if elements.count == 9 {
            self.elements = elements
        } else {
            self.elements = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        }
    }

    /// 復号も `init(elements:)` を通す。自動合成のままだと 9 件検査を飛ばし、壊れたファイルで添字がトラップする。
    private enum CodingKeys: String, CodingKey { case elements }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(elements: try values.decode([Double].self, forKey: .elements))
    }

    public init(rows: (Vec3, Vec3, Vec3)) {
        elements = [rows.0.x, rows.0.y, rows.0.z, rows.1.x, rows.1.y, rows.1.z, rows.2.x, rows.2.y, rows.2.z]
    }

    /// 単位行列。
    public static let identity = Mat3(elements: [1, 0, 0, 0, 1, 0, 0, 0, 1])

    public subscript(row: Int, col: Int) -> Double {
        get { elements[row * 3 + col] }
        set { elements[row * 3 + col] = newValue }
    }

    /// X 軸まわりの回転(ラジアン)。
    public static func rotationX(_ angle: Double) -> Mat3 {
        let c = cos(angle), s = sin(angle)
        return Mat3(rows: (Vec3(x: 1, y: 0, z: 0), Vec3(x: 0, y: c, z: -s), Vec3(x: 0, y: s, z: c)))
    }

    /// Y 軸まわりの回転(ラジアン)。
    public static func rotationY(_ angle: Double) -> Mat3 {
        let c = cos(angle), s = sin(angle)
        return Mat3(rows: (Vec3(x: c, y: 0, z: s), Vec3(x: 0, y: 1, z: 0), Vec3(x: -s, y: 0, z: c)))
    }

    /// Z 軸まわりの回転(ラジアン)。
    public static func rotationZ(_ angle: Double) -> Mat3 {
        let c = cos(angle), s = sin(angle)
        return Mat3(rows: (Vec3(x: c, y: -s, z: 0), Vec3(x: s, y: c, z: 0), Vec3(x: 0, y: 0, z: 1)))
    }

    /// 転置。
    public var transposed: Mat3 {
        Mat3(elements: [self[0, 0], self[1, 0], self[2, 0],
                        self[0, 1], self[1, 1], self[2, 1],
                        self[0, 2], self[1, 2], self[2, 2]])
    }

    /// 行列式。
    public var determinant: Double {
        self[0, 0] * (self[1, 1] * self[2, 2] - self[1, 2] * self[2, 1])
            - self[0, 1] * (self[1, 0] * self[2, 2] - self[1, 2] * self[2, 0])
            + self[0, 2] * (self[1, 0] * self[2, 1] - self[1, 1] * self[2, 0])
    }

    /// 逆行列。特異(行列式が 0 に近い)ときは nil。
    public var inverse: Mat3? {
        let det = determinant
        guard det.isFinite, abs(det) > 1e-12 else { return nil }
        let c00 = self[1, 1] * self[2, 2] - self[1, 2] * self[2, 1]
        let c01 = self[1, 2] * self[2, 0] - self[1, 0] * self[2, 2]
        let c02 = self[1, 0] * self[2, 1] - self[1, 1] * self[2, 0]
        let c10 = self[0, 2] * self[2, 1] - self[0, 1] * self[2, 2]
        let c11 = self[0, 0] * self[2, 2] - self[0, 2] * self[2, 0]
        let c12 = self[0, 1] * self[2, 0] - self[0, 0] * self[2, 1]
        let c20 = self[0, 1] * self[1, 2] - self[0, 2] * self[1, 1]
        let c21 = self[0, 2] * self[1, 0] - self[0, 0] * self[1, 2]
        let c22 = self[0, 0] * self[1, 1] - self[0, 1] * self[1, 0]
        return Mat3(elements: [c00 / det, c10 / det, c20 / det,
                               c01 / det, c11 / det, c21 / det,
                               c02 / det, c12 / det, c22 / det])
    }

    public static func * (a: Mat3, b: Mat3) -> Mat3 {
        var out = [Double](repeating: 0, count: 9)
        for r in 0..<3 {
            for c in 0..<3 {
                out[r * 3 + c] = a[r, 0] * b[0, c] + a[r, 1] * b[1, c] + a[r, 2] * b[2, c]
            }
        }
        return Mat3(elements: out)
    }

    public static func * (a: Mat3, v: Vec3) -> Vec3 {
        Vec3(x: a[0, 0] * v.x + a[0, 1] * v.y + a[0, 2] * v.z,
             y: a[1, 0] * v.x + a[1, 1] * v.y + a[1, 2] * v.z,
             z: a[2, 0] * v.x + a[2, 1] * v.y + a[2, 2] * v.z)
    }
}

// MARK: - クォータニオン(回転の球面補間)

/// 回転を表すクォータニオン(w, x, y, z)。保存形式には出さず、`Mat3` との
/// 相互変換と球面補間(slerp)だけに使う(フェーズ2-A、設計 round19 §3)。
public struct Quat: Equatable, Sendable {
    public var w: Double
    public var x: Double
    public var y: Double
    public var z: Double

    public init(w: Double, x: Double, y: Double, z: Double) {
        self.w = w; self.x = x; self.y = y; self.z = z
    }

    /// 単位クォータニオン(回転なし)。
    public static let identity = Quat(w: 1, x: 0, y: 0, z: 0)

    public var length: Double { (w * w + x * x + y * y + z * z).squareRoot() }

    /// 正規化したもの。ゼロノルム・非有限なら単位クォータニオンとして扱う。
    public var normalized: Quat {
        let l = length
        guard l.isFinite, l > 0 else { return .identity }
        return Quat(w: w / l, x: x / l, y: y / l, z: z / l)
    }

    /// 内積。
    public func dot(_ b: Quat) -> Double { w * b.w + x * b.x + y * b.y + z * b.z }

    public static prefix func - (q: Quat) -> Quat { Quat(w: -q.w, x: -q.x, y: -q.y, z: -q.z) }

    /// 回転行列から作る。推定由来の行列が完全な直交でない場合の保険として、
    /// 変換前に各要素を行・列ノルムの幾何平均で割って軽く正規化してから、
    /// トレースと各対角要素の最大値で分岐する標準形(Shepperd 系)で変換する
    /// (直交化そのものはしない)。分岐の同値時の優先順は w → x → y → z で固定する
    /// (Windows と同じ入力で同じ出力にするため)。
    public init(_ m: Mat3) {
        var e = m.elements
        var rowN = [Double](repeating: 0, count: 3)
        var colN = [Double](repeating: 0, count: 3)
        for i in 0..<3 {
            rowN[i] = (e[i * 3] * e[i * 3] + e[i * 3 + 1] * e[i * 3 + 1] + e[i * 3 + 2] * e[i * 3 + 2]).squareRoot()
            colN[i] = (e[i] * e[i] + e[i + 3] * e[i + 3] + e[i + 6] * e[i + 6]).squareRoot()
        }
        // 行・列ノルムが 0 や非有限の行列は回転として解釈できない(ゼロ行列・
        // 壊れた推定行列)。異常値は単位クォータニオンとして扱う。
        guard rowN.allSatisfy({ $0.isFinite && $0 > 0 }) && colN.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            self = .identity
            return
        }
        for r in 0..<3 {
            for c in 0..<3 {
                e[r * 3 + c] = e[r * 3 + c] / (rowN[r] * colN[c]).squareRoot()
            }
        }
        let m00 = e[0], m01 = e[1], m02 = e[2]
        let m10 = e[3], m11 = e[4], m12 = e[5]
        let m20 = e[6], m21 = e[7], m22 = e[8]
        let trace = m00 + m11 + m22
        let q: Quat
        if trace >= m00, trace >= m11, trace >= m22 {
            let s = max(trace + 1, 0).squareRoot() * 2  // s = 4w
            q = s > 0 ? Quat(w: 0.25 * s, x: (m21 - m12) / s, y: (m02 - m20) / s, z: (m10 - m01) / s) : .identity
        } else if m00 >= m11, m00 >= m22 {
            let s = max(1 + m00 - m11 - m22, 0).squareRoot() * 2  // s = 4x
            q = s > 0 ? Quat(w: (m21 - m12) / s, x: 0.25 * s, y: (m01 + m10) / s, z: (m02 + m20) / s) : .identity
        } else if m11 >= m22 {
            let s = max(1 + m11 - m00 - m22, 0).squareRoot() * 2  // s = 4y
            q = s > 0 ? Quat(w: (m02 - m20) / s, x: (m01 + m10) / s, y: 0.25 * s, z: (m12 + m21) / s) : .identity
        } else {
            let s = max(1 + m22 - m00 - m11, 0).squareRoot() * 2  // s = 4z
            q = s > 0 ? Quat(w: (m10 - m01) / s, x: (m02 + m20) / s, y: (m12 + m21) / s, z: 0.25 * s) : .identity
        }
        self = q.normalized
    }

    /// 回転行列に戻す(正規化してから標準式で戻す)。
    public var matrix: Mat3 {
        let q = normalized
        let (w, x, y, z) = (q.w, q.x, q.y, q.z)
        return Mat3(elements: [
            1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y),
            2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x),
            2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y),
        ])
    }

    /// 球面補間。規則(Windows と一致させる):
    /// 入力は最初に正規化し、内積が負なら片方を反転して最短路を取る。
    /// 内積が 0.9995 より大きければ線形補間＋正規化(nlerp)に倒し、
    /// それ以外は古典 slerp でつなぐ。
    public static func slerp(_ a: Quat, _ b: Quat, _ t: Double) -> Quat {
        let qa = a.normalized
        var qb = b.normalized
        var dot = qa.dot(qb)
        if dot < 0 {
            qb = -qb
            dot = -dot
        }
        if dot > 0.9995 {
            return Quat(w: qa.w + (qb.w - qa.w) * t,
                        x: qa.x + (qb.x - qa.x) * t,
                        y: qa.y + (qb.y - qa.y) * t,
                        z: qa.z + (qb.z - qa.z) * t).normalized
        }
        let omega = acos(min(max(dot, -1), 1))
        let sinOmega = sin(omega)
        let ka = sin((1 - t) * omega) / sinOmega
        let kb = sin(t * omega) / sinOmega
        return Quat(w: ka * qa.w + kb * qb.w,
                    x: ka * qa.x + kb * qb.x,
                    y: ka * qa.y + kb * qb.y,
                    z: ka * qa.z + kb * qb.z)
    }
}

// MARK: - カメラモデル

/// ピンホールカメラの内部パラメータ。焦点距離は正規化値(画像幅・高さを 1 とする)。
public struct CameraIntrinsics: Codable, Equatable, Sendable {
    /// 横の焦点距離(画像幅を 1 とする)。既定 1.0。
    public var fx: Double
    /// 縦の焦点距離(画像高さを 1 とする)。既定 1.0。
    public var fy: Double
    /// 主点(0...1)。既定は画面中央 (0.5, 0.5)。
    public var cx: Double
    public var cy: Double

    public init(fx: Double = 1.0, fy: Double = 1.0, cx: Double = 0.5, cy: Double = 0.5) {
        self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy
    }

    /// 有効か(焦点距離が正で有限、主点が有限)。
    public var isValid: Bool {
        fx.isFinite && fy.isFinite && fx > 0 && fy > 0 && cx.isFinite && cy.isFinite
    }

    /// カメラ空間の点 → 正規化画像座標。カメラの後ろ(z <= 0)なら nil。
    public func project(_ p: Vec3) -> PlanePoint? {
        guard p.z > 0 else { return nil }
        return PlanePoint(x: cx + fx * p.x / p.z, y: cy + fy * p.y / p.z)
    }

    /// 正規化画像座標 → カメラ空間の光線方向(正規化済み)。
    public func rayDirection(for point: PlanePoint) -> Vec3 {
        Vec3(x: (point.x - cx) / fx, y: (point.y - cy) / fy, z: 1).normalized
    }
}

/// カメラの姿勢。`rotation` はカメラ→ワールドの回転、`center` はワールド座標でのカメラ中心。
public struct CameraPose: Codable, Equatable, Sendable {
    public var rotation: Mat3
    public var center: Vec3

    public init(rotation: Mat3 = .identity, center: Vec3 = Vec3(x: 0, y: 0, z: 0)) {
        self.rotation = rotation; self.center = center
    }

    /// ワールド座標の点 → カメラ空間の点。
    public func toCameraSpace(_ p: Vec3) -> Vec3 {
        rotation.transposed * (p - center)
    }

    /// 画像座標の光線をワールド空間の方向にする(正規化済み)。
    public func worldRayDirection(for point: PlanePoint, intrinsics: CameraIntrinsics) -> Vec3 {
        (rotation * intrinsics.rayDirection(for: point)).normalized
    }

    /// ワールド座標の点 → 正規化画像座標。カメラの後ろなら nil。
    public func project(_ p: Vec3, intrinsics: CameraIntrinsics) -> PlanePoint? {
        intrinsics.project(toCameraSpace(p))
    }
}

/// 時刻ごとのカメラ姿勢。
public struct CameraPoseSample: Codable, Equatable, Sendable {
    /// カメラクリップ内相対時刻(秒。フェーズ1で確定)。
    public var time: Double
    public var pose: CameraPose

    public init(time: Double, pose: CameraPose) { self.time = time; self.pose = pose }

    public var isFinite: Bool { time.isFinite && pose.center.isFinite && pose.rotation.elements.allSatisfy { $0.isFinite } }
}

/// 復元した 3 次元点 1 件。観測は 2 視点以上の画像座標で持つ。
public struct CameraTrackPoint: Codable, Equatable, Sendable {
    /// 点の識別子(特徴点の番号など)。
    public var id: String
    /// ワールド座標での位置。
    public var position: Vec3
    /// 最初に観測された時刻(秒)。未設定は nil。
    public var firstSeen: Double?
    /// 最後に観測された時刻(秒)。未設定は nil。
    public var lastSeen: Double?

    public init(id: String, position: Vec3, firstSeen: Double? = nil, lastSeen: Double? = nil) {
        self.id = id; self.position = position; self.firstSeen = firstSeen; self.lastSeen = lastSeen
    }

    public var isFinite: Bool {
        position.isFinite && (firstSeen?.isFinite ?? true) && (lastSeen?.isFinite ?? true)
    }
}

// MARK: - 3D カメラトラック

/// クリップの 3D カメラトラック。カメラ姿勢の時系列と復元した 3 次元点の集合。
public struct CameraTrack3D: Codable, Equatable, Sendable {
    /// 内部パラメータ。未設定のときは既定(fx=fy=1、主点は中央)。
    public var intrinsics: CameraIntrinsics = CameraIntrinsics()
    /// 時刻ごとのカメラ姿勢(時刻の昇順)。
    public var poses: [CameraPoseSample] = []
    /// 復元した 3 次元点。
    public var points: [CameraTrackPoint] = []
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["intrinsics", "poses", "points"]

    public init() {}
    public init(intrinsics: CameraIntrinsics = CameraIntrinsics(), poses: [CameraPoseSample] = [], points: [CameraTrackPoint] = []) {
        self.intrinsics = intrinsics; self.poses = poses; self.points = points
    }

    /// 有効なサンプルがあるか(姿勢が 2 件以上・点が 1 件以上・すべて有限・内部パラメータが有効)。
    /// 三角測量には 2 視点が要るため、姿勢が 1 件だけのものは未設定と同じ扱いにする。
    public var hasValidSamples: Bool {
        intrinsics.isValid && poses.count >= 2 && !points.isEmpty
            && poses.allSatisfy { $0.isFinite } && points.allSatisfy { $0.isFinite }
    }

    /// 範囲に収めたもの(時刻は 0 以上、姿勢は時刻の昇順、焦点距離は正)。
    public var normalized: CameraTrack3D {
        var out = self
        out.intrinsics.fx = intrinsics.fx.isFinite && intrinsics.fx > 0 ? intrinsics.fx : 1.0
        out.intrinsics.fy = intrinsics.fy.isFinite && intrinsics.fy > 0 ? intrinsics.fy : 1.0
        out.intrinsics.cx = intrinsics.cx.isFinite ? min(max(intrinsics.cx, 0), 1) : 0.5
        out.intrinsics.cy = intrinsics.cy.isFinite ? min(max(intrinsics.cy, 0), 1) : 0.5
        out.poses = poses.filter { $0.isFinite && $0.time >= 0 }.sorted { $0.time < $1.time }
        out.points = points.filter { $0.isFinite }
        return out
    }

    /// 指定した時刻の姿勢(前後のサンプルを線形補間。範囲外は端で止める)。無ければ nil。
    public func pose(at time: Double) -> CameraPose? {
        guard poses.count >= 2, time.isFinite else { return poses.first?.pose }
        if time <= poses.first!.time { return poses.first!.pose }
        if time >= poses.last!.time { return poses.last!.pose }
        for i in 0..<(poses.count - 1) {
            let a = poses[i], b = poses[i + 1]
            guard time >= a.time, time <= b.time else { continue }
            let span = b.time - a.time
            guard span > 0 else { return a.pose }
            let t = (time - a.time) / span
            // 並進は線形補間、回転はクォータニオンの球面補間で滑らかにつなぐ
            // (フェーズ2-A。保存形式は従来どおり Mat3 のまま)。
            let center = a.pose.center + (b.pose.center - a.pose.center) * t
            // 回転が両サンプルで同一なら、変換を経由せずそのまま返す(従来と完全一致させる)
            let rotation = a.pose.rotation == b.pose.rotation
                ? a.pose.rotation
                : Quat.slerp(Quat(a.pose.rotation), Quat(b.pose.rotation), t).matrix
            return CameraPose(rotation: rotation, center: center)
        }
        return poses.last!.pose
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        let i: CameraIntrinsics? = l.value("intrinsics")
        let ps: [CameraPoseSample]? = l.value("poses")
        let pts: [CameraTrackPoint]? = l.value("points")
        intrinsics = i ?? CameraIntrinsics()
        poses = ps ?? []
        points = pts ?? []
        extra = l.extra()
        // 型が違って読めなかった項目は捨てずに extra へ退避する(Clip 側が、退避があるときは生の値ごと書き戻す)
        for (key, ok) in [("intrinsics", i != nil), ("poses", ps != nil), ("points", pts != nil)] where !ok {
            if let raw: JSONValue = l.value(key) { extra[key] = raw }
        }
    }

    /// 読めずに退避した項目があるか(あれば Clip は読めた部分で上書きせず、生の値をそのまま書き戻す)。
    var hasUnreadableKeys: Bool { extra.keys.contains { Self.knownKeys.contains($0) } }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra where !Self.knownKeys.contains(k) { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(intrinsics, forKey: AnyKey("intrinsics"))
        try c.encode(poses, forKey: AnyKey("poses"))
        try c.encode(points, forKey: AnyKey("points"))
    }
}

// MARK: - 純粋関数(三角測量・再投影誤差)

/// 3D カメラトラックの純粋関数。特徴点の検出・追跡はここには無い(統合時に Vision 等で足す)。
public enum CameraTrackMath {
    /// 2 視点の観測から 3 次元点を三角測量する(中点法: 2 本の光線の最接近点の中点)。
    /// 光線がほぼ平行・点がどちらかのカメラの後ろになるときは nil。
    public static func triangulate(poseA: CameraPose, pointA: PlanePoint,
                                   poseB: CameraPose, pointB: PlanePoint,
                                   intrinsics: CameraIntrinsics) -> Vec3? {
        guard intrinsics.isValid else { return nil }
        let c1 = poseA.center, c2 = poseB.center
        let d1 = poseA.worldRayDirection(for: pointA, intrinsics: intrinsics)
        let d2 = poseB.worldRayDirection(for: pointB, intrinsics: intrinsics)
        // 最接近点: C1 + t*d1 と C2 + s*d2。2x2 連立で解く
        let w0 = c1 - c2
        let a = d1.dot(d1), b = d1.dot(d2), c = d2.dot(d2)
        let d = d1.dot(w0), e = d2.dot(w0)
        let denom = a * c - b * b
        // 単位ベクトル同士なので denom = sin²(視差角)。視差が約 0.002° 未満の光線は平行とみなす(奥行きが不定)
        guard denom.isFinite, abs(denom) > 1e-9 else { return nil }
        let t = (b * e - c * d) / denom
        let s = (a * e - b * d) / denom
        guard t.isFinite, s.isFinite, t > 0, s > 0 else { return nil }
        let p1 = c1 + d1 * t
        let p2 = c2 + d2 * s
        let mid = (p1 + p2) * 0.5
        // 復元した点が両カメラの前にあること(cheirality)。後ろなら棄てる
        guard poseA.toCameraSpace(mid).z > 0, poseB.toCameraSpace(mid).z > 0 else { return nil }
        return mid
    }

    /// 再投影誤差: 3 次元点を画像へ戻した位置と観測のずれ(正規化座標の距離)。
    /// カメラの後ろなら nil。
    public static func reprojectionError(point3D: Vec3, pose: CameraPose,
                                         observed: PlanePoint, intrinsics: CameraIntrinsics) -> Double? {
        guard let projected = pose.project(point3D, intrinsics: intrinsics) else { return nil }
        let dx = projected.x - observed.x, dy = projected.y - observed.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// 複数視点での平均再投影誤差。1 件でも後ろになるときは nil。
    public static func meanReprojectionError(point3D: Vec3,
                                             observations: [(pose: CameraPose, observed: PlanePoint)],
                                             intrinsics: CameraIntrinsics) -> Double? {
        guard !observations.isEmpty else { return nil }
        var sum = 0.0
        for o in observations {
            guard let e = reprojectionError(point3D: point3D, pose: o.pose, observed: o.observed, intrinsics: intrinsics) else { return nil }
            sum += e
        }
        return sum / Double(observations.count)
    }
}
