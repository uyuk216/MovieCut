import Foundation

// カメラトラッキング(3D解析) フェーズ 0 の姿勢・点群推定。
// - 役割: CameraTrack3D の投影・三角測量を使い、特徴点の観測列からカメラの動きを復元する。
// - 段階: 特徴点の検出・追跡と描画の間を担う。合成観測で推定単体を検証する。
// - 座標: 画像は左上原点の正規化座標(0〜1)。カメラ空間は x が右・y が下・z が前。
//   姿勢の回転はカメラから世界への変換で、復元の絶対スケールは不定。
// - 基線不足／平面退化などの失敗分類を保証する観測ノイズは、正規化座標で σ≈0.001 まで。
//   σ=0.002 級でも検証した退化ケースで誤成功はないが、理由が .qualityInsufficient になる場合がある。

/// 同一の特徴点 ID を複数の時刻にわたって追跡した観測の 1 件。
public struct CameraObservation: Codable, Equatable, Sendable {
    /// 観測時刻（秒）。
    public var time: Double
    /// フレーム間で共通の特徴点 ID。
    public var pointId: String
    /// 左上原点の正規化画像座標。
    public var point: PlanePoint
    /// 時刻、特徴点 ID、画像座標から観測を作る。
    public init(time: Double, pointId: String, point: PlanePoint) { self.time = time; self.pointId = pointId; self.point = point }
}

/// カメラの復元を完了できなかった理由。
public enum CameraEstimationFailure: Equatable, Sendable {
    /// 特徴が少ない。
    case insufficientFeatures
    /// カメラがほぼ静止／純回転で基線が取れない。
    case insufficientBaseline
    /// 平面シーンの退化。
    case planarDegenerate
    /// インライア率が低い。
    case tooManyMovingSubjects
    /// 品質ライン未満。
    case qualityInsufficient
}

/// 推定結果の品質と復元規模。
public struct CameraEstimationReport: Equatable, Sendable {
    /// 復元できた観測の再投影誤差の中央値（正規化画像座標）。
    public var medianReprojectionError: Double
    /// 全観測に占める再投影誤差 0.003 未満の割合。
    public var inlierRatio: Double
    /// 入力時刻のうち姿勢を復元できた割合。
    public var poseCoverage: Double
    /// 複数の観測で検証した出力点数。
    public var pointCount: Int
    /// 復元した姿勢の数。
    public var poseCount: Int
}

/// カメラ推定の成否。
public enum CameraEstimationResult: Sendable {
    /// 復元したカメラ軌跡と点群、および品質指標。
    case success(track: CameraTrack3D, report: CameraEstimationReport)
    /// 復元を採用できなかった理由。
    case failure(CameraEstimationFailure)
}

/// 既知の内部パラメータを使う多視点カメラ推定器。
public enum CameraEstimator {
    /// 特徴点の観測列から、初期ペアの基線長を 1 とした姿勢と点群を推定する。
    public static func estimate(observations: [CameraObservation], intrinsics: CameraIntrinsics) -> CameraEstimationResult {
        var groups = [Double: [String: PlanePoint]]()
        var ids = Set<String>()
        for o in observations where o.time.isFinite && o.time >= 0 && o.point.x.isFinite && o.point.y.isFinite {
            groups[o.time, default: [:]][o.pointId] = o.point
            ids.insert(o.pointId)
        }
        guard ids.count >= 20, groups.count >= 2 else { return .failure(.insufficientFeatures) }
        guard intrinsics.isValid else { return .failure(.qualityInsufficient) }
        let times = groups.keys.sorted()
        let frames = times.map { groups[$0]! }
        return Reconstruction(k: intrinsics, times: times, frames: frames).run()
    }
}

private let cutoff = 0.003
private let zero = Vec3(x: 0, y: 0, z: 0)

private struct EstimationRNG {
    var state: UInt64 = 0x243f6a8885a308d3

    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    mutating func nextDouble() -> Double {
        Double(nextUInt64() >> 11) / 9007199254740992.0
    }
}

private func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return .infinity }
    let a = values.sorted()
    return a[(a.count - 1) / 2] * 0.5 + a[a.count / 2] * 0.5
}

