import XCTest
import Foundation
@testable import MovieCutCore

// カメラトラッキング(3D解析) フェーズ 0 の推定テスト。
// - 役割: 合成観測と固定フィクスチャで復元精度・退化判定を検証する。
// - 座標: 画像は左上原点の正規化座標。カメラ空間は x が右・y が下・z が前。
//   復元結果は相似変換で正解の世界座標に合わせて採点する。

private struct SplitMix64 {
    var state: UInt64

    mutating func uniform() -> Double {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return Double((z ^ (z >> 31)) >> 11) / 9007199254740992.0
    }

    // Box–Muller 法で画像の横・縦の誤差を同時に作る。
    mutating func noise(_ sigma: Double) -> (Double, Double) {
        let r = sigma * sqrt(-2 * log(1 - uniform()))
        let angle = 2 * Double.pi * uniform()
        return (r * cos(angle), r * sin(angle))
    }
}

private func vector(_ x: Double, _ y: Double, _ z: Double) -> Vec3 {
    Vec3(x: x, y: y, z: z)
}

private enum Path {
    case dollyPan, arc, truck, handheld, pureRotation, nearlyStill

    func pose(_ u: Double) -> CameraPose {
        let phase = 2 * Double.pi * u
        var center = vector(0, 0, -8)
        var yaw = 0.0, pitch = 0.0, roll = 0.0
        switch self {
        case .dollyPan:
            center.z += 2 * u
            yaw = 0.06 * sin(phase)
        case .arc, .handheld:
            yaw = 0.36 - 0.72 * u
            center = vector(-8 * sin(yaw), 0, -8 * cos(yaw))
            if self == .handheld {
                center = center + vector(0.04 * sin(5 * phase), 0.06 * sin(3 * phase), 0.03 * cos(4 * phase))
                yaw += 0.007 * sin(4 * phase)
                pitch = 0.01 * cos(3 * phase)
                roll = 0.006 * sin(5 * phase)
            }
        case .truck:
            center.x = 3 * u - 1.5
            yaw = 0.025 * sin(phase)
        case .pureRotation:
            yaw = 0.3 * u - 0.15
            pitch = 0.05 * sin(phase)
        case .nearlyStill:
            center.x = 1e-6 * sin(phase)
            yaw = 1e-6 * cos(phase)
        }
        let rotation = Mat3.rotationY(yaw) * Mat3.rotationX(pitch) * Mat3.rotationZ(roll)
        return CameraPose(rotation: rotation, center: center)
    }
}

private enum Cloud {
    case randomBox, room, planeOnly, nearFarMix

    func point(_ i: Int, count: Int, rng: inout SplitMix64) -> Vec3 {
        let a = 2 * rng.uniform() - 1
        let b = 2 * rng.uniform() - 1
        let c = 2 * rng.uniform() - 1
        switch self {
        case .randomBox:
            return vector(2.2 * a, 1.9 * b, 2 * c)
        case .planeOnly:
            return vector(2.5 * a, 2 * b, 0)
        case .room:
            // 5 面に順番に割り振り、格子の各セル内で位置をずらす。
            let side = Int(ceil(sqrt(Double(count) / 5)))
            let s = (Double(i / 5 % side) + 0.5 + 0.4 * a) * 2 / Double(side) - 1
            let t = (Double(i / 5 / side) + 0.5 + 0.4 * b) * 2 / Double(side) - 1
            switch i % 5 {
            case 0: return vector(2.3 * s, 1.8 * t, 2.5)
            case 1, 2: return vector(2.3 * s, i % 5 == 1 ? -1.8 : 1.8, 2.5 * t)
            default: return vector(i % 5 == 3 ? -2.3 : 2.3, 1.8 * s, 2.5 * t)
            }
        case .nearFarMix:
            let distance = i.isMultiple(of: 2) ? 2.5 + 0.5 * c : 15 + 5 * c
            return vector(0, 0, -8) + vector(0.25 * a, 0.25 * b, 1).normalized * distance
        }
    }
}

