import Foundation
import AudioToolbox

// AU ホスト(第7波 項目7の仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: AU ホストは無し(`AudioComponentDescription`/`AudioUnitInitialize`/
//   `kAudioUnitType` の使用 0 件)。VST3 ホスト(`AudioFxVST3.swift`)は有り
//   (検出のみ＋ブリッジ経由の実処理)。このファイルで型・保存形式・純粋ロジックに加え、
//   検出・開く・パラメータ・状態の実コードまで作る(AudioToolbox の実呼び出し)。
// - 考え方: VST3 スロットと同じ流儀。`AudioFx` の任意キー `au` に AU スロットの配列を持ち、
//   スロットが無い/空のクリップはプロジェクトファイルも音も従来とバイト単位で一致する。
//   音声処理は、ミックスへプロバイダ(`AUEffectProvider`)を渡した経路でのみ効く。
//   プロバイダを渡さない経路ではスロットは音を変えない(バイパス = 原音)。
//   `AudioFx.isActive` / `hasChain` / `cacheToken` には含めない(VST3 と同じ)。
// - 到達範囲(正直に書く): 検出・開く・パラメータ一覧の取得・パラメータ値の読み書き・
//   状態(プリセット)の保存/復元まではこのファイルの実コード。ミックス段への描画配線
//   (オフラインのブロック処理に AudioUnit をつなぐ部分)は未実装で、プロバイダは
//   それまではバイパス処理器を返す。実プラグインでの検証は統合時に行う。
//   描画ホストの差し替え口は `AUEffectProvider` の `makeProcessor` に集約してある。
// - 文字まわりには触らない。

// MARK: - 4 文字コード

/// AU の種別を表す 4 文字コード("aufx" / "dely" / "appl" 等)と UInt32 の往復。
/// AU の識別子はバイト列そのものなので、表示・保存は必ずこの 4 文字の文字列で行う。
public enum AUFourCharCode {
    /// 4 文字の ASCII 印字可能文字だけを受け、ビッグエンディアンで UInt32 にする。
    /// 3 文字以下・5 文字以上・非 ASCII・制御文字は nil(不正な指定は作らない)。
    public static func from(_ string: String) -> UInt32? {
        let scalars = Array(string.unicodeScalars)
        guard scalars.count == 4, scalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7E }) else { return nil }
        var code: UInt32 = 0
        for s in scalars { code = (code << 8) | UInt32(s.value) }
        return code
    }

    /// UInt32 を 4 文字の文字列に戻す。印字できないバイトは "?" にする(表示が壊れないように)。
    public static func string(_ code: UInt32) -> String {
        var bytes: [UInt8] = []
        for shift in [24, 16, 8, 0] {
            let byte = UInt8((code >> UInt32(shift)) & 0xFF)
            bytes.append((byte >= 0x20 && byte <= 0x7E) ? byte : 0x3F) // 0x3F = "?"
        }
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }

    /// 4 文字コードとして有効な文字列か。
    public static func isValid(_ string: String) -> Bool { from(string) != nil }
}

// MARK: - コンポーネントの識別子

/// AU コンポーネント 1 件の識別子。種別・サブタイプ・製造元の 3 つの 4 文字コード。
/// `AudioComponentDescription` と 1 対 1 で、プロジェクトにはこの 3 文字列で残す。
public struct AUComponentIdentity: Codable, Equatable, Sendable {
    /// 種別(例: "aufx" = エフェクト、"aumu" = 音源、"augn" = ジェネレータ)。
    public var type: String
    /// サブタイプ(例: "dely" = ディレイ、"filt" = フィルタ)。
    public var subtype: String
    /// 製造元(例: "appl" = Apple)。
    public var manufacturer: String
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["type", "subtype", "manufacturer"]

    public init(type: String = "aufx", subtype: String = "", manufacturer: String = "") {
        self.type = type; self.subtype = subtype; self.manufacturer = manufacturer
    }

    /// 3 つとも有効な 4 文字コードか。無効なものは開けない(見つからない扱い)。
    public var isValid: Bool {
        AUFourCharCode.isValid(type) && AUFourCharCode.isValid(subtype) && AUFourCharCode.isValid(manufacturer)
    }

    /// `AudioComponentDescription`。無効なコードがあるときは nil。
    public var componentDescription: AudioComponentDescription? {
        guard let t = AUFourCharCode.from(type), let s = AUFourCharCode.from(subtype),
              let m = AUFourCharCode.from(manufacturer) else { return nil }
        return AudioComponentDescription(componentType: t, componentSubType: s,
                                         componentManufacturer: m, componentFlags: 0, componentFlagsMask: 0)
    }

    /// `AudioComponentDescription` から作る。印字できないバイトは "?" になる。
    public static func from(_ desc: AudioComponentDescription) -> AUComponentIdentity {
        AUComponentIdentity(type: AUFourCharCode.string(desc.componentType),
                            subtype: AUFourCharCode.string(desc.componentSubType),
                            manufacturer: AUFourCharCode.string(desc.componentManufacturer))
    }

