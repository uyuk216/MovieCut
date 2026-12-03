import Foundation
import CoreGraphics
import CoreImage

// MARK: - 擬似カメラロール（被写体追従の仮想カメラ。仕様 07）
//
// 固定カメラの映像クリップに「仮想カメラ」（切り抜き窓 = 中心位置・拡大率・回転の時間変化）を付け、
// 被写体の追跡結果からカメラワークを自動生成する。座標はすべて素材に対する割合（0〜1、原点は左上、y は下向き）。
// 拡大率 1.0 = 全体表示（素材全体が見える。C-01: 適用前後で見た目が変わらない）。
// 窓の大きさは素材 ÷ 拡大率（縦横とも同じ比率。窓の縦横比は素材と同じ）で、描画側は窓の中身を
// 元の絵の枠いっぱいに表示する（＝デジタルズーム）。回転は絵が時計回りに傾く向きを正とする
// （クリップの回転と同じ読み方）。

/// カメラキーフレーム（ある時刻の仮想カメラの状態）。時刻はクリップの頭からの秒。
public struct PseudoCameraKeyframe: Codable, Equatable, Sendable {
    public var t: Double
    /// 窓の中心 x（素材幅に対する割合）。
    public var cx: Double
    /// 窓の中心 y（素材高さに対する割合）。
    public var cy: Double
    /// 拡大率（1 = 全体表示。大きいほど寄る）。
    public var zoom: Double
    /// 回転（度。絵が時計回りに傾く向きが正）。
    public var rotation: Double

    public init(t: Double, cx: Double = 0.5, cy: Double = 0.5, zoom: Double = 1, rotation: Double = 0) {
        self.t = t; self.cx = cx; self.cy = cy; self.zoom = zoom; self.rotation = rotation
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: ["t", "cx", "cy", "zoom", "rotation"])
        t = l.double("t") ?? 0
        cx = l.double("cx") ?? 0.5
        cy = l.double("cy") ?? 0.5
        zoom = l.double("zoom") ?? 1
        rotation = l.double("rotation") ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(t, forKey: AnyKey("t"))
        try c.encode(cx, forKey: AnyKey("cx"))
        try c.encode(cy, forKey: AnyKey("cy"))
        try c.encode(zoom, forKey: AnyKey("zoom"))
        try c.encode(rotation, forKey: AnyKey("rotation"))
    }
}

/// ある時刻の仮想カメラの状態（補間・クランプ後の評価値）。
public struct PseudoCameraState: Equatable, Sendable {
    public var cx: Double
    public var cy: Double
    public var zoom: Double
    public var rotation: Double

    public init(cx: Double = 0.5, cy: Double = 0.5, zoom: Double = 1, rotation: Double = 0) {
        self.cx = cx; self.cy = cy; self.zoom = zoom; self.rotation = rotation
    }

    /// 全体表示そのもの（窓 = 素材全体）か。
    public var isIdentity: Bool {
        abs(cx - 0.5) < 1e-9 && abs(cy - 0.5) < 1e-9 && abs(zoom - 1) < 1e-9 && abs(rotation) < 1e-9
    }
}

/// 擬似カメラロール一式（クリップに紐づく。仕様 07 §7）。`Clip.pseudoCamera` に持つ。
public struct PseudoCamera: Codable, Equatable, Sendable {
    /// 有効か（オフでもパラメータとキーフレームは保持される。R-03）。既定は有効。
    public var enabled: Bool = true
    /// 寄り: 被写体の目標の大きさ（画面高さに対する割合。P-01）。既定 0.7。
    public var targetHeight: Double = 0.7
    /// 追従の滑らかさ 0〜1（強いほどゆったり。P-02）。既定 0.5。
    public var smoothness: Double = 0.5
    /// 追従の遅れ（秒。P-03）。既定 0.12。
    public var lag: Double = 0.12
    /// 手ブレ感 0〜1（P-04）。既定 0。
    public var handheld: Double = 0
    /// 手ブレの位相オフセット（秒）。分割・頭トリムでクリップの頭がずれても揺れが途切れないよう、
    /// 切り取られた分だけ位相を進めて保持する（`state(at:)` は t + shakeOffset で揺れを評価する）。既定 0。
    public var shakeOffset: Double = 0
    /// 追従対象の指定矩形（素材に対する割合。C-02）。未指定なら書かない。
    public var subjectRect: TrackRect? = nil
    /// カメラキーフレーム列（時刻順）。
    public var keyframes: [PseudoCameraKeyframe] = []
    /// 知らないキー（保持して書き戻す）。
    public var extra: [String: JSONValue] = [:]