private enum Noise: Double { case none = 0, small = 0.0005, medium = 0.001, large = 0.002 }
private enum Outliers: Double { case none = 0, five = 0.05, fifteen = 0.15 }

private struct Scene {
    let truth: CameraTrack3D
    let clean: [CameraObservation]
    let observations: [CameraObservation]

    func estimate() -> CameraEstimationResult {
        CameraEstimator.estimate(observations: observations, intrinsics: truth.intrinsics)
    }
}

private func generate(_ path: Path = .arc, _ cloud: Cloud = .room,
                      intrinsics: CameraIntrinsics = CameraIntrinsics(), count: Int = 125,
                      seconds: Double = 4, noise: Noise = .none, outliers: Outliers = .none,
                      dropout: Double = 0, gaps: Bool = false, movingFraction: Double = 0,
                      seed: UInt64 = 42) -> Scene {
    var rng = SplitMix64(state: seed)
    let end = Int((seconds * 15).rounded())
    let poses = (0...end).map {
        CameraPoseSample(time: Double($0) / 15, pose: path.pose(Double($0) / Double(end)))
    }
    var points = (0..<count).map {
        CameraTrackPoint(id: "p\($0)", position: cloud.point($0, count: count, rng: &rng))
    }
    let movingCount = Int((Double(count) * movingFraction).rounded())
    var clean = [CameraObservation]()
    let bounds = -0.02...1.02
    for sample in poses {
        for i in points.indices {
            var position = points[i].position
            if i < movingCount {
                // 点ごとに上下の向きと速度を固定し、クリップ中央で元の位置を通る。
                let speed = 1.2 + Double(i % 17) / 20
                let direction = i.isMultiple(of: 2) ? 1.0 : -1.0
                position.y += direction * speed * (sample.time / seconds - 0.5)
            }
            guard let p = sample.pose.project(position, intrinsics: intrinsics),
                  bounds.contains(p.x), bounds.contains(p.y) else { continue }
            if points[i].firstSeen == nil { points[i].firstSeen = sample.time }
            points[i].lastSeen = sample.time
            clean.append(CameraObservation(time: sample.time, pointId: points[i].id, point: p))
        }
    }
    var missing = [String: Range<Double>]()
    if gaps {
        for point in points.prefix(8) {
            let length = 0.5 + rng.uniform()
            let start = rng.uniform() * max(0, seconds - length)
            missing[point.id] = start..<(start + length)
        }
    }
    var observations = [CameraObservation]()
    for var o in clean {
        if missing[o.pointId]?.contains(o.time) == true || rng.uniform() < dropout { continue }
        if noise != .none {
            let (x, y) = rng.noise(noise.rawValue)
            o.point = PlanePoint(x: o.point.x + x, y: o.point.y + y)
        }
        if rng.uniform() < outliers.rawValue {
            o.point = PlanePoint(x: rng.uniform(), y: rng.uniform())
        }
        observations.append(o)
    }
    let truth = CameraTrack3D(intrinsics: intrinsics, poses: poses, points: points)
    return Scene(truth: truth, clean: clean, observations: observations)
}

// MARK: 相似変換

private func mean(_ points: [Vec3]) -> Vec3 {
    points.reduce(vector(0, 0, 0), +) / Double(points.count)
}

// 対称行列の非対角成分を順に消し、最大固有値に対応する列を取り出す。
private func principalQuaternion(_ matrix: [[Double]]) -> [Double] {
    var a = matrix
    var v = (0..<4).map { i in (0..<4).map { j in i == j ? 1.0 : 0.0 } }
    for _ in 0..<32 {
        var changed = false
        for p in 0..<3 {
            for q in (p + 1)..<4 where abs(a[p][q]) > 1e-15 {
                changed = true
                let angle = 0.5 * atan2(2 * a[p][q], a[q][q] - a[p][p])
                let c = cos(angle), s = sin(angle)
                for i in 0..<4 {
                    let x = a[i][p], y = a[i][q]
                    a[i][p] = c*x - s*y
                    a[i][q] = s*x + c*y
                    let u = v[i][p], w = v[i][q]
                    v[i][p] = c*u - s*w
                    v[i][q] = s*u + c*w
                }
                for i in 0..<4 {
                    let x = a[p][i], y = a[q][i]
                    a[p][i] = c*x - s*y
                    a[q][i] = s*x + c*y
                }
                a[p][q] = 0
                a[q][p] = 0
            }
        }
        if !changed { break }
    }
    let k = (0..<4).max { a[$0][$0] < a[$1][$1] }!
    return v.map { $0[k] }
}