private func bearing(_ p: PlanePoint, _ k: CameraIntrinsics) -> Vec3 {
    Vec3(x: (p.x - k.cx) / k.fx, y: (p.y - k.cy) / k.fy, z: 1)
}

private func skew(_ v: Vec3) -> Mat3 {
    Mat3(elements: [0,-v.z,v.y, v.z,0,-v.x, -v.y,v.x,0])
}

private func rotationStep(_ v: Vec3) -> Mat3 {
    let t = v.length, a = skew(v)
    let b = a * a
    let s = t < 1e-7 ? 1 : sin(t) / t
    let c = t < 1e-7 ? 0.5 : (1 - cos(t)) / (t * t)
    var r = Mat3.identity
    for i in 0..<9 { r.elements[i] += s * a.elements[i] + c * b.elements[i] }
    return r
}

// MARK: - 巡回 Jacobi 法

private func jacobi(_ a: Double, _ b: Double, _ d: Double) -> (Double, Double) {
    let tau = (d - a) / (2 * b)
    let t = (tau < 0 ? -1.0 : 1.0) / (abs(tau) + hypot(1, tau))
    let c = 1 / sqrt(1 + t * t)
    return (c, t * c)
}

// DLT の各行を足し込み、AᵀA の最小固有値に対応する列を取る。
private func nullVector(_ rows: [[Double]]) -> [Double]? {
    guard let n = rows.first?.count else { return nil }
    var a = [Double](repeating: 0, count: n*n)
    var v = a
    for row in rows {
        for i in 0..<n {
            for j in i..<n { a[i*n+j] += row[i] * row[j] }
        }
    }
    var scale = 0.0
    for i in 0..<n {
        v[i*n+i] = 1
        scale = max(scale, a[i*n+i])
        for j in 0..<i { a[i*n+j] = a[j*n+i] }
    }
    guard scale > 0, a.allSatisfy({ $0.isFinite }) else { return nil }
    for _ in 0..<64 {
        var changed = false
        for p in 0..<n {
            for q in (p+1)..<n {
                let b = a[p*n+q]
                if abs(b) <= scale * 1e-16 { continue }
                changed = true
                let (c,s) = jacobi(a[p*n+p], b, a[q*n+q])
                a[p*n+p] -= b*s/c
                a[q*n+q] += b*s/c
                a[p*n+q] = 0
                a[q*n+p] = 0
                for i in 0..<n {
                    let x = v[i*n+p], y = v[i*n+q]
                    v[i*n+p] = c*x - s*y
                    v[i*n+q] = s*x + c*y
                    if i == p || i == q { continue }
                    let u = a[i*n+p], w = a[i*n+q]
                    a[i*n+p] = c*u - s*w
                    a[p*n+i] = a[i*n+p]
                    a[i*n+q] = s*u + c*w
                    a[q*n+i] = a[i*n+q]
                }
            }
        }
        if !changed { break }
    }
    let j = (0..<n).min { a[$0*n+$0] < a[$1*n+$1] }!
    return (0..<n).map { v[$0*n+j] }
}

// 片側 Jacobi 法。階数 2 でも最後の列を外積で補えるようにする。
private func svd(_ m: Mat3) -> (u: Mat3, v: Mat3)? {
    func columns(_ a: Mat3) -> [Vec3] {
        (0..<3).map { Vec3(x: a[0,$0], y: a[1,$0], z: a[2,$0]) }
    }
    var a = columns(m), v = columns(.identity)
    for _ in 0..<32 {
        var changed = false
        for (i,j) in [(0,1),(0,2),(1,2)] {
            let b = a[i].dot(a[j])
            if abs(b) <= 1e-15 * a[i].length * a[j].length { continue }
            changed = true
            let (c,s) = jacobi(a[i].dot(a[i]), b, a[j].dot(a[j]))
            let x = a[i], y = v[i]
            a[i] = x*c - a[j]*s
            a[j] = x*s + a[j]*c
            v[i] = y*c - v[j]*s
            v[j] = y*s + v[j]*c
        }
        if !changed { break }
    }
    let order = (0..<3).sorted { a[$0].length > a[$1].length }
    let i = order[0], j = order[1], k = order[2]
    let d = Vec3(x: a[i].length, y: a[j].length, z: a[k].length)
    guard d.isFinite, d.y > d.x * 1e-12 else { return nil }
    let x = a[i].normalized, y = a[j].normalized
    var z = x.cross(y).normalized
    if z.dot(a[k]) < 0 { z = -z }
    return (Mat3(rows: (x,y,z)).transposed, Mat3(rows: (v[i],v[j],v[k])).transposed)
}

