import Foundation
import CoreGraphics

// 平面トラッキングの計測(第7波 配線): 四角形の4つの隅を、それぞれの周りの小窓の位置合わせ(Vision の
// 平行移動の位置合わせ。`VisionMotionEstimator`)でコマごとに追う。
// 座標は x右・y下・左上原点の正規化(0〜1)で、`PlanarTrack` と同じ。
// 方式の選定(実測): コマ全体のホモグラフィ位置合わせ(VNHomographicImageRegistrationRequest)は、合成した平行移動でも
// 16px の移動を約 4px と測り不正確。隅ごとの物体追跡(VNTrackObjectRequest)は、隅を含む小領域では信頼度が低く(0.2 前後)
// 隅が追えなかった。小窓の位置合わせは平行移動の測定が実績のある経路なので、これを隅ごとに使う。
// 近似: 隅の周りの窓が 1 コマの間は平行移動とみなす(遠近・回転は隅ごとの動きの差として四角形に現れる)。窓に特徴が
// 乏しいと測れない(見失い判定で打ち切る)。誤差はコマごとに積もる。実写での精度は未確認。

public enum PlanarTracking {
    /// 隅の周りの小窓の一辺(コマの短辺に対する割合)。
    public static let windowSize = 0.3

    /// 追跡の結果: 時刻ごとの四角形(見失ったコマは nil)と、見失った時刻。
    public struct Run: Equatable, Sendable {
        public var quads: [PlanarQuad?]
        public var lostAt: Double?
    }

    /// 追う四角形が潰れた・極端に拡縮した・画面から大きく外れたら見失いとみなす。
    static func isPlausible(_ q: PlanarQuad, previous: PlanarQuad) -> Bool {
        guard q.isValid else { return false }
        let a = PlanarMath.area(of: q), b = PlanarMath.area(of: previous)
        guard b > 1e-9, a / b > 0.2, a / b < 5 else { return false }
        let cx = q.corners.map(\.x).reduce(0, +) / 4, cy = q.corners.map(\.y).reduce(0, +) / 4
        return cx > -0.1 && cx < 1.1 && cy > -0.1 && cy < 1.1
    }

    /// 隅 `p`(正規化)の周りの窓(画素)。画面の外へはみ出さないように寄せ、最小 16px。nil は窓が取れない。
    static func window(around p: PlanePoint, in image: CGImage) -> CGRect? {
        let w = Double(image.width), h = Double(image.height)
        let side = max(16, min(w, h) * windowSize)
        guard side <= w, side <= h, p.x.isFinite, p.y.isFinite else { return nil }
        let x = min(max(p.x * w - side / 2, 0), w - side), y = min(max(p.y * h - side / 2, 0), h - side)
        return CGRect(x: x.rounded(), y: y.rounded(), width: side.rounded(), height: side.rounded())
    }

    /// 前のコマ→いまのコマの、隅の動き(正規化)。窓が取れない・測れないときは nil。
    static func cornerMotion(_ p: PlanePoint, prev: CGImage, next: CGImage, estimator: MotionEstimating) -> PlanePoint? {
        guard prev.width == next.width, prev.height == next.height,
              let rect = window(around: p, in: prev),
              let a = prev.cropping(to: rect), let b = next.cropping(to: rect),
              let d = estimator.displacement(from: a, to: b) else { return nil }
        return PlanePoint(x: Double(d.dx) / Double(prev.width), y: Double(d.dy) / Double(prev.height))
    }

    /// 四角形の 4 隅を追う。サンプル間隔は `ObjectTracking.sampleRate`。
    /// 見失ったら(測れない・潰れた・飛んだ状態が `TrackingLossGate` の回数続く)連続の先頭で打ち切り、`lostAt` を入れる。キャンセル時は nil。
    public static func collectRun(duration: Double, startQuad: PlanarQuad,
                                  estimator: MotionEstimating = VisionMotionEstimator(),
                                  frame: (Double) -> CGImage?,
                                  progress: ((Double) -> Void)? = nil,
                                  shouldCancel: (() -> Bool)? = nil) -> Run? {
        guard startQuad.isValid else { return Run(quads: [], lostAt: 0) }
        let rate = ObjectTracking.sampleRate
        let nd = (max(duration.isFinite ? duration : 0, 0) * rate).rounded(.up)
        let n = max(1, (nd.isFinite && nd < 10_000_000) ? Int(nd) + 1 : 1)
        var quads: [PlanarQuad?] = []
        var prevImage: CGImage?
        var current = startQuad
        var gate = TrackingLossGate()
        for k in 0..<n {
            if shouldCancel?() == true { return nil }
            let t = Double(k) / rate
            guard let img = frame(t) else {
                if prevImage != nil { _ = gate.evaluate(index: k, rect: nil, confidence: 0) }
                quads.append(nil); progress?(Double(k + 1) / Double(n))
                if gate.isLost { break }
                continue
            }
            if let prev = prevImage {
                var accepted: PlanarQuad?
                let moves = current.corners.map { cornerMotion($0, prev: prev, next: img, estimator: estimator) }
                if moves.allSatisfy({ $0 != nil }) {
                    let q = PlanarQuad(corners: zip(current.corners, moves).map { PlanePoint(x: $0.x + $1!.x, y: $0.y + $1!.y) })
                    if isPlausible(q, previous: current) { accepted = q }
                }
                let ok = gate.evaluate(index: k, rect: accepted.map { _ in CGRect(x: 0, y: 0, width: 1, height: 1) }, confidence: accepted == nil ? 0 : 1)
                if ok, let q = accepted {
                    current = q; quads.append(q)
                    // 採用したコマだけを次の計測基準にする(BC4-03)。棄却したコマを基準にすると、
                    // 次の移動量が「棄てたコマ→次コマ」で測られて棄却区間の動きが欠落し、遅れが残る。
                    prevImage = img
                } else { quads.append(nil) }
            } else {
                quads.append(current)
                prevImage = img
            }
            progress?(Double(k + 1) / Double(n))
            if gate.isLost { break }
        }
        var lostAt: Double?
        if let li = gate.lostIndex {
            lostAt = Double(li) / rate
            quads = Array(quads.prefix(li))
        }
        return Run(quads: quads, lostAt: lostAt)
    }

    /// 追跡の生結果 → 保存用の `PlanarTrack`(サンプルの時刻は 1/sampleRate 刻み・クリップの頭から)。使える四角形が無ければ nil。
    public static func makeTrack(sourceClipId: String, startQuad: PlanarQuad, run: Run) -> PlanarTrack? {
        let rate = ObjectTracking.sampleRate
        let samples = run.quads.enumerated().map { PlanarTrackSample(t: Double($0.offset) / rate, quad: $0.element) }
        let track = PlanarTrack(sourceClipId: sourceClipId, startQuad: startQuad, samples: samples, lostAt: run.lostAt).normalized
        return track.hasValidSamples ? track : nil
    }
}