private struct Similarity {
    let rotation: Mat3
    let scale: Double
    let offset: Vec3

    func apply(_ point: Vec3) -> Vec3 { (rotation * point) * scale + offset }

    init?(_ estimated: [CameraPose], _ reference: [CameraPose]) {
        let a = estimated.map { $0.center }, b = reference.map { $0.center }
        let ma = mean(a), mb = mean(b)
        let pairs = zip(a, b).map { ($0.0 - ma, $0.1 - mb) }
        var m = Mat3(elements: Array(repeating: 0, count: 9))
        var energy = 0.0
        for (u, v) in pairs {
            energy += u.dot(u)
            let row = [u.x, u.y, u.z], col = [v.x, v.y, v.z]
            for i in 0..<3 {
                for j in 0..<3 { m[i,j] += row[i] * col[j] }
            }
        }
        guard energy > 0 else { return nil }
        // Horn 法。推定から正解への回転を単位四元数で求める。
        let d = m[0,0] + m[1,1] + m[2,2]
        let h = m[1,2] - m[2,1], k = m[2,0] - m[0,2], l = m[0,1] - m[1,0]
        let e = m[0,1] + m[1,0], f = m[0,2] + m[2,0], g = m[1,2] + m[2,1]
        let q = principalQuaternion([
            [d,h,k,l], [h,2*m[0,0]-d,e,f], [k,e,2*m[1,1]-d,g], [l,f,g,2*m[2,2]-d]
        ])
        let w = q[0], x = q[1], y = q[2], z = q[3]
        var r = Mat3(elements: [
            1-2*(y*y+z*z), 2*(x*y-w*z), 2*(x*z+w*y),
            2*(x*y+w*z), 1-2*(x*x+z*z), 2*(y*z-w*x),
            2*(x*z-w*y), 2*(y*z+w*x), 1-2*(x*x+y*y)
        ])
        // 直進では進行軸回りの回転だけが不定。先頭の姿勢で補う。
        let delta = reference[0].rotation * (r * estimated[0].rotation).transposed
        if b.allSatisfy({ $0.x == b[0].x && $0.y == b[0].y }) {
            r = Mat3.rotationZ(atan2(delta[1,0]-delta[0,1], delta[0,0]+delta[1,1])) * r
        } else if b.allSatisfy({ $0.y == b[0].y && $0.z == b[0].z }) {
            r = Mat3.rotationX(atan2(delta[2,1]-delta[1,2], delta[1,1]+delta[2,2])) * r
        }
        let s = pairs.reduce(0.0) { $0 + (r * $1.0).dot($1.1) } / energy
        guard s > 0 else { return nil }
        rotation = r
        scale = s
        offset = mb - (r * ma) * s
    }
}

// MARK: 採点

private func quantile(_ values: [Double], _ p: Double = 0.5) -> Double {
    guard !values.isEmpty else { return .infinity }
    let sorted = values.sorted()
    let index = Double(sorted.count - 1) * p
    let i = Int(index), j = Int(ceil(index))
    if i == j { return sorted[i] }
    return sorted[i] + (sorted[j] - sorted[i]) * (index - Double(i))
}

private func degrees(_ cosine: Double) -> Double {
    // 真値同士でも内積の丸めで微小な角度が生じる。
    if abs(1 - cosine) < 1e-14 { return 0 }
    return acos(max(-1, min(1, cosine))) * 180 / Double.pi
}