// MARK: - 対応点からの推定

private func consensus<Model>(_ count: Int, sample: Int, keepBest: Bool = false,
                              fit: ([Int]) -> Model?, error: (Model, Int) -> Double) -> (Model, [Int])? {
    guard count >= sample else { return nil }
    var rng = EstimationRNG()
    var pool = Array(0..<count)
    var best = [Int](), loss = Double.infinity
    var model: Model?
    for _ in 0..<512 {
        for i in 0..<sample {
            let j = i + Int(rng.nextDouble() * Double(count - i))
            pool.swapAt(i,j)
        }
        guard let m = fit(Array(pool.prefix(sample))) else { continue }
        var indices = [Int](), sum = 0.0
        for i in 0..<count {
            let e = error(m,i)
            if e < cutoff { indices.append(i); sum += e*e }
        }
        if indices.count > best.count || (indices.count == best.count && sum < loss) {
            best = indices
            loss = sum
            model = m
        }
    }
    guard let original = model, best.count >= sample else { return nil }
    let refined = fit(best) ?? original
    let updated = (0..<count).filter { error(refined,$0) < cutoff }
    // PnP では再推定で支持点が減ったときに元の姿勢から LM を始める。
    if keepBest && updated.count < best.count { return (original,best) }
    return (refined,updated)
}

private func normalization(_ points: [Vec3]) -> Mat3? {
    let mean = points.reduce(zero,+) / Double(points.count)
    let distance = points.reduce(0.0) { $0 + ($1 - mean).length } / Double(points.count)
    guard distance.isFinite, distance > 1e-12 else { return nil }
    let s = sqrt(2.0) / distance
    return Mat3(elements: [s,0,-s*mean.x, 0,s,-s*mean.y, 0,0,1])
}

private func twoView(_ a: [Vec3], _ b: [Vec3], planar: Bool) -> (Mat3,[Int])? {
    func fit(_ ids: [Int]) -> Mat3? {
        guard let t = normalization(ids.map { a[$0] }),
              let u = normalization(ids.map { b[$0] }) else { return nil }
        var rows = [[Double]]()
        for i in ids {
            let p = t * a[i], q = u * b[i]
            let x = p.x, y = p.y, r = q.x, s = q.y
            if planar {
                rows.append([x,y,1,0,0,0,-r*x,-r*y,-r])
                rows.append([0,0,0,x,y,1,-s*x,-s*y,-s])
            } else {
                rows.append([r*x,r*y,r,s*x,s*y,s,x,y,1])
            }
        }
        guard let h = nullVector(rows) else { return nil }
        let m = Mat3(elements: h)
        if planar {
            guard let inv = u.inverse else { return nil }
            return inv * m * t
        }
        return u.transposed * m * t
    }
    return consensus(a.count, sample: planar ? 4 : 8, fit: fit) { m,i in
        let q = m * a[i]
        if planar { return hypot(q.x/q.z - b[i].x, q.y/q.z - b[i].y) }
        let p = m.transposed * b[i]
        let norm = sqrt(p.x*p.x + p.y*p.y + q.x*q.x + q.y*q.y)
        return abs(b[i].dot(q)) / norm
    }
}

// MARK: - 姿勢・点の同時調整

private struct Sight {
    let camera: Int
    let pixel: PlanePoint
}

private struct Landmark {
    var position: Vec3
    var sights: [Sight]
}

private func solve(_ matrix: [Double], _ rhs: [Double]) -> [Double]? {
    var a = matrix, b = rhs
    let n = b.count
    for i in 0..<n {
        var p = i
        for j in (i+1)..<n where abs(a[j*n+i]) > abs(a[p*n+i]) { p = j }
        guard abs(a[p*n+i]) > 1e-20 else { return nil }
        if p != i {
            for j in i..<n { a.swapAt(i*n+j,p*n+j) }
            b.swapAt(i,p)
        }
        for j in (i+1)..<n {
            let f = a[j*n+i] / a[i*n+i]
            if f == 0 { continue }
            for k in (i+1)..<n { a[j*n+k] -= f * a[i*n+k] }
            b[j] -= f*b[i]
        }
    }
    for i in (0..<n).reversed() {
        for j in (i+1)..<n { b[i] -= a[i*n+j]*b[j] }
        b[i] /= a[i*n+i]
    }
    return b.allSatisfy { $0.isFinite } ? b : nil
}

