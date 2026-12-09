import Foundation

/// 音声エフェクト・パン・音量の編集の純粋な計算(UI にも Undo にも依存しない)。
/// 変えたときだけ true を返す(何も変わらない編集は Undo に登録しない)。既定に戻った項目は nil に戻して、ファイルに書かない。
public enum AudioFxEditing {
    public static func supports(_ c: Clip) -> Bool { Clip.supportsAudioFx(c) }

    // MARK: 共通

    /// `audioFx` を書き換える。空になったら nil に戻す。変化があれば true。
    @discardableResult
    static func edit(_ c: inout Clip, _ change: (inout AudioFx) -> Void) -> Bool {
        guard supports(c) else { return false }
        let before = c.audioFx
        var fx = before ?? AudioFx()
        change(&fx)
        c.audioFx = fx.isEmpty ? nil : fx
        return c.audioFx != before
    }

    // MARK: イコライザー

    public enum Band: CaseIterable, Sendable {
        case low, mid, high
        public var label: String {
            switch self { case .low: return "低域（100 Hz）"; case .mid: return "中域（1 kHz）"; case .high: return "高域（8 kHz）" }
        }
        public func value(of e: AudioFx.EQ) -> Double {
            switch self { case .low: return e.lowDb; case .mid: return e.midDb; case .high: return e.highDb }
        }
        public var shortName: String {
            switch self { case .low: return "低域"; case .mid: return "中域"; case .high: return "高域" }
        }
        public var defaultFreq: Double {
            switch self { case .low: return AudioFx.EQ.defaultLowFreq; case .mid: return AudioFx.EQ.defaultMidFreq; case .high: return AudioFx.EQ.defaultHighFreq }
        }
        public func freq(of e: AudioFx.EQ) -> Double {
            switch self { case .low: return e.lowFreqHz; case .mid: return e.midFreqHz; case .high: return e.highFreqHz }
        }
        /// UI に出す Q(シェルフの未設定は従来のスロープ形式 = 約 0.71)。
        public func q(of e: AudioFx.EQ) -> Double {
            switch self {
            case .low: return e.lowQCustom.map { min($0, AudioFx.EQ.shelfQDefaultDisplay) } ?? AudioFx.EQ.shelfQDefaultDisplay
            case .mid: return e.midQValue
            case .high: return e.highQCustom.map { min($0, AudioFx.EQ.shelfQDefaultDisplay) } ?? AudioFx.EQ.shelfQDefaultDisplay
            }
        }
    }

    /// 帯域の値(dB)。0 に戻した帯域は書かず、3 つとも 0 なら EQ ごと外す。
    @discardableResult
    public static func setEQ(_ c: inout Clip, band: Band, db: Double) -> Bool {
        let v = AudioFx.EQ.clampDb((db * 10).rounded() / 10)
        return edit(&c) { fx in
            var e = fx.eq ?? AudioFx.EQ()
            switch band {
            case .low: e.low = v == 0 ? nil : v
            case .mid: e.mid = v == 0 ? nil : v
            case .high: e.high = v == 0 ? nil : v
            }
            fx.eq = (e.low == nil && e.mid == nil && e.high == nil && !e.hasCustomShape && e.extra.isEmpty) ? nil : e
        }
    }

    /// 帯域の中心(肩)周波数。既定と同じ値に戻したら書かない(nil)。範囲はフィルターと同じ 20〜20000 Hz。
    @discardableResult
    public static func setEQFreq(_ c: inout Clip, band: Band, hz: Double) -> Bool {
        let v = hz.isFinite ? min(max(hz, AudioFx.EQ.freqRange.lowerBound), AudioFx.EQ.freqRange.upperBound).rounded() : band.defaultFreq
        return editEQShape(&c) { e in
            let stored: Double? = v == band.defaultFreq ? nil : v
            switch band { case .low: e.lowFreq = stored; case .mid: e.midFreq = stored; case .high: e.highFreq = stored }
        }
    }

