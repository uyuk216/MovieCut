import Foundation

// MARK: - 音声エフェクト(クリップごと)

/// クリップの音声エフェクト(イコライザー・コンプレッサー・リバーブ・ノーマライズ)。
/// どれも optional で、1 つも無ければ `audioFx` ごとファイルに書かない。知らないキーは `extra` に残して書き戻す。
/// 処理の順番は 速度(AudioRemap)→ ノイズ除去 → 反響除去 → ノイズゲート → EQ → コンプレッサー → リバーブ → ディレイ → 拡張エフェクト → リミッター → ノーマライズ → 音量(キーフレーム)→ フェード → パン → ミックス。
public struct AudioFx: Codable, Equatable, Sendable {
    public var eq: EQ?
    public var compressor: Compressor?
    public var reverb: Reverb?
    public var normalize: Normalize?
    /// ノイズ除去の強さ(0〜1)。0 と未設定は同じ(書かない)。
    public var denoise: Double?
    /// ノイズ除去を「強(スペクトル)」にする。true のときだけ書く(未設定 = 簡易)。強さが 0 のときは意味を持たない。
    public var denoiseSpectral: Bool?
    /// 反響除去の強さ(0〜1)。0 と未設定は同じ(書かない)。ノイズ除去のあと・ノイズゲートの前に入力側でかける(`Dereverb.swift`)。
    /// 保存は `extra["dereverb"]`(Clip を大きくすると Debug の描画テストがスタック溢れで落ちるため、専用のフィールドを持たない)。
    public var dereverb: Double? {
        get { if case .number(let v)? = extra["dereverb"] { return v }; return nil }
        set { extra["dereverb"] = (newValue?.isFinite ?? false) ? .number(newValue!) : nil }
    }
    /// 音程(半音、−24〜+24。小数部がセント。0.01 半音 = 1 セント刻み)。0 と未設定は同じ(書かない)。音の高さだけを変え、長さは変えない。
    public var pitch: Double?
    /// ノイズゲートのしきい値(dBFS、−80〜−20)。これより小さい音を閉じて消す。未設定 = ゲートなし。
    public var gate: Double?
    /// リミッターの天井(dBFS、−24〜0)。これを超えないよう音量を抑える。未設定 = リミッターなし。
    public var limiter: Double?
    /// ディレイ(エコー)。未設定 = ディレイなし。
    public var delay: Delay?
    /// 拡張エフェクト群(フィルタ・歪み・モジュレーション系など)。未設定 = なし。定義は `AudioFxExtended.swift`。
    public var extended: Extended?
    /// 屋外スピーカー(遠くの屋外大型スピーカーから聞こえる音を再現する複合エフェクト)。未設定 = なし。
    public var outdoorSpeaker: OutdoorSpeaker?
    /// VST3 プラグインの指定(スロット配列)。未設定/空 = なし。定義と到達範囲は `AudioFxVST3.swift`。
    /// 音はプロバイダを渡した経路(再生・書き出し等)でのみ変わり、それ以外はバイパスが仕様。
    /// `isActive` / `hasChain` / `cacheToken` には含めない(ミキサーと再生鍵が別枠で扱う)。
    public var vst3: [VST3Slot]?
    /// AU プラグインの指定(スロット配列)。未設定/空 = なし。定義と到達範囲は `AudioUnitHost.swift`。
    /// 音はプロバイダを渡した経路(再生・書き出し等)でのみ変わり、それ以外はバイパスが仕様。
    /// `isActive` / `hasChain` / `cacheToken` には含めない(ミキサーと再生鍵が別枠で扱う)。
    public var au: [AUSlot]?
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["eq", "compressor", "reverb", "normalize", "denoise", "denoiseSpectral", "pitch", "gate", "limiter", "delay", "extended", "outdoorSpeaker", "vst3", "au"]