private struct PointBlock {
    var inverse: Mat3
    var rhs: Vec3
    var cross: [(Int, Vec3)]
}

private struct BundleAdjuster {
    let k: CameraIntrinsics
    var poses: [CameraPose]
    var points: [Landmark]

    // 設計メモ外の実装判断。大外れの影響を抑えるため、現姿勢で誤差 0.01 以上の
    // 観測は step と cost の双方から除外する。
    // 単一姿勢のときは点を固定する。同時調整では初期ペアの先頭を固定する。
    func step(_ lambda: Double) -> BundleAdjuster? {
        let joint = poses.count > 1
        let first = joint ? 1 : 0
        let n = 6 * (poses.count - first)
        var h = [Double](repeating: 0, count: n*n)
        var b = [Double](repeating: 0, count: n)
        var blocks = [PointBlock?]()
        for point in points {
            var d = Mat3(elements: Array(repeating: 0, count: 9))
            var rhs = zero
            var cross = [(Int,Vec3)]()
            for sight in point.sights {
                let pose = poses[sight.camera]
                let offset = point.position - pose.center
                let q = pose.rotation.transposed * offset
                guard let p = k.project(q) else { continue }
                let dx = p.x - sight.pixel.x, dy = p.y - sight.pixel.y
                let e = hypot(dx,dy)
                guard e < 0.01 else { continue }
                let weight = e > cutoff ? cutoff / e : 1
                let gx = pose.rotation * Vec3(x: k.fx/q.z, y: 0, z: (k.cx-p.x)/q.z)
                let gy = pose.rotation * Vec3(x: 0, y: k.fy/q.z, z: (k.cy-p.y)/q.z)
                if joint {
                    rhs = rhs - (gx*dx + gy*dy)*weight
                    let rows = [gx.x,gx.y,gx.z]
                    let cols = [gy.x,gy.y,gy.z]
                    for i in 0..<3 {
                        for j in 0..<3 { d[i,j] += weight*(rows[i]*rows[j] + cols[i]*cols[j]) }
                    }
                }
                if sight.camera < first { continue }
                // 左からの回転増分では、点の勾配に右から [X-C]× が掛かる。
                let rx = gx.cross(offset), ry = gy.cross(offset)
                let x = [rx.x,rx.y,rx.z,-gx.x,-gx.y,-gx.z]
                let y = [ry.x,ry.y,ry.z,-gy.x,-gy.y,-gy.z]
                let base = 6 * (sight.camera - first)
                for i in 0..<6 {
                    let r = base+i
                    b[r] -= weight*(x[i]*dx + y[i]*dy)
                    for j in 0..<6 { h[r*n+base+j] += weight*(x[i]*x[j] + y[i]*y[j]) }
                    if joint { cross.append((r,(gx*x[i] + gy*y[i])*weight)) }
                }
            }
            if !joint { continue }
            // 行列式の絶対値による誤判定を避けるため、逆行列を求める前に大きさを揃える。
            for i in 0..<3 { d[i,i] += lambda }
            let scale = max(d[0,0],d[1,1],d[2,2])
            guard let scaled = Mat3(elements: d.elements.map { $0 / scale }).inverse else {
                // この点だけ固定し、姿勢の項と点の添字は維持する。
                blocks.append(nil)
                continue
            }
            let inv = Mat3(elements: scaled.elements.map { $0 / scale })
            blocks.append(PointBlock(inverse: inv, rhs: rhs, cross: cross))
            // Schur 補行列。観測のある姿勢どうしだけを結ぶ。
            for (i,row) in cross {
                let v = inv * row
                b[i] -= v.dot(rhs)
                for (j,col) in cross { h[i*n+j] -= v.dot(col) }
            }
        }
        for i in 0..<n { h[i*n+i] += lambda }
        guard let delta = solve(h,b) else { return nil }
        var next = self
        for i in first..<poses.count {
            let j = 6*(i-first)
            let w = Vec3(x: delta[j], y: delta[j+1], z: delta[j+2])
            let t = Vec3(x: delta[j+3], y: delta[j+4], z: delta[j+5])
            next.poses[i] = CameraPose(rotation: rotationStep(w) * poses[i].rotation, center: poses[i].center + t)
        }
        if joint {
            // 初期ペアは配列の先頭に残す。先頭の中心は常に原点。
            let length = next.poses[1].center.length
            guard length.isFinite, length > 1e-12 else { return nil }
            for i in next.poses.indices { next.poses[i].center = next.poses[i].center / length }
            for (i,block) in blocks.enumerated() {
                guard let block = block else {
                    next.points[i].position = points[i].position / length
                    continue
                }
                var r = block.rhs
                for (j,v) in block.cross { r = r - v*delta[j] }
                next.points[i].position = (points[i].position + block.inverse*r) / length
                if !next.points[i].position.isFinite { return nil }
            }
        }
        guard next.poses.allSatisfy({ $0.center.isFinite && $0.rotation.elements.allSatisfy(\.isFinite) }) else { return nil }
        return next
    }