    /// 拡大率の上限（寄りの上限。実効解像度は 1 ÷ 拡大率）。
    public static let maxZoom = 8.0
    /// 回転の範囲（度）。
    public static let maxRotation = 45.0

    static let knownKeys: Set<String> = ["enabled", "targetHeight", "smoothness", "lag", "handheld", "shakeOffset", "subjectRect", "keyframes"]

    public init() {}

    /// 値を整えた形（パラメータは範囲内、キーフレームは有限・時刻順・重複なし、各値は範囲内）。
    public var normalized: PseudoCamera {
        var p = self
        func cl(_ v: Double, _ r: ClosedRange<Double>, _ d: Double) -> Double { v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : d }
        p.targetHeight = cl(targetHeight, 0.1...1, 0.7)
        p.smoothness = cl(smoothness, 0...1, 0.5)
        p.lag = cl(lag, 0...2, 0.12)
        p.handheld = cl(handheld, 0...1, 0)
        p.shakeOffset = shakeOffset.isFinite ? shakeOffset : 0
        if let r = subjectRect { p.subjectRect = r.isValid ? r.normalized : nil }
        var seen: [PseudoCameraKeyframe] = []
        for k in keyframes where k.t.isFinite && k.t >= 0 {
            let kk = PseudoCameraKeyframe(t: k.t,
                                          cx: cl(k.cx, 0...1, 0.5), cy: cl(k.cy, 0...1, 0.5),
                                          zoom: cl(k.zoom, 1...Self.maxZoom, 1),
                                          rotation: cl(k.rotation, -Self.maxRotation...Self.maxRotation, 0))
            if let i = seen.firstIndex(where: { abs($0.t - kk.t) < 1e-9 }) { seen[i] = kk } else { seen.append(kk) }
        }
        p.keyframes = seen.sorted { $0.t < $1.t }
        return p
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        enabled = l.bool("enabled") ?? true
        targetHeight = l.double("targetHeight") ?? 0.7
        smoothness = l.double("smoothness") ?? 0.5
        lag = l.double("lag") ?? 0.12
        handheld = l.double("handheld") ?? 0
        shakeOffset = l.double("shakeOffset") ?? 0
        subjectRect = l.value("subjectRect")
        keyframes = l.value("keyframes") ?? []
        extra = l.extra()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
        if !enabled { try c.encode(false, forKey: AnyKey("enabled")) }
        try c.encode(targetHeight, forKey: AnyKey("targetHeight"))
        try c.encode(smoothness, forKey: AnyKey("smoothness"))
        try c.encode(lag, forKey: AnyKey("lag"))
        try c.encode(handheld, forKey: AnyKey("handheld"))
        if shakeOffset != 0 { try c.encode(shakeOffset, forKey: AnyKey("shakeOffset")) }
        try c.encodeIfPresent(subjectRect, forKey: AnyKey("subjectRect"))
        if !keyframes.isEmpty { try c.encode(keyframes, forKey: AnyKey("keyframes")) }
    }

    // MARK: 状態の評価

