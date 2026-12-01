import Foundation

// HDR 出力(第7波 項目8の仮コード。部分実装 = 書き出しのみ。統括作成・Claude 精査待ち)。
// - 棚卸し: HDR 出力は無し(`ColorManagement.swift` に HLG→SDR の入力側ヘルパーのみ。
//   DNx の 10bit はコーデック内部の話で HLG/PQ 出力経路なし)。
// - 範囲(台帳の判断): 作業空間 Rec.709 固定の見直しが絡む全体の HDR 化はこの版では作らない。
//   このファイルは「書き出しのみ」の部分実装: 転送関数(PQ/HLG)の純粋関数、HDR 書き出し設定、
//   マスタリング表示メタデータ(ST 2086)＋コンテンツライトレベル、SDR 素材の扱い。
//   描画・合成の HDR 化と実書き出し経路への配線は Claude 統合時に行う。
// - 考え方: 作業空間は Rec.709 固定のまま。HDR 書き出しは「SDR の作業結果を PQ/HLG の器に
//   入れて出す」形で、輝度の変換はこのファイルの純粋関数で行う。SDR の白(100 nits)は
//   PQ で約 0.508、HLG で約 0.544 になる(どちらも既知の値でテストで固定する)。
// - 文字まわりには触らない。

// MARK: - 転送関数

/// 書き出しの転送関数。SDR(Rec.709/BT.1886)・HLG・PQ。
public enum HdrTransferFunction: String, Codable, Equatable, Sendable {
    /// SDR(Rec.709)。HDR 書き出しをしないときの既定。
    case sdr
    /// ハイブリッド・ログ＝ガンマ(ARIB STD-B67)。放送向け。
    case hlg
    /// 知覚量子化(SMPTE ST 2084)。映画・配信向け。
    case pq

    /// HDR か(SDR 以外か)。
    public var isHdr: Bool { self != .sdr }

    /// 表示名。
    public var displayName: String {
        switch self {
        case .sdr: return "SDR (Rec.709)"
        case .hlg: return "HLG"
        case .pq: return "PQ (ST 2084)"
        }
    }
}

/// 転送関数の純粋関数。輝度は cd/m²(nits)、信号は 0...1。範囲外は丸める。
public enum HdrTransfer {
    // MARK: PQ (ST 2084)

    /// PQ の定数(ST 2084)。
    static let pqM1: Double = 2610.0 / 16384.0
    static let pqM2: Double = 2523.0 / 4096.0 * 128.0
    static let pqC1: Double = 3424.0 / 4096.0
    static let pqC2: Double = 2413.0 / 4096.0 * 32.0
    static let pqC3: Double = 2392.0 / 4096.0 * 32.0
    /// PQ の最大輝度(cd/m²)。
    static let pqPeakNits: Double = 10000

    /// PQ の EOTF: 信号(0...1) → 輝度(cd/m²、0...10000)。
    public static func pqEOTF(_ code: Double) -> Double {
        let e = code.isFinite ? min(1, max(0, code)) : 0
        let p = pow(e, 1.0 / pqM2)
        let num = max(p - pqC1, 0)
        let den = pqC2 - pqC3 * p
        guard den > 0 else { return 0 }
        return pqPeakNits * pow(num / den, 1.0 / pqM1)
    }

    /// PQ の OETF(逆): 輝度(cd/m²) → 信号(0...1)。
    /// 輝度 0 の信号は約 7.3e-07 で 0 にはならない(ST 2084 の式どおり。EOTF はこれ以下を 0 にする)。
    public static func pqOETF(_ luminance: Double) -> Double {
        let y = luminance.isFinite ? min(1, max(0, luminance / pqPeakNits)) : 0
        let p = pow(y, pqM1)
        let num = pqC1 + pqC2 * p
        let den = 1.0 + pqC3 * p
        return pow(num / den, pqM2)
    }

    // MARK: HLG (ARIB STD-B67)

    /// HLG の定数。
    static let hlgA: Double = 0.17883277
    static let hlgB: Double = 0.28466892
    static let hlgC: Double = 0.55991073
    /// HLG の OETF の折れ点(シーン光 1/12 で信号 0.5)。
    static let hlgBreakpoint: Double = 1.0 / 12.0