    public init(eq: EQ? = nil, compressor: Compressor? = nil, reverb: Reverb? = nil, normalize: Normalize? = nil, denoise: Double? = nil, pitch: Double? = nil, gate: Double? = nil, limiter: Double? = nil, delay: Delay? = nil, extended: Extended? = nil, outdoorSpeaker: OutdoorSpeaker? = nil, vst3: [VST3Slot]? = nil, au: [AUSlot]? = nil, dereverb: Double? = nil) {
        self.dereverb = dereverb
        self.eq = eq; self.compressor = compressor; self.reverb = reverb; self.normalize = normalize; self.denoise = denoise; self.pitch = pitch
        self.gate = gate; self.limiter = limiter; self.delay = delay; self.extended = extended; self.outdoorSpeaker = outdoorSpeaker; self.vst3 = vst3; self.au = au
    }

    public static let gateRange: ClosedRange<Double> = -80 ... -20
    public static let limiterRange: ClosedRange<Double> = -24...0
    public static let defaultGate = -50.0, defaultLimiter = -1.0
    /// ゲートのしきい値(範囲に収めた値)。nil か有限でなければ nil(ゲートなし)。
    public var gateDb: Double? {
        guard let v = gate, v.isFinite else { return nil }
        return min(max(v, Self.gateRange.lowerBound), Self.gateRange.upperBound)
    }
    /// リミッターの天井(範囲に収めた値)。nil か有限でなければ nil(リミッターなし)。
    public var limiterDb: Double? {
        guard let v = limiter, v.isFinite else { return nil }
        return min(max(v, Self.limiterRange.lowerBound), Self.limiterRange.upperBound)
    }

    /// 何も入っていない(ファイルに書かない)。
    public var isEmpty: Bool { eq == nil && compressor == nil && reverb == nil && normalize == nil && denoiseStrength == 0 && dereverbStrength == 0 && pitchSemitones == 0 && gateDb == nil && limiterDb == nil && delay == nil && (extended?.isEmpty ?? true) && outdoorSpeaker == nil && (vst3?.isEmpty ?? true) && (au?.isEmpty ?? true) && extra.isEmpty }

    /// 音程の半音数(−24〜+24 に収めた値。有限でなければ 0)。0 でないときだけ音程を変える。
    public var pitchSemitones: Double { Self.clampPitch(pitch) }
    public static let pitchRange: ClosedRange<Double> = -24...24
    /// 音程を「半音(整数)+ セント(−50〜+50)」に分ける(インスペクタの 2 つの欄用)。例: 3.2 → (3, 20)、−2.6 → (−3, 40)。
    public static func splitPitch(_ v: Double) -> (semitones: Int, cents: Int) {
        let total = Int((clampPitch(v) * 100).rounded())
        var st = Int((Double(total) / 100).rounded())     // 一番近い半音
        var cents = total - st * 100
        if cents > 50 { st += 1; cents -= 100 }
        if cents < -50 { st -= 1; cents += 100 }
        return (st, cents)
    }
    /// 半音とセントから音程(半音、範囲に収める)。
    public static func composePitch(semitones: Int, cents: Int) -> Double {
        clampPitch((Double(semitones) * 100 + Double(cents)) / 100)
    }
    public static func clampPitch(_ v: Double?) -> Double {
        guard let v, v.isFinite else { return 0 }
        return min(max(v, pitchRange.lowerBound), pitchRange.upperBound)
    }

    /// ノイズ除去の強さ(0〜1に収めた値)。効くのは 0 より大きいとき。
    public var denoiseStrength: Double { Self.clampDenoise(denoise) }
    public static func clampDenoise(_ v: Double?) -> Double {
        guard let v, v.isFinite else { return 0 }
        return min(max(v, 0), 1)
    }

    /// 反響除去の強さ(0〜1に収めた値)。効くのは 0 より大きいとき。
    public var dereverbStrength: Double { Self.clampDereverb(dereverb) }
    public static func clampDereverb(_ v: Double?) -> Double {
        guard let v, v.isFinite else { return 0 }
        return min(max(v, 0), 1)
    }

    /// スペクトルゲート(強)が効く(ノイズ除去が入っていて、強にしてある)。
    public var spectralDenoiseOn: Bool { denoiseSpectral == true && denoiseStrength > 0 }

    /// 実際に音を変えるものが 1 つでもある。
    public var isActive: Bool {
        (eq?.isActive ?? false) || (compressor?.isActive ?? false) || (reverb?.isActive ?? false) || (normalize?.isActive ?? false) || denoiseStrength > 0 || dereverbStrength > 0 || pitchSemitones != 0 || gateDb != nil || limiterDb != nil || (delay?.isActive ?? false) || (extended?.isActive ?? false) || (outdoorSpeaker?.isActive ?? false)
    }