    /// キーフレームだけから補間した状態（手ブレを含まない）。キーが無ければ全体表示。
    /// キー間は滑らかな曲線（easeInOut）でつなぐ（M-03）。範囲外は端のキーの値を保つ。
    public func keyframeState(at t: Double) -> PseudoCameraState {
        guard let first = keyframes.first else { return PseudoCameraState() }
        guard let last = keyframes.last, keyframes.count > 1 else {
            return PseudoCameraState(cx: first.cx, cy: first.cy, zoom: first.zoom, rotation: first.rotation)
        }
        if t <= first.t { return PseudoCameraState(cx: first.cx, cy: first.cy, zoom: first.zoom, rotation: first.rotation) }
        if t >= last.t { return PseudoCameraState(cx: last.cx, cy: last.cy, zoom: last.zoom, rotation: last.rotation) }
        var i = 0
        while i < keyframes.count - 2 && keyframes[i + 1].t < t { i += 1 }
        let a = keyframes[i], b = keyframes[i + 1]
        let span = b.t - a.t
        let u = span > 0 ? Ease.easeInOut.apply(min(max((t - a.t) / span, 0), 1)) : 0
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * u }
        return PseudoCameraState(cx: mix(a.cx, b.cx), cy: mix(a.cy, b.cy),
                                 zoom: mix(a.zoom, b.zoom), rotation: mix(a.rotation, b.rotation))
    }

    /// 時刻 t の状態（キーフレーム補間 + 手ブレの揺れ）。描画と表示はこれを使う。
    /// 手ブレは決定的な正弦波の重ね（Mac / Windows で同じ値になる。乱数は使わない）。
    /// 揺れの位相は t + shakeOffset で評価する（分割・頭トリムで位相が途切れないため）。
    /// 拡大率 1 では窓に余白が無いため、揺れは描画側のクランプで消える（寄っているときだけ効く）。
    public func state(at t: Double) -> PseudoCameraState {
        var s = keyframeState(at: t)
        if handheld > 0 {
            let ts = t + shakeOffset
            let a = handheld * 0.008
            let w = 2 * Double.pi
            s.cx += a * (sin(ts * w * 0.31 + 1.7) * 0.6 + sin(ts * w * 0.83 + 0.4) * 0.4)
            s.cy += a * (sin(ts * w * 0.47 + 4.1) * 0.6 + sin(ts * w * 1.13 + 2.2) * 0.4)
        }
        return s
    }

    // MARK: 分割 / 頭トリム（キーフレームはクリップの頭基準の時刻を持つ。全体精査 領域10 B1 と同じ作法）

    /// 分割: 切れ目に補間したキーを両側へ足して、値が途切れないようにする。
    /// 手ブレの位相は右側へ cut だけ引き継ぐ（右側の局所時刻 t は元の t + cut に対応する）。
    public func split(at cut: Double) -> (left: PseudoCamera, right: PseudoCamera) {
        guard !keyframes.isEmpty else {
            var r = self
            r.shakeOffset = shakeOffset + cut
            return (self, r.normalized)
        }
        let boundary = keyframeState(at: cut)
        var l = self
        l.keyframes = (keyframes.filter { $0.t < cut - 1e-9 }
            + [PseudoCameraKeyframe(t: cut, cx: boundary.cx, cy: boundary.cy, zoom: boundary.zoom, rotation: boundary.rotation)]).sorted { $0.t < $1.t }
        var r = self
        r.shakeOffset = shakeOffset + cut
        r.keyframes = ([PseudoCameraKeyframe(t: 0, cx: boundary.cx, cy: boundary.cy, zoom: boundary.zoom, rotation: boundary.rotation)]
            + keyframes.filter { $0.t > cut + 1e-9 }.map {
                PseudoCameraKeyframe(t: $0.t - cut, cx: $0.cx, cy: $0.cy, zoom: $0.zoom, rotation: $0.rotation)
            }).sorted { $0.t < $1.t }
        return (l.normalized, r.normalized)
    }

    /// 頭トリム（頭が d 進む）: キーを -d する。頭より前は落とし、新しい頭の値が変わらないよう時刻 0 のキーを足す。
    /// 手ブレの位相は d だけ引き継ぐ（新しい局所時刻 t は元の t + d に対応する）。
    public func shiftedByHead(_ d: Double) -> PseudoCamera {
        guard d != 0 else { return self }
        var p = self
        p.shakeOffset = shakeOffset + d
        guard !keyframes.isEmpty else { return p.normalized }
        let head = keyframeState(at: d)
        var ks = keyframes.filter { $0.t > d + 1e-9 }.map {
            PseudoCameraKeyframe(t: $0.t - d, cx: $0.cx, cy: $0.cy, zoom: $0.zoom, rotation: $0.rotation)
        }
        if keyframes.contains(where: { $0.t < d - 1e-9 }) || (keyframes.first.map { $0.t > 1e-9 } ?? false) {
            ks.insert(PseudoCameraKeyframe(t: 0, cx: head.cx, cy: head.cy, zoom: head.zoom, rotation: head.rotation), at: 0)
        }
        p.keyframes = ks
        return p.normalized
    }
}

