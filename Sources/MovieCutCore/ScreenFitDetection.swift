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
                // 点が多い輪郭は代表点だけ測って、間の点は補間する(全点測定は重く、
                // 輪郭上の平坦な辺では小窓位置合わせが測れないことが多い)。
                // 代表点の半分以上が測れれば追従を続ける(限界: 形の局所変形は均される)。
                let moves = pointMotions(current, prev: prev, next: img, estimator: estimator)
                if let moves {
                    var moved = zip(current, moves).map { PlanePoint(x: $0.x + $1.x, y: $0.y + $1.y) }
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

    /// 点列全体の動き。点が少なければ全点、多い輪郭は代表点(最大12点)を測り、
    /// 残りは輪郭に沿った添字距離で線形補間する。測れた代表点が半分未満なら nil(見失い)。
    static func pointMotions(_ points: [PlanePoint], prev: CGImage, next: CGImage,
                             estimator: MotionEstimating) -> [PlanePoint]? {
        let maxMeasured = 12
        guard points.count > maxMeasured else {
            let moves = points.map { PlanarTracking.cornerMotion($0, prev: prev, next: next, estimator: estimator) }
            guard moves.allSatisfy({ $0 != nil }) else { return nil }
            return moves.map { $0! }
        }
        let stride = Double(points.count) / Double(maxMeasured)
        let reps = (0..<maxMeasured).map { Int(Double($0) * stride) }
        var measured: [Int: PlanePoint] = [:]
        for i in reps {
            if let m = PlanarTracking.cornerMotion(points[i], prev: prev, next: next, estimator: estimator) {
                measured[i] = m
            }
        }
        guard measured.count * 2 >= reps.count, !measured.isEmpty else { return nil }
        // 測れた代表点の間を、輪郭に沿って補間する(測れなかった代表点も補間で埋める)
        let known = measured.keys.sorted()
        return points.indices.map { i in
            if let m = measured[i] { return m }
            // 前後の既知代表点(輪を回って探す)
            let n = points.count
            var prevIdx = known.last!, nextIdx = known.first!
            for k in known where k <= i { prevIdx = k }
            for k in known.reversed() where k >= i { nextIdx = k }
            if prevIdx == nextIdx { return measured[prevIdx]! }
            let span = (nextIdx - prevIdx + n) % n
            let pos = (i - prevIdx + n) % n
            let f = span > 0 ? Double(pos) / Double(span) : 0
            let a = measured[prevIdx]!, b = measured[nextIdx]!
            return PlanePoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
        }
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

// MARK: - 任意輪郭の自動認識

/// Vision の輪郭検出(VNDetectContoursRequest)によるネイティブ実装。
/// 辺・輪郭のあるものならどんな形でも候補にできる。2026-12-11 実機確認:
/// 合成の不規則多角形と曲線楕円を検出できた(生点列は数百〜千点超のため間引き必須)。
/// 輪郭検出は信頼度を返さないので、候補の信頼度は形の締まり(面積と周長)からの目安。
public struct VisionContourProvider: Sendable {
    public var sourceName: String { "native" }
    public init() {}

    /// 1コマから輪郭候補を信頼度順に出す。simplify は間引きの強さ(0〜1、既定 0.3)。
    public func contourCandidates(in image: CGImage, simplify: Double = 0.3) -> [ScreenFitContourCandidate] {
        var raw: [ScreenFitContourCandidate] = []
        // 暗い形/明るい形の両方を拾う(背景との明暗がどちらでも候補に出るように)
        for darkOnLight in [true, false] {
            let request = VNDetectContoursRequest()
            request.contrastAdjustment = 1.0
            request.detectsDarkOnLight = darkOnLight
            request.maximumImageDimension = 1024
            do {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            } catch {
                continue
            }
            guard let observation = request.results?.first else { continue }
            var contours: [VNContour] = []
            func collect(_ c: VNContour) {
                contours.append(c)
                for child in c.childContours { collect(child) }
            }
            for top in observation.topLevelContours { collect(top) }
            for contour in contours where contour.pointCount >= 8 {
                // Vision の座標は左下原点・正規化。こちらは左上原点なので y を反転する
                let points = contour.normalizedPoints.map {
                    PlanePoint(x: Double($0.x), y: 1 - Double($0.y))
                }
                let area = abs(ScreenFitMath.polygonArea(points))
                guard area > 0.002, area < 0.92 else { continue }
                var perimeter = 0.0
                for i in points.indices {
                    let a = points[i], b = points[(i + 1) % points.count]
                    perimeter += hypot(b.x - a.x, b.y - a.y)
                }
                // 締まり具合(円で1)。細長い・ギザギザな輪郭ほど低くする目安
                let compactness = perimeter > 0 ? min(4 * Double.pi * area / (perimeter * perimeter), 1) : 0
                let simplified = ScreenFitMath.simplifyContour(points, amount: simplify)
                guard simplified.count >= 3 else { continue }
                raw.append(ScreenFitContourCandidate(
                    id: newId(), points: simplified,
                    confidence: 0.35 + 0.55 * compactness, source: sourceName))
            }
        }
        return ScreenFitMath.rankContourCandidates(raw)
    }
}

// MARK: - 顔の自動認識

/// 顔候補を出す口。テストでは偽物を差し込む。
public protocol ScreenFitFaceDetecting: Sendable {
    func faceCandidates(in image: CGImage) -> [ScreenFitFaceCandidate]
}

/// Vision の顔検出(VNDetectFaceRectanglesRequest)。既存の顔ぼかし
/// (`VisionFaceDetector`)と同じ検出だが、こちらは信頼度と顔の傾き(roll)も使う。
/// 検出は長辺 480px に縮小してから行う(座標は正規化なので変わらない)。
public struct VisionFaceCandidateDetector: ScreenFitFaceDetecting {
    public init() {}

    public func faceCandidates(in image: CGImage) -> [ScreenFitFaceCandidate] {
        guard let small = VisionFaceDetector.downscaled(image, maxSide: VisionFaceDetector.maxSide)
        else { return [] }
        let request = VNDetectFaceRectanglesRequest()
        do { try VNImageRequestHandler(cgImage: small, options: [:]).perform([request]) }
        catch { return [] }
        let candidates = (request.results ?? []).map { obs -> ScreenFitFaceCandidate in
            let b = obs.boundingBox   // 正規化・左下原点
            let rect = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            // Vision の roll は左下原点基準。画面座標(y下・時計回り正)へは符号を反転する。
            // 合成顔では Vision が検出せず符号の実写確認は未実施(台帳に明記)。
            let roll = obs.roll.map { -Double(truncating: $0) }
            return ScreenFitFaceCandidate(
                id: newId(),
                points: ScreenFitMath.faceQuad(rect: rect, roll: roll ?? 0),
                confidence: Double(obs.confidence), source: "native", roll: roll)
        }
        // 大きい顔・確からしい顔を前に
        return candidates.sorted {
            let areaA = abs(ScreenFitMath.polygonArea($0.points))
            let areaB = abs(ScreenFitMath.polygonArea($1.points))
            return $0.confidence + min(areaA, 0.5) > $1.confidence + min(areaB, 0.5)
        }
    }
}

// MARK: - 顔の追従(再検出+点追従の併用)

extension ScreenFitTracking {
    /// 顔領域の追従。コマごとに顔を再検出し、前回の顔に一番近いものを選ぶ
    /// (別の人へ飛ばないよう、離れすぎた顔は採用しない)。再検出できないコマは
    /// 4隅の小窓位置合わせで橋渡しし、それも失敗が続いたら見失いで止める。
    /// 前後両方向。キャンセル時は nil。
    public static func collectFace(duration: Double, anchorTime: Double, startPoints: [PlanePoint],
                                   smoothness: Double,
                                   detector: ScreenFitFaceDetecting = VisionFaceCandidateDetector(),
                                   estimator: MotionEstimating = VisionMotionEstimator(),
                                   frame: (Double) -> CGImage?,
                                   progress: ((Double) -> Void)? = nil,
                                   shouldCancel: (() -> Bool)? = nil) -> Run? {
        let rate = ObjectTracking.sampleRate
        let total = max(duration.isFinite ? duration : 0, 0)
        let anchor = min(max(anchorTime.isFinite ? anchorTime : 0, 0), total)
        guard let forward = trackFace(from: anchor, to: total, step: 1 / rate,
                                      startPoints: startPoints, smoothness: smoothness,
                                      detector: detector, estimator: estimator,
                                      frame: frame, shouldCancel: shouldCancel) else { return nil }
        progress?(0.5)
        guard let backward = trackFace(from: anchor, to: 0, step: -1 / rate,
                                       startPoints: startPoints, smoothness: smoothness,
                                       detector: detector, estimator: estimator,
                                       frame: frame, shouldCancel: shouldCancel) else { return nil }
        progress?(1)
        var samples = Array(backward.samples.reversed() + forward.samples.dropFirst())
        samples.sort { $0.t < $1.t }
        if !samples.contains(where: { abs($0.t - anchor) < 1e-9 }) {
            samples.append((anchor, startPoints))
            samples.sort { $0.t < $1.t }
        }
        return Run(samples: samples, lostAt: forward.lostAt)
    }

    /// 顔領域を現在位置から先だけ追い直す(「ここから再追従」・見失い後の再検出導線)。
    public static func collectFaceForward(duration: Double, from: Double, startPoints: [PlanePoint],
                                          smoothness: Double,
                                          detector: ScreenFitFaceDetecting = VisionFaceCandidateDetector(),
                                          estimator: MotionEstimating = VisionMotionEstimator(),
                                          frame: (Double) -> CGImage?,
                                          progress: ((Double) -> Void)? = nil,
                                          shouldCancel: (() -> Bool)? = nil) -> Run? {
        let rate = ObjectTracking.sampleRate
        let total = max(duration.isFinite ? duration : 0, 0)
        let start = min(max(from.isFinite ? from : 0, 0), total)
        guard let run = trackFace(from: start, to: total, step: 1 / rate,
                                  startPoints: startPoints, smoothness: smoothness,
                                  detector: detector, estimator: estimator,
                                  frame: frame, shouldCancel: shouldCancel) else { return nil }
        progress?(1)
        var samples = run.samples
        if !samples.contains(where: { abs($0.t - start) < 1e-9 }) {
            samples.insert((start, startPoints), at: 0)
        }
        return Run(samples: samples, lostAt: run.lostAt)
    }

    static func trackFace(from start: Double, to end: Double, step: Double,
                          startPoints: [PlanePoint], smoothness: Double,
                          detector: ScreenFitFaceDetecting, estimator: MotionEstimating,
                          frame: (Double) -> CGImage?,
                          shouldCancel: (() -> Bool)?) -> Run? {
        guard step != 0, startPoints.count == 4 else { return Run(samples: [], lostAt: nil) }
        let span = abs(end - start)
        let nd = (span / abs(step)).rounded(.up)
        let n = max(1, (nd.isFinite && nd < 1_000_000) ? Int(nd) + 1 : 1)
        var samples: [(t: Double, points: [PlanePoint])] = []
        var prevImage: CGImage?
        var current = startPoints
        var gate = TrackingLossGate()
        let alpha = 1 - min(max(smoothness, 0), 1) * 0.8
        func center(_ pts: [PlanePoint]) -> PlanePoint {
            PlanePoint(x: pts.map(\.x).reduce(0, +) / Double(pts.count),
                       y: pts.map(\.y).reduce(0, +) / Double(pts.count))
        }
        for k in 0..<n {
            if shouldCancel?() == true { return nil }
            let t = start + Double(k) * step
            guard let img = frame(t) else {
                if prevImage != nil { _ = gate.evaluate(index: k, rect: nil, confidence: 0) }
                if gate.isLost { break }
                continue
            }
            if prevImage == nil {
                samples.append((t, current))
                prevImage = img
                continue
            }
            var accepted: [PlanePoint]?
            // 1) 再検出: 前回の顔に一番近く、離れすぎていない顔
            let curCenter = center(current)
            let faceWidth = hypot(current[1].x - current[0].x, current[1].y - current[0].y)
            let nearest = detector.faceCandidates(in: img)
                .filter { $0.points.count == 4 }
                .min { hypot(center($0.points).x - curCenter.x, center($0.points).y - curCenter.y)
                     < hypot(center($1.points).x - curCenter.x, center($1.points).y - curCenter.y) }
            if let nearest {
                let c = center(nearest.points)
                let dist = hypot(c.x - curCenter.x, c.y - curCenter.y)
                if dist < max(0.15, faceWidth) {
                    accepted = nearest.points
                }
            }
            // 2) 再検出できないときは4隅の小窓位置合わせで橋渡し
            if accepted == nil, let prev = prevImage {
                let moves = current.map { PlanarTracking.cornerMotion($0, prev: prev, next: img, estimator: estimator) }
                if moves.allSatisfy({ $0 != nil }) {
                    let moved = zip(current, moves).map { PlanePoint(x: $0.x + $1!.x, y: $0.y + $1!.y) }
                    if isPlausible(moved, previous: current, shapeKind: .quad) { accepted = moved }
                }
            }
            if var points = accepted, alpha < 1 {
                points = zip(current, points).map {
                    PlanePoint(x: $0.x + ($1.x - $0.x) * alpha, y: $0.y + ($1.y - $0.y) * alpha)
                }
                accepted = points
            }
            let ok = gate.evaluate(index: k,
                                   rect: accepted.map { _ in CGRect(x: 0, y: 0, width: 1, height: 1) },
                                   confidence: accepted == nil ? 0 : 1)
            if ok, let points = accepted {
                current = points
                samples.append((t, points))
                prevImage = img
            }
            if gate.isLost { break }
        }
        var lostAt: Double?
        if let li = gate.lostIndex {
            lostAt = start + Double(li) * step
            samples = samples.filter { step > 0 ? $0.t < lostAt! : $0.t > lostAt! }
        }
        return Run(samples: samples, lostAt: lostAt)
    }
}