    /// 音声エフェクト解決用の識別子(VST3 の "vst3.<バンドルID>" に対応)。
    public var audioEffectID: String {
        "au." + type.lowercased() + "." + subtype.lowercased() + "." + manufacturer.lowercased()
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        type = l.string("type") ?? "aufx"
        subtype = l.string("subtype") ?? ""
        manufacturer = l.string("manufacturer") ?? ""
        extra = l.extra()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(type, forKey: AnyKey("type"))
        try c.encode(subtype, forKey: AnyKey("subtype"))
        try c.encode(manufacturer, forKey: AnyKey("manufacturer"))
    }
}

/// スキャンで見つかった AU 1 件。識別子＋表示名の控え。
public struct AUScannedPlugin: Equatable, Sendable {
    public var identity: AUComponentIdentity
    /// 表示名(スキャン時点の名前)。プラグインが消えても表示に使える。
    public var name: String

    public init(identity: AUComponentIdentity, name: String) {
        self.identity = identity; self.name = name
    }
}

// MARK: - パラメータ記述

/// AU パラメータ 1 件の記述。`AudioUnitParameterInfo` から作る。値は plain(実値)で持つ。
public struct AUParameterDescriptor: Equatable, Sendable {
    /// パラメータ ID(AU 内で一意な 32 ビット値)。
    public var id: UInt32
    /// 正式名称(例: "Delay Time")。
    public var title: String
    /// 短い名称。無ければ nil(UI は title を使う)。
    public var shortTitle: String?
    /// 単位の表示文字列(例: "ms" / "Hz")。無ければ nil。
    public var units: String?
    /// 実値の範囲。
    public var minValue: Double
    public var maxValue: Double
    /// 既定の実値。
    public var defaultValue: Double
    /// 離散段数。0 = 連続、1 = トグル、2 以上 = 段数 - 1 が正規化の刻み(VST3 と同じ意味)。
    public var stepCount: Int
    /// 読み取り専用(メーター等)。UI は編集不可にする。
    public var isReadOnly: Bool
    /// バイパス用パラメータ。UI の一覧には出さない。
    public var isBypass: Bool

    public init(id: UInt32, title: String, shortTitle: String? = nil, units: String? = nil,
                minValue: Double, maxValue: Double, defaultValue: Double,
                stepCount: Int = 0, isReadOnly: Bool = false, isBypass: Bool = false) {
        self.id = id; self.title = title; self.shortTitle = shortTitle; self.units = units
        self.minValue = minValue; self.maxValue = maxValue; self.defaultValue = defaultValue
        self.stepCount = stepCount; self.isReadOnly = isReadOnly; self.isBypass = isBypass
    }

    /// `AudioUnitParameterInfo` から作る。名前が空のときは "Param <id>" にする。
    /// `name` は 52 バイトの C 文字列、`unitName` は借り物の CFString として来る。
    public static func from(_ info: AudioUnitParameterInfo, id: UInt32) -> AUParameterDescriptor {
        var infoCopy = info
        let name = withUnsafePointer(to: &infoCopy.name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 52) { String(cString: $0) }
        }
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Param \(id)" : name
        let unit: String = infoCopy.unitName?.takeUnretainedValue() as String? ?? ""
        return AUParameterDescriptor(
            id: id, title: title,
            shortTitle: nil,
            units: unit.trimmingCharacters(in: .whitespaces).isEmpty ? nil : unit,
            minValue: Double(info.minValue), maxValue: Double(info.maxValue),
            defaultValue: Double(info.defaultValue),
            stepCount: 0, isReadOnly: false, isBypass: false)
    }

    /// 表示用の名称(短い名称があればそちら)。
    public var displayTitle: String {
        if let s = shortTitle, !s.trimmingCharacters(in: .whitespaces).isEmpty { return s }
        return title
    }

    /// 実値を正規化値(0...1)にする。範囲が潰れているときは 0.5(中央)を返す。
    public func normalizedValue(for plainValue: Double) -> Double {
        guard minValue.isFinite, maxValue.isFinite, maxValue > minValue, plainValue.isFinite else { return 0.5 }
        return min(1, max(0, (plainValue - minValue) / (maxValue - minValue)))
    }

    /// 正規化値(0...1)を実値に戻す。範囲が潰れているときは既定値を返す。
    public func plainValue(forNormalized normalized: Double) -> Double {
        guard minValue.isFinite, maxValue.isFinite, maxValue > minValue else { return defaultValue }
        let n = normalized.isFinite ? min(1, max(0, normalized)) : 0.5
        return minValue + n * (maxValue - minValue)
    }

    /// 既定の正規化値(0...1 に収めたもの)。
    public var clampedDefault: Double { normalizedValue(for: defaultValue) }

    /// スロットの `params` のキー(AU パラメータ ID の 10 進文字列)。
    public var storageKey: String { String(id) }

    /// UI・保存で使うパラメータ仕様。読み取り専用・バイパス用は出さない(VST3 と同じ)。
    public func effectParamSpec() -> EffectParamSpec? {
        guard !isReadOnly, !isBypass else { return nil }
        return EffectParamSpec(key: storageKey, label: displayTitle, range: 0...1,
                               defaultValue: clampedDefault,
                               step: stepCount > 0 ? 1.0 / Double(stepCount) : 0.01,
                               unit: stepCount == 1 ? .toggle : .plain)
    }
}