    // 採否は同じ観測集合で比べる。背面へ逃げた点を改善として数えない。
    func cost(against trial: BundleAdjuster) -> (Double,Double) {
        func huber(_ e: Double) -> Double {
            e <= cutoff ? e*e/2 : cutoff*(e - cutoff/2)
        }
        var old = 0.0, new = 0.0
        for (i,p) in points.enumerated() {
            for s in p.sights {
                guard let e = CameraTrackMath.reprojectionError(point3D: p.position, pose: poses[s.camera],
                    observed: s.pixel, intrinsics: k), e < 0.01 else { continue }
                guard let f = CameraTrackMath.reprojectionError(point3D: trial.points[i].position,
                    pose: trial.poses[s.camera], observed: s.pixel, intrinsics: k) else { return (old,.infinity) }
                old += huber(e)
                new += huber(f)
            }
        }
        return (old,new)
    }

    mutating func optimize() {
        var lambda = 1e-4
        for _ in 0..<(poses.count == 1 ? 20 : 30) {
            guard let trial = step(lambda) else { lambda *= 10; continue }
            let (old,new) = cost(against: trial)
            if new.isFinite && old < 1e-25 { break }
            if !new.isFinite || new >= old { lambda *= 10; continue }
            self = trial
            if old-new < old*1e-9 { break }
            lambda = max(1e-12,lambda/3)
        }
    }
}

// MARK: - 既知の点群からの姿勢

private func pnp(_ points: [Landmark], _ k: CameraIntrinsics) -> CameraPose? {
    let rays = points.map { bearing($0.sights[0].pixel,k) }
    func fit(_ ids: [Int]) -> CameraPose? {
        let mean = ids.reduce(zero) { $0 + points[$1].position } / Double(ids.count)
        let scale = ids.reduce(0.0) { $0 + (points[$1].position - mean).length } / Double(ids.count)
        guard scale.isFinite, scale > 1e-12 else { return nil }
        var rows = [[Double]]()
        for i in ids {
            let p = (points[i].position - mean) / scale
            let x = p.x, y = p.y, z = p.z, u = rays[i].x, v = rays[i].y
            rows.append([x,y,z,1,0,0,0,0,-u*x,-u*y,-u*z,-u])
            rows.append([0,0,0,0,x,y,z,1,-v*x,-v*y,-v*z,-v])
        }
        guard let a = nullVector(rows) else { return nil }
        let x = Vec3(x: a[0], y: a[1], z: a[2])
        let y = Vec3(x: a[4], y: a[5], z: a[6])
        let z = Vec3(x: a[8], y: a[9], z: a[10])
        let m = Mat3(rows: (x,y,z))
        let norm = (x.length + y.length + z.length) / 3
        let factor = (m.determinant < 0 ? -1.0 : 1.0) / norm
        var r = Mat3(elements: m.elements.map { $0 * factor })
        guard let inv = r.inverse else { return nil }
        let t = Vec3(x: a[3], y: a[7], z: a[11]) * factor
        let center = mean - (inv*t)*scale
        for _ in 0..<20 {
            guard let it = r.inverse?.transposed else { return nil }
            var change = 0.0
            for i in 0..<9 {
                let diff = (it.elements[i] - r.elements[i])/2
                r.elements[i] += diff
                change = max(change,abs(diff))
            }
            if change < 1e-12 { break }
        }
        guard center.isFinite, abs(r.determinant - 1) < 1e-7 else { return nil }
        return CameraPose(rotation: r.transposed, center: center)
    }
    func error(_ pose: CameraPose, _ i: Int) -> Double {
        CameraTrackMath.reprojectionError(point3D: points[i].position, pose: pose,
            observed: points[i].sights[0].pixel, intrinsics: k) ?? .infinity
    }
    guard let (pose,_) = consensus(points.count, sample: 6, keepBest: true, fit: fit, error: error) else { return nil }
    var bundle = BundleAdjuster(k: k, poses: [pose], points: points)
    bundle.optimize()
    let result = bundle.poses[0]
    let count = points.indices.filter { error(result,$0) < cutoff }.count
    return count >= 12 && count*2 >= points.count ? result : nil
}

