import Foundation
import CoreGraphics

// MARK: - 顔モーションキャプチャ(第1段: 目と口)
//
// 実写の顔の動きを検出 → パラメータ抽出 → 量子化し、結果をクリップの `faceCapture`
// (FaceCaptureTrack)として保存する。評価時は従来の駆動源(台本タグ・音声口パク・
// 自動瞬き)へ項目別に上書きする(キャプチャがカバーする区間だけ)。
// 設計: round13 design-face-mocap / round15 design-facecapture-format /
// round19 design-face-mocap-stage1-detail。
// - Vision は App 側。Core は Vision の型を持たない観測(FaceLandmarkObservation)を
//   受け取り、抽出・量子化・保存・評価解決の純粋ロジックだけを持つ。
// - 保存するのは量子化済みの離散状態だけ(連続パラメータは保存しない)。閾値を
//   後から変えても、保存済みプロジェクトの再生結果は変わらない。

// MARK: - 観測(App 側の検出結果を Core へ渡す型)

/// 顔ランドマークの 1 時刻分の観測。座標は元映像の正規化座標(0〜1・左上原点)。
/// 点列は点数・順序に依存しない抽出(重心・極値)だけに使う。
public struct FaceLandmarkObservation: Equatable, Sendable {
    /// クリップ内相対秒。
    public var time: Double
    /// 顔の枠(元映像の正規化座標・左上原点)。
    public var faceRect: CGRect
    /// 顔の傾き(度数法。VNFaceObservation 由来)。無ければ nil。
    public var roll: Double?
    /// 顔の左右の向き(度数法)。第1段では保存のみ。
    public var yaw: Double?
    public var leftEye: [CGPoint]
    public var rightEye: [CGPoint]
    public var outerLips: [CGPoint]
    public var innerLips: [CGPoint]
    /// 第2段用に受け口だけ用意し、第1段では使わない。
    public var leftEyebrow: [CGPoint]
    public var rightEyebrow: [CGPoint]

    public init(time: Double, faceRect: CGRect, roll: Double? = nil, yaw: Double? = nil,
                leftEye: [CGPoint] = [], rightEye: [CGPoint] = [],
                outerLips: [CGPoint] = [], innerLips: [CGPoint] = [],
                leftEyebrow: [CGPoint] = [], rightEyebrow: [CGPoint] = []) {
        self.time = time; self.faceRect = faceRect; self.roll = roll; self.yaw = yaw
        self.leftEye = leftEye; self.rightEye = rightEye
        self.outerLips = outerLips; self.innerLips = innerLips
        self.leftEyebrow = leftEyebrow; self.rightEyebrow = rightEyebrow
    }
}

// MARK: - 定数(初期値。すべて要実写調整)

/// 抽出・量子化の定数。1 か所に集約し、実写調整はここだけを直す。
public struct FaceCaptureThresholds: Equatable, Sendable {
    /// 検出間隔(秒)。
    public var detectionInterval: Double = 1.0 / 15.0
    /// 目の開き(EAR 相当)がこの値未満で「閉」側。
    public var earClose: Double = 0.16
    /// 目の開きがこの値以上で「開」側。2 値の間が half 帯。
    public var earOpen: Double = 0.26
    /// 口の開きがこの値以上で開く。
    public var mouthOpenThresh: Double = 0.22
    /// 口の開きがこの値以下で閉じる(開閾値との差がヒステリシス幅)。
    public var mouthCloseThresh: Double = 0.13
    /// 母音判定: 口幅 ÷ 顔幅がこの値以上で「横に広い」。
    public var wideWidth: Double = 0.34
    /// 母音判定: 口幅 ÷ 顔幅がこの値以下で「狭い」。
    public var narrowWidth: Double = 0.26
    /// 母音判定: 開きの中間。
    public var openMid: Double = 0.30
    /// 母音判定: この開き以上で大きく開いた「a」。
    public var bigOpen: Double = 0.45
    /// 目の状態変更の最小保持(秒)。
    public var eyeMinHold: Double = 0.05
    /// 口の開閉変更の最小保持(秒)。
    public var mouthMinHold: Double = 0.05
    /// 母音変更の最小保持(秒)。
    public var vowelMinHold: Double = 0.1
    /// 観測の空白がこの秒数を超えたら、再検出時に状態機械を初期化する。
    public var resetGap: Double = 1.0
    /// 状態保持サンプルを足す間隔(秒)。カバー判定の上限(1.0 秒)より短くし、
    /// 状態が長く続く連続観測区間でもカバーが切れないようにする。候補の保留中は
    /// 保持サンプルを出さない(後述)ため、その分の余裕も見込んだ値。
    public var holdInterval: Double = 0.8