    /// HLG の OETF: 輝度(cd/m²) → 信号(0...1)。`peakNits` は公称ピーク(Lw、既定 1000)。
    public static func hlgOETF(_ luminance: Double, peakNits: Double = 1000) -> Double {
        let peak = peakNits.isFinite && peakNits > 0 ? peakNits : 1000
        let e = luminance.isFinite ? min(1, max(0, luminance / peak)) : 0
        if e <= hlgBreakpoint { return sqrt(3.0 * e) }
        return hlgA * log(12.0 * e - hlgB) + hlgC
    }

    /// HLG の逆 OETF: 信号(0...1) → 輝度(cd/m²)。
    public static func hlgInverseOETF(_ signal: Double, peakNits: Double = 1000) -> Double {
        let peak = peakNits.isFinite && peakNits > 0 ? peakNits : 1000
        let e = signal.isFinite ? min(1, max(0, signal)) : 0
        if e <= 0.5 { return peak * (e * e / 3.0) }
        return peak * (exp((e - hlgC) / hlgA) + hlgB) / 12.0
    }

    // MARK: SDR (Rec.709 / BT.1886)

    /// SDR の参照白(cd/m²)。
    static let sdrPeakNits: Double = 100

    /// SDR の EOTF(BT.1886 の参照式、指数 2.4): 信号(0...1) → 輝度(cd/m²、0...100)。
    /// 厳密な OETF/OOTF の分離は統合時に決める。ここでは書き出しの輝度換算の近似として使う。
    public static func sdrEOTF(_ signal: Double) -> Double {
        let v = signal.isFinite ? min(1, max(0, signal)) : 0
        return sdrPeakNits * pow(v, 2.4)
    }

    /// SDR の OETF(逆): 輝度(cd/m²) → 信号(0...1)。
    public static func sdrOETF(_ luminance: Double) -> Double {
        let l = luminance.isFinite ? min(1, max(0, luminance / sdrPeakNits)) : 0
        return pow(l, 1.0 / 2.4)
    }

    // MARK: 信号の変換

    /// 輝度(cd/m²)を指定した転送関数の信号にする。
    public static func encodeLuminance(_ luminance: Double, transfer: HdrTransferFunction, peakNits: Double = 1000) -> Double {
        switch transfer {
        case .sdr: return sdrOETF(luminance)
        case .hlg: return hlgOETF(luminance, peakNits: peakNits)
        case .pq: return pqOETF(luminance)
        }
    }

    /// 指定した転送関数の信号を輝度(cd/m²)に戻す。
    public static func decodeSignal(_ signal: Double, transfer: HdrTransferFunction, peakNits: Double = 1000) -> Double {
        switch transfer {
        case .sdr: return sdrEOTF(signal)
        case .hlg: return hlgInverseOETF(signal, peakNits: peakNits)
        case .pq: return pqEOTF(signal)
        }
    }

    /// SDR の作業結果(信号 0...1)を HDR の器に入れる: SDR の輝度を求めて HDR で符号化する。
    /// SDR の白(100 nits)は PQ で約 0.508、HLG で約 0.544 になる。
    public static func sdrSignalToHdrSignal(_ sdrSignal: Double, transfer: HdrTransferFunction, peakNits: Double = 1000) -> Double {
        guard transfer.isHdr else { return sdrSignal.isFinite ? min(1, max(0, sdrSignal)) : 0 }
        return encodeLuminance(sdrEOTF(sdrSignal), transfer: transfer, peakNits: peakNits)
    }
}

// MARK: - 色度

/// 色度座標(x, y)。CIE 1931。
public struct HdrChromaticity: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) { self.x = x; self.y = y }

    /// 有効な色度か(0...1 で、y が 0 でない)。
    public var isValid: Bool { x.isFinite && y.isFinite && (0...1).contains(x) && (0...1).contains(y) && y > 0 }
}

// MARK: - マスタリング表示メタデータ(ST 2086)