    /// EQ・コンプレッサー・リバーブ・ノイズ除去・ゲート・リミッター・ディレイのどれかが効く(ノーマライズだけのときは false)。
    public var hasChain: Bool { (eq?.isActive ?? false) || (compressor?.isActive ?? false) || (reverb?.isActive ?? false) || denoiseStrength > 0 || gateDb != nil || limiterDb != nil || (delay?.isActive ?? false) || (extended?.isActive ?? false) || (outdoorSpeaker?.isActive ?? false) }

    /// 音に効く項目だけから作る文字列(再生用ミックスの鍵に足す)。効かない項目や `enabled` が false のものは入れない。
    public var cacheToken: String {
        var parts: [String] = []
        if let e = eq, e.isActive {
            parts.append("eq=\(e.lowDb),\(e.midDb),\(e.highDb)")
            if e.hasCustomShape { parts.append("eqf=\(e.lowFreqHz),\(String(describing: e.lowQCustom)),\(e.midFreqHz),\(e.midQValue),\(e.highFreqHz),\(String(describing: e.highQCustom))") }
        }
        if let c = compressor, c.isActive { parts.append("comp=\(c.thresholdDb),\(c.ratioValue),\(c.attackMs),\(c.releaseMs),\(String(describing: c.makeupDb))") }
        if let r = reverb, r.isActive { parts.append("rev=\(r.mix),\(r.sizeOrDefault.rawValue)" + (r.hasCustomDetail ? ",\(String(describing: r.decayValue)),\(String(describing: r.dampValue)),\(r.preDelayMs)" : "")) }
        if let n = normalize, n.isActive { parts.append("norm=\(n.targetDb),\(n.modeOrDefault.rawValue)") }
        if denoiseStrength > 0 { parts.append("dn=\(denoiseStrength)" + (spectralDenoiseOn ? ",spectral" : "")) }
        if dereverbStrength > 0 { parts.append("dereverb=\(dereverbStrength)") }
        if pitchSemitones != 0 { parts.append("pitch=\(pitchSemitones)") }
        if let g = gateDb { parts.append("gate=\(g)") }
        if let l = limiterDb { parts.append("lim=\(l)") }
        if let d = delay, d.isActive { parts.append("delay=\(d.timeSeconds),\(d.feedbackValue),\(d.mix)") }
        if let x = extended, x.isActive { parts.append("x=" + x.cacheToken) }
        if let o = outdoorSpeaker, o.isActive { parts.append("os=\(o.distanceValue),\(o.sizeValue)") }
        return parts.joined(separator: ";")
    }

    // MARK: 3 バンド EQ

    /// 低域シェルフ(既定 100 Hz)・中域ピーク(既定 1 kHz、Q=1)・高域シェルフ(既定 8 kHz)。各 −12〜+12 dB。
    /// 各バンドの中心(肩)周波数と Q は任意項目(`lowFreq` `lowQ` `midFreq` `midQ` `highFreq` `highQ`)。
    /// 無ければ従来の固定値(シェルフの Q は無指定 = スロープ 1 の従来式)なので、既存プロジェクトの音は変わらない。
    public struct EQ: Codable, Equatable, Sendable {
        public static let range: ClosedRange<Double> = -12...12
        /// 周波数・Q の範囲は拡張のフィルター(`AudioFx.Filter`)と同じ。
        public static let freqRange: ClosedRange<Double> = Filter.freqRange
        public static let qRange: ClosedRange<Double> = Filter.qRange
        /// シェルフ(低域・高域)の Q の範囲。RBJ のシェルフは Q が 1/√2 を超えると肩の近くで山と谷ができ、
        /// ゲインの範囲(±12 dB)を超えたり、下げたのに持ち上がったりするので、上限は 1/√2(表示 0.71)。
        public static let shelfQRange: ClosedRange<Double> = 0.3...(1.0 / 2.0.squareRoot())
        /// UI に出すシェルフ Q の上限(0.01 単位)。この値で確定したら従来式(nil)に戻す。
        public static let shelfQDefaultDisplay = 0.71
        public static let defaultLowFreq = 100.0, defaultMidFreq = 1000.0, defaultHighFreq = 8000.0, defaultMidQ = 1.0
        public var low: Double?
        public var mid: Double?
        public var high: Double?
        public var lowFreq: Double?
        public var lowQ: Double?
        public var midFreq: Double?
        public var midQ: Double?
        public var highFreq: Double?
        public var highQ: Double?
        public var extra: [String: JSONValue] = [:]
        static let knownKeys: Set<String> = ["low", "mid", "high", "lowFreq", "lowQ", "midFreq", "midQ", "highFreq", "highQ"]