    public init() {}
}

// MARK: - パラメータ抽出

/// 観測から取り出した連続パラメータ(保存はしない。量子化への入力)。
public struct FaceCaptureParameters: Equatable, Sendable {
    /// 目の開き(角線で分けた上下まぶた重心の距離 ÷ 角間距離)。取れなければ nil。
    public var eyeOpen: Double?
    /// 口の開き(内唇の上下重心の距離 ÷ 口幅)。取れなければ nil。
    public var mouthOpen: Double?
    /// 口幅 ÷ 顔幅。取れなければ nil。
    public var widthRatio: Double?

    public init(eyeOpen: Double? = nil, mouthOpen: Double? = nil, widthRatio: Double? = nil) {
        self.eyeOpen = eyeOpen; self.mouthOpen = mouthOpen; self.widthRatio = widthRatio
    }
}

public enum FaceCaptureExtraction {
    /// 観測 1 件から連続パラメータを取り出す。比率は顔ローカル座標系
    /// (roll を戻し、顔幅で割る)で計算し、顔の大きさ・傾きに依存させない。
    public static func parameters(from o: FaceLandmarkObservation) -> FaceCaptureParameters {
        let roll = (o.roll?.isFinite == true) ? (o.roll ?? 0) : 0
        func finitePoints(_ pts: [CGPoint]) -> [CGPoint] { pts.filter { $0.x.isFinite && $0.y.isFinite } }
        func finiteValue(_ v: Double?) -> Double? { v.flatMap { $0.isFinite ? $0 : nil } }
        let eyes = [eyeOpenness(finitePoints(o.leftEye), faceRect: o.faceRect, roll: roll),
                    eyeOpenness(finitePoints(o.rightEye), faceRect: o.faceRect, roll: roll)].compactMap { $0 }
        let eye = eyes.isEmpty ? nil : eyes.reduce(0, +) / Double(eyes.count)
        var mouthOpen: Double? = nil
        var widthRatio: Double? = nil
        if let m = mouthMeasure(outer: finitePoints(o.outerLips), inner: finitePoints(o.innerLips), faceRect: o.faceRect, roll: roll) {
            mouthOpen = m.open
            widthRatio = m.width
        }
        return FaceCaptureParameters(eyeOpen: finiteValue(eye), mouthOpen: finiteValue(mouthOpen), widthRatio: finiteValue(widthRatio))
    }

    /// 片目の開き。点列の左右端を角とし、角線で上下に分けた重心間の距離 ÷ 角間距離。
    /// 片側の点群が空なら nil。
    public static func eyeOpenness(_ points: [CGPoint], faceRect: CGRect, roll: Double) -> Double? {
        let local = localPoints(points, faceRect: faceRect, roll: roll)
        return openingRatio(corners: local, measure: local)
    }

    /// 口の開きと口幅。角は外唇の左右端、上下の分離は内唇で行う。
    public static func mouthMeasure(outer: [CGPoint], inner: [CGPoint], faceRect: CGRect, roll: Double)
        -> (open: Double, width: Double)? {
        let outerLocal = localPoints(outer, faceRect: faceRect, roll: roll)
        let innerLocal = localPoints(inner, faceRect: faceRect, roll: roll)
        guard let a = outerLocal.min(by: { $0.x < $1.x }), let b = outerLocal.max(by: { $0.x < $1.x }),
              a.x != b.x || a.y != b.y else { return nil }
        let width = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
        guard width > 1e-12, let open = openingRatio(corners: outerLocal, measure: innerLocal) else { return nil }
        return (open, width)
    }