    /// 帯域の Q。中域は既定 1、シェルフは上限(0.71 = 従来のスロープ形式)に戻したら書かない。
    /// シェルフは 0.3〜0.71 に収める(それより大きいとゲインを超えて山ができる)。
    @discardableResult
    public static func setEQQ(_ c: inout Clip, band: Band, q: Double) -> Bool {
        func rounded(_ r: ClosedRange<Double>, _ d: Double) -> Double {
            q.isFinite ? (min(max(q, r.lowerBound), r.upperBound) * 100).rounded() / 100 : d
        }
        let shelfMax = AudioFx.EQ.shelfQDefaultDisplay
        let shelf = min(rounded(AudioFx.EQ.shelfQRange, shelfMax), shelfMax)
        let mid = rounded(AudioFx.EQ.qRange, AudioFx.EQ.defaultMidQ)
        return editEQShape(&c) { e in
            switch band {
            case .low: e.lowQ = shelf == shelfMax ? nil : shelf
            case .mid: e.midQ = mid == AudioFx.EQ.defaultMidQ ? nil : mid
            case .high: e.highQ = shelf == shelfMax ? nil : shelf
            }
        }
    }

    /// 周波数と Q を既定に戻す(ゲインはそのまま)。
    @discardableResult
    public static func resetEQShape(_ c: inout Clip) -> Bool {
        editEQShape(&c) { e in e.lowFreq = nil; e.lowQ = nil; e.midFreq = nil; e.midQ = nil; e.highFreq = nil; e.highQ = nil }
    }

    private static func editEQShape(_ c: inout Clip, _ change: (inout AudioFx.EQ) -> Void) -> Bool {
        edit(&c) { fx in
            var e = fx.eq ?? AudioFx.EQ()
            change(&e)
            fx.eq = (e.low == nil && e.mid == nil && e.high == nil && !e.hasCustomShape && e.extra.isEmpty) ? nil : e
        }
    }

    @discardableResult
    public static func resetEQ(_ c: inout Clip) -> Bool { edit(&c) { $0.eq = nil } }

    // MARK: コンプレッサー

    public enum CompressorParam: CaseIterable, Sendable {
        case threshold, ratio, attack, release, makeup
        public var range: ClosedRange<Double> {
            switch self {
            case .threshold: return AudioFx.Compressor.thresholdRange
            case .ratio: return AudioFx.Compressor.ratioRange
            case .attack: return AudioFx.Compressor.attackRange
            case .release: return AudioFx.Compressor.releaseRange
            case .makeup: return AudioFx.Compressor.makeupRange
            }
        }
        public func value(of c: AudioFx.Compressor) -> Double {
            switch self {
            case .threshold: return c.thresholdDb
            case .ratio: return c.ratioValue
            case .attack: return c.attackMs
            case .release: return c.releaseMs
            case .makeup: return c.makeupDb
            }
        }
        public var label: String {
            switch self {
            case .threshold: return "しきい値（dB）"
            case .ratio: return "比率（:1）"
            case .attack: return "アタック（ms）"
            case .release: return "リリース（ms）"
            case .makeup: return "メイクアップ（dB）"
            }
        }
        public var undoName: String { "コンプレッサーの変更" }
    }

    /// オン / オフ。オンにすると既定値のコンプレッサーを足す。オフは設定を残したまま切る(`enabled` = false)。
    @discardableResult
    public static func setCompressorEnabled(_ c: inout Clip, _ on: Bool) -> Bool {
        edit(&c) { fx in
            if on { var k = fx.compressor ?? AudioFx.Compressor(); k.enabled = true; fx.compressor = k }
            else if var k = fx.compressor { k.enabled = false; fx.compressor = k }
        }
    }

