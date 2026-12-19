import Foundation

/// 音MAD 向けの「拍→キーフレーム」自動生成(V7)。UI にも Undo にも依存しない純粋な計算。
/// 結果は通常のキーフレーム(`clip.keyframes`)なので、後から編集・削除・Undo ができる。
/// 時刻はキーフレームと同じく「クリップの頭からの秒」。同じ項目の既存のキーは、アニメーションのプリセットと同じく丸ごと置き換える。
public enum BeatKeyframes {
    /// 生成できるクリップの種類(プリセットと同じ: 画像・動画・文字)。
    public static func supports(_ clip: Clip) -> Bool {
        [ClipType.image, .video, .text].contains(clip.type) && clip.duration > 0
    }

    /// プロジェクトのマーカー(拍の置き場)のうち、クリップの範囲 [start, end) にあるものの、クリップの頭からの秒(昇順・近すぎるものは除く)。
    /// `BeatGrid` の拍は `BeatDetector.projectTimes` でプロジェクトの時刻にしてから `relativeBeats` へ。
    public static func markerBeats(in project: Project, clip c: Clip) -> [Double] {
        relativeBeats(projectTimes: project.markers.map(\.time), clip: c)
    }

    /// プロジェクトの時刻の列を、クリップの頭からの秒にする。クリップの外・非有限は捨て、昇順・重複なし(5 ms 未満は同じ拍)にする。
    public static func relativeBeats(projectTimes: [Double], clip c: Clip) -> [Double] {
        var out: [Double] = []
        for t in projectTimes.filter({ $0.isFinite }).map({ $0 - c.start }).sorted() where t >= -ClipEditing.timeEpsilon && t < c.duration {
            let rel = max(0, t)
            if let l = out.last, rel - l < 0.005 { continue }
            out.append(rel)
        }
        return out
    }

    public enum Result: Equatable, Sendable {
        /// 書いた。`keys` はすべての項目のキーの合計。
        case applied(keys: Int)
        /// 拍が無い(クリップの範囲にマーカー・拍が無い)。
        case noBeats
        /// このクリップには付けられない(種類・長さ)。
        case unsupported
        /// キーが多すぎる(頻度を下げるか、クリップを短くする)。
        case tooManyKeys
    }

    static func put(_ clip: inout Clip, _ key: String, _ list: [Keyframe]) {
        // 丸めてから重複を統合する(拍が頭のごく近くだと、丸めて同じ時刻になるため)
        let rounded = list.map { Keyframe(t: KeyframeEditing.round6($0.t), v: Animation.clamp(key, $0.v, type: clip.type), ease: $0.ease) }
        clip.keyframes[key] = Animation.normalized(rounded)
    }

    // MARK: 拍パルス

    public struct PulseOptions: Equatable, Sendable {
        /// 拍の瞬間の拡大の増え方(0.15 = 設定値の 1.15 倍)。0 より大きく 2 まで。
        public var strength: Double
        /// 拍ごとに ± を入れ替えて傾ける角度(度)。0 なら回転は触らない。
        public var rotationDegrees: Double
        /// 拍の瞬間に不透明度を下げる割合(0.3 = 設定値の 0.7 倍まで下がる)。0 なら不透明度は触らない。
        public var opacityDip: Double

        public init(strength: Double = defaultStrength, rotationDegrees: Double = 0, opacityDip: Double = 0) {
            self.strength = strength; self.rotationDegrees = rotationDegrees; self.opacityDip = opacityDip
        }
        public static let defaultStrength = 0.15
        public static let strengthRange = 0.01...2.0
    }

    /// 拍の直前から跳ね上がり始めるまでの秒の上限(前の拍との中点を超えない)。
    public static let pulseAttack = 0.03
    /// 最後の拍の戻りの長さ(秒、前の拍が無いときも)。クリップの終わりを超えない。
    public static let pulseTailDefault = 0.25

