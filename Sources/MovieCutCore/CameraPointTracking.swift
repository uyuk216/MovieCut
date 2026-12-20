import Foundation
import CoreGraphics
import Vision

// MARK: - 3D カメラ解析フェーズ1(特徴点の検出・追跡を実映像へ接続)
//
// 設計: round18 design-3d-camera-phase1。構成は既存の定型に合わせる:
// - 点群追跡器はプロトコル `CameraPointTracking` で差し込める(RectTracking と同じ流儀)。
//   Vision への依存は `VisionPointTracker` と座標変換に閉じる。
// - 実行器 `CameraTrackAnalysis.run` は ObjectTracking.collectRun と同型で、
//   区間長・フレーム供給・追跡器を受け取り、観測列と実行メタを返す。
// - 推定はフェーズ0 の `CameraEstimator.estimate` を無変更で呼ぶ(App 側)。
// 座標は全段を通して正規化座標(0〜1・左上原点)。時刻はクリップ内相対
// (クリップ頭 = 0。姿勢サンプルの時刻基準もクリップ内相対で確定させる)。

/// 点群追跡器の差し込み口。1 本の連続した流れとして、コマを順に渡す。
public protocol CameraPointTracking: AnyObject {
    /// 画像から新しい特徴点を選ぶ。既存点・選択済みの点と `minDistance` 以上
    /// 離し、`maxCount` 件まで。正規化座標(左上原点)で返す。
    func seedPoints(in image: CGImage, maxCount: Int, minDistance: Double, avoiding existing: [PlanePoint]) -> [PlanePoint]
    /// 前のコマから点を追う。入力と同じ並びで、生き残った点の現在位置を返す
    /// (落ちた点は nil)。
    func trackPoints(_ points: [PlanePoint], in image: CGImage) -> [PlanePoint?]
}

/// 実行器の結果。取消時は run 自体が nil を返す(部分結果は返さない)。
public struct CameraAnalysisOutcome: Sendable {
    public enum Stop: Sendable {
        /// 最後まで処理した。
        case completed
        /// コマが取れなかった(素材の読み込み失敗)。
        case frameUnavailable
        /// 初期シードが下限未満だった。
        case insufficientSeeds
        /// 途中で全点が消えた(観測はそこまで)。
        case pointsExhausted
    }
    public var observations: [CameraObservation]
    public var framesProcessed: Int
    public var stop: Stop

    public init(observations: [CameraObservation], framesProcessed: Int, stop: Stop) {
        self.observations = observations; self.framesProcessed = framesProcessed; self.stop = stop
    }
}

public enum CameraTrackAnalysis {
    /// サンプリング間隔の基本値(秒)。
    public static let baseInterval = 1.0 / 15.0
    /// 上限フレーム数。間隔は `max(baseInterval, duration / maxFrames)` で決まる。
    public static let maxFrames = 1800
    /// 同時生存点の上限。
    public static let maxPoints = 400
    /// 生存点がこの数を切ったら再シードする。
    public static let reseedThreshold = 60
    /// 初期シードの下限(これ未満は特徴不足として打ち切る)。
    public static let minSeedPoints = 20
    // 注: 落ちた点は即終了する(下記の run のコメント参照)。
    /// 点同士の最小間隔(正規化座標)。
    public static let minPointDistance = 0.02
    /// 解析画像の長辺上限(px)。
    public static let analysisMaxSide = 960

    public static func frameInterval(duration: Double) -> Double {
        max(baseInterval, duration / Double(maxFrames))
    }