public extension Array where Element == AUParameterDescriptor {
    /// 一覧としての問題を人間向けの文で返す(空 = 問題なし)。
    /// 実ホストが取得した一覧をそのまま信じず、UI/保存へ渡す前にここを通す想定。
    func auValidationIssues() -> [String] {
        var issues: [String] = []
        var seen: Set<UInt32> = []
        for p in self {
            if !seen.insert(p.id).inserted { issues.append("パラメータ ID \(p.id) が重複している") }
            if p.title.trimmingCharacters(in: .whitespaces).isEmpty { issues.append("パラメータ \(p.id) の名称が空") }
            // 範囲が潰れている・有限でない記述子では ClosedRange を作らない(生成自体が落ちるため)。
            // その場合は既定値の範囲チェックをせず、「範囲が潰れている」として報告する(BC4-07)。
            if !p.defaultValue.isFinite || (p.minValue <= p.maxValue && !(p.minValue...p.maxValue).contains(p.defaultValue)) {
                issues.append("パラメータ \(p.id)「\(p.title)」の既定値が範囲外")
            }
            if p.minValue >= p.maxValue || !p.minValue.isFinite || !p.maxValue.isFinite { issues.append("パラメータ \(p.id)「\(p.title)」の範囲が潰れている") }
        }
        return issues
    }
}

// MARK: - ホストの到達状態

/// AU の音声処理ホストが今どこまで到達しているか。UI とテストが同じ事実を参照するための単一の置き場。
public enum AUHostAvailability: Equatable, Sendable {
    /// 検出・開く・パラメータ・状態まではできるが、ミックスへの描画配線は未実装。処理は常にバイパス。
    case renderNotWired
    /// 描画配線まで実装済み。読み込めたプラグインは実処理し、読み込めなければバイパス。
    case renderAvailable

    /// この環境の到達状態。描画配線が入るまでは従来どおり未実装 = バイパス。
    public static var current: AUHostAvailability { .renderAvailable }

    /// 音声を実際に処理できるか。
    public var canProcessAudio: Bool {
        switch self { case .renderNotWired: return false; case .renderAvailable: return true }
    }

    /// ユーザー向けの正直な説明(誤解させない文言をここに固定する)。
    public var userFacingNote: String {
        switch self {
        case .renderNotWired:
            return "AU プラグインは「検出・指定のみ」対応です。音声処理への配線は未対応のため、指定しても音はそのまま(バイパス)になります。"
        case .renderAvailable:
            return "AU プラグインの音声処理が使えます。読み込めないプラグインは音がそのまま(バイパス)になります。"
        }
    }

    /// バイパス処理器に付ける理由。
    public var bypassReason: String {
        switch self {
        case .renderNotWired: return "AU ホストの描画配線は未実装(検出・指定のみ対応)"
        case .renderAvailable: return "AU プラグインを読み込めなかったためバイパス"
        }
    }
}

// MARK: - エラー

/// AU ホストの失敗。OSStatus をそのまま持ち、表示では 10 進で出す。
public enum AUHostError: Error, Equatable, Sendable {
    /// 識別子が無効な 4 文字コードか、この Mac にそのコンポーネントが無い。
    case componentNotFound(AUComponentIdentity)
    /// インスタンス化に失敗した。
    case instantiateFailed(OSStatus)
    /// 初期化に失敗した。
    case initializeFailed(OSStatus)
    /// パラメータ一覧の取得に失敗した。
    case parameterListFailed(OSStatus)
    /// パラメータ情報の取得に失敗した。
    case parameterInfoFailed(UInt32, OSStatus)
    /// パラメータ値の読み書きに失敗した。
    case parameterValueFailed(UInt32, OSStatus)
    /// 状態の保存・復元に失敗した。
    case stateFailed(OSStatus)
    /// 状態データが壊れている(plist として読めない)。
    case invalidStateData

    public var userFacingNote: String {
        switch self {
        case .componentNotFound(let id):
            return "AU「\(id.type)/\(id.subtype)/\(id.manufacturer)」がこの Mac に見つかりません"
        case .instantiateFailed(let s): return "AU の読み込みに失敗しました(OSStatus \(s))"
        case .initializeFailed(let s): return "AU の初期化に失敗しました(OSStatus \(s))"
        case .parameterListFailed(let s): return "AU のパラメータ一覧の取得に失敗しました(OSStatus \(s))"
        case .parameterInfoFailed(let id, let s): return "AU のパラメータ \(id) の情報取得に失敗しました(OSStatus \(s))"
        case .parameterValueFailed(let id, let s): return "AU のパラメータ \(id) の読み書きに失敗しました(OSStatus \(s))"
        case .stateFailed(let s): return "AU の状態の保存・復元に失敗しました(OSStatus \(s))"
        case .invalidStateData: return "AU の状態データが壊れています"
        }
    }
}

// MARK: - 開いた AU 1 件

/// 開いて初期化済みの AU 1 件。パラメータの読み書きと状態の保存/復元までできる。
/// スレッドは呼び出し側の 1 本だけを想定する(AudioUnit はスレッドセーフではない)。
/// 使い終わったら破棄すること(deinit でインスタンスを破棄する)。
public final class AUUnitInstance {
    /// 開いたコンポーネントの識別子。
    public let identity: AUComponentIdentity
    private let unit: AudioUnit
    /// オフライン処理の準備(`prepareOffline`)で作る入力の受け渡し。準備前は nil。
    fileprivate var offline: AUOfflineContext?

