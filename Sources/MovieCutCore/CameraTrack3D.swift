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
    /// プロジェクト時刻(秒)。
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
            // 回転は要素ごとの線形補間では直交性が崩れるため、ここでは並進だけ補間し、
            // 回転は近い方のサンプルを使う(厳密な球面補間は統合時に決める)。
            let center = a.pose.center + (b.pose.center - a.pose.center) * t
            let rotation = t < 0.5 ? a.pose.rotation : b.pose.rotation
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