// MARK: - 窓の計算

public enum PseudoCameraMath {
    /// 切り抜きの実効解像度（出力に対する割合。M-05）。拡大率を上げると下がる。
    public static func effectiveResolution(zoom: Double) -> Double {
        zoom.isFinite && zoom > 0 ? 1 / zoom : 1
    }

    /// クリップの表示枠（キャンバス画素、TransformBox）の中での窓の枠。主プレビューの重ね表示用。
    /// 窓は素材に対する割合で決まるので、枠の大きさは表示枠 ÷ 拡大率、回転は表示枠の回転 + カメラの回転。
    public static func windowBox(in box: TransformBox, state s: PseudoCameraState, flipH: Bool = false, flipV: Bool = false) -> TransformBox {
        let z = max(s.zoom, 1e-9)
        var lx = (s.cx - 0.5) * box.width, ly = (s.cy - 0.5) * box.height
        if flipH { lx = -lx }
        if flipV { ly = -ly }
        let a = box.rotation * Double.pi / 180
        let cx = Double(box.center.x) + lx * cos(a) - ly * sin(a)
        let cy = Double(box.center.y) + lx * sin(a) + ly * cos(a)
        // カメラの回転は、絵を時計回りに回して窓を水平に切り出すため、窓側では逆向きに出る。
        // 反転が片方だけのときは鏡像になるので、回転の向きもさらに逆になる。
        let camRot = (flipH != flipV) ? s.rotation : -s.rotation
        return TransformBox(center: CGPoint(x: cx, y: cy),
                            width: box.width / z, height: box.height / z,
                            rotation: box.rotation + camRot)
    }

    /// 状態から窓の矩形（素材に対する割合。回転は含まない外形ではなく、回転前の窓そのもの）。
    public static func windowRect(_ s: PseudoCameraState) -> CGRect {
        let w = 1 / max(s.zoom, 1e-9)
        return CGRect(x: s.cx - w / 2, y: s.cy - w / 2, width: w, height: w)
    }

    /// 窓が素材の外にはみ出さないよう、中心と拡大率を整えた状態。
    /// 回転した窓の外接矩形が素材に収まることまで見る（画素空間で計算する）。
    public static func clamped(_ s: PseudoCameraState, sourceWidth: Double, sourceHeight: Double) -> PseudoCameraState {
        guard sourceWidth > 0, sourceHeight > 0, s.zoom.isFinite, s.zoom > 0 else { return PseudoCameraState() }
        var zoom = min(max(s.zoom, 1), PseudoCamera.maxZoom)
        let rad = abs(s.rotation) * Double.pi / 180
        let co = abs(cos(rad)), si = abs(sin(rad))
        func bbox(_ z: Double) -> (w: Double, h: Double) {
            let ww = sourceWidth / z, wh = sourceHeight / z
            return (ww * co + wh * si, ww * si + wh * co)
        }
        var b = bbox(zoom)
        if b.w > sourceWidth || b.h > sourceHeight {
            zoom *= max(b.w / sourceWidth, b.h / sourceHeight)
            b = bbox(zoom)
        }
        func cl(_ v: Double, _ lo: Double, _ hi: Double) -> Double { hi < lo ? (lo + hi) / 2 : min(max(v, lo), hi) }
        let cx = cl(s.cx * sourceWidth, b.w / 2, sourceWidth - b.w / 2) / sourceWidth
        let cy = cl(s.cy * sourceHeight, b.h / 2, sourceHeight - b.h / 2) / sourceHeight
        return PseudoCameraState(cx: cx.isFinite ? cx : 0.5, cy: cy.isFinite ? cy : 0.5,
                                 zoom: zoom, rotation: s.rotation.isFinite ? s.rotation : 0)
    }