private func reprojections(_ track: CameraTrack3D, _ observations: [CameraObservation]) -> [Double] {
    let poses = Dictionary(uniqueKeysWithValues: track.poses.map { ($0.time, $0.pose) })
    let points = Dictionary(uniqueKeysWithValues: track.points.map { ($0.id, $0.position) })
    return observations.compactMap { o in
        guard let pose = poses[o.time], let point = points[o.pointId] else { return nil }
        return CameraTrackMath.reprojectionError(point3D: point, pose: pose, observed: o.point,
                                                 intrinsics: track.intrinsics) ?? Double.infinity
    }
}

private struct Score {
    let rotationMedian, rotationMax, centerMedian, centerMax, directionMedian: Double
    let pointMedian, point95, observedMedian, cleanMedian: Double
    let poseCoverage, pointCoverage: Double

    init?(_ track: CameraTrack3D, _ scene: Scene) {
        let truth = scene.truth
        let poses = Dictionary(uniqueKeysWithValues: track.poses.map { ($0.time, $0.pose) })
        let points = Dictionary(uniqueKeysWithValues: track.points.map { ($0.id, $0.position) })
        let matched = truth.poses.filter { poses[$0.time] != nil }
        let ref = matched.map { $0.pose }
        let est = matched.compactMap { poses[$0.time] }
        guard ref.count >= 2, let fit = Similarity(est, ref) else { return nil }
        let path = truth.poses.map { $0.pose.center }
        let length = zip(path, path.dropFirst()).reduce(0.0) { $0 + ($1.1 - $1.0).length }
        let cloud = truth.points.map { $0.position }
        let centroid = mean(cloud)
        let rms = sqrt(cloud.reduce(0.0) { sum, point in
            let v = point - centroid
            return sum + v.dot(v)
        } / Double(cloud.count))
        guard length > 0, rms > 0 else { return nil }
        var angles = [Double](), distances = [Double](), directions = [Double]()
        let centers = est.map { fit.apply($0.center) }
        for i in ref.indices {
            let diff = (fit.rotation * est[i].rotation).transposed * ref[i].rotation
            angles.append(degrees((diff[0,0] + diff[1,1] + diff[2,2] - 1) / 2))
            distances.append((centers[i] - ref[i].center).length / length)
            if i > 0 {
                let a = centers[i] - centers[i-1], b = ref[i].center - ref[i-1].center
                if b.length > 0 {
                    directions.append(a.length > 0 ? degrees(a.normalized.dot(b.normalized)) : 180)
                }
            }
        }
        let errors = truth.points.compactMap { p -> Double? in
            guard let v = points[p.id] else { return nil }
            return (fit.apply(v) - p.position).length / rms
        }
        rotationMedian = quantile(angles)
        rotationMax = angles.max()!
        centerMedian = quantile(distances)
        centerMax = distances.max()!
        directionMedian = quantile(directions)
        pointMedian = quantile(errors)
        point95 = quantile(errors, 0.95)
        observedMedian = quantile(reprojections(track, scene.observations))
        cleanMedian = quantile(reprojections(track, scene.clean))
        poseCoverage = Double(ref.count) / Double(path.count)
        pointCoverage = Double(errors.count) / Double(cloud.count)
    }
}

/// カメラ解析フェーズ 0。合成した観測だけを推定に渡し、正解は採点に使う。
final class CameraEstimationTests: XCTestCase {
    private enum TestError: Error { case estimationFailed }

    private func success(_ scene: Scene, file: StaticString = #filePath, line: UInt = #line) throws -> CameraTrack3D {
        switch scene.estimate() {
        case let .success(track, report):
            XCTAssertTrue(track.hasValidSamples, file: file, line: line)
            XCTAssertEqual(report.poseCount, track.poses.count, file: file, line: line)
            XCTAssertEqual(report.pointCount, track.points.count, file: file, line: line)
            return track
        case let .failure(reason):
            XCTFail("推定失敗 \(reason)", file: file, line: line)
            throw TestError.estimationFailed
        }
    }