    /// 母音の分類(開いている間のみ)。判定順は表の上から、先に当たったものが勝ち。
    public static func vowel(mouthOpen: Double, widthRatio: Double, thresholds th: FaceCaptureThresholds) -> String {
        if widthRatio >= th.wideWidth && mouthOpen < th.openMid { return "i" }
        if mouthOpen >= th.bigOpen { return "a" }
        if widthRatio <= th.narrowWidth && mouthOpen >= th.openMid { return "o" }
        if widthRatio <= th.narrowWidth && mouthOpen < th.openMid { return "u" }
        return "e"
    }

    /// 画像正規化座標 → 顔ローカル座標(中心原点・顔幅 1・y は下向き)。
    static func localPoints(_ points: [CGPoint], faceRect: CGRect, roll: Double) -> [(x: Double, y: Double)] {
        let cx = Double(faceRect.midX), cy = Double(faceRect.midY)
        let w = Double(faceRect.width)
        guard w.isFinite, w > 1e-9 else { return [] }
        let a = -roll * .pi / 180
        let ca = cos(a), sa = sin(a)
        return points.map { p in
            let dx = (Double(p.x) - cx) / w, dy = (Double(p.y) - cy) / w
            return (dx * ca - dy * sa, dx * sa + dy * ca)
        }
    }

    /// 角線(左右端の 2 点を通る直線)で測点群を上下に分け、重心間の距離 ÷ 角間距離。
    /// 上が負・下が正(画像座標の約束)。片側が空なら nil。
    static func openingRatio(corners: [(x: Double, y: Double)], measure: [(x: Double, y: Double)]) -> Double? {
        guard let a = corners.min(by: { $0.x < $1.x }), let b = corners.max(by: { $0.x < $1.x }),
              a.x != b.x || a.y != b.y else { return nil }
        let dx = b.x - a.x, dy = b.y - a.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 1e-12 else { return nil }
        var upSum = 0.0, upN = 0, dnSum = 0.0, dnN = 0
        for p in measure {
            let d = (dx * (p.y - a.y) - dy * (p.x - a.x)) / len
            if d < 0 { upSum += d; upN += 1 } else if d > 0 { dnSum += d; dnN += 1 }
        }
        guard upN > 0, dnN > 0 else { return nil }
        return ((dnSum / Double(dnN)) - (upSum / Double(upN))) / len
    }
}

// MARK: - 保存形式(FaceCaptureTrack)

/// 目の量子化状態。形式の文字列と 1 対 1。
public enum FaceCaptureEye: String, Equatable, Sendable {
    case open, half, closed
}

/// 口の量子化状態。語彙は `RigMouth` と完全一致させる。
public enum FaceCaptureMouth: Equatable, Sendable {
    case closed
    case open
    case vowel(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "closed": self = .closed
        case "open": self = .open
        case "a", "i", "u", "e", "o": self = .vowel(rawValue)
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .closed: return "closed"
        case .open: return "open"
        case .vowel(let k): return k
        }
    }

    /// 評価で使う `RigMouth` への変換(変換はここ 1 か所だけ)。
    public var rigMouth: RigMouth {
        switch self {
        case .closed: return .closed
        case .open: return .open
        case .vowel(let k): return .vowel(k)
        }
    }
}

/// サンプルの `head`(頭の連続量)。座標は元映像の正規化座標(映像フレーム基準)。
public struct FaceCaptureHead: Equatable, Sendable {
    /// 顔中心 x(0〜1)。
    public var x: Double
    /// 顔中心 y(0〜1)。
    public var y: Double
    /// 顔幅(0〜1)。
    public var size: Double
    /// 傾き(度数法、−180〜180)。
    public var roll: Double
    /// 左右の向き(度数法)。第1段では保存のみで評価・焼き込みには使わない。
    public var yaw: Double?

    public init(x: Double, y: Double, size: Double, roll: Double = 0, yaw: Double? = nil) {
        self.x = x; self.y = y; self.size = size; self.roll = roll; self.yaw = yaw
    }