    /// 追跡の実行: 先頭コマでシードし、以後は追跡 → 観測記録を繰り返す。
    /// - frame: クリップ内相対時刻のコマ(解析用に長辺 960px へ縮小してから追跡器へ渡す)。
    /// - progress: (処理済みフレーム数, 総数)。毎フレーム呼ばれる(間引きは呼び出し側)。
    /// - shouldCancel: true を返したら打ち切り、nil を返す。
    public static func run(duration: Double, tracker: CameraPointTracking,
                           frame: (Double) -> CGImage?,
                           progress: ((Int, Int) -> Void)? = nil,
                           shouldCancel: (() -> Bool)? = nil) -> CameraAnalysisOutcome? {
        guard duration.isFinite, duration > 0 else {
            return CameraAnalysisOutcome(observations: [], framesProcessed: 0, stop: .frameUnavailable)
        }
        let interval = frameInterval(duration: duration)
        let n = min(maxFrames, Int((duration / interval).rounded(.down)) + 1)
        var observations: [CameraObservation] = []
        var alive: [(id: String, point: PlanePoint)] = []
        var nextSerial = 0
        func newId() -> String {
            let id = "p\(nextSerial)"
            nextSerial += 1
            return id
        }
        var processed = 0
        for k in 0..<n {
            if shouldCancel?() == true { return nil }
            let t = Double(k) * interval
            guard let raw = frame(t) else {
                return CameraAnalysisOutcome(observations: observations, framesProcessed: processed, stop: .frameUnavailable)
            }
            let img = VisionFaceDetector.downscaled(raw, maxSide: analysisMaxSide) ?? raw
            processed += 1
            if k == 0 {
                let seeds = tracker.seedPoints(in: img, maxCount: maxPoints, minDistance: minPointDistance, avoiding: [])
                guard seeds.count >= minSeedPoints else {
                    return CameraAnalysisOutcome(observations: [], framesProcessed: processed, stop: .insufficientSeeds)
                }
                for p in seeds {
                    let id = newId()
                    alive.append((id, p))
                    observations.append(CameraObservation(time: t, pointId: id, point: p))
                }
            } else {
                let moved = tracker.trackPoints(alive.map { $0.point }, in: img)
                var next: [(id: String, point: PlanePoint)] = []
                next.reserveCapacity(alive.count)
                for (idx, a) in alive.enumerated() {
                    if idx < moved.count, let p = moved[idx],
                       p.x.isFinite, p.y.isFinite, p.x >= 0, p.x <= 1, p.y >= 0, p.y <= 1 {
                        next.append((a.id, p))
                        observations.append(CameraObservation(time: t, pointId: a.id, point: p))
                    }
                    // 落ちた点は即終了する: フレーム間フロー型の追跡器は、古い位置に
                    // 1 コマ分の変位を足しても正しい位置に戻らず、遅れた外れ値を
                    // 同じ ID で記録してしまうため(累積フローで進める方式は採らない)。
                }
                alive = next
                if alive.isEmpty {
                    return CameraAnalysisOutcome(observations: observations, framesProcessed: processed, stop: .pointsExhausted)
                }
                if alive.count < reseedThreshold {
                    let seeds = tracker.seedPoints(in: img, maxCount: maxPoints - alive.count,
                                                   minDistance: minPointDistance, avoiding: alive.map { $0.point })
                    for p in seeds {
                        let id = newId()
                        alive.append((id, p))
                        observations.append(CameraObservation(time: t, pointId: id, point: p))
                    }
                }
            }
            progress?(processed, n)
        }
        return CameraAnalysisOutcome(observations: observations, framesProcessed: processed, stop: .completed)
    }
}

// MARK: - Vision 実装

/// Vision の顕著性でシードし、密オプティカルフローで追う追跡器。
/// 前後方向検査(往復誤差 1.5px 超は観測落ち)で質の悪い点を落とす。
/// 注意: フローバッファの画素座標の向き(y の符号)は実写での検証が前提
/// (対話セッション側のスモークで確認する。座標変換は `moved` に閉じてある)。
public final class VisionPointTracker: CameraPointTracking {
    /// 前後方向検査の往復誤差の上限(px、解析解像度換算)。
    public static let maxRoundTripError = 1.5

    private var previousImage: CGImage?

    public init() {}

    public func seedPoints(in image: CGImage, maxCount: Int, minDistance: Double, avoiding existing: [PlanePoint]) -> [PlanePoint] {
        previousImage = image
        guard maxCount > 0 else { return [] }
        let boxes = Self.salientBoxes(in: image)
        var candidates: [(point: PlanePoint, score: Double)] = []
        for gy in 0..<9 {
            for gx in 0..<16 {
                let p = PlanePoint(x: (Double(gx) + 0.5) / 16, y: (Double(gy) + 0.5) / 9)
                candidates.append((p, Self.score(p, in: boxes)))
            }
        }
        for b in boxes {
            for gy in 0..<3 {
                for gx in 0..<3 {
                    let p = PlanePoint(x: b.rect.minX + b.rect.width * (Double(gx) + 0.5) / 3,
                                       y: b.rect.minY + b.rect.height * (Double(gy) + 0.5) / 3)
                    candidates.append((p, Self.score(p, in: boxes)))
                }
            }
        }
        candidates.sort {
            $0.score != $1.score ? $0.score > $1.score
                : ($0.point.y != $1.point.y ? $0.point.y < $1.point.y : $0.point.x < $1.point.x)
        }
        var selected: [PlanePoint] = []
        let minSq = minDistance * minDistance
        outer: for c in candidates {
            if selected.count >= maxCount { break }
            for q in existing + selected {
                let dx = c.point.x - q.x, dy = c.point.y - q.y
                if dx * dx + dy * dy < minSq { continue outer }
            }
            selected.append(c.point)
        }
        return selected
    }