    private func failure(_ scene: Scene, _ expected: CameraEstimationFailure,
                         file: StaticString = #filePath, line: UInt = #line) {
        switch scene.estimate() {
        case let .failure(reason): XCTAssertEqual(reason, expected, file: file, line: line)
        case .success: XCTFail("退化または品質不足を検出できない", file: file, line: line)
        }
    }

    private func check(_ scene: Scene, noisy: Bool = false,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let track = try success(scene, file: file, line: line)
        let s = try XCTUnwrap(Score(track, scene), file: file, line: line)
        XCTAssertGreaterThanOrEqual(s.poseCoverage, 0.8, file: file, line: line)
        XCTAssertGreaterThanOrEqual(s.pointCoverage, 50 / Double(scene.truth.points.count), file: file, line: line)
        XCTAssertLessThan(s.rotationMedian, noisy ? 0.5 : 0.1, file: file, line: line)
        XCTAssertLessThan(s.point95, noisy ? 0.05 : 0.02, file: file, line: line)
        if noisy {
            XCTAssertLessThan(s.cleanMedian, 0.0015, file: file, line: line)
        } else {
            XCTAssertLessThan(s.centerMedian, 0.005, file: file, line: line)
            XCTAssertLessThan(s.observedMedian, 0.0002, file: file, line: line)
        }
    }

    func testTruthScoresZero() throws {
        let scene = generate(.handheld)
        let s = try XCTUnwrap(Score(scene.truth, scene))
        for value in [s.rotationMedian, s.rotationMax, s.centerMedian, s.centerMax, s.directionMedian,
                      s.pointMedian, s.point95, s.observedMedian, s.cleanMedian] {
            XCTAssertEqual(value, 0, accuracy: 1e-10)
        }
        XCTAssertEqual(s.poseCoverage, 1)
        XCTAssertEqual(s.pointCoverage, 1)
    }

    func testSimilarityWithMissingSamples() throws {
        let scene = generate(.handheld)
        let r = Mat3.rotationY(0.7) * Mat3.rotationX(-0.4)
        func move(_ v: Vec3) -> Vec3 { (r * v) * 3 + vector(4, -2, 1) }
        var track = scene.truth
        track.poses.removeLast()
        track.points.removeLast()
        track.poses = track.poses.map {
            let pose = CameraPose(rotation: r * $0.pose.rotation, center: move($0.pose.center))
            return CameraPoseSample(time: $0.time, pose: pose)
        }
        track.points = track.points.map { CameraTrackPoint(id: $0.id, position: move($0.position)) }
        let s = try XCTUnwrap(Score(track, scene))
        XCTAssertLessThan(s.rotationMax, 1e-9)
        XCTAssertLessThan(s.centerMax, 1e-10)
        XCTAssertLessThan(s.point95, 1e-10)
        XCTAssertEqual(s.poseCoverage, 60.0 / 61)
        XCTAssertEqual(s.pointCoverage, 124.0 / 125)
    }

    func testCleanProjectionAndMediumNoise() throws {
        let scene = generate(noise: .medium)
        let errors = reprojections(scene.truth, scene.clean)
        XCTAssertEqual(errors.count, scene.clean.count)
        XCTAssertLessThan(try XCTUnwrap(errors.max()), 1e-12)
        let median = quantile(reprojections(scene.truth, scene.observations))
        XCTAssertTrue((0.0005...0.002).contains(median))
    }

    func testStandardFrameVisibility() {
        for scene in [generate(), generate(.dollyPan, .randomBox), generate(.truck, .nearFarMix),
                      generate(.handheld), generate(noise: .small, dropout: 0.2, gaps: true)] {
            let frames = Dictionary(grouping: scene.observations, by: { $0.time })
            XCTAssertEqual(frames.count, 61)
            XCTAssertGreaterThanOrEqual(frames.values.map { $0.count }.min() ?? 0, 60)
        }
    }

    func testCleanArcRoom() throws { try check(generate()) }
    func testCleanDollyRandomBox() throws { try check(generate(.dollyPan, .randomBox)) }
    func testMediumNoiseArcRoom() throws { try check(generate(noise: .medium), noisy: true) }
    func testFifteenPercentOutliersWithMediumNoise() throws {
        try check(generate(noise: .medium, outliers: .fifteen), noisy: true)
    }