    @discardableResult
    public static func setCompressor(_ c: inout Clip, _ p: CompressorParam, _ v: Double) -> Bool {
        let r = p.range
        let x = v.isFinite ? (min(max(v, r.lowerBound), r.upperBound) * 10).rounded() / 10 : r.lowerBound
        return edit(&c) { fx in
            var k = fx.compressor ?? AudioFx.Compressor()
            switch p {
            case .threshold: k.threshold = x
            case .ratio: k.ratio = x
            case .attack: k.attack = x
            case .release: k.release = x
            case .makeup: k.makeup = x
            }
            fx.compressor = k
        }
    }

    // MARK: リバーブ

    @discardableResult
    public static func setReverbEnabled(_ c: inout Clip, _ on: Bool) -> Bool {
        edit(&c) { fx in
            if on { var k = fx.reverb ?? AudioFx.Reverb(); k.enabled = true; fx.reverb = k }
            else if var k = fx.reverb { k.enabled = false; fx.reverb = k }
        }
    }

    @discardableResult
    public static func setReverbMix(_ c: inout Clip, _ v: Double) -> Bool {
        let x = (min(max(v.isFinite ? v : 0, 0), 1) * 100).rounded() / 100
        return edit(&c) { fx in var k = fx.reverb ?? AudioFx.Reverb(); k.mixValue = x; fx.reverb = k }
    }

    /// 広さのプリセットを選ぶ。選ぶと残響の長さ・ダンピングの個別指定は外れてプリセットの値に戻る(プリディレイはそのまま)。
    @discardableResult
    public static func setReverbSize(_ c: inout Clip, _ size: AudioFx.ReverbSize) -> Bool {
        edit(&c) { fx in var k = fx.reverb ?? AudioFx.Reverb(); k.size = size.rawValue; k.decay = nil; k.damp = nil; fx.reverb = k }
    }

    public enum ReverbDetail: CaseIterable, Sendable {
        case decay, damp, preDelay
        public var range: ClosedRange<Double> {
            switch self {
            case .decay: return AudioFx.Reverb.decayRange
            case .damp: return AudioFx.Reverb.dampRange
            case .preDelay: return AudioFx.Reverb.preDelayRange
            }
        }
        public var label: String {
            switch self { case .decay: return "残響の長さ"; case .damp: return "ダンピング（高域の減衰）"; case .preDelay: return "プリディレイ" }
        }
        /// 現在の値(個別指定が無ければプリセット由来の値)。
        public func value(of r: AudioFx.Reverb) -> Double {
            let p = ReverbProcessor.params(for: r.sizeOrDefault)
            switch self {
            case .decay: return r.decayValue ?? Double(p.feedback)
            case .damp: return r.dampValue ?? Double(p.damp)
            case .preDelay: return r.preDelayMs
            }
        }
    }

    /// 残響の長さ・ダンピング・プリディレイを個別に指定する(指定するとプリセット由来の値より優先)。
    @discardableResult
    public static func setReverbDetail(_ c: inout Clip, _ p: ReverbDetail, _ v: Double) -> Bool {
        let r = p.range
        let x = v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : r.lowerBound
        let rounded = p == .preDelay ? x.rounded() : (x * 100).rounded() / 100
        return edit(&c) { fx in
            var k = fx.reverb ?? AudioFx.Reverb()
            switch p {
            case .decay: k.decay = rounded
            case .damp: k.damp = rounded
            case .preDelay: k.preDelay = rounded == 0 ? nil : rounded
            }
            fx.reverb = k
        }
    }

    /// 個別指定を全部外す(プリセットの値に戻る)。
    @discardableResult
    public static func resetReverbDetail(_ c: inout Clip) -> Bool {
        edit(&c) { fx in
            guard var k = fx.reverb else { return }
            k.decay = nil; k.damp = nil; k.preDelay = nil; fx.reverb = k
        }
    }

    // MARK: ディレイ