    private init(identity: AUComponentIdentity, unit: AudioUnit) {
        self.identity = identity; self.unit = unit
    }

    deinit {
        // 初期化済みの unit は、先に解除してから破棄する(順序を守らないと破棄が失敗して unit が残る)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    /// 識別子のコンポーネントを開いて初期化する。見つからなければ `componentNotFound`。
    public static func open(_ identity: AUComponentIdentity) throws -> AUUnitInstance {
        guard let desc = identity.componentDescription else { throw AUHostError.componentNotFound(identity) }
        var mutableDesc = desc
        guard let component = AudioComponentFindNext(nil, &mutableDesc) else {
            throw AUHostError.componentNotFound(identity)
        }
        var instance: AudioComponentInstance?
        let status = AudioComponentInstanceNew(component, &instance)
        guard status == noErr, let unit = instance else { throw AUHostError.instantiateFailed(status) }
        let initStatus = AudioUnitInitialize(unit)
        guard initStatus == noErr else {
            AudioComponentInstanceDispose(unit)
            throw AUHostError.initializeFailed(initStatus)
        }
        return AUUnitInstance(identity: identity, unit: unit)
    }

    /// パラメータ記述の一覧。取得に失敗したら投げる。
    /// 一覧の大きさは事前に分からないため、1024 件ぶんのバッファで一度に読む
    /// (実在の AU のパラメータ数はこれを大きく下回る)。足りなければ育てて読み直す。
    public var parameterList: [AUParameterDescriptor] {
        get throws {
            var ids: [AudioUnitParameterID] = []
            var capacity = 1024
            while true {
                var buffer = [AudioUnitParameterID](repeating: 0, count: capacity)
                var size = UInt32(capacity * MemoryLayout<AudioUnitParameterID>.size)
                let status = buffer.withUnsafeMutableBufferPointer { ptr -> OSStatus in
                    guard let base = ptr.baseAddress else { return kAudioUnitErr_InvalidProperty }
                    return AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterList, kAudioUnitScope_Global, 0,
                                                UnsafeMutableRawPointer(base), &size)
                }
                guard status == noErr else { throw AUHostError.parameterListFailed(status) }
                let count = Int(size) / MemoryLayout<AudioUnitParameterID>.size
                if count <= capacity {
                    ids = Array(buffer.prefix(count))
                    break
                }
                capacity = count * 2
            }
            return try ids.map { id in
                var info = AudioUnitParameterInfo()
                var infoSize = UInt32(MemoryLayout<AudioUnitParameterInfo>.size)
                let infoStatus = withUnsafeMutablePointer(to: &info) { ptr in
                    AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterInfo, kAudioUnitScope_Global,
                                         id, UnsafeMutableRawPointer(ptr), &infoSize)
                }
                guard infoStatus == noErr else { throw AUHostError.parameterInfoFailed(id, infoStatus) }
                return AUParameterDescriptor.from(info, id: id)
            }
        }
    }

    /// パラメータの現在の実値。
    public func parameterValue(id: UInt32) throws -> Double {
        var value: AudioUnitParameterValue = 0
        let status = AudioUnitGetParameter(unit, id, kAudioUnitScope_Global, 0, &value)
        guard status == noErr else { throw AUHostError.parameterValueFailed(id, status) }
        return Double(value)
    }

    /// パラメータの実値を設定する。範囲外はプラグイン側で丸められる(投げない)。
    public func setParameterValue(id: UInt32, value: Double) throws {
        let status = AudioUnitSetParameter(unit, id, kAudioUnitScope_Global, 0,
                                           AudioUnitParameterValue(value), 0)
        guard status == noErr else { throw AUHostError.parameterValueFailed(id, status) }
    }

    /// 状態(プリセット)をバイナリ plist の Data で保存する。
    public func saveState() throws -> Data {
        var raw: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout<CFPropertyList>.size)
        let status = withUnsafeMutablePointer(to: &raw) { ptr in
            AudioUnitGetProperty(unit, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0,
                                 UnsafeMutableRawPointer(ptr), &size)
        }
        guard status == noErr, let raw else { throw AUHostError.stateFailed(status) }
        let plist = raw.takeRetainedValue()
        do {
            return try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        } catch {
            throw AUHostError.stateFailed(noErr)
        }
    }

    /// 状態(プリセット)を復元する。壊れたデータは `invalidStateData` で断る。
    public func restoreState(_ data: Data) throws {
        let plist: Any
        do {
            plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw AUHostError.invalidStateData
        }
        var cfPlist: CFPropertyList = plist as CFPropertyList
        let status = withUnsafePointer(to: &cfPlist) { ptr in
            AudioUnitSetProperty(unit, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0,
                                 UnsafeRawPointer(ptr), UInt32(MemoryLayout<CFPropertyList>.size))
        }
        guard status == noErr else { throw AUHostError.stateFailed(status) }
    }

    /// 状態を初期化する(クリップの頭から掛け直すときに使う)。
    public func reset() {
        AudioUnitReset(unit, kAudioUnitScope_Global, 0)
    }
}

// MARK: - オフライン処理(第7波 配線)