    /// 範囲に収めたもの。中心・大きさが使えない形なら nil(項目だけ落とす)。
    public var normalized: FaceCaptureHead? {
        guard x.isFinite, y.isFinite, size.isFinite, size > 0 else { return nil }
        func wrap(_ v: Double) -> Double {
            var r = v.truncatingRemainder(dividingBy: 360)
            if r > 180 { r -= 360 }
            if r <= -180 { r += 360 }
            return r
        }
        return FaceCaptureHead(x: x, y: y, size: size,
                               roll: roll.isFinite ? wrap(roll) : 0,
                               yaw: yaw.flatMap { $0.isFinite ? wrap($0) : nil })
    }
}

extension FaceCaptureHead: Codable {
    private enum CodingKeys: String, CodingKey { case x, y, size, roll, yaw }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? .nan
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? .nan
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? .nan
        roll = try c.decodeIfPresent(Double.self, forKey: .roll) ?? 0
        yaw = try c.decodeIfPresent(Double.self, forKey: .yaw)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(size, forKey: .size)
        try c.encode(roll, forKey: .roll)
        try c.encodeIfPresent(yaw, forKey: .yaw)
    }
}

/// 軌跡の 1 サンプル(その時刻の rig 上書き一式)。無いキーは「その項目は上書きしない」。
public struct FaceCaptureSample: Equatable, Sendable {
    /// クリップ内相対秒。
    public var t: Double
    public var eye: FaceCaptureEye?
    public var mouth: FaceCaptureMouth?
    /// 眉スロットの添字(第2段。第1段では書かない)。
    public var brow: Int?
    /// 表情プリセット名(第2段。第1段では書かない)。
    public var expr: String?
    public var head: FaceCaptureHead?
    /// 知らないキーを捨てずに保持する。
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["t", "eye", "mouth", "brow", "expr", "head"]

    public init(t: Double, eye: FaceCaptureEye? = nil, mouth: FaceCaptureMouth? = nil,
                brow: Int? = nil, expr: String? = nil, head: FaceCaptureHead? = nil) {
        self.t = t; self.eye = eye; self.mouth = mouth; self.brow = brow; self.expr = expr; self.head = head
    }

    /// 上書きか頭情報のどれかを持つか。
    public var hasContent: Bool { eye != nil || mouth != nil || brow != nil || expr != nil || head != nil }
}

extension FaceCaptureSample: Codable {
    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        t = l.double("t") ?? .nan
        // 未知の列挙値はその項目だけ無効として読み飛ばす(サンプル全体は落とさない)
        eye = l.string("eye").flatMap(FaceCaptureEye.init(rawValue:))
        mouth = l.string("mouth").flatMap(FaceCaptureMouth.init(rawValue:))
        brow = l.int("brow")
        expr = l.string("expr")
        head = l.value("head")
        extra = l.extra()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(t, forKey: AnyKey("t"))
        if let eye { try c.encode(eye.rawValue, forKey: AnyKey("eye")) }
        if let mouth { try c.encode(mouth.rawValue, forKey: AnyKey("mouth")) }
        try c.encodeIfPresent(brow, forKey: AnyKey("brow"))
        try c.encodeIfPresent(expr, forKey: AnyKey("expr"))
        try c.encodeIfPresent(head, forKey: AnyKey("head"))
    }
}

/// 評価解決の結果(時刻 t の上書き一式)。nil の項目は従来の駆動源を使う。
public struct FaceCaptureOverride: Equatable, Sendable {
    public var eye: FaceCaptureEye?
    public var mouth: RigMouth?
    public var brow: Int?
    public var expression: String?

    public init(eye: FaceCaptureEye? = nil, mouth: RigMouth? = nil, brow: Int? = nil, expression: String? = nil) {
        self.eye = eye; self.mouth = mouth; self.brow = brow; self.expression = expression
    }
}