    public enum DelayParam: CaseIterable, Sendable {
        case time, feedback, mix
        public var range: ClosedRange<Double> {
            switch self {
            case .time: return AudioFx.Delay.timeRange
            case .feedback: return AudioFx.Delay.feedbackRange
            case .mix: return AudioFx.Delay.mixRange
            }
        }
        public func value(of d: AudioFx.Delay) -> Double {
            switch self {
            case .time: return d.timeSeconds
            case .feedback: return d.feedbackValue
            case .mix: return d.mix
            }
        }
        public var label: String {
            switch self {
            case .time: return "間隔（秒）"
            case .feedback: return "繰り返し"
            case .mix: return "ミックス"
            }
        }
        public var undoName: String { "ディレイの変更" }
    }

    /// オン / オフ。オンにすると既定値のディレイを足す。オフは設定を残したまま切る(`enabled` = false)。
    @discardableResult
    public static func setDelayEnabled(_ c: inout Clip, _ on: Bool) -> Bool {
        edit(&c) { fx in
            if on { var k = fx.delay ?? AudioFx.Delay(); k.enabled = true; fx.delay = k }
            else if var k = fx.delay { k.enabled = false; fx.delay = k }
        }
    }

    /// 間隔・繰り返し・ミックス(範囲に収め、小数 2 桁に丸める)。
    @discardableResult
    public static func setDelay(_ c: inout Clip, _ p: DelayParam, _ v: Double) -> Bool {
        let r = p.range
        let x = v.isFinite ? (min(max(v, r.lowerBound), r.upperBound) * 100).rounded() / 100 : r.lowerBound
        return edit(&c) { fx in
            var k = fx.delay ?? AudioFx.Delay()
            switch p {
            case .time: k.time = x
            case .feedback: k.feedback = x
            case .mix: k.mixValue = x
            }
            fx.delay = k
        }
    }

    /// ディレイの間隔を秒で直接入れる(BPM 同期の換算結果用。範囲に収め、1 ミリ秒に丸める。保存は従来どおり秒の `time`)。
    @discardableResult
    public static func setDelayTime(_ c: inout Clip, seconds: Double) -> Bool {
        let r = AudioFx.Delay.timeRange
        let x = seconds.isFinite ? (min(max(seconds, r.lowerBound), r.upperBound) * 1000).rounded() / 1000 : r.lowerBound
        return edit(&c) { fx in var k = fx.delay ?? AudioFx.Delay(); k.time = x; fx.delay = k }
    }

    // MARK: 屋外スピーカー

    public enum OutdoorSpeakerParam: CaseIterable, Sendable {
        case distance, size
        public var range: ClosedRange<Double> { AudioFx.OutdoorSpeaker.paramRange }
        public func value(of o: AudioFx.OutdoorSpeaker) -> Double {
            switch self {
            case .distance: return o.distanceValue
            case .size: return o.sizeValue
            }
        }
        public var label: String {
            switch self {
            case .distance: return "距離感"
            case .size: return "スピーカーの大きさ"
            }
        }
        public var undoName: String { "屋外スピーカーの変更" }
    }

    /// オン / オフ。オンにすると既定値の屋外スピーカーを足す。オフは設定を残したまま切る(`enabled` = false)。
    @discardableResult
    public static func setOutdoorSpeakerEnabled(_ c: inout Clip, _ on: Bool) -> Bool {
        edit(&c) { fx in
            if on { var k = fx.outdoorSpeaker ?? AudioFx.OutdoorSpeaker(); k.enabled = true; fx.outdoorSpeaker = k }
            else if var k = fx.outdoorSpeaker { k.enabled = false; fx.outdoorSpeaker = k }
        }
    }

    /// 距離感・スピーカーの大きさ(0〜1 に収め、小数 2 桁に丸める)。
    @discardableResult
    public static func setOutdoorSpeaker(_ c: inout Clip, _ p: OutdoorSpeakerParam, _ v: Double) -> Bool {
        let r = p.range
        let x = v.isFinite ? (min(max(v, r.lowerBound), r.upperBound) * 100).rounded() / 100 : r.lowerBound
        return edit(&c) { fx in
            var k = fx.outdoorSpeaker ?? AudioFx.OutdoorSpeaker()
            switch p {
            case .distance: k.distance = x
            case .size: k.size = x
            }
            fx.outdoorSpeaker = k
        }
    }