    /// 拍パルス: 拍の瞬間に値が跳ね上がり(`peak`)、次の拍との中点で設定値へ戻る(ゆっくり終わる曲線)。
    /// 各拍で 3 つのキー: 直前(設定値・`pulseAttack` か前の拍との中点の近いほう)→ 拍(peak)→ 戻り(次の拍との中点)。
    /// `beats` はクリップの頭からの秒。scale は必ず、rotation・opacity は `options` で指定したときだけ書く。
    @discardableResult
    public static func applyPulse(to clip: inout Clip, beats: [Double], options: PulseOptions = PulseOptions()) -> Result {
        guard supports(clip) else { return .unsupported }
        let d = clip.duration
        let bs = beats.filter { $0.isFinite && $0 >= 0 && $0 < d }.sorted()
        guard !bs.isEmpty else { return .noBeats }
        let strength = min(max(options.strength.isFinite ? options.strength : PulseOptions.defaultStrength, PulseOptions.strengthRange.lowerBound), PulseOptions.strengthRange.upperBound)

        let base = (scale: clip.scaleOrDefault, rotation: clip.rotationOrDefault, opacity: clip.opacityOrDefault)
        var scale: [Keyframe] = [], rot: [Keyframe] = [], opa: [Keyframe] = []
        let rotAmount = options.rotationDegrees.isFinite ? options.rotationDegrees : 0
        let dip = options.opacityDip.isFinite ? min(max(options.opacityDip, 0), 1) : 0

        func addRest(_ t: Double) {
            scale.append(Keyframe(t: t, v: base.scale))
            if rotAmount != 0 { rot.append(Keyframe(t: t, v: base.rotation)) }
            if dip > 0 { opa.append(Keyframe(t: t, v: base.opacity)) }
        }
        for (i, b) in bs.enumerated() {
            let prev: Double? = i > 0 ? bs[i - 1] : nil
            let next: Double? = i + 1 < bs.count ? bs[i + 1] : nil
            // 直前の休みのキー(1 つ前の拍の戻りは、前の拍との中点なので、それより後ろに置く)
            if b > 0 {
                let attack = min(pulseAttack, prev.map { (b - $0) / 2 } ?? pulseAttack, b)
                addRest(b - attack)
            }
            // 拍(ピーク)。曲線は「次のキーまで」なので、戻りへ向けて急に落ちてゆっくり終わる
            scale.append(Keyframe(t: b, v: base.scale * (1 + strength), ease: .easeOut))
            if rotAmount != 0 { rot.append(Keyframe(t: b, v: base.rotation + (i % 2 == 0 ? rotAmount : -rotAmount), ease: .easeOut)) }
            if dip > 0 { opa.append(Keyframe(t: b, v: base.opacity * (1 - dip), ease: .easeOut)) }
            // 戻り: 次の拍との中点(最後の拍は前の間隔の半分、無ければ既定。クリップの終わりを超えない)
            let back: Double
            if let n = next { back = (b + n) / 2 }
            else if let p = prev { back = b + min((b - p) / 2, pulseTailDefault) }
            else { back = b + pulseTailDefault }
            let end = min(back, d)
            if end > b + 1e-6 { addRest(end) }
        }
        put(&clip, "scale", scale)
        if rotAmount != 0 { put(&clip, "rotation", rot) }
        if dip > 0 { put(&clip, "opacity", opa) }
        return .applied(keys: [scale, rot, opa].reduce(0) { $0 + $1.count })
    }

    // MARK: シェイク

    /// 振れ幅の減り方。
    public enum Decay: String, CaseIterable, Sendable {
        /// 一定(クリップの終わりまで同じ振れ幅)。
        case none
        /// 時間で弱まる(クリップの頭で最大、終わりで 0)。
        case linear
    }

    public struct ShakeOptions: Equatable, Sendable {
        /// 位置の振れ幅(キャンバスに対する割合。0.02 = 縦横それぞれ ±2%)。0 なら x・y は触らない。
        public var amplitude: Double
        /// 回転の振れ幅(度、±)。0 なら回転は触らない。
        public var rotationDegrees: Double
        /// 1 秒あたりのキーの数。
        public var frequency: Double
        public var decay: Decay
        /// 擬似乱数の種。同じ種・同じ引数なら必ず同じキー列。
        public var seed: Int

        public init(amplitude: Double = defaultAmplitude, rotationDegrees: Double = 0, frequency: Double = defaultFrequency, decay: Decay = .none, seed: Int = 0) {
            self.amplitude = amplitude; self.rotationDegrees = rotationDegrees; self.frequency = frequency; self.decay = decay; self.seed = seed
        }
        public static let defaultAmplitude = 0.02
        public static let defaultFrequency = 20.0
        public static let frequencyRange = 1.0...60.0
        public static let maxAmplitude = 0.5
        public static let maxRotation = 45.0
    }

    /// 1 項目あたりのキー数の上限(長いクリップに高い頻度で付けて、ファイルを膨らませないため)。
    public static let maxShakeKeys = 3000