    func testRandomDropoutAndContinuousGaps() throws {
        _ = try success(generate(noise: .small, dropout: 0.2, gaps: true))
    }

    func testPureRotationRejectsBaseline() { failure(generate(.pureRotation, .randomBox), .insufficientBaseline) }
    func testObliqueArcRejectsPlane() { failure(generate(.arc, .planeOnly), .planarDegenerate) }
    func testNearlyStillRejectsBaseline() { failure(generate(.nearlyStill), .insufficientBaseline) }

    func testNoisyPureRotationRejectsBaseline() {
        failure(generate(.pureRotation, .randomBox, noise: .medium), .insufficientBaseline)
    }

    func testNoisyNearlyStillRejectsBaseline() {
        failure(generate(.nearlyStill, noise: .medium), .insufficientBaseline)
    }

    func testNoisyArcRejectsPlane() {
        failure(generate(.arc, .planeOnly, noise: .medium), .planarDegenerate)
    }

    // 分類閾値のマージン（2026-12-20、作業クローンでの実測）
    // 通常（円弧＋部屋、ノイズなし）では E インライア 125/125、回転インライア 0（rotationLike の必要数 112.5）。
    // H インライアは共通点の 60% 未満で平面判定に入らない。
    // 平面（円弧＋平面のみ、σ=0.001）では H インライア 105〜114/125 と下限 75 に対して余裕がある。
    // 平面では E の当てはめが崩れ、E インライアはほぼ 0。H と E の比 0.8 は事実上効かず、
    // H の 60% 下限と三角測量の視差が判定を左右する。回転インライアは 3〜4 で必要数 30 を大きく下回る。
    // 純回転（σ=0.001）では H インライアは平面と同程度だが、三角測量で有効な点が作れず、
    // 視差が得られないため基線不足になる。
    // 実測ケースはいずれも比の閾値 0.9／0.8 から離れている。実際に判定を左右するのは
    // H の 60% 下限、回転インライアの絶対下限 30、三角測量の視差。
    func testDegenerateClassificationsAcrossNoiseLevelsAndSeeds() {
        let cases: [(Path, Cloud, CameraEstimationFailure)] = [
            (.pureRotation, .randomBox, .insufficientBaseline),
            (.nearlyStill, .room, .insufficientBaseline),
            (.arc, .planeOnly, .planarDegenerate)
        ]
        let seeds: [UInt64] = [42, 7, 123, 2024, 555]
        for (path, cloud, expected) in cases {
            for noise in [Noise.small, .medium, .large] {
                for seed in seeds {
                    let context = "path=\(path), cloud=\(cloud), σ=\(noise.rawValue), seed=\(seed)"
                    let scene = generate(path, cloud, noise: noise, seed: seed)
                    switch scene.estimate() {
                    case let .failure(reason):
                        if noise == .large {
                            XCTAssertTrue(reason == expected || reason == .qualityInsufficient,
                                          "\(context) 期待した理由は \(expected) または .qualityInsufficient、実際は \(reason)")
                        } else {
                            XCTAssertEqual(reason, expected, context)
                        }
                    case .success:
                        XCTFail("\(context) 期待した失敗分類は \(expected) だが推定が成功した")
                    }
                }
            }
        }
    }

    func testConsistentlyMovingSubjects() {
        // 40% ちょうどでは静止点だけで合格境界の 60% に届くため、少し超える割合にする。
        failure(generate(.arc, .randomBox, movingFraction: 0.43), .tooManyMovingSubjects)
    }