    // MARK: ノーマライズ

    @discardableResult
    public static func setNormalizeEnabled(_ c: inout Clip, _ on: Bool) -> Bool {
        edit(&c) { fx in
            if on { var k = fx.normalize ?? AudioFx.Normalize(); k.enabled = true; fx.normalize = k }
            else if var k = fx.normalize { k.enabled = false; fx.normalize = k }
        }
    }

    @discardableResult
    public static func setNormalizeTarget(_ c: inout Clip, _ db: Double) -> Bool {
        edit(&c) { fx in
            var k = fx.normalize ?? AudioFx.Normalize()
            let r = AudioFx.Normalize.range(for: k.modeOrDefault)
            k.target = (min(max(db.isFinite ? db : r.upperBound, r.lowerBound), r.upperBound) * 10).rounded() / 10
            fx.normalize = k
        }
    }

    /// モードを替える。目標は新しいモードの範囲に収め直す(ピーク −1 dB → ラウドネスでは −16 LUFS など、モードごとの既定)。
    @discardableResult
    public static func setNormalizeMode(_ c: inout Clip, _ mode: AudioFx.NormalizeMode) -> Bool {
        edit(&c) { fx in
            var k = fx.normalize ?? AudioFx.Normalize()
            if fx.normalize != nil && k.modeOrDefault == mode { return }
            k.mode = mode.rawValue
            k.target = mode == .peak ? AudioFx.Normalize.defaultTarget : -16
            fx.normalize = k
        }
    }

    // MARK: ノイズ除去

    /// 強さ 0〜1(小数 2 桁)。0 は未設定に戻して書かない。変わらなければ false。
    @discardableResult
    public static func setDenoise(_ c: inout Clip, _ v: Double) -> Bool {
        let x = (AudioFx.clampDenoise(v) * 100).rounded() / 100
        return edit(&c) { fx in fx.denoise = x > 0 ? x : nil; if x == 0 { fx.denoiseSpectral = nil } }
    }

    /// 「強(スペクトル)」の切り替え。オンにするとき強さが 0 なら既定の強さも入れる。オフは項目ごと外す。変わらなければ false。
    @discardableResult
    public static func setDenoiseSpectral(_ c: inout Clip, _ on: Bool) -> Bool {
        edit(&c) { fx in
            if on {
                if fx.denoiseStrength == 0 { fx.denoise = defaultDenoise }
                fx.denoiseSpectral = true
            } else {
                fx.denoiseSpectral = nil
            }
        }
    }

    // MARK: 反響除去

    /// 強さ 0〜1(小数 2 桁)。0 は未設定に戻して書かない。変わらなければ false。
    @discardableResult
    public static func setDereverb(_ c: inout Clip, _ v: Double) -> Bool {
        let x = (AudioFx.clampDereverb(v) * 100).rounded() / 100
        return edit(&c) { fx in fx.dereverb = x > 0 ? x : nil }
    }

    /// 既定の強さ(反響除去をオンにするとき)。
    public static let defaultDereverb = 0.5

    /// 既定の強さ(ノイズ除去を初めて入れるとき)。
    public static let defaultDenoise = 0.5

    /// 音程(半音。小数部がセント)。0.01 刻み(1 セント)に丸め、0 に戻ったら項目ごと外す。変化があれば true。
    public static func setPitch(_ c: inout Clip, _ semitones: Double) -> Bool {
        let x = (AudioFx.clampPitch(semitones) * 100).rounded() / 100
        return edit(&c) { fx in fx.pitch = x != 0 ? x : nil }
    }

    // MARK: ノイズゲート・リミッター