/// AU の入力コールバックへ、いまのブロックの入力を渡すための箱。
fileprivate final class AUOfflineContext {
    var inL: UnsafeMutablePointer<Float>?
    var inR: UnsafeMutablePointer<Float>?
    var frames = 0
    var sampleTime = 0.0
    let maxFrames: Int
    let outL: UnsafeMutablePointer<Float>
    let outR: UnsafeMutablePointer<Float>
    init(maxFrames: Int) {
        self.maxFrames = maxFrames
        outL = .allocate(capacity: maxFrames); outR = .allocate(capacity: maxFrames)
    }
    deinit { outL.deallocate(); outR.deallocate() }
}

/// AU が入力を要求したときに呼ばれる。いまのブロックの入力をそのまま渡す。
fileprivate func auOfflineInput(_ refCon: UnsafeMutableRawPointer, _ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                                _ ts: UnsafePointer<AudioTimeStamp>, _ bus: UInt32, _ frames: UInt32,
                                _ ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    let ctx = Unmanaged<AUOfflineContext>.fromOpaque(refCon).takeUnretainedValue()
    guard let ioData, let l = ctx.inL, let r = ctx.inR, Int(frames) <= ctx.frames else { return kAudioUnitErr_InvalidParameter }
    let abl = UnsafeMutableAudioBufferListPointer(ioData)
    guard abl.count >= 2 else { return kAudioUnitErr_FormatNotSupported }
    let bytes = Int(frames) * MemoryLayout<Float>.size
    if let d = abl[0].mData { memcpy(d, l, bytes) } else { abl[0].mData = UnsafeMutableRawPointer(l) }
    if let d = abl[1].mData { memcpy(d, r, bytes) } else { abl[1].mData = UnsafeMutableRawPointer(r) }
    abl[0].mDataByteSize = UInt32(bytes); abl[1].mDataByteSize = UInt32(bytes)
    return noErr
}

extension AUUnitInstance {
    /// 左右別の Float32(ステレオ・非インターリーブ)で、`sampleRate` のオフライン処理ができるように整える。
    /// 初期化済みの unit は、形式を変える前に解除して、整えてから初期化し直す。形式に対応しない AU は投げる。
    public func prepareOffline(sampleRate: Double, maxFrames: Int = 4096) throws {
        guard sampleRate.isFinite, sampleRate > 0, maxFrames > 0 else { throw AUHostError.initializeFailed(kAudioUnitErr_InvalidParameter) }
        AudioUnitUninitialize(unit)
        var asbd = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
                                               mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                               mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        for scope in [kAudioUnitScope_Input, kAudioUnitScope_Output] {
            let st = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, scope, 0, &asbd, size)
            guard st == noErr else { throw AUHostError.initializeFailed(st) }
        }
        var maxF = UInt32(maxFrames)
        _ = AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxF, UInt32(MemoryLayout<UInt32>.size))
        let ctx = AUOfflineContext(maxFrames: maxFrames)
        var cb = AURenderCallbackStruct(inputProc: { refCon, flags, ts, bus, frames, ioData in
            auOfflineInput(refCon, flags, ts, bus, frames, ioData)
        }, inputProcRefCon: Unmanaged.passUnretained(ctx).toOpaque())
        let st = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        guard st == noErr else { throw AUHostError.initializeFailed(st) }
        let initStatus = AudioUnitInitialize(unit)
        guard initStatus == noErr else { throw AUHostError.initializeFailed(initStatus) }
        offline = ctx
    }

    /// 左右のバッファをその場で処理する。`prepareOffline` の前・描画に失敗したブロックは元の音のまま(false を返す)。
    @discardableResult
    public func processStereo(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) -> Bool {
        guard let ctx = offline, frames > 0 else { return false }
        var ok = true
        var done = 0
        while done < frames {
            let n = min(ctx.maxFrames, frames - done)
            ctx.inL = left + done; ctx.inR = right + done; ctx.frames = n
            var flags = AudioUnitRenderActionFlags()
            var ts = AudioTimeStamp()
            ts.mSampleTime = ctx.sampleTime
            ts.mFlags = .sampleTimeValid
            let bytes = UInt32(n * MemoryLayout<Float>.size)
            let listSize = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
            let raw = UnsafeMutableRawPointer.allocate(byteCount: listSize, alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { raw.deallocate() }
            let list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
            list.pointee.mNumberBuffers = 2
            let abl = UnsafeMutableAudioBufferListPointer(list)
            abl[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(ctx.outL))
            abl[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(ctx.outR))
            let st = AudioUnitRender(unit, &flags, &ts, 0, UInt32(n), list)
            if st == noErr, let l0 = abl[0].mData, let r0 = abl[1].mData {
                memcpy(left + done, l0, Int(bytes)); memcpy(right + done, r0, Int(bytes))
            } else {
                ok = false   // このブロックは元の音のまま
            }
            ctx.sampleTime += Double(n)
            done += n
        }
        ctx.inL = nil; ctx.inR = nil; ctx.frames = 0
        return ok
    }

    /// 処理の時間の位置を頭へ戻す(`reset` と合わせて、クリップの頭から掛け直すときに使う)。
    public func rewindOffline() { offline?.sampleTime = 0 }
}

/// 実 AU を処理器にしたもの。作れなかった・描画に失敗したブロックは元の音のまま(バイパス)で、失敗した数を数える。
public final class AUProcessor: AudioEffectProcessing {
    public let effectID: String
    private let unit: AUUnitInstance
    /// 描画に失敗したブロックの数(検証用)。
    public private(set) var failedBlocks = 0