/// 顔キャプチャの軌跡(クリップの `faceCapture` に保存される)。
/// 目・口・眉は「状態が変わった時刻だけ」の変化点サンプル、`head` だけ等間隔サンプル。
public struct FaceCaptureTrack: Equatable, Sendable {
    /// 形式の版。
    public var version: Int = 1
    /// 時刻昇順のサンプル列。
    public var samples: [FaceCaptureSample] = []
    /// 知らないキーを捨てずに保持する(将来版の `headBake` などもここで往復する)。
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["version", "samples"]

    /// カバー判定の最大間隔(秒)。`FaceTrack.maxGap` と同値。
    public static let maxGap = 1.0
    /// `head` サンプルの上限(超過時は間引いて全体を残す)。
    public static let maxHeadSamples = 7200

    public init(version: Int = 1, samples: [FaceCaptureSample] = []) {
        self.version = version; self.samples = samples
    }

    /// 使えるサンプル(内容を持ち、時刻が有効)があるか。
    public var hasValidSamples: Bool {
        samples.contains { $0.hasContent && $0.t.isFinite && $0.t >= 0 }
    }

    /// 範囲に収めたもの: 時刻の昇順化・同一時刻の後勝ちマージ・無効な項目の除去・
    /// `head` の上限間引き。
    public var normalized: FaceCaptureTrack {
        var out = self
        var cleaned: [FaceCaptureSample] = []
        for var s in samples {
            guard s.t.isFinite, s.t >= 0 else { continue }
            if let h = s.head { s.head = h.normalized }
            cleaned.append(s)
        }
        cleaned = cleaned.enumerated()
            .sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }
            .map { $0.element }
        var merged: [FaceCaptureSample] = []
        for s in cleaned {
            if let last = merged.last, last.t == s.t {
                var m = last
                if let v = s.eye { m.eye = v }
                if let v = s.mouth { m.mouth = v }
                if let v = s.brow { m.brow = v }
                if let v = s.expr { m.expr = v }
                if let v = s.head { m.head = v }
                merged[merged.count - 1] = m
            } else {
                merged.append(s)
            }
        }
        merged = merged.filter { $0.hasContent }
        // head の上限: 頭情報だけを持つサンプルも含め、間引いて全体を残す
        let headIdx = merged.indices.filter { merged[$0].head != nil }
        if headIdx.count > Self.maxHeadSamples {
            let stride = Int((Double(headIdx.count) / Double(Self.maxHeadSamples)).rounded(.up))
            var keep = Set<Int>()
            for (k, idx) in headIdx.enumerated() where k % stride == 0 { keep.insert(idx) }
            for idx in headIdx where !keep.contains(idx) { merged[idx].head = nil }
            merged = merged.filter { $0.hasContent }
        }
        out.samples = merged
        return out
    }

    /// 時刻 t の上書き一式。項目ごとに独立に決める: その項目の値を持つ直近
    /// (t 以前)サンプルとの差が `maxGap` 以内ならカバーし、それ以外は nil
    /// (従来評価に落ちる)。自動瞬きは、目がカバーされる区間では呼び出し側が
    /// 評価しない(この解決が eye を返している間がその区間)。
    public func override(at t: Double) -> FaceCaptureOverride {
        var result = FaceCaptureOverride()
        guard t.isFinite else { return result }
        for s in samples where s.t <= t && t - s.t <= Self.maxGap {
            if let eye = s.eye { result.eye = eye }
            if let mouth = s.mouth { result.mouth = mouth.rigMouth }
            if let brow = s.brow { result.brow = brow }
            if let expr = s.expr { result.expression = expr }
        }
        return result
    }

    /// 分割: サンプル列を区間で切り分け、右側の時刻を新しいクリップ内相対へ直す
    /// (キー列・ObjectTrack の分割と同じ作法)。内容の無い側は nil。
    public func split(at cut: Double) -> (left: FaceCaptureTrack?, right: FaceCaptureTrack?) {
        var l = self
        l.samples = samples.filter { $0.t <= cut }
        var r = self
        r.samples = samples.filter { $0.t >= cut }.map { s in
            var s = s
            s.t -= cut
            return s
        }
        // 分割点で有効だった状態を右側の t=0 へ持ち越す(分割の前後で絵が変わらないように)。
        // 元の軌跡でカバーされていた項目だけが対象(直近サンプルが maxGap 以内)。
        var carry = FaceCaptureSample(t: 0)
        for s in samples where s.t < cut && cut - s.t <= Self.maxGap {
            if let v = s.eye { carry.eye = v }
            if let v = s.mouth { carry.mouth = v }
            if let v = s.brow { carry.brow = v }
            if let v = s.expr { carry.expr = v }
            if let v = s.head { carry.head = v }
        }
        if carry.hasContent { r.samples.insert(carry, at: 0) }
        let ln = l.normalized, rn = r.normalized
        return (ln.hasValidSamples ? ln : nil, rn.hasValidSamples ? rn : nil)
    }
}