    /// ノイズゲートのしきい値(dBFS、−80〜−20、0.5 dB 刻み)。nil で外す(項目ごと消える)。変化があれば true。
    @discardableResult
    public static func setGate(_ c: inout Clip, _ db: Double?) -> Bool {
        let x: Double? = db.flatMap { $0.isFinite ? ((min(max($0, AudioFx.gateRange.lowerBound), AudioFx.gateRange.upperBound)) * 2).rounded() / 2 : nil }
        return edit(&c) { fx in fx.gate = x }
    }

    /// リミッターの天井(dBFS、−24〜0、0.5 dB 刻み)。nil で外す。変化があれば true。
    @discardableResult
    public static func setLimiter(_ c: inout Clip, _ db: Double?) -> Bool {
        let x: Double? = db.flatMap { $0.isFinite ? ((min(max($0, AudioFx.limiterRange.lowerBound), AudioFx.limiterRange.upperBound)) * 2).rounded() / 2 : nil }
        return edit(&c) { fx in fx.limiter = x }
    }

    // MARK: 素材チャンネル

    /// 素材チャンネルの使い方を変える。既定(ダウンミックス)は未設定に戻す。
    @discardableResult
    public static func setChannelMode(_ c: inout Clip, _ mode: SourceChannelMode) -> Bool {
        guard supports(c) else { return false }
        let new: SourceChannelMode? = mode == .downmix ? nil : mode
        guard c.channelMode != new else { return false }
        c.channelMode = new
        return true
    }

    // MARK: パン

    /// −1〜1(小数 2 桁)。0 は未設定に戻す。
    @discardableResult
    public static func setPan(_ c: inout Clip, _ v: Double) -> Bool {
        guard supports(c) else { return false }
        let x = (min(max(v.isFinite ? v : 0, -1), 1) * 100).rounded() / 100
        let new: Double? = x == 0 ? nil : x
        guard c.pan != new else { return false }
        c.pan = new
        return true
    }

    // MARK: 音量

    /// 音量を `db` dB だけ上げ下げする(倍率の範囲 0〜2 に収める)。音量にキーがあれば、全部のキーを同じだけ動かす。
    /// 無音(0)のままは動かせない(0 に何をかけても 0)ので、そのときは変化なし。
    @discardableResult
    public static func stepVolume(_ c: inout Clip, db: Double) -> Bool {
        guard supports(c), db.isFinite else { return false }
        let k = pow(10, db / 20)
        func scaled(_ v: Double) -> Double { (min(max(v * k, 0), 2) * 1000).rounded() / 1000 }
        var changed = false
        if c.hasVolumeKeys {
            let old = c.keyframes["volume"]!
            let new = old.map { Keyframe(t: $0.t, v: scaled($0.v), ease: $0.ease) }
            if new != old { c.keyframes["volume"] = new; changed = true }
        } else {
            let old = c.volumeOrDefault
            let new = scaled(old)
            if new != old { c.volume = new; changed = true }
        }
        return changed
    }

    // MARK: プリセットとまとめて外す

    /// ノーマライズ(ピーク)。すでに同じ設定なら何もしない。
    @discardableResult
    public static func normalizePeak(_ c: inout Clip, targetDb: Double = -1) -> Bool {
        edit(&c) { fx in fx.normalize = AudioFx.Normalize(targetDb: targetDb, mode: .peak) }
    }

    /// 音声エフェクト(EQ・コンプレッサー・リバーブ・ノーマライズ)とパン(静的な値とキー)をすべて外す。音量・フェードはそのまま。
    @discardableResult
    public static func clearAll(_ c: inout Clip) -> Bool {
        guard supports(c) else { return false }
        var changed = false
        if c.audioFx != nil { c.audioFx = nil; changed = true }
        if c.pan != nil { c.pan = nil; changed = true }
        if c.keyframes[Animation.panKey] != nil { c.keyframes[Animation.panKey] = nil; changed = true }   // キーがあると静的パンは使われない
        return changed
    }

    /// 外せるものがある(メニューの有効判定)。
    public static func hasAnyFx(_ c: Clip) -> Bool { c.audioFx != nil || c.pan != nil || c.hasPanKeys }
}
