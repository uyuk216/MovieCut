import Foundation
import CoreGraphics
import Vision

// 当てはめ先の自動検出と追従(仕様12 §3・§11)。
// ネイティブ優先: Mac は Vision の矩形検出(VNDetectRectanglesRequest)で、
// 外部AIなしに自動検出・追従・はめ込みが完結する。
// 外部AIは任意の補助として後付けできるよう、候補を出す口
// (`ScreenFitCandidateProvider`)だけ用意する。外部へフレーム画像を送る実装は
// ここには無い。後付けする場合は既存AI連携の流儀(ユーザー自身のキー/CLI、
// キーはマシン内のみ)に従い、送る旨が分かる導線にして勝手に送らないこと。
// 検出元によらず結果は同じ `ScreenFitCandidate` → `ScreenFitRegion` として
// 編集・保存できる。

/// 候補を出す口。ネイティブ実装が既定。外部AI補助はこれに合わせる。
public protocol ScreenFitCandidateProvider: Sendable {
    /// 検出元の名前(保存形式の detectionSource に入る)。
    var sourceName: String { get }
    /// 1コマから画面らしい四角形の候補を出す。失敗したら空。
    func candidates(in image: CGImage) -> [ScreenFitCandidate]
}

/// Vision の矩形検出によるネイティブ実装。
public struct VisionScreenFitProvider: ScreenFitCandidateProvider {
    public var sourceName: String { "native" }
    public init() {}

    public func candidates(in image: CGImage) -> [ScreenFitCandidate] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 16
        request.minimumConfidence = 0.3
        request.minimumSize = 0.08
        request.minimumAspectRatio = 0.25
        request.maximumAspectRatio = 4.0
        request.quadratureTolerance = 45
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            return []
        }
        guard let results = request.results else { return [] }
        // Vision の座標は左下原点・正規化。こちらは左上原点なので y を反転する。
        func flip(_ p: CGPoint) -> PlanePoint { PlanePoint(x: Double(p.x), y: 1 - Double(p.y)) }
        let raw = results.map { obs in
            ScreenFitCandidate(
                id: newId(),
                quad: PlanarQuad(corners: [flip(obs.topLeft), flip(obs.topRight),
                                           flip(obs.bottomRight), flip(obs.bottomLeft)]),
                confidence: Double(obs.confidence),
                source: sourceName)
        }
        return ScreenFitMath.rankCandidates(raw)
    }
}

/// 当てはめ先の形の追従。既存の平面トラッキング(`PlanarTracking`)と同じ方式
/// (点ごとの小窓の位置合わせ + 見失い判定)を、任意の点列へ広げたもの。
/// 開始時刻から前後両方向へ追い、形キーフレームとして焼き込む。
public enum ScreenFitTracking {
    /// 追従の結果。samples は時刻順。lostAt は前方向で見失った時刻。
    public struct Run: Equatable, Sendable {
        public var samples: [(t: Double, points: [PlanePoint])]
        public var lostAt: Double?

        public static func == (a: Run, b: Run) -> Bool {
            a.lostAt == b.lostAt && a.samples.count == b.samples.count
                && zip(a.samples, b.samples).allSatisfy { $0.t == $1.t && $0.points == $1.points }
        }
    }

    /// 開始時刻 `anchorTime` の形 `startPoints` から、土台クリップ全体
    /// (0〜duration)へ前後方向に追う。`frame` は土台クリップの頭からの秒で
    /// コマを返す。キャンセル時は nil。
    public static func collect(duration: Double, anchorTime: Double, startPoints: [PlanePoint],
                               shapeKind: ScreenFitShapeKind, smoothness: Double,
                               estimator: MotionEstimating = VisionMotionEstimator(),
                               frame: (Double) -> CGImage?,
                               progress: ((Double) -> Void)? = nil,
                               shouldCancel: (() -> Bool)? = nil) -> Run? {
        let rate = ObjectTracking.sampleRate
        let total = max(duration.isFinite ? duration : 0, 0)
        let anchor = min(max(anchorTime.isFinite ? anchorTime : 0, 0), total)
        // 前方向(開始時刻→終わり)
        guard let forward = track(from: anchor, to: total, step: 1 / rate,
                                  startPoints: startPoints, shapeKind: shapeKind,
                                  smoothness: smoothness, estimator: estimator,
                                  frame: frame, shouldCancel: shouldCancel) else { return nil }
        progress?(0.5)
        // 後方向(開始時刻→頭)。見失っても lostAt には入れない(頭側は端の形で止まる)
        guard let backward = track(from: anchor, to: 0, step: -1 / rate,
                                   startPoints: startPoints, shapeKind: shapeKind,
                                   smoothness: smoothness, estimator: estimator,
                                   frame: frame, shouldCancel: shouldCancel) else { return nil }
        progress?(1)
        var samples = Array(backward.samples.reversed() + forward.samples.dropFirst())
        samples.sort { $0.t < $1.t }
        // 開始時刻の形そのものは必ず残す(手で合わせた形が基準)
        if !samples.contains(where: { abs($0.t - anchor) < 1e-9 }) {
            samples.append((anchor, startPoints))
            samples.sort { $0.t < $1.t }
        }
        return Run(samples: samples, lostAt: forward.lostAt)
    }