extension FaceCaptureTrack: Codable {
    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        version = l.int("version") ?? 1
        samples = l.value("samples") ?? []
        extra = l.extra()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra where !Self.knownKeys.contains(k) { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(version, forKey: AnyKey("version"))
        try c.encode(samples, forKey: AnyKey("samples"))
    }
}

// MARK: - 量子化(観測列 → 軌跡)

public enum FaceCaptureBuilder {
    /// 観測列から軌跡を作る。同じ入力には必ず同じ結果(時刻順に処理する状態機械)。
    /// 顔が検出できない時刻は観測自体が無いものとして渡すこと(空白は時刻の空白で表す)。
    public static func build(observations: [FaceLandmarkObservation],
                             thresholds th: FaceCaptureThresholds = FaceCaptureThresholds()) -> FaceCaptureTrack {
        let obs = observations.filter { $0.time.isFinite }.sorted { $0.time < $1.time }
        guard !obs.isEmpty else { return FaceCaptureTrack() }
        let params = obs.map { FaceCaptureExtraction.parameters(from: $0) }
        // 中央値フィルタは空白(resetGap 超)を跨いで窓を取らないよう、連続区間ごとに適用する
        var eyeFiltered: [Double?] = params.map { $0.eyeOpen }
        var mouthFiltered: [Double?] = params.map { $0.mouthOpen }
        var segStart = 0
        for i in obs.indices {
            let isSegEnd = i == obs.count - 1 || obs[i + 1].time - obs[i].time > th.resetGap
            guard isSegEnd else { continue }
            let range = segStart...i
            let ef = medianFiltered(range.map { params[$0].eyeOpen })
            let mf = medianFiltered(range.map { params[$0].mouthOpen })
            for (j, idx) in range.enumerated() { eyeFiltered[idx] = ef[j]; mouthFiltered[idx] = mf[j] }
            segStart = i + 1
        }

        var emissions: [FaceCaptureSample] = []
        var started = false
        var eyeState: FaceCaptureEye = .open
        var mouthClosed = true
        var currentVowel: String? = nil
        var eyeCandidate: (state: FaceCaptureEye, since: Double)? = nil
        var mouthCandidate: (closed: Bool, since: Double, vowel: String?)? = nil
        var vowelCandidate: (vowel: String, since: Double)? = nil
        var lastTime: Double? = nil
        /// 項目ごとの直近サンプルの時刻(保持サンプルの間隔管理。共有すると
        /// 片方の変化がもう片方の保持を遅らせてカバーが切れるため、分けて持つ)。
        var eyeLastEmit: Double? = nil
        var mouthLastEmit: Double? = nil
        var eyeSeen = false
        var mouthSeen = false

        func mouthToken() -> FaceCaptureMouth {
            if mouthClosed { return .closed }
            return currentVowel.map { .vowel($0) } ?? .open
        }
        func classify(mouthOpen: Double, widthRatio: Double?) -> String? {
            guard let w = widthRatio else { return nil }
            return FaceCaptureExtraction.vowel(mouthOpen: mouthOpen, widthRatio: w, thresholds: th)
        }

        for (i, o) in obs.enumerated() {
            // 空白が resetGap を超えたら、状態機械を初期状態から再開する
            if let lt = lastTime, o.time - lt > th.resetGap {
                started = false
                eyeState = .open; mouthClosed = true; currentVowel = nil
                eyeCandidate = nil; mouthCandidate = nil; vowelCandidate = nil
                eyeLastEmit = nil; mouthLastEmit = nil; eyeSeen = false; mouthSeen = false
            }
            lastTime = o.time
            let eyeVal = eyeFiltered[i]
            let mouthVal = mouthFiltered[i]
            let eyeWasSeen = eyeSeen
            let mouthWasSeen = mouthSeen
            if eyeVal != nil { eyeSeen = true }
            if mouthVal != nil { mouthSeen = true }

            if !started {
                // 区間の開始サンプル: その時点の状態をそのまま確定させる。
                // 値が観測できなかった項目はサンプルに入れない(上書きしない)。
                if let v = eyeVal { eyeState = eyeInstant(from: .open, value: v, thresholds: th) }
                if let v = mouthVal {
                    if v >= th.mouthOpenThresh {
                        mouthClosed = false
                        currentVowel = classify(mouthOpen: v, widthRatio: params[i].widthRatio)
                    } else {
                        mouthClosed = true; currentVowel = nil
                    }
                }
                let initial = FaceCaptureSample(t: o.time,
                                                eye: eyeVal != nil ? eyeState : nil,
                                                mouth: mouthVal != nil ? mouthToken() : nil)
                if initial.hasContent { emissions.append(initial) }
                if eyeVal != nil { eyeLastEmit = o.time }
                if mouthVal != nil { mouthLastEmit = o.time }
                started = true
                continue
            }

            // 目: ヒステリシスで瞬時状態を作り、最小保持を満たしたら確定する
            if let v = eyeVal {
                let inst = eyeInstant(from: eyeState, value: v, thresholds: th)
                if inst == eyeState {
                    eyeCandidate = nil
                    // 区間の途中から初めて観測できた項目は、その時点の状態でサンプルを出す
                    // (出さないと、状態が変わるまで未カバーのままになる)
                    if !eyeWasSeen {
                        emissions.append(FaceCaptureSample(t: o.time, eye: eyeState))
                        eyeLastEmit = max(eyeLastEmit ?? o.time, o.time)
                    }
                } else {
                    if eyeCandidate?.state != inst { eyeCandidate = (inst, o.time) }
                    if let c = eyeCandidate, o.time - c.since >= th.eyeMinHold {
                        eyeState = c.state
                        emissions.append(FaceCaptureSample(t: c.since, eye: c.state))
                        eyeLastEmit = max(eyeLastEmit ?? c.since, c.since)
                        eyeCandidate = nil
                    }
                }
            }

            // 口: 開閉の遷移(最小保持つき)。閉 → 開の瞬間はその観測の母音を採用する
            if let v = mouthVal {
                let targetClosed = mouthClosed ? v < th.mouthOpenThresh : v <= th.mouthCloseThresh
                if targetClosed == mouthClosed {
                    mouthCandidate = nil
                    if !mouthWasSeen {
                        emissions.append(FaceCaptureSample(t: o.time, mouth: mouthToken()))
                        mouthLastEmit = max(mouthLastEmit ?? o.time, o.time)
                    }
                } else {
                    if mouthCandidate?.closed != targetClosed {
                        mouthCandidate = (targetClosed, o.time,
                                          targetClosed ? nil : classify(mouthOpen: v, widthRatio: params[i].widthRatio))
                    }
                    if let c = mouthCandidate, o.time - c.since >= th.mouthMinHold {
                        mouthClosed = c.closed
                        currentVowel = c.closed ? nil : c.vowel
                        emissions.append(FaceCaptureSample(t: c.since, mouth: mouthToken()))
                        mouthLastEmit = max(mouthLastEmit ?? c.since, c.since)
                        mouthCandidate = nil
                        vowelCandidate = nil
                    }
                }
                // 開いている間の母音の変更(最小保持は長め)
                if !mouthClosed, mouthCandidate == nil, let v2 = classify(mouthOpen: v, widthRatio: params[i].widthRatio) {
                    if v2 == currentVowel {
                        vowelCandidate = nil
                    } else {
                        if vowelCandidate?.vowel != v2 { vowelCandidate = (v2, o.time) }
                        if let c = vowelCandidate, o.time - c.since >= th.vowelMinHold {
                            currentVowel = c.vowel
                            emissions.append(FaceCaptureSample(t: c.since, mouth: .vowel(c.vowel)))
                            mouthLastEmit = max(mouthLastEmit ?? c.since, c.since)
                            vowelCandidate = nil
                        }
                    }
                }
            }

            // 候補が holdInterval を超えて確定しない場合は破棄する(閾値付近の
            // ちらつきで候補が残り続け、保持が止まってカバーが切れるのを防ぐ)。
            if let c = eyeCandidate, o.time - c.since > th.holdInterval { eyeCandidate = nil }
            if let c = mouthCandidate, o.time - c.since > th.holdInterval { mouthCandidate = nil }
            if let c = vowelCandidate, o.time - c.since > th.holdInterval { vowelCandidate = nil }
            // 状態が長く続く区間では保持サンプルを足し、カバー(直近サンプルから
            // maxGap 以内)が切れないようにする。判定と間隔は項目ごと: 候補が保留中の
            // 項目は出さない(遷移は候補の初出時刻で確定するため、現在時刻で旧状態の
            // 保持を出すと、確定した新状態を時刻順で上書きしてしまう)。
            var holdEye: FaceCaptureEye? = nil
            var holdMouth: FaceCaptureMouth? = nil
            if eyeSeen, eyeCandidate == nil, let le = eyeLastEmit, o.time - le >= th.holdInterval {
                holdEye = eyeState
            }
            if mouthSeen, mouthCandidate == nil, vowelCandidate == nil,
               let lm = mouthLastEmit, o.time - lm >= th.holdInterval {
                holdMouth = mouthToken()
            }
            if holdEye != nil || holdMouth != nil {
                emissions.append(FaceCaptureSample(t: o.time, eye: holdEye, mouth: holdMouth))
                if holdEye != nil { eyeLastEmit = o.time }
                if holdMouth != nil { mouthLastEmit = o.time }
            }
        }

        // head は等間隔サンプルとして同じ列へ混ぜる(時刻が同じものは正規化でマージされる)
        var all = emissions
        for o in obs {
            let r = o.faceRect
            guard r.width.isFinite, r.width > 0, r.height.isFinite, r.height > 0,
                  r.midX.isFinite, r.midY.isFinite else { continue }
            all.append(FaceCaptureSample(t: o.time, head: FaceCaptureHead(
                x: Double(r.midX), y: Double(r.midY), size: Double(r.width),
                roll: o.roll ?? 0, yaw: o.yaw)))
        }
        return FaceCaptureTrack(version: 1, samples: all).normalized
    }