        public init(low: Double? = nil, mid: Double? = nil, high: Double? = nil) { self.low = low; self.mid = mid; self.high = high }

        public static func clampDb(_ v: Double) -> Double { v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : 0 }
        private static func clampOr(_ v: Double?, _ r: ClosedRange<Double>, _ d: Double) -> Double {
            guard let v, v.isFinite else { return d }
            return min(max(v, r.lowerBound), r.upperBound)
        }
        private static func clampOpt(_ v: Double?, _ r: ClosedRange<Double>) -> Double? {
            guard let v, v.isFinite else { return nil }
            return min(max(v, r.lowerBound), r.upperBound)
        }
        public var lowDb: Double { Self.clampDb(low ?? 0) }
        public var midDb: Double { Self.clampDb(mid ?? 0) }
        public var highDb: Double { Self.clampDb(high ?? 0) }
        public var lowFreqHz: Double { Self.clampOr(lowFreq, Self.freqRange, Self.defaultLowFreq) }
        public var midFreqHz: Double { Self.clampOr(midFreq, Self.freqRange, Self.defaultMidFreq) }
        public var highFreqHz: Double { Self.clampOr(highFreq, Self.freqRange, Self.defaultHighFreq) }
        public var midQValue: Double { Self.clampOr(midQ, Self.qRange, Self.defaultMidQ) }
        /// シェルフの Q。nil は従来のスロープ形式(Q = 1/√2 相当)。
        public var lowQCustom: Double? { Self.clampOpt(lowQ, Self.shelfQRange) }
        public var highQCustom: Double? { Self.clampOpt(highQ, Self.shelfQRange) }
        /// 周波数か Q を既定から動かしている(再生用ミックスの鍵に足す)。
        public var hasCustomShape: Bool { lowFreq != nil || lowQ != nil || midFreq != nil || midQ != nil || highFreq != nil || highQ != nil }
        public var isFlat: Bool { lowDb == 0 && midDb == 0 && highDb == 0 }
        public var isActive: Bool { !isFlat }

        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
            low = l.double("low"); mid = l.double("mid"); high = l.double("high")
            lowFreq = l.double("lowFreq"); lowQ = l.double("lowQ"); midFreq = l.double("midFreq")
            midQ = l.double("midQ"); highFreq = l.double("highFreq"); highQ = l.double("highQ")
            extra = l.extra()
        }