// MARK: - 2 視点初期化と増分復元

private struct Seed {
    let a: Int
    let b: Int
    var pose = CameraPose()
    var points = [String: Vec3]()
    var error = Double.infinity
    var parallax = 0.0
    var eInlierRatio = 0.0
    var planar = false
    var rotationLike = false
}

private struct Reconstruction {
    let k: CameraIntrinsics
    let times: [Double]
    let frames: [[String: PlanePoint]]

    func initialize(_ a: Int, _ b: Int, _ ids: [String]) -> Seed {
        let p = ids.map { frames[a][$0]! }
        let q = ids.map { frames[b][$0]! }
        let x = p.map { bearing($0,k) }, y = q.map { bearing($0,k) }
        var best = Seed(a: a, b: b)
        let origin = CameraPose()
        var eCount = 0
        let consensus = twoView(x,y,planar: false)
        // 退化時は E の特異値を揃えると支持点が変わるため、分類には RANSAC の支持率を使う。
        best.eInlierRatio = Double(consensus?.1.count ?? 0) / Double(ids.count)
        if let (raw,_) = consensus, let parts = svd(raw) {
            // 第 3 列は射影後の E に寄与しない。符号を揃えて回転の行列式を正にする。
            var u = parts.u
            let vt = parts.v.transposed
            if u.determinant * vt.determinant < 0 {
                for i in 0..<3 { u[i,2] = -u[i,2] }
            }
            let e = u * Mat3(elements: [1,0,0,0,1,0,0,0,0]) * vt
            let inliers = ids.indices.filter { i in
                let l = e * x[i], r = e.transposed * y[i]
                let norm = sqrt(l.x*l.x + l.y*l.y + r.x*r.x + r.y*r.y)
                return abs(y[i].dot(l)) < cutoff * norm
            }
            eCount = inliers.count
            let w = Mat3(elements: [0,-1,0,1,0,0,0,0,1])
            let t = Vec3(x: u[0,2], y: u[1,2], z: u[2,2])
            for turn in [w,w.transposed] {
                let rotation = (u * turn * vt).transposed
                for direction in [t,-t] {
                    let pose = CameraPose(rotation: rotation, center: -(rotation * direction))
                    var points = [String: Vec3]()
                    var errors = [Double](), angles = [Double]()
                    for i in inliers {
                        guard let point = CameraTrackMath.triangulate(poseA: origin, pointA: p[i],
                            poseB: pose, pointB: q[i], intrinsics: k), point.isFinite,
                            let error = CameraTrackMath.meanReprojectionError(point3D: point,
                                observations: [(origin,p[i]),(pose,q[i])], intrinsics: k), error.isFinite else { continue }
                        points[ids[i]] = point
                        errors.append(error)
                        let dot = x[i].normalized.dot(rotation * y[i].normalized)
                        angles.append(acos(max(-1,min(1,dot))) * 180 / Double.pi)
                    }
                    if points.count > best.points.count {
                        best.pose = pose
                        best.points = points
                        best.error = median(errors)
                        best.parallax = median(angles)
                    }
                }
            }
        }
        // Wahba 問題の M = Σ b2 b1ᵀ を全共通点の単位方向から作る。
        var row0 = Vec3(x: 0, y: 0, z: 0), row1 = row0, row2 = row0
        for i in ids.indices {
            let b1 = x[i].normalized, b2 = y[i].normalized
            row0 = row0 + b1 * b2.x
            row1 = row1 + b1 * b2.y
            row2 = row2 + b1 * b2.z
        }
        let m = Mat3(rows: (row0,row1,row2))
        // Mᵀ を分解すると V D Uᵀ がカメラ 1 → 2 の回転になる。
        if let parts = svd(m.transposed) {
            let ut = parts.u.transposed
            let sign: Double = (parts.v * ut).determinant < 0 ? -1 : 1
            let d = Mat3(elements: [1,0,0,0,1,0,0,0,sign])
            let relativeRotation = parts.v * d * ut
            // 回転残差は両観測のノイズを含む2次元距離で、各軸の標準偏差は約 √2σ になる。
            // 実際に視差がある場合は回転残差が桁違いに大きいため、この補正で判定は緩まない。
            let rotationCutoff = cutoff * 1.5 // 0.0045
            var rotationInliers = 0
            for i in ids.indices {
                let predicted = relativeRotation * x[i]
                guard predicted.z > 0 else { continue }
                if hypot(predicted.x / predicted.z - y[i].x, predicted.y / predicted.z - y[i].y) < rotationCutoff {
                    rotationInliers += 1
                }
            }
            best.rotationLike = rotationInliers >= 30 && Double(rotationInliers) >= 0.9 * Double(eCount)
        }
        // 平面上では E が一意に定まらず、見かけ上は三角測量に成功することもある。
        let left = p.map { Vec3(x: $0.x, y: $0.y, z: 1) }
        let right = q.map { Vec3(x: $0.x, y: $0.y, z: 1) }
        if let (_,indices) = twoView(left,right,planar: true),
           Double(indices.count) >= 0.6 * Double(ids.count) {
            // H の 2 次元転送誤差は両画像のノイズを含み、E の 1 次元 Sampson 距離より
            // 同じ閾値で支持点が減るため、比較の下限を 80% に緩める。
            best.planar = Double(indices.count) >= 0.8 * Double(eCount)
            if best.planar && !best.rotationLike {
                // 平面では E 由来の視差を使わず、基線不足より平面退化を優先する。
                best.parallax = .infinity
            }
        }
        return best
    }