    /// 時刻 `from` の形から前方向だけ追い直す(「ここから再追従」)。
    public static func collectForward(duration: Double, from: Double, startPoints: [PlanePoint],
                                      shapeKind: ScreenFitShapeKind, smoothness: Double,
                                      estimator: MotionEstimating = VisionMotionEstimator(),
                                      frame: (Double) -> CGImage?,
                                      progress: ((Double) -> Void)? = nil,
                                      shouldCancel: (() -> Bool)? = nil) -> Run? {
        let rate = ObjectTracking.sampleRate
        let total = max(duration.isFinite ? duration : 0, 0)
        let start = min(max(from.isFinite ? from : 0, 0), total)
        guard let run = track(from: start, to: total, step: 1 / rate,
                              startPoints: startPoints, shapeKind: shapeKind,
                              smoothness: smoothness, estimator: estimator,
                              frame: frame, shouldCancel: shouldCancel) else { return nil }
        progress?(1)
        var samples = run.samples
        if !samples.contains(where: { abs($0.t - start) < 1e-9 }) {
            samples.insert((start, startPoints), at: 0)
        }
        return Run(samples: samples, lostAt: run.lostAt)
    }

    /// 一方向の追従。step の符号で方向が決まる。見失ったら連続失敗の先頭で打ち切る。
    static func track(from start: Double, to end: Double, step: Double,
                      startPoints: [PlanePoint], shapeKind: ScreenFitShapeKind,
                      smoothness: Double, estimator: MotionEstimating,
                      frame: (Double) -> CGImage?,
                      shouldCancel: (() -> Bool)?) -> Run? {
        guard step != 0, !startPoints.isEmpty else { return Run(samples: [], lostAt: nil) }
        let span = abs(end - start)
        let nd = (span / abs(step)).rounded(.up)
        let n = max(1, (nd.isFinite && nd < 1_000_000) ? Int(nd) + 1 : 1)
        var samples: [(t: Double, points: [PlanePoint])] = []
        var prevImage: CGImage?
        var current = startPoints
        var gate = TrackingLossGate()
        // 滑らかさ: 0 でそのまま、1 で強く均す(指数平滑)
        let alpha = 1 - min(max(smoothness, 0), 1) * 0.8
        for k in 0..<n {
            if shouldCancel?() == true { return nil }
            let t = start + Double(k) * step
            guard let img = frame(t) else {
                if prevImage != nil { _ = gate.evaluate(index: k, rect: nil, confidence: 0) }
                if gate.isLost { break }
                continue
            }
            if let prev = prevImage {
                var accepted: [PlanePoint]?
                let moves = current.map { PlanarTracking.cornerMotion($0, prev: prev, next: img, estimator: estimator) }
                if moves.allSatisfy({ $0 != nil }) {
                    var moved = zip(current, moves).map { PlanePoint(x: $0.x + $1!.x, y: $0.y + $1!.y) }
                    if alpha < 1 {
                        moved = zip(current, moved).map {
                            PlanePoint(x: $0.x + ($1.x - $0.x) * alpha, y: $0.y + ($1.y - $0.y) * alpha)
                        }
                    }
                    if isPlausible(moved, previous: current, shapeKind: shapeKind) { accepted = moved }
                }
                let ok = gate.evaluate(index: k,
                                       rect: accepted.map { _ in CGRect(x: 0, y: 0, width: 1, height: 1) },
                                       confidence: accepted == nil ? 0 : 1)
                if ok, let points = accepted {
                    current = points
                    samples.append((t, points))
                }
            } else {
                samples.append((t, current))
            }
            prevImage = img
            if gate.isLost { break }
        }
        var lostAt: Double?
        if let li = gate.lostIndex {
            lostAt = start + Double(li) * step
            samples = samples.filter { step > 0 ? $0.t < lostAt! : $0.t > lostAt! }
        }
        return Run(samples: samples, lostAt: lostAt)
    }

    /// 追う形が潰れた・極端に拡縮した・画面から大きく外れたら見失いとみなす
    /// (`PlanarTracking.isPlausible` の任意点列版)。
    static func isPlausible(_ points: [PlanePoint], previous: [PlanePoint],
                            shapeKind: ScreenFitShapeKind) -> Bool {
        guard points.count == previous.count, points.allSatisfy({ $0.isFinite }) else { return false }
        if shapeKind == .quad, !PlanarQuad(corners: points).isValid { return false }
        guard let a = ScreenFitMath.bounds(of: points), let b = ScreenFitMath.bounds(of: previous) else { return false }
        let areaA = max((a.maxX - a.minX) * (a.maxY - a.minY), 0)
        let areaB = max((b.maxX - b.minX) * (b.maxY - b.minY), 0)
        guard areaB > 1e-9, areaA / areaB > 0.2, areaA / areaB < 5 else { return false }
        let cx = points.map(\.x).reduce(0, +) / Double(points.count)
        let cy = points.map(\.y).reduce(0, +) / Double(points.count)
        return cx > -0.1 && cx < 1.1 && cy > -0.1 && cy < 1.1
    }
}