    /// シェイク: `start`〜`end`(クリップの頭からの秒。省略でクリップ全体)に、`1/頻度` 秒ごとのキーを x・y(・rotation)へ書く。
    /// 値は「設定値 ± 振れ幅 × (−1…1 の擬似乱数)」(SplitMix64。項目ごとに種を変えて、x と y が連動しない)。
    /// 減衰ありは、範囲の頭で最大・終わりで 0。範囲の終わりにも設定値のキーを置いて、シェイクの後は静止する。
    @discardableResult
    public static func applyShake(to clip: inout Clip, options: ShakeOptions = ShakeOptions(), start: Double = 0, end: Double? = nil) -> Result {
        guard supports(clip) else { return .unsupported }
        let d = clip.duration
        let s0 = min(max(start.isFinite ? start : 0, 0), d)
        let e0 = min(max(end.flatMap { $0.isFinite ? $0 : nil } ?? d, s0), d)
        guard e0 > s0 else { return .unsupported }
        let freq = min(max(options.frequency.isFinite ? options.frequency : ShakeOptions.defaultFrequency, ShakeOptions.frequencyRange.lowerBound), ShakeOptions.frequencyRange.upperBound)
        let amp = options.amplitude.isFinite ? min(max(options.amplitude, 0), ShakeOptions.maxAmplitude) : 0
        let rotAmp = options.rotationDegrees.isFinite ? min(max(options.rotationDegrees, 0), ShakeOptions.maxRotation) : 0
        guard amp > 0 || rotAmp > 0 else { return .unsupported }

        let span = e0 - s0
        let n = Int((span * freq).rounded(.down))  // 範囲の頭からの刻みの数(頭のキーを除く)
        guard n + 2 <= maxShakeKeys else { return .tooManyKeys }
        var times: [Double] = (0...n).map { s0 + Double($0) / freq }
        if let l = times.last, l < e0 - 1e-9 { times.append(e0) }  // 範囲の終わりにもキーを置く

        func track(base: Double, amplitude a: Double, salt: UInt64) -> [Keyframe] {
            var rng = SplitMix64(seed: UInt64(bitPattern: Int64(options.seed)) &* 0x9E37_79B9_7F4A_7C15 ^ salt)
            var out: [Keyframe] = []
            for (i, t) in times.enumerated() {
                let u = rng.nextUnit() * 2 - 1
                let isEnd = i == times.count - 1 && t >= e0 - 1e-9
                let gain: Double
                switch options.decay {
                case .none: gain = isEnd && e0 < d ? 0 : 1  // 範囲の終わりは設定値へ戻す(クリップの終わりまで続けるなら振る)
                case .linear: gain = max(0, 1 - (t - s0) / span)
                }
                out.append(Keyframe(t: t, v: base + a * u * gain))
            }
            return out
        }
        var count = 0
        if amp > 0 {
            let x = track(base: clip.xOrDefault, amplitude: amp, salt: 0x1234_5671)
            let y = track(base: clip.yOrDefault, amplitude: amp, salt: 0x7654_3211)
            put(&clip, "x", x); put(&clip, "y", y)
            // x/y のキー列を置き換えたので経路モードを解除する(焼き込み系と同じ)。
            // 回転だけのシェイクは x/y に触らないため解除しない。
            clip.positionPath = nil
            count += x.count + y.count
        }
        if rotAmp > 0 {
            let r = track(base: clip.rotationOrDefault, amplitude: rotAmp, salt: 0x0F0F_1234_ABCD_0001)
            put(&clip, "rotation", r)
            count += r.count
        }
        return .applied(keys: count)
    }
}

// MARK: - メニューの項目(強さ違いのプリセット)

/// クリップ ▸ ビートでアニメーション の項目。パラメータ入力のシートは出さず、強さ違いの定番を並べる(細かい値は Core の API で)。
public enum BeatKeyframePreset: String, CaseIterable, Sendable {
    case pulseSoft, pulseMedium, pulseStrong, pulseSpin
    case shakeSoft, shakeMedium, shakeDecaying

    public var title: String {
        switch self {
        case .pulseSoft: return "拍で拡大パルス（弱）"
        case .pulseMedium: return "拍で拡大パルス（中）"
        case .pulseStrong: return "拍で拡大パルス（強）"
        case .pulseSpin: return "拍で拡大＋傾きパルス"
        case .shakeSoft: return "シェイク（弱）"
        case .shakeMedium: return "シェイク（中）"
        case .shakeDecaying: return "シェイク（だんだん弱まる）"
        }
    }

    public var undoName: String { String(format: L10n.t("ビートでアニメーション: %@"), L10n.t(title)) }

    /// 拍(マーカー)が要る項目か(シェイクは拍に関係なくクリップ全体に付く)。
    public var needsBeats: Bool {
        switch self {
        case .pulseSoft, .pulseMedium, .pulseStrong, .pulseSpin: return true
        default: return false
        }
    }

    /// クリップに書く。`beats` はクリップの頭からの秒。
    @discardableResult
    public func apply(to clip: inout Clip, beats: [Double]) -> BeatKeyframes.Result {
        switch self {
        case .pulseSoft: return BeatKeyframes.applyPulse(to: &clip, beats: beats, options: .init(strength: 0.08))
        case .pulseMedium: return BeatKeyframes.applyPulse(to: &clip, beats: beats, options: .init(strength: 0.15))
        case .pulseStrong: return BeatKeyframes.applyPulse(to: &clip, beats: beats, options: .init(strength: 0.3))
        case .pulseSpin: return BeatKeyframes.applyPulse(to: &clip, beats: beats, options: .init(strength: 0.15, rotationDegrees: 3))
        case .shakeSoft: return BeatKeyframes.applyShake(to: &clip, options: .init(amplitude: 0.01, frequency: 20))
        case .shakeMedium: return BeatKeyframes.applyShake(to: &clip, options: .init(amplitude: 0.03, rotationDegrees: 1, frequency: 24))
        case .shakeDecaying: return BeatKeyframes.applyShake(to: &clip, options: .init(amplitude: 0.05, rotationDegrees: 2, frequency: 24, decay: .linear))
        }
    }
}