        /// 0 でない帯域と、動かした周波数・Q だけ書く。
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
            if let v = low, v != 0 { try c.encode(v, forKey: AnyKey("low")) }
            if let v = mid, v != 0 { try c.encode(v, forKey: AnyKey("mid")) }
            if let v = high, v != 0 { try c.encode(v, forKey: AnyKey("high")) }
            try c.encodeIfPresent(lowFreq, forKey: AnyKey("lowFreq"))
            try c.encodeIfPresent(lowQ, forKey: AnyKey("lowQ"))
            try c.encodeIfPresent(midFreq, forKey: AnyKey("midFreq"))
            try c.encodeIfPresent(midQ, forKey: AnyKey("midQ"))
            try c.encodeIfPresent(highFreq, forKey: AnyKey("highFreq"))
            try c.encodeIfPresent(highQ, forKey: AnyKey("highQ"))
        }
    }

    // MARK: コンプレッサー

    public struct Compressor: Codable, Equatable, Sendable {
        public static let thresholdRange: ClosedRange<Double> = -60...0
        public static let ratioRange: ClosedRange<Double> = 1...20
        public static let attackRange: ClosedRange<Double> = 1...200
        public static let releaseRange: ClosedRange<Double> = 10...1000
        public static let makeupRange: ClosedRange<Double> = 0...24
        public static let defaultThreshold = -18.0, defaultRatio = 3.0, defaultAttack = 10.0, defaultRelease = 120.0, defaultMakeup = 0.0

        /// false のときだけ書く(設定値は残したまま一時的に切る)。
        public var enabled: Bool = true
        public var threshold: Double?
        public var ratio: Double?
        public var attack: Double?
        public var release: Double?
        public var makeup: Double?
        public var extra: [String: JSONValue] = [:]
        static let knownKeys: Set<String> = ["enabled", "threshold", "ratio", "attack", "release", "makeup"]

        public init(threshold: Double? = nil, ratio: Double? = nil, attack: Double? = nil, release: Double? = nil, makeup: Double? = nil, enabled: Bool = true) {
            self.threshold = threshold; self.ratio = ratio; self.attack = attack; self.release = release; self.makeup = makeup; self.enabled = enabled
        }

        private static func clamp(_ v: Double?, _ r: ClosedRange<Double>, _ d: Double) -> Double {
            guard let v, v.isFinite else { return d }
            return min(max(v, r.lowerBound), r.upperBound)
        }
        public var thresholdDb: Double { Self.clamp(threshold, Self.thresholdRange, Self.defaultThreshold) }
        public var ratioValue: Double { Self.clamp(ratio, Self.ratioRange, Self.defaultRatio) }
        public var attackMs: Double { Self.clamp(attack, Self.attackRange, Self.defaultAttack) }
        public var releaseMs: Double { Self.clamp(release, Self.releaseRange, Self.defaultRelease) }
        public var makeupDb: Double { Self.clamp(makeup, Self.makeupRange, Self.defaultMakeup) }
        public var isActive: Bool { enabled }

        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
            enabled = l.bool("enabled") ?? true
            threshold = l.double("threshold"); ratio = l.double("ratio"); attack = l.double("attack")
            release = l.double("release"); makeup = l.double("makeup")
            extra = l.extra()
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
            if !enabled { try c.encode(false, forKey: AnyKey("enabled")) }
            try c.encodeIfPresent(threshold, forKey: AnyKey("threshold"))
            try c.encodeIfPresent(ratio, forKey: AnyKey("ratio"))
            try c.encodeIfPresent(attack, forKey: AnyKey("attack"))
            try c.encodeIfPresent(release, forKey: AnyKey("release"))
            try c.encodeIfPresent(makeup, forKey: AnyKey("makeup"))
        }
    }

    // MARK: リバーブ

    public enum ReverbSize: String, CaseIterable, Sendable {
        case small, medium, large, hall
        public var label: String {
            switch self { case .small: return "小"; case .medium: return "中"; case .large: return "大"; case .hall: return "ホール" }
        }
    }

    public struct Reverb: Codable, Equatable, Sendable {
        public static let mixRange: ClosedRange<Double> = 0...1
        public static let defaultMix = 0.25
        public var enabled: Bool = true
        public var mixValue: Double?
        /// "small" / "medium" / "large" / "hall"。知らない文字列は medium として鳴らし、そのまま書き戻す。
        public var size: String?
        /// 個別パラメータ(任意。無ければ size のプリセット由来の値 = 従来と同じ音)。
        /// `decay` は残響の長さ(コムのフィードバック。大きいほど長い)、`damp` は高域の減衰、`preDelay` は残響が始まるまでの時間(ms)。
        public var decay: Double?
        public var damp: Double?
        public var preDelay: Double?
        public static let decayRange: ClosedRange<Double> = 0.5...0.97
        public static let dampRange: ClosedRange<Double> = 0...0.9
        public static let preDelayRange: ClosedRange<Double> = 0...200
        public var extra: [String: JSONValue] = [:]
        static let knownKeys: Set<String> = ["enabled", "mix", "size", "decay", "damp", "preDelay"]

        public init(mix: Double? = nil, size: ReverbSize? = nil, enabled: Bool = true) {
            self.mixValue = mix; self.size = size?.rawValue; self.enabled = enabled
        }

        public var mix: Double {
            guard let v = mixValue, v.isFinite else { return Self.defaultMix }
            return min(max(v, 0), 1)
        }
        public var sizeOrDefault: ReverbSize { size.flatMap(ReverbSize.init(rawValue:)) ?? .medium }
        private static func clampOpt(_ v: Double?, _ r: ClosedRange<Double>) -> Double? {
            guard let v, v.isFinite else { return nil }
            return min(max(v, r.lowerBound), r.upperBound)
        }
        /// 個別指定の残響の長さ(範囲に収めた値)。nil = プリセットのまま。
        public var decayValue: Double? { Self.clampOpt(decay, Self.decayRange) }
        public var dampValue: Double? { Self.clampOpt(damp, Self.dampRange) }
        /// プリディレイ(ms、範囲に収めた値。未設定 = 0)。
        public var preDelayMs: Double { Self.clampOpt(preDelay, Self.preDelayRange) ?? 0 }
        /// 個別パラメータのどれかを使っている。
        public var hasCustomDetail: Bool { decay != nil || damp != nil || preDelay != nil }
        /// ドライだけ(mix = 0)のときは効かない。
        public var isActive: Bool { enabled && mix > 0 }

        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
            enabled = l.bool("enabled") ?? true
            mixValue = l.double("mix"); size = l.string("size")
            decay = l.double("decay"); damp = l.double("damp"); preDelay = l.double("preDelay")
            extra = l.extra()
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
            if !enabled { try c.encode(false, forKey: AnyKey("enabled")) }
            try c.encodeIfPresent(mixValue, forKey: AnyKey("mix"))
            try c.encodeIfPresent(size, forKey: AnyKey("size"))
            try c.encodeIfPresent(decay, forKey: AnyKey("decay"))
            try c.encodeIfPresent(damp, forKey: AnyKey("damp"))
            try c.encodeIfPresent(preDelay, forKey: AnyKey("preDelay"))
        }
    }

    // MARK: ディレイ(エコー)

    /// 一定時間遅らせた音を、弱くしながら何度か重ねる(エコー)。間隔・繰り返し(フィードバック)・ミックス。
    public struct Delay: Codable, Equatable, Sendable {
        public static let timeRange: ClosedRange<Double> = 0.01...2
        public static let feedbackRange: ClosedRange<Double> = 0...0.9
        public static let mixRange: ClosedRange<Double> = 0...1
        public static let defaultTime = 0.25, defaultFeedback = 0.35, defaultMix = 0.3

        /// false のときだけ書く(設定値は残したまま一時的に切る)。
        public var enabled: Bool = true
        public var time: Double?
        public var feedback: Double?
        public var mixValue: Double?
        public var extra: [String: JSONValue] = [:]
        static let knownKeys: Set<String> = ["enabled", "time", "feedback", "mix"]

        public init(time: Double? = nil, feedback: Double? = nil, mix: Double? = nil, enabled: Bool = true) {
            self.time = time; self.feedback = feedback; self.mixValue = mix; self.enabled = enabled
        }

        private static func clamp(_ v: Double?, _ r: ClosedRange<Double>, _ d: Double) -> Double {
            guard let v, v.isFinite else { return d }
            return min(max(v, r.lowerBound), r.upperBound)
        }
        /// 間隔(秒、0.01〜2)。
        public var timeSeconds: Double { Self.clamp(time, Self.timeRange, Self.defaultTime) }
        /// 繰り返し(0〜0.9。大きいほど尾が長い。1 未満なので必ず減衰する)。
        public var feedbackValue: Double { Self.clamp(feedback, Self.feedbackRange, Self.defaultFeedback) }
        /// 遅れた音の混ぜ具合(0〜1)。
        public var mix: Double { Self.clamp(mixValue, Self.mixRange, Self.defaultMix) }
        /// ミックスが 0 のときは効かない。
        public var isActive: Bool { enabled && mix > 0 }

        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
            enabled = l.bool("enabled") ?? true
            time = l.double("time"); feedback = l.double("feedback"); mixValue = l.double("mix")
            extra = l.extra()
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
            if !enabled { try c.encode(false, forKey: AnyKey("enabled")) }
            try c.encodeIfPresent(time, forKey: AnyKey("time"))
            try c.encodeIfPresent(feedback, forKey: AnyKey("feedback"))
            try c.encodeIfPresent(mixValue, forKey: AnyKey("mix"))
        }
    }

    // MARK: 屋外スピーカー

    /// 遠くの屋外大型スピーカーから BGM が流れて聞こえる音を再現する複合エフェクト(仕様 10)。
    /// 中身は モノラル化 → ゲイン → EQ(バイカッド 6 本) → ディレイ で、調整は「距離感」と「スピーカーの大きさ」の 2 つだけ。
    public struct OutdoorSpeaker: Codable, Equatable, Sendable {
        public static let paramRange: ClosedRange<Double> = 0...1
        public static let defaultDistance = 0.5, defaultSize = 0.5
        /// ディレイの固定値(レシピどおり)。
        public static let delayFeedback = 0.42, delayMix = 0.77

        /// false のときだけ書く(設定値は残したまま一時的に切る)。
        public var enabled: Bool = true
        public var distance: Double?
        public var size: Double?
        public var extra: [String: JSONValue] = [:]
        static let knownKeys: Set<String> = ["enabled", "distance", "size"]

        public init(distance: Double? = nil, size: Double? = nil, enabled: Bool = true) {
            self.distance = distance; self.size = size; self.enabled = enabled
        }

        private static func clamp(_ v: Double?, _ d: Double) -> Double {
            guard let v, v.isFinite else { return d }
            return min(max(v, paramRange.lowerBound), paramRange.upperBound)
        }
        /// 距離感(0〜1、既定 0.5)。
        public var distanceValue: Double { Self.clamp(distance, Self.defaultDistance) }
        /// スピーカーの大きさ(0〜1、既定 0.5)。
        public var sizeValue: Double { Self.clamp(size, Self.defaultSize) }
        /// ディレイ遅延(秒)。distance 0.5 でレシピの 347ms。
        public var delaySeconds: Double { 0.347 * (0.4 + 1.2 * distanceValue) }
        /// 音量(dB)。distance 0.5 でレシピの −12dB。
        public var gainDb: Double { -12 - 12 * (distanceValue - 0.5) }
        /// 低音の持ち上げ量の倍率。size 0.5 で 1 倍(レシピどおり)。
        public var lowScale: Double { 2 * sizeValue }
        public var isActive: Bool { enabled }

        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
            enabled = l.bool("enabled") ?? true
            distance = l.double("distance"); size = l.double("size")
            extra = l.extra()
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
            if !enabled { try c.encode(false, forKey: AnyKey("enabled")) }
            try c.encodeIfPresent(distance, forKey: AnyKey("distance"))
            try c.encodeIfPresent(size, forKey: AnyKey("size"))
        }
    }

    // MARK: ノーマライズ

    public enum NormalizeMode: String, CaseIterable, Sendable {
        case peak, loudness
        public var label: String { self == .peak ? "ピーク" : "ラウドネス" }
    }

    public struct Normalize: Codable, Equatable, Sendable {
        public static let peakRange: ClosedRange<Double> = -30...0
        public static let loudnessRange: ClosedRange<Double> = -23 ... -9
        public static let defaultTarget = -1.0
        public var enabled: Bool = true
        public var target: Double?
        /// "peak"(既定)/ "loudness"。知らない文字列は peak として扱い、そのまま書き戻す。
        public var mode: String?
        public var extra: [String: JSONValue] = [:]
        static let knownKeys: Set<String> = ["enabled", "targetDb", "mode"]

        public init(targetDb: Double? = nil, mode: NormalizeMode? = nil, enabled: Bool = true) {
            self.target = targetDb; self.mode = mode?.rawValue; self.enabled = enabled
        }

        public var modeOrDefault: NormalizeMode { mode.flatMap(NormalizeMode.init(rawValue:)) ?? .peak }
        public static func range(for mode: NormalizeMode) -> ClosedRange<Double> { mode == .peak ? peakRange : loudnessRange }
        /// モードごとの範囲に収めた目標(ピーク dBFS / ラウドネス LUFS)。
        public var targetDb: Double {
            let m = modeOrDefault
            let r = Self.range(for: m)
            guard let t = target, t.isFinite else { return m == .peak ? Self.defaultTarget : -16 }
            return min(max(t, r.lowerBound), r.upperBound)
        }
        public var isActive: Bool { enabled }

        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
            enabled = l.bool("enabled") ?? true
            target = l.double("targetDb"); mode = l.string("mode")
            extra = l.extra()
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
            if !enabled { try c.encode(false, forKey: AnyKey("enabled")) }
            try c.encodeIfPresent(target, forKey: AnyKey("targetDb"))
            try c.encodeIfPresent(mode, forKey: AnyKey("mode"))
        }
    }

    // MARK: Codable

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        eq = l.value("eq"); compressor = l.value("compressor"); reverb = l.value("reverb"); normalize = l.value("normalize")
        denoise = l.double("denoise")
        denoiseSpectral = l.bool("denoiseSpectral")
        pitch = l.double("pitch")
        gate = l.double("gate"); limiter = l.double("limiter")
        delay = l.value("delay"); extended = l.value("extended"); outdoorSpeaker = l.value("outdoorSpeaker"); vst3 = l.value("vst3"); au = l.value("au")
        extra = l.extra()
        // 読めなかった項目は捨てずに、そのまま書き戻す
        for key in Self.knownKeys {
            guard let raw: JSONValue = l.value(key) else { continue }
            let ok: Bool
            switch key {
            case "eq": ok = eq != nil
            case "compressor": ok = compressor != nil
            case "reverb": ok = reverb != nil
            case "denoise": ok = denoise != nil
            case "denoiseSpectral": ok = denoiseSpectral != nil
            case "pitch": ok = pitch != nil
            case "gate": ok = gate != nil
            case "limiter": ok = limiter != nil
            case "delay": ok = delay != nil
            case "extended": ok = extended != nil
            case "outdoorSpeaker": ok = outdoorSpeaker != nil
            case "vst3": ok = vst3 != nil
            case "au": ok = au != nil
            default: ok = normalize != nil
            }
            if !ok { extra[key] = raw }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
        try c.encodeIfPresent(eq, forKey: AnyKey("eq"))
        try c.encodeIfPresent(compressor, forKey: AnyKey("compressor"))
        try c.encodeIfPresent(reverb, forKey: AnyKey("reverb"))
        try c.encodeIfPresent(normalize, forKey: AnyKey("normalize"))
        if denoiseStrength > 0 { try c.encode(denoiseStrength, forKey: AnyKey("denoise")) }
        if spectralDenoiseOn { try c.encode(true, forKey: AnyKey("denoiseSpectral")) }
        if pitchSemitones != 0 { try c.encode(pitchSemitones, forKey: AnyKey("pitch")) }
        if let g = gateDb { try c.encode(g, forKey: AnyKey("gate")) }
        if let v = limiterDb { try c.encode(v, forKey: AnyKey("limiter")) }
        try c.encodeIfPresent(delay, forKey: AnyKey("delay"))
        if let x = extended, !x.isEmpty { try c.encode(x, forKey: AnyKey("extended")) }
        try c.encodeIfPresent(outdoorSpeaker, forKey: AnyKey("outdoorSpeaker"))
        if let v = vst3, !v.isEmpty { try c.encode(v, forKey: AnyKey("vst3")) }
        if let v = au, !v.isEmpty { try c.encode(v, forKey: AnyKey("au")) }
    }
}

// MARK: - クリップ側の読み出し

public extension Clip {
    /// 左右の振り分け(−1 = 左いっぱい … 1 = 右いっぱい)。未設定 = 0(中央)。
    var panOrDefault: Double {
        guard let p = pan, p.isFinite else { return 0 }
        return min(max(p, -1), 1)
    }
    /// 音に効くエフェクトがある。
    var hasAudioFx: Bool { audioFx?.isActive ?? false }
    var hasPan: Bool { panOrDefault != 0 }
    /// 音量にキーがある。
    var hasVolumeKeys: Bool { !(keyframes["volume"]?.isEmpty ?? true) }
    /// パンにキーがある(あれば静的な `pan` は使わず、キーの補間がパンになる)。
    var hasPanKeys: Bool { !(keyframes[Animation.panKey]?.isEmpty ?? true) }

    /// 音声の処理を受けられるクリップ(音声・ボイス・動画。フリーズフレームは無音)。
    static func supportsAudioFx(_ c: Clip) -> Bool {
        (c.type == .audio || c.type == .voice || c.type == .video) && !c.isFreeze
    }
}