/// マスタリング表示の色域・輝度(ST 2086)。書き出しのメタデータに入れる。
public struct HdrMasteringDisplay: Codable, Equatable, Sendable {
    /// 赤・緑・青の原色(BT.2020 が既定)。
    public var red: HdrChromaticity
    public var green: HdrChromaticity
    public var blue: HdrChromaticity
    /// 白色点(D65 が既定)。
    public var white: HdrChromaticity
    /// 最大輝度(cd/m²)。既定 1000。
    public var maxLuminance: Double
    /// 最小輝度(cd/m²)。既定 0.0001。
    public var minLuminance: Double
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["red", "green", "blue", "white", "maxLuminance", "minLuminance"]

    /// BT.2020・D65・1000/0.0001 nits の既定。
    public static let bt2020 = HdrMasteringDisplay(
        red: HdrChromaticity(x: 0.708, y: 0.292),
        green: HdrChromaticity(x: 0.170, y: 0.797),
        blue: HdrChromaticity(x: 0.131, y: 0.046),
        white: HdrChromaticity(x: 0.3127, y: 0.3290),
        maxLuminance: 1000, minLuminance: 0.0001)

    public init(red: HdrChromaticity, green: HdrChromaticity, blue: HdrChromaticity,
                white: HdrChromaticity, maxLuminance: Double, minLuminance: Double) {
        self.red = red; self.green = green; self.blue = blue; self.white = white
        self.maxLuminance = maxLuminance; self.minLuminance = minLuminance
    }

    /// 問題を人間向けの文で返す(空 = 問題なし)。
    public func problems() -> [String] {
        var out: [String] = []
        if !red.isValid { out.append("マスタリング表示の赤の色度が不正") }
        if !green.isValid { out.append("マスタリング表示の緑の色度が不正") }
        if !blue.isValid { out.append("マスタリング表示の青の色度が不正") }
        if !white.isValid { out.append("マスタリング表示の白色点が不正") }
        if !(maxLuminance.isFinite) || maxLuminance <= 0 { out.append("マスタリング表示の最大輝度が不正") }
        if !(minLuminance.isFinite) || minLuminance < 0 { out.append("マスタリング表示の最小輝度が不正") }
        if minLuminance.isFinite && maxLuminance.isFinite && minLuminance >= maxLuminance {
            out.append("マスタリング表示の最小輝度が最大輝度以上")
        }
        return out
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        red = l.value("red") ?? Self.bt2020.red
        green = l.value("green") ?? Self.bt2020.green
        blue = l.value("blue") ?? Self.bt2020.blue
        white = l.value("white") ?? Self.bt2020.white
        maxLuminance = l.double("maxLuminance") ?? Self.bt2020.maxLuminance
        minLuminance = l.double("minLuminance") ?? Self.bt2020.minLuminance
        extra = l.extra()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(red, forKey: AnyKey("red"))
        try c.encode(green, forKey: AnyKey("green"))
        try c.encode(blue, forKey: AnyKey("blue"))
        try c.encode(white, forKey: AnyKey("white"))
        try c.encode(maxLuminance, forKey: AnyKey("maxLuminance"))
        try c.encode(minLuminance, forKey: AnyKey("minLuminance"))
    }
}

// MARK: - HDR 書き出し設定

/// HDR 書き出しの設定。`Project.hdrOutput` に持つ。既定(SDR)は書かない。
public struct HdrOutputSettings: Codable, Equatable, Sendable {
    /// 転送関数。既定は sdr(HDR 書き出しをしない)。
    public var transfer: HdrTransferFunction = .sdr
    /// 公称ピーク輝度(cd/m²)。既定 1000。100...10000 に丸める。
    public var peakNits: Double = 1000
    /// コンテンツの最大輝度(MaxCLL、cd/m²)。未設定は書かない。
    public var maxCLL: Double?
    /// コンテンツの平均最大輝度(MaxFALL、cd/m²)。未設定は書かない。
    public var maxFALL: Double?
    /// マスタリング表示メタデータ。未設定は BT.2020 の既定を使う(書かない)。
    public var masteringDisplay: HdrMasteringDisplay?
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["transfer", "peakNits", "maxCLL", "maxFALL", "masteringDisplay"]