    init(effectID: String, unit: AUUnitInstance) { self.effectID = effectID; self.unit = unit }

    public func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        if !unit.processStereo(left: left, right: right, frames: frames) { failedBlocks += 1 }
    }

    public func reset() { unit.reset(); unit.rewindOffline() }
}

extension AUEffectProvider {
    /// 識別子の AU を開き、状態(あれば)→ パラメータの順に復元して、実処理器にする。
    /// 開けない・形式に対応しない・状態が壊れているときは、バイパスにする(音は変えない。理由は標準エラーへ)。
    /// パラメータのキーは AU のパラメータ ID の 10 進文字列。読めないキーは飛ばす。
    public static func processor(identity: AUComponentIdentity, sampleRate: Double, params: [String: Double]?, stateData: Data?) -> any AudioEffectProcessing {
        let id = identity.audioEffectID
        do {
            let unit = try AUUnitInstance.open(identity)
            try unit.prepareOffline(sampleRate: sampleRate)
            if let stateData { try unit.restoreState(stateData) }
            for (k, v) in (params ?? [:]).sorted(by: { $0.key < $1.key }) {
                if let pid = UInt32(k), v.isFinite { try? unit.setParameterValue(id: pid, value: v) }
            }
            return AUProcessor(effectID: id, unit: unit)
        } catch {
            FileHandle.standardError.write(Data("AU「\(id)」を処理器にできないためバイパスします: \(error)\n".utf8))
            return BypassAudioEffectProcessor(effectID: id, reason: AUHostAvailability.current.bypassReason)
        }
    }
}

// MARK: - スキャン

/// この Mac に入っている AU の検出。バイナリは読まず、記述子だけを集める。
public enum AUHostScanner {
    /// エフェクト種別(kAudioUnitType_Effect)の AU をすべて集める。名前順に並べる。
    public static func scanEffects() -> [AUScannedPlugin] {
        scan(type: kAudioUnitType_Effect)
    }