    func run() -> CameraEstimationResult {
        var seeds: [Seed] = []
        pairs: for a in [0,frames.count/2] {
            for b in stride(from: frames.count-1, through: a+1, by: -1) {
                let common = frames[a].keys.filter { frames[b][$0] != nil }.sorted()
                guard common.count >= 30 else { continue }
                let seed = initialize(a,b,common)
                if seed.points.count >= 30 && seed.error < cutoff && seed.parallax >= 0.5 && !seed.planar && !seed.rotationLike {
                    return extend(seed)
                }
                seeds.append(seed)
                if seeds.count == 12 { break pairs }
            }
        }
        guard let bestRatio = seeds.map(\.eInlierRatio).max() else { return .failure(.insufficientFeatures) }
        guard bestRatio >= 0.6 else { return .failure(.tooManyMovingSubjects) }
        let withParallax = seeds.filter { $0.parallax >= 0.5 }
        if withParallax.contains(where: { $0.planar && !$0.rotationLike }) {
            return .failure(.planarDegenerate)
        }
        if seeds.contains(where: { $0.rotationLike }) || withParallax.isEmpty {
            return .failure(.insufficientBaseline)
        }
        return .failure(.qualityInsufficient)
    }

    func extend(_ seed: Seed) -> CameraEstimationResult {
        var order = [seed.a,seed.b]
        var poses = [CameraPose(),seed.pose]
        var points = seed.points
        func adjust(final: Bool = false) {
            let ids = points.keys.sorted()
            var landmarks = [Landmark]()
            for id in ids {
                var sights = [Sight]()
                for j in order.indices {
                    if let p = frames[order[j]][id] { sights.append(Sight(camera: j, pixel: p)) }
                }
                landmarks.append(Landmark(position: points[id]!, sights: sights))
            }
            var bundle = BundleAdjuster(k: k, poses: poses, points: landmarks)
            bundle.optimize()
            poses = bundle.poses
            for (i, landmark) in bundle.points.enumerated() {
                if final {
                    // 各時刻につき観測は 1 件。異なる 2 姿勢以上からの支持を必要とする。
                    var support = 0
                    for sight in landmark.sights {
                        if let e = CameraTrackMath.reprojectionError(point3D: landmark.position,
                            pose: poses[sight.camera], observed: sight.pixel, intrinsics: k), e < cutoff {
                            support += 1
                            if support == 2 { break }
                        }
                    }
                    if support < 2 {
                        points.removeValue(forKey: ids[i])
                        continue
                    }
                }
                points[ids[i]] = landmark.position
            }
        }

        for i in frames.indices where i != seed.a && i != seed.b {
            let frame = frames[i]
            let ids = frame.keys.sorted()
            var known = [Landmark]()
            for id in ids {
                if let p = points[id] {
                    known.append(Landmark(position: p, sights: [Sight(camera: 0, pixel: frame[id]!)]))
                }
            }
            guard known.count >= 12, let pose = pnp(known,k) else { continue }
            for id in ids where points[id] == nil {
                let pixel = frame[id]!
                let ray = pose.worldRayDirection(for: pixel, intrinsics: k)
                var partner: (CameraPose,PlanePoint)?
                var minimum = Double.infinity
                for j in order.indices {
                    guard let other = frames[order[j]][id] else { continue }
                    let dot = ray.dot(poses[j].worldRayDirection(for: other, intrinsics: k))
                    if dot < minimum {
                        minimum = dot
                        partner = (poses[j],other)
                    }
                }
                guard minimum <= cos(0.1 * Double.pi / 180), let (other,q) = partner,
                      let p = CameraTrackMath.triangulate(poseA: pose, pointA: pixel, poseB: other,
                          pointB: q, intrinsics: k), p.isFinite,
                      let e = CameraTrackMath.reprojectionError(point3D: p, pose: pose, observed: pixel, intrinsics: k),
                      let f = CameraTrackMath.reprojectionError(point3D: p, pose: other, observed: q, intrinsics: k),
                      e < cutoff, f < cutoff else { continue }
                points[id] = p
            }
            order.append(i)
            poses.append(pose)
            if (poses.count-2) % 10 == 0 { adjust() }
        }
        adjust(final: true)
        let byFrame = Dictionary(uniqueKeysWithValues: zip(order,poses))
        var errors = [Double]()
        var first = [String: Double](), last = [String: Double]()
        var samples = [CameraPoseSample]()
        for i in frames.indices {
            if let pose = byFrame[i] { samples.append(CameraPoseSample(time: times[i], pose: pose)) }
            for (id,pixel) in frames[i] {
                if first[id] == nil { first[id] = times[i] }
                last[id] = times[i]
                // 未復元や背面の観測も分母に含める。
                var error = Double.infinity
                if let pose = byFrame[i], let p = points[id],
                   let e = CameraTrackMath.reprojectionError(point3D: p, pose: pose, observed: pixel, intrinsics: k),
                   e.isFinite { error = e }
                errors.append(error)
            }
        }
        let ratio = Double(errors.filter { $0 < cutoff }.count) / Double(errors.count)
        let coverage = Double(poses.count) / Double(frames.count)
        let typical = median(errors.filter { $0.isFinite })
        guard ratio >= 0.6 else { return .failure(.tooManyMovingSubjects) }
        guard typical < 0.0015, coverage >= 0.8, points.count >= 50 else { return .failure(.qualityInsufficient) }
        let output = points.keys.sorted().map {
            CameraTrackPoint(id: $0, position: points[$0]!, firstSeen: first[$0], lastSeen: last[$0])
        }
        let track = CameraTrack3D(intrinsics: k, poses: samples, points: output).normalized
        let report = CameraEstimationReport(medianReprojectionError: typical, inlierRatio: ratio,
            poseCoverage: coverage, pointCount: output.count, poseCount: samples.count)
        return .success(track: track, report: report)
    }
}