    public func trackPoints(_ points: [PlanePoint], in image: CGImage) -> [PlanePoint?] {
        guard let prev = previousImage else {
            previousImage = image
            return points.map { $0 }
        }
        previousImage = image
        guard !points.isEmpty else { return [] }
        // フローの格子は対象画像(targeted)側に定義される。前方向(prev → 今)は
        // targeted=prev / handler=今、後方向はその逆で得る(符号は moved 側で吸収)。
        guard let fwd = Self.flowBuffer(from: image, to: prev),
              let bwd = Self.flowBuffer(from: prev, to: image) else {
            return points.map { _ in nil }
        }
        let w = Double(image.width), h = Double(image.height)
        return points.map { p in
            guard let f = Self.sampleFlow(fwd, at: p) else { return nil }
            let moved = Self.moved(p, flow: f, width: w, height: h)
            guard moved.x >= 0, moved.x <= 1, moved.y >= 0, moved.y <= 1 else { return nil }
            guard let b = Self.sampleFlow(bwd, at: moved) else { return nil }
            let back = Self.moved(moved, flow: b, width: w, height: h)
            let err = ((back.x - p.x) * w * (back.x - p.x) * w + (back.y - p.y) * h * (back.y - p.y) * h).squareRoot()
            return err <= Self.maxRoundTripError ? moved : nil
        }
    }

    /// フロー(画素単位の変位)を正規化座標の移動へ直す。
    /// 符号は引く向き: Vision のフローの値は「対象画像の画素位置から見た
    /// 対応点のずれ」とは逆向きに返るため、位置から差し引いて使う。
    /// 根拠は実測テスト testVisionTrackerMovesPointsInKnownDirection
    /// (既知の (+8, +4) px 移動で、返り値がその向きになることを固定)。
    static func moved(_ p: PlanePoint, flow: (dx: Double, dy: Double), width: Double, height: Double) -> PlanePoint {
        PlanePoint(x: p.x - flow.dx / width, y: p.y - flow.dy / height)
    }

    /// 顕著な領域(左上原点へ変換済み)と、その確信度。
    static func salientBoxes(in image: CGImage) -> [(rect: CGRect, confidence: Double)] {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) } catch { return [] }
        guard let observation = request.results?.first else { return [] }
        return (observation.salientObjects ?? []).map { o in
            let b = o.boundingBox   // 正規化・左下原点
            return (CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height), Double(o.confidence))
        }
    }

    static func score(_ p: PlanePoint, in boxes: [(rect: CGRect, confidence: Double)]) -> Double {
        var best = 0.0
        for b in boxes where p.x >= b.rect.minX && p.x <= b.rect.maxX && p.y >= b.rect.minY && p.y <= b.rect.maxY {
            best = max(best, b.confidence)
        }
        return best
    }

    /// ハンドラに `from` を渡し、`to` を対象画像にした密フローのバッファ。
    /// 返るベクトルは `to` の格子上で、`to` の画素を `from` の位置へ移す変位。
    static func flowBuffer(from: CGImage, to: CGImage) -> CVPixelBuffer? {
        let request = VNGenerateOpticalFlowRequest(targetedCGImage: to)
        request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        do { try VNImageRequestHandler(cgImage: from, options: [:]).perform([request]) } catch { return nil }
        return request.results?.first?.pixelBuffer
    }

    /// フローバッファを正規化座標の点でバイリニア補間して読む(2 成分 float 前提)。
    static func sampleFlow(_ buffer: CVPixelBuffer, at p: PlanePoint) -> (dx: Double, dy: Double)? {
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard w > 0, h > 0,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_TwoComponent32Float else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let fx = min(max(p.x * Double(w) - 0.5, 0), Double(w - 1))
        let fy = min(max(p.y * Double(h) - 0.5, 0), Double(h - 1))
        let x0 = Int(fx), y0 = Int(fy)
        let x1 = min(x0 + 1, w - 1), y1 = min(y0 + 1, h - 1)
        let tx = fx - Double(x0), ty = fy - Double(y0)
        func value(_ x: Int, _ y: Int) -> (Double, Double) {
            let ptr = base.advanced(by: y * rowBytes + x * MemoryLayout<Float32>.size * 2)
                .assumingMemoryBound(to: Float32.self)
            return (Double(ptr[0]), Double(ptr[1]))
        }
        let v00 = value(x0, y0), v10 = value(x1, y0), v01 = value(x0, y1), v11 = value(x1, y1)
        let dx = (v00.0 * (1 - tx) + v10.0 * tx) * (1 - ty) + (v01.0 * (1 - tx) + v11.0 * tx) * ty
        let dy = (v00.1 * (1 - tx) + v10.1 * tx) * (1 - ty) + (v01.1 * (1 - tx) + v11.1 * tx) * ty
        guard dx.isFinite, dy.isFinite else { return nil }
        return (dx, dy)
    }
}