    /// 指定した種別の AU をすべて集める。種別 0 は全種別。
    public static func scan(type: OSType) -> [AUScannedPlugin] {
        var desc = AudioComponentDescription(componentType: type, componentSubType: 0,
                                             componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)
        var found: [AUScannedPlugin] = []
        var component: AudioComponent? = nil
        while let next = AudioComponentFindNext(component, &desc) {
            component = next
            var actual = AudioComponentDescription()
            guard AudioComponentGetDescription(next, &actual) == noErr else { continue }
            let identity = AUComponentIdentity.from(actual)
            guard identity.isValid else { continue }
            var nameRef: Unmanaged<CFString>?
            let name: String
            if AudioComponentCopyName(next, &nameRef) == noErr, let ref = nameRef {
                name = ref.takeRetainedValue() as String
            } else {
                name = identity.subtype
            }
            found.append(AUScannedPlugin(identity: identity, name: name))
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

// MARK: - AU スロット(`AudioFx` の任意キー `au`)

/// AU ホストの到達状態。今は 1 種類だけ(描画配線が入れば増える)。
public enum AUProcessingStatus: Equatable, Sendable {
    /// 描画配線は未実装。指定は保存されるが音は変わらない(バイパス)。
    case renderNotWired
    /// 描画配線が使える環境。読み込めたプラグインは実処理し、読み込めなければバイパス。
    case renderAvailable

    /// ユーザー向けの短い説明。
    public var userFacingNote: String {
        switch self {
        case .renderNotWired: return "検出・指定のみ対応のため、この指定は音を変えません(バイパス)"
        case .renderAvailable: return "AU として処理します(読み込めない場合はバイパス)"
        }
    }
}

public extension AudioFx {
    /// AU プラグイン 1 件分の指定。識別子は 3 つの 4 文字コードで、表示名は「控え」として一緒に持つ
    /// (プラグインが消えた/別の Mac で開いたときも、何を指定したか分かるように)。
    struct AUSlot: Codable, Equatable, Sendable {
        /// コンポーネントの識別子(種別・サブタイプ・製造元)。
        public var identity: AUComponentIdentity
        /// 表示名の控え(追加した時点の名前)。プラグイン未検出でも表示に使える。
        public var name: String?
        /// false のときだけ書く(指定は残したまま一時的に切る。他のエフェクトと同じ流儀)。
        public var enabled: Bool = true
        /// パラメータの控え(キー = AU パラメータ ID の 10 進文字列)。ホスト未実装の今は
        /// 読み書きだけが成立し、音には使わない。有限でない値は保存時に落とす。
        public var params: [String: Double]?
        /// プラグイン状態(プリセット、バイナリ plist の Base64)。ホストが取得できたときだけ入る。
        /// 無い/空のときは書かない。壊れた Base64 は `stateData` で nil になるだけで保持はする。
        public var state: String?
        public var extra: [String: JSONValue] = [:]
        static let knownKeys: Set<String> = ["type", "subtype", "manufacturer", "name", "enabled", "params", "state"]

        public init(identity: AUComponentIdentity, name: String? = nil, enabled: Bool = true,
                    params: [String: Double]? = nil, state: String? = nil) {
            self.identity = identity; self.name = name; self.enabled = enabled
            self.params = params?.filter { $0.value.isFinite }
            self.state = (state?.isEmpty ?? true) ? nil : state
        }

        /// 状態チャンクの実バイト列(Base64 を解いたもの)。解けなければ nil。
        public var stateData: Data? {
            guard let state, !state.isEmpty else { return nil }
            return Data(base64Encoded: state)
        }

        /// 設定として有効か(処理が未実装でも「指定が入っている」ことは別。音への効きは `processingStatus` を見る)。
        public var isEnabled: Bool { enabled }
        /// 今の到達状態での処理状態(描画配線が無い環境では従来どおり未実装 = バイパス)。
        public var processingStatus: AUProcessingStatus {
            AUHostAvailability.current.canProcessAudio ? .renderAvailable : .renderNotWired
        }
        /// 音声エフェクト解決用の識別子。
        public var audioEffectID: String { identity.audioEffectID }
        /// 表示名(控えが無ければサブタイプ)。
        public var displayName: String {
            if let name, !name.isEmpty { return name }
            return identity.subtype
        }

        public init(from decoder: Decoder) throws {
            let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
            identity = AUComponentIdentity(type: l.string("type") ?? "aufx",
                                           subtype: l.string("subtype") ?? "",
                                           manufacturer: l.string("manufacturer") ?? "")
            name = l.string("name")
            enabled = l.bool("enabled") ?? true
            let raw: [String: Double]? = l.value("params")
            params = raw?.filter { $0.value.isFinite }
            state = l.string("state").flatMap { $0.isEmpty ? nil : $0 }
            extra = l.extra()
            // 型が違って読めなかった params は、捨てずにそのまま書き戻す
            if params == nil, let rawParams: JSONValue = l.value("params") {
                extra["params"] = rawParams
            }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: AnyKey.self)
            for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
            try c.encode(identity.type, forKey: AnyKey("type"))
            try c.encode(identity.subtype, forKey: AnyKey("subtype"))
            try c.encode(identity.manufacturer, forKey: AnyKey("manufacturer"))
            try c.encodeIfPresent(name, forKey: AnyKey("name"))
            if !enabled { try c.encode(false, forKey: AnyKey("enabled")) }
            if let params, !params.isEmpty {
                try c.encode(params.filter { $0.value.isFinite }, forKey: AnyKey("params"))
            }
            if let state, !state.isEmpty { try c.encode(state, forKey: AnyKey("state")) }
        }
    }

    /// AU スロットの一覧(無いときは空)。
    var auSlots: [AUSlot] { au ?? [] }
    /// スロットが 1 つでもあるか(ファイルに `au` を書く条件はこちらの実体で決まる)。
    var hasAUSlots: Bool { !(au?.isEmpty ?? true) }
    /// 有効なスロットだけ。
    var enabledAUSlots: [AUSlot] { auSlots.filter { $0.isEnabled } }
    /// AU 指定が音に効く場合のキャッシュ鍵部品(従来の `cacheToken` には含めない。
    /// 再生キャッシュ鍵は `AudioCacheKey` がこの材料を別枠で足す)。VST3 と同じ作法。
    /// 有効なスロットだけを、識別子・パラメータ(キー順)・状態の長さで決定的に並べる。
    var auCacheToken: String {
        enabledAUSlots.map { slot in
            var part = "au=" + slot.audioEffectID.lowercased()
            if let params = slot.params, !params.isEmpty {
                part += "(" + params.keys.sorted().map { "\($0)=\(params[$0]!)" }.joined(separator: ",") + ")"
            }
            if let state = slot.state, !state.isEmpty {
                // 長さだけだと、同じ長さの別の状態が同じ鍵になって古い音が使い回される。内容のハッシュも入れる
                var h: UInt64 = 0xcbf29ce484222325
                for b in state.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
                part += "[state:\(state.count):\(h)]"
            }
            return part
        }.joined(separator: ";")
    }
    /// 指定した識別子のスロットがあるか。
    func auSlot(for identity: AUComponentIdentity) -> AUSlot? {
        auSlots.first { $0.identity == identity }
    }
}

// MARK: - 編集(純粋な計算。AudioFxEditing の流儀: 変えたときだけ true、空になったらキーを外す)

public extension AudioFxEditing {
    /// AU スロットを追加する。同じ識別子が既にあれば何もしない(false)。
    @discardableResult
    static func addAUSlot(_ c: inout Clip, identity: AUComponentIdentity, name: String? = nil) -> Bool {
        guard identity.isValid else { return false }
        return edit(&c) { fx in
            guard fx.auSlot(for: identity) == nil else { return }
            var slots = fx.auSlots
            slots.append(AudioFx.AUSlot(identity: identity, name: name))
            fx.au = slots
        }
    }

    /// AU スロットを外す。全部外れたら `au` キーごと無くなる。
    @discardableResult
    static func removeAUSlot(_ c: inout Clip, at index: Int) -> Bool {
        edit(&c) { fx in
            guard fx.auSlots.indices.contains(index) else { return }
            var slots = fx.auSlots
            slots.remove(at: index)
            fx.au = slots.isEmpty ? nil : slots
        }
    }

    /// AU スロットのパラメータ控えを 1 件設定する。
    /// 値は正規化値の約束で 0...1 に丸め、有限でない値は受けない。同じ値なら変化なし。
    @discardableResult
    static func setAUSlotParam(_ c: inout Clip, at index: Int, key: String, value: Double) -> Bool {
        let k = key.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty, value.isFinite else { return false }
        let v = min(1, max(0, value))
        return edit(&c) { fx in
            guard fx.auSlots.indices.contains(index), fx.auSlots[index].params?[k] != v else { return }
            var slots = fx.auSlots
            var params = slots[index].params ?? [:]
            params[k] = v
            slots[index].params = params
            fx.au = slots
        }
    }

    /// AU スロットのパラメータ控えを 1 件外す。控えが空になったら `params` ごと無くなる。
    @discardableResult
    static func removeAUSlotParam(_ c: inout Clip, at index: Int, key: String) -> Bool {
        edit(&c) { fx in
            guard fx.auSlots.indices.contains(index), fx.auSlots[index].params?[key] != nil else { return }
            var slots = fx.auSlots
            var params = slots[index].params ?? [:]
            params[key] = nil
            slots[index].params = params.isEmpty ? nil : params
            fx.au = slots
        }
    }

    /// AU スロットの状態チャンクを設定/消去する。同じ内容なら変化なし。
    @discardableResult
    static func setAUSlotState(_ c: inout Clip, at index: Int, stateData: Data?) -> Bool {
        let encoded = stateData.map { $0.base64EncodedString() }
        return edit(&c) { fx in
            guard fx.auSlots.indices.contains(index), fx.auSlots[index].state != encoded else { return }
            var slots = fx.auSlots
            slots[index].state = encoded
            fx.au = slots
        }
    }

    /// AU スロットの有効/無効を切り替える(指定は残る)。
    @discardableResult
    static func setAUSlotEnabled(_ c: inout Clip, at index: Int, enabled: Bool) -> Bool {
        edit(&c) { fx in
            guard fx.auSlots.indices.contains(index), fx.auSlots[index].enabled != enabled else { return }
            var slots = fx.auSlots
            slots[index].enabled = enabled
            fx.au = slots
        }
    }
}

// MARK: - プロバイダ(ミックス段への接続点。描画配線が入るまでの受け皿)

/// 検出した AU を音声エフェクトとして並べるプロバイダ。
/// 記述子はスキャン結果から作る(バイナリは読まない)。処理器は、描画配線が未実装の間は
/// 常にバイパス処理器を返す — つまり「一覧に出る・プロジェクトに指定を残せる・音は変わらない」
/// がこの到達範囲の仕様。描画ホスト実装時は `makeProcessor` の中身だけを差し替える。
public struct AUEffectProvider: AudioEffectProviding {
    public var plugins: [AUScannedPlugin]
    public var availability: AUHostAvailability
    /// 音声エフェクト ID(小文字) -> パラメータ記述一覧。実ホストがパラメータを取得できる
    /// ようになるまでの間は空が普通で、その場合は従来どおり記述子の params は空になる。
    /// スキャンだけではパラメータは分からないため、ここは「取得できたときの置き場」。
    public var parameterDescriptorsByEffectID: [String: [AUParameterDescriptor]]

    public init(plugins: [AUScannedPlugin], availability: AUHostAvailability = .current,
                parameterDescriptorsByEffectID: [String: [AUParameterDescriptor]] = [:]) {
        self.plugins = plugins
        self.availability = availability
        self.parameterDescriptorsByEffectID = parameterDescriptorsByEffectID
    }

    /// そのプラグインのパラメータ記述(無ければ空)。
    public func parameterDescriptors(for plugin: AUScannedPlugin) -> [AUParameterDescriptor] {
        parameterDescriptorsByEffectID[plugin.identity.audioEffectID.lowercased()] ?? []
    }

    /// 標準の置き場をスキャンして作る、アプリ全体で共有する生成経路。
    /// 置き場にプラグインが無ければ空のプロバイダになり、ミックスは従来と一致する。
    public static func standard() -> AUEffectProvider {
        AUEffectProvider(plugins: AUHostScanner.scanEffects())
    }

    public var audioEffectDescriptors: [PluginAudioEffectDescriptor] {
        plugins.map { plugin in
            PluginAudioEffectDescriptor(id: plugin.identity.audioEffectID, label: plugin.name + "(AU)",
                                        params: parameterDescriptors(for: plugin).compactMap { $0.effectParamSpec() })
        }
    }

    /// 処理器を作る。描画配線が未実装の間は、担当するプラグインでもバイパスを返す
    /// (nil は「担当外」のときだけ。音声経路が止まることはない)。
    public func makeProcessor(effectID: String, sampleRate: Double, values: [String: Double]) -> (any AudioEffectProcessing)? {
        guard descriptor(forAudioEffectID: effectID) != nil,
              let plugin = plugins.first(where: { $0.identity.audioEffectID.lowercased() == effectID.lowercased() }) else { return nil }
        // 描画配線のある環境では実処理器(開けなければバイパス)。配線なしの環境は従来どおりバイパス
        guard availability.canProcessAudio else { return BypassAudioEffectProcessor(effectID: effectID, reason: availability.bypassReason) }
        return Self.processor(identity: plugin.identity, sampleRate: sampleRate, params: values, stateData: nil)
    }
}
