import Foundation

/// BPM と音符の長さからの換算(純粋な計算。保存形式には関わらない)。
/// ディレイ/エコーの時間(秒)と、テンポを合わせる速度倍率の入力欄が使う。
public enum BpmSync {
    /// BPM として受け付ける範囲(これの外は無効 = 換算しない)。
    public static let bpmRange: ClosedRange<Double> = 20...400

    /// 有効な BPM(有限で範囲内)だけ返す。範囲の外・NaN は nil。
    public static func validBpm(_ v: Double?) -> Double? {
        guard let v, v.isFinite, bpmRange.contains(v) else { return nil }
        return v
    }

    /// 聞こえるテンポ = 素材 BPM × 速度の絶対値(逆再生はテンポに影響しない)。
    /// ディレイ/エコーは速度変更後の音にかかるので、自動入力にはこちらを使う。範囲の判定は呼び出し側(入力欄)に任せる。
    public static func playbackBpm(sourceBpm: Double, speed: Double) -> Double? {
        guard sourceBpm.isFinite, speed.isFinite, sourceBpm > 0, speed != 0 else { return nil }
        return sourceBpm * abs(speed)
    }

    // MARK: 音符 → 秒

    /// 音符の種類(1 拍 = 4 分音符)。
    public enum Base: CaseIterable, Sendable {
        case whole, half, quarter, eighth, sixteenth
        /// 4 分音符を 1 とした長さ(拍数)。
        public var beats: Double {
            switch self { case .whole: return 4; case .half: return 2; case .quarter: return 1; case .eighth: return 0.5; case .sixteenth: return 0.25 }
        }
        public var label: String {
            switch self { case .whole: return "全音符"; case .half: return "2分"; case .quarter: return "4分"; case .eighth: return "8分"; case .sixteenth: return "16分" }
        }
    }

    /// 付点(×1.5)・3連(×2/3)。
    public enum Modifier: CaseIterable, Sendable {
        case straight, dotted, triplet
        public var factor: Double {
            switch self { case .straight: return 1; case .dotted: return 1.5; case .triplet: return 2.0 / 3.0 }
        }
        public var label: String {
            switch self { case .straight: return ""; case .dotted: return "付点"; case .triplet: return "3連" }
        }
    }

    public struct Note: Equatable, Hashable, Sendable {
        public var base: Base
        public var modifier: Modifier
        public init(_ base: Base, _ modifier: Modifier = .straight) { self.base = base; self.modifier = modifier }
        /// 4 分音符 = 1 とした長さ(拍数)。
        public var beats: Double { base.beats * modifier.factor }
        public var label: String { base.label + modifier.label }
        /// ピッカーに並べる音符(全音符・2分・4分・8分・16分 × 通常/付点/3連)。
        public static let all: [Note] = Base.allCases.flatMap { b in Modifier.allCases.map { Note(b, $0) } }
    }

    public struct DelayTime: Equatable, Sendable {
        /// 反映する秒(`range` に収めて 1 ミリ秒に丸めた値)。
        public var seconds: Double
        /// 換算した値が `range` の外で、収めた。
        public var clamped: Bool
    }

    /// 秒 = 60 ÷ BPM × 音符の拍数。`range`(ディレイ・エコーの time の範囲)に収め、収めたかどうかも返す。BPM が無効なら nil。
    public static func delaySeconds(bpm: Double?, note: Note, range: ClosedRange<Double>) -> DelayTime? {
        guard let b = validBpm(bpm) else { return nil }
        let raw = 60 / b * note.beats
        let c = min(max(raw, range.lowerBound), range.upperBound)
        return DelayTime(seconds: (c * 1000).rounded() / 1000, clamped: c != raw)
    }

    // MARK: BPM → 速度倍率

    public struct SpeedMatch: Equatable, Sendable {
        /// 反映する速度倍率(`ClipTiming.minSpeed`〜`maxSpeed` に収めた値)。
        public var ratio: Double
        /// 目標 ÷ 素材 が範囲の外で、`ratio` へ丸めた。
        public var clamped: Bool
        /// 丸める前の倍率(丸めたことを知らせる文に使う)。
        public var requested: Double
    }

    /// 速度倍率 = 目標 BPM ÷ 素材 BPM(速くするほど BPM が上がる)。0.25〜4 の外は範囲に丸める。どちらかが無効なら nil。
    public static func speedRatio(sourceBpm: Double?, targetBpm: Double?) -> SpeedMatch? {
        guard let s = validBpm(sourceBpm), let t = validBpm(targetBpm) else { return nil }
        let raw = t / s
        let r = ClipTiming.clampSpeed(raw)
        return SpeedMatch(ratio: r, clamped: r != raw, requested: raw)
    }
}