    /// 現在の状態と開き量から、ヒステリシス込みの瞬時状態を作る。
    static func eyeInstant(from current: FaceCaptureEye, value: Double, thresholds th: FaceCaptureThresholds) -> FaceCaptureEye {
        switch current {
        case .open:
            if value < th.earClose { return .closed }
            if value < th.earOpen { return .half }
            return .open
        case .half:
            if value < th.earClose { return .closed }
            if value >= th.earOpen { return .open }
            return .half
        case .closed:
            if value >= th.earOpen { return .open }
            if value >= th.earClose { return .half }
            return .closed
        }
    }

    /// 3 点中央値フィルタ(nil は列から除いて詰める。端はある分だけで中央値を取る)。
    /// 移動平均にしないのは、瞬き(2〜3 サンプル)の深さを潰さないため。
    static func medianFiltered(_ values: [Double?]) -> [Double?] {
        let present = values.enumerated().compactMap { i, v in v.map { (i, $0) } }
        guard !present.isEmpty else { return values }
        var filtered: [Int: Double] = [:]
        for (k, pair) in present.enumerated() {
            let lo = max(0, k - 1), hi = min(present.count - 1, k + 1)
            let window = present[lo...hi].map { $0.1 }.sorted()
            let m = window.count / 2
            filtered[pair.0] = window.count % 2 == 1 ? window[m] : (window[m - 1] + window[m]) / 2
        }
        return values.indices.map { filtered[$0] }
    }
}