    /// 静止クロップを通した矩形（追跡はクロップ前の素材座標、カメラはクロップ後の絵に効くため、
    /// 生成時に追跡矩形をクロップ後の座標へ移す）。クロップが空ならそのまま。
    public static func rectThroughCrop(_ r: TrackRect, crop: Crop) -> TrackRect {
        if crop.isEmpty { return r }
        let w = max(0.001, 1 - crop.l - crop.r), h = max(0.001, 1 - crop.t - crop.b)
        return TrackRect(x: (r.x - crop.l) / w, y: (r.y - crop.t) / h, w: r.w / w, h: r.h / h)
    }
}

// MARK: - 追跡結果からの生成

public enum PseudoCameraGenerator {
    /// 追跡結果からカメラキーフレームを生成する（C-03〜C-05）。
    /// - 遅れ: 追跡を `lag` 秒前の位置で読む（被写体より遅れて付いてくる）。
    /// - 見失い・画面外: 直前の有効な矩形を保持する（最後の位置で静止し、戻れば再開する）。
    /// - 滑らかさ: 中心は `AutoReframe.smooth`（前後両方向で位相ずれなし）、拡大率はその 1.5 倍の時定数。
    /// - 回転は作らない（M-04）。キーは間引いて手で直せる量にする。
    public static func generate(track: ObjectTrack, params: PseudoCamera, duration: Double, crop: Crop? = nil) -> [PseudoCameraKeyframe] {
        let p = params.normalized
        guard duration.isFinite, duration > 0, track.hasValidSamples else { return [] }
        let rate = ObjectTracking.sampleRate
        let n = max(1, Int((duration * rate).rounded(.up)) + 1)
        let dt = 1 / rate
        // 遅れを効かせた時刻で矩形を読み、取れない区間は直前の有効値を保持する
        var rects: [TrackRect] = []
        rects.reserveCapacity(n)
        var last: TrackRect? = nil
        var leadingGap = 0
        for k in 0..<n {
            let t = Double(k) * dt
            if let r = track.rect(at: t - p.lag) { last = TrackRect(r) }
            if let l = last { rects.append(l) } else { leadingGap += 1 }
        }
        guard let firstRect = rects.first else { return [] }
        // 先頭で矩形が取れなかった分は最初の矩形で埋める（列の添字 = 時刻を保つ）
        if leadingGap > 0 { rects = Array(repeating: firstRect, count: leadingGap) + rects }
        let times = rects.indices.map { Double($0) * dt }
        var cx = rects.map { $0.centerX }, cy = rects.map { $0.centerY }
        var zoom = rects.map { r -> Double in
            let h = crop.map { PseudoCameraMath.rectThroughCrop(r, crop: $0).h } ?? r.h
            return min(max(p.targetHeight / max(h, 0.01), 1), PseudoCamera.maxZoom)
        }
        if let crop, !crop.isEmpty {
            cx = rects.map { PseudoCameraMath.rectThroughCrop($0, crop: crop).centerX }
            cy = rects.map { PseudoCameraMath.rectThroughCrop($0, crop: crop).centerY }
        }
        let centerTau = 0.05 + 1.15 * p.smoothness
        cx = AutoReframe.smooth(cx, dt: dt, tau: centerTau)
        cy = AutoReframe.smooth(cy, dt: dt, tau: centerTau)
        zoom = AutoReframe.smooth(zoom, dt: dt, tau: centerTau * 1.5)
        return thin(times: times, cx: cx, cy: cy, zoom: zoom)
    }