    func testNoRANSACModelRejectsConsensus() {
        // 同一点に重ねて座標の正規化を不可能にし、全サンプルの推定を失敗させる。
        var observations = [CameraObservation]()
        for time in [0.0, 1.0] {
            for i in 0..<30 {
                observations.append(CameraObservation(time: time, pointId: "p\(i)",
                                                      point: PlanePoint(x: 0.5, y: 0.5)))
            }
        }
        switch CameraEstimator.estimate(observations: observations, intrinsics: CameraIntrinsics()) {
        case let .failure(reason): XCTAssertEqual(reason, .tooManyMovingSubjects)
        case .success: XCTFail("モデルが成立しない入力で推定に成功した")
        }
    }

    func testTooFewCommonPointsForSeed() {
        failure(generate(count: 29), .insufficientFeatures)
    }

    func testCleanTruckNearFarMix() throws {
        _ = try success(generate(.truck, .nearFarMix))
    }

    func testCleanHandheldRoom() throws {
        _ = try success(generate(.handheld, .room))
    }

    private var minimal: Scene { generate(.dollyPan, .randomBox, count: 40, seconds: 2, seed: 17) }

    func testFortyPointsFailQuality() { failure(minimal, .qualityInsufficient) }

    func testEstimationIsDeterministic() throws {
        let scene = generate(count: 80, seconds: 2, noise: .small, seed: 23)
        let a = try success(scene), b = try success(scene)
        XCTAssertEqual(a.poses, b.poses)
        XCTAssertEqual(a.points, b.points)
    }

    func testWideAndNarrowFieldsOfView() throws {
        for focal in [1.5, 0.7] {
            _ = try success(generate(intrinsics: CameraIntrinsics(fx: focal, fy: focal)))
        }
    }

    private struct Fixture: Decodable {
        let observations: [CameraObservation]
        let poses: [CameraPoseSample]
        let points: [CameraTrackPoint]
        let intrinsics: CameraIntrinsics
    }

    private func loadFixture() throws -> Fixture {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "camera-phase0-minimal",
                                                  withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testMinimalFixtureFailsQuality() throws {
        let fixed = try loadFixture()
        XCTAssertEqual(Set(fixed.observations.map(\.pointId)).count, 40)
        switch CameraEstimator.estimate(observations: fixed.observations, intrinsics: fixed.intrinsics) {
        case let .failure(reason): XCTAssertEqual(reason, .qualityInsufficient)
        case .success: XCTFail("40 点の固定入力が点数ゲートを通過した")
        }
    }

    func testMinimalFixtureMatchesGenerator() throws {
        let fixed = try loadFixture()
        let scene = minimal
        func equal(_ a: Double, _ b: Double, line: UInt = #line) {
            XCTAssertEqual(a, b, accuracy: 1e-12, line: line)
        }
        func compare(_ a: Vec3, _ b: Vec3) {
            equal(a.x, b.x)
            equal(a.y, b.y)
            equal(a.z, b.z)
        }
        let k = scene.truth.intrinsics
        equal(k.fx, fixed.intrinsics.fx)
        equal(k.fy, fixed.intrinsics.fy)
        equal(k.cx, fixed.intrinsics.cx)
        equal(k.cy, fixed.intrinsics.cy)
        XCTAssertEqual(scene.observations.count, fixed.observations.count)
        XCTAssertEqual(scene.truth.poses.count, fixed.poses.count)
        XCTAssertEqual(scene.truth.points.count, fixed.points.count)
        for (a, b) in zip(scene.observations, fixed.observations) {
            equal(a.time, b.time)
            XCTAssertEqual(a.pointId, b.pointId)
            equal(a.point.x, b.point.x)
            equal(a.point.y, b.point.y)
        }
        for (a, b) in zip(scene.truth.poses, fixed.poses) {
            equal(a.time, b.time)
            compare(a.pose.center, b.pose.center)
            for i in 0..<9 { equal(a.pose.rotation.elements[i], b.pose.rotation.elements[i]) }
        }
        for (a, b) in zip(scene.truth.points, fixed.points) {
            XCTAssertEqual(a.id, b.id)
            compare(a.position, b.position)
            equal(try XCTUnwrap(a.firstSeen), try XCTUnwrap(b.firstSeen))
            equal(try XCTUnwrap(a.lastSeen), try XCTUnwrap(b.lastSeen))
        }
    }
}