    public init() {}
    public init(transfer: HdrTransferFunction, peakNits: Double = 1000,
                maxCLL: Double? = nil, maxFALL: Double? = nil,
                masteringDisplay: HdrMasteringDisplay? = nil) {
        self.transfer = transfer; self.peakNits = peakNits
        self.maxCLL = maxCLL; self.maxFALL = maxFALL; self.masteringDisplay = masteringDisplay
    }

    /// HDR 書き出しをするか。
    public var isHdr: Bool { transfer.isHdr }

    /// 公称ピーク輝度(100...10000 に丸めた値。有限でなければ 1000)。
    public var peakNitsOrDefault: Double {
        guard peakNits.isFinite else { return 1000 }
        return min(max(peakNits, 100), 10000)
    }

    /// 実効のマスタリング表示(未設定なら BT.2020 の既定)。
    public var masteringDisplayOrDefault: HdrMasteringDisplay { masteringDisplay ?? .bt2020 }

    /// 既定どおりか(SDR で、追加の指定が無い)。既定どおりはファイルに書かない。
    public var isDefault: Bool {
        transfer == .sdr && peakNits == 1000 && maxCLL == nil && maxFALL == nil && masteringDisplay == nil && extra.isEmpty
    }

    /// 問題を人間向けの文で返す(空 = 問題なし)。
    public func problems() -> [String] {
        var out: [String] = []
        if !isHdr { return out }
        if !peakNits.isFinite || peakNits < 100 || peakNits > 10000 {
            out.append("HDR の公称ピーク輝度は 100〜10000 nits の範囲で指定する")
        }
        if let v = maxCLL {
            if !v.isFinite || v <= 0 { out.append("HDR の MaxCLL が不正") }
            else if v > peakNitsOrDefault { out.append("HDR の MaxCLL が公称ピーク輝度を超えている") }
        }
        if let v = maxFALL {
            if !v.isFinite || v <= 0 { out.append("HDR の MaxFALL が不正") }
            else if let cll = maxCLL, v > cll { out.append("HDR の MaxFALL が MaxCLL を超えている") }
        }
        out += masteringDisplayOrDefault.problems()
        return out
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        let decodedTransfer: HdrTransferFunction? = l.value("transfer")
        transfer = decodedTransfer ?? .sdr
        peakNits = l.double("peakNits") ?? 1000
        maxCLL = l.double("maxCLL")
        maxFALL = l.double("maxFALL")
        masteringDisplay = l.value("masteringDisplay")
        extra = l.extra()
        // 知らない転送関数名(将来の形式など)は SDR として扱いつつ、捨てずにそのまま書き戻す
        if decodedTransfer == nil, let raw: JSONValue = l.value("transfer") { extra["transfer"] = raw }
        for (key, ok) in [("maxCLL", maxCLL != nil), ("maxFALL", maxFALL != nil),
                          ("masteringDisplay", masteringDisplay != nil)] where !ok {
            if let raw: JSONValue = l.value(key) { extra[key] = raw }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra {
            if k == "maxCLL" && maxCLL != nil { continue }
            if k == "maxFALL" && maxFALL != nil { continue }
            if k == "masteringDisplay" && masteringDisplay != nil { continue }
            if k == "transfer" && transfer != .sdr { continue }
            try c.encode(v, forKey: AnyKey(k))
        }
        // 読めずに退避した transfer(extra 側)があり、まだ SDR のままなら、退避した生値を正とする
        if !(transfer == .sdr && extra["transfer"] != nil) { try c.encode(transfer, forKey: AnyKey("transfer")) }
        if peakNits != 1000 { try c.encode(peakNits, forKey: AnyKey("peakNits")) }
        try c.encodeIfPresent(maxCLL, forKey: AnyKey("maxCLL"))
        try c.encodeIfPresent(maxFALL, forKey: AnyKey("maxFALL"))
        try c.encodeIfPresent(masteringDisplay, forKey: AnyKey("masteringDisplay"))
    }
}