    /// キー列の間引き: 直線補間からのずれが許容量を超えない範囲でキーを減らす。
    /// 許容量は中心 0.002（素材比）・拡大率 0.01。間隔は最大 1 秒空けない。
    static func thin(times: [Double], cx: [Double], cy: [Double], zoom: [Double]) -> [PseudoCameraKeyframe] {
        let n = times.count
        guard n > 0 else { return [] }
        func key(_ i: Int) -> PseudoCameraKeyframe {
            PseudoCameraKeyframe(t: times[i], cx: cx[i], cy: cy[i], zoom: zoom[i], rotation: 0)
        }
        if n <= 2 { return (0..<n).map(key) }
        var out: [PseudoCameraKeyframe] = [key(0)]
        var a = 0
        while a < n - 1 {
            var b = a + 1
            // a→b の直線で a+1...b-1 が収まる間は b を伸ばす（ただし 1 秒は超えない。隣のコマ同士は必ず収まる）
            while b < n - 1, times[b + 1] - times[a] <= 1.0, fits(a: a, b: b + 1, times: times, cx: cx, cy: cy, zoom: zoom) {
                b += 1
            }
            out.append(key(b))
            a = b
        }
        return out
    }

    private static func fits(a: Int, b: Int, times: [Double], cx: [Double], cy: [Double], zoom: [Double]) -> Bool {
        guard b - a > 1 else { return true }
        let span = times[b] - times[a]
        guard span > 0 else { return true }
        for k in (a + 1)..<b {
            let u = (times[k] - times[a]) / span
            if abs(cx[k] - (cx[a] + (cx[b] - cx[a]) * u)) > 0.002 { return false }
            if abs(cy[k] - (cy[a] + (cy[b] - cy[a]) * u)) > 0.002 { return false }
            if abs(zoom[k] - (zoom[a] + (zoom[b] - zoom[a]) * u)) > 0.01 { return false }
        }
        return true
    }
}

// MARK: - 描画（窓の切り出し）

public enum PseudoCameraRenderer {
    /// 状態の窓で切り出した絵。全体表示（identity）のときは元の絵をそのまま返す。
    /// 回転が無いときは画素の切り抜き（`Renderer.cropped` と同じ作法。y は上から）、
    /// 回転があるときは CI で中心まわりに回してから窓を切り出す。
    public static func frame(_ im: CGImage, state raw: PseudoCameraState) -> CGImage? {
        let iw = Double(im.width), ih = Double(im.height)
        guard iw > 0, ih > 0 else { return nil }
        let st = PseudoCameraMath.clamped(raw, sourceWidth: iw, sourceHeight: ih)
        if st.isIdentity { return im }
        let ww = max(1, (iw / st.zoom).rounded()), wh = max(1, (ih / st.zoom).rounded())
        if abs(st.rotation) < 1e-9 {
            let x0 = min(max(((st.cx - 0.5 / st.zoom) * iw).rounded(), 0), iw - ww)
            let y0 = min(max(((st.cy - 0.5 / st.zoom) * ih).rounded(), 0), ih - wh)
            return im.cropping(to: CGRect(x: x0, y: y0, width: ww, height: wh))
        }
        let ci = CIImage(cgImage: im)
        let cxPx = st.cx * iw, cyUp = (1 - st.cy) * ih
        var m = CGAffineTransform(translationX: -cxPx, y: -cyUp)
        m = m.concatenating(CGAffineTransform(rotationAngle: CGFloat(-st.rotation * Double.pi / 180)))
        m = m.concatenating(CGAffineTransform(translationX: ww / 2, y: wh / 2))
        let rect = CGRect(x: 0, y: 0, width: ww, height: wh)
        let out = ci.transformed(by: m).cropped(to: rect)
        return ciContext.createCGImage(out, from: rect)
    }
}
