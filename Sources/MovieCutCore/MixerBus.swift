import Foundation

// ミキサーのバス／サブミックス(第7波 項目2の仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: `TrackMixer.swift` はレイヤー単位の音量・パンだけで、バス／サブミックス／センドは無かった
//   (棚卸し3レポート: `busSend|submix` 0 件)。このファイルで型・保存形式・純粋ロジックまで作る。
// - 考え方: レイヤーの出力先をバスにできる(未設定はマスターへ直行＝従来どおり)。
//   バスは名前つきのまとめ先で、自分の音量・パンを持つ。センドは「出力先とは別に、
//   バスへも送る」(ポストフェーダー既定)。バス同士の接続(バス→バス)はこの版では作らない。
// - ミックス段(`AudioMixer.mixdownDetailed`)への配線と UI は Claude の統合時に行う。
//   このファイルの `MixerRouting` が、配線で使う「どのバスへ・どのゲインで」を決める。
// - 文字まわりには触らない。

/// ミキサーのバス(サブミックス)。レイヤーの出力先になるまとめ先。
public struct MixerBus: Codable, Equatable, Sendable {
    public var id: String = newId()
    public var name: String = ""
    /// バスの音量(線形 0〜2)。未設定は 1。標準(1.0)は書かない。
    public var gain: Double? = nil
    /// バスのパン(-1〜1。-1 が左いっぱい)。未設定は 0(中央)。標準(0)は書かない。
    public var pan: Double? = nil
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["id", "name", "gain", "pan"]

    public init() {}
    public init(id: String? = nil, name: String, gain: Double? = nil, pan: Double? = nil) {
        self.id = id ?? newId()
        self.name = name
        self.gain = gain
        self.pan = pan
    }

    /// バスの音量(線形)。未設定・有限でない値は 1、0〜2 に丸める。
    public var busGainOrDefault: Double {
        guard let g = gain, g.isFinite else { return 1 }
        return min(max(g, 0), 2)
    }
    /// バスのパン。未設定・有限でない値は 0(中央)、-1〜1 に丸める。
    public var busPanOrDefault: Double {
        guard let p = pan, p.isFinite else { return 0 }
        return min(max(p, -1), 1)
    }
    /// 音量 1・中央か(何もしないバスか)。
    public var isIdentity: Bool { busGainOrDefault == 1 && busPanOrDefault == 0 }
    /// バスの設定を `TrackMix` として(レイヤーのゲインと掛けるため)。
    public var mix: TrackMix { TrackMix(gain: busGainOrDefault, pan: busPanOrDefault) }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        let idOK = l.string("id") != nil
        let nameOK = l.string("name") != nil
        id = l.string("id") ?? id
        name = l.string("name") ?? name
        gain = l.double("gain")
        pan = l.double("pan")
        extra = l.extra()
        // 型が違って読めなかった項目は、捨てずにそのまま書き戻す(Track と同じ作法)。
        // id も対象にする: 数値等の id を捨てて初期値の newId() を書くと、保存のたびに
        // バス ID が変わり、outputBusId／busId と一致しなくなってルーティングが消える(BC4-09)
        for (key, ok) in [("id", idOK), ("name", nameOK), ("gain", gain != nil), ("pan", pan != nil)] where !ok {
            if let raw: JSONValue = l.value(key) { extra[key] = raw }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        // 退避した生値はそのまま書き戻す。値が読めたキーは新しい値を書くので重ねない
        for (k, v) in extra {
            if k == "gain" && gain != nil { continue }
            if k == "pan" && pan != nil { continue }
            try c.encode(v, forKey: AnyKey(k))
        }
        // 型違いで退避した id／name は生値を書き戻したので、プロパティ値は重ねて書かない
        if extra["id"] == nil { try c.encode(id, forKey: AnyKey("id")) }
        if extra["name"] == nil { try c.encode(name, forKey: AnyKey("name")) }
        try c.encodeIfPresent(gain, forKey: AnyKey("gain"))
        try c.encodeIfPresent(pan, forKey: AnyKey("pan"))
    }
}

/// レイヤーからバスへのセンド(出力先とは別にバスへも送る)。
public struct BusSend: Codable, Equatable, Sendable {
    /// 送り先のバス id。空・未知のバスは解消時に落とす。
    public var busId: String = ""
    /// 送る量(線形 0〜2)。未設定は 1。標準(1.0)は書かない。
    public var level: Double? = nil
    /// true ならプリフェーダー(レイヤーの音量・パンを通る前に送る)。未設定は false(ポストフェーダー)。
    public var preFader: Bool? = nil
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["busId", "level", "preFader"]

    public init() {}
    public init(busId: String, level: Double? = nil, preFader: Bool? = nil) {
        self.busId = busId
        self.level = level
        self.preFader = preFader
    }

    /// 送る量(線形)。未設定・有限でない値は 1、0〜2 に丸める。
    public var levelOrDefault: Double {
        guard let v = level, v.isFinite else { return 1 }
        return min(max(v, 0), 2)
    }
    /// プリフェーダーか(未設定はポストフェーダー)。
    public var isPreFader: Bool { preFader ?? false }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        let busIdOK = l.string("busId") != nil
        busId = l.string("busId") ?? busId
        level = l.double("level")
        preFader = l.bool("preFader")
        extra = l.extra()
        for (key, ok) in [("busId", busIdOK), ("level", level != nil), ("preFader", preFader != nil)] where !ok {
            if let raw: JSONValue = l.value(key) { extra[key] = raw }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra {
            if k == "level" && level != nil { continue }
            if k == "preFader" && preFader != nil { continue }
            try c.encode(v, forKey: AnyKey(k))
        }
        if extra["busId"] == nil { try c.encode(busId, forKey: AnyKey("busId")) }
        try c.encodeIfPresent(level, forKey: AnyKey("level"))
        try c.encodeIfPresent(preFader, forKey: AnyKey("preFader"))
    }
}

/// バスの解消(どのバスへ・どのゲインで送るか)。純粋ロジックで、ミックス段と UI が共用する。
public enum MixerRouting {
    /// id が一致する最初のバス。重複があるときは最初のものを正とする。
    public static func bus(id: String, in project: Project) -> MixerBus? {
        guard !id.isEmpty else { return nil }
        return project.mixerBuses.first { $0.id == id }
    }

    /// レイヤーの出力先バス。未設定・未知の id・空の id はマスター直行(nil)。
    public static func outputBus(for track: Track, in project: Project) -> MixerBus? {
        guard let id = track.outputBusId else { return nil }
        return bus(id: id, in: project)
    }

    /// レイヤーのゲインに、出力先バスのゲイン・パンを掛けたもの。マスター直行ならそのまま。
    public static func effectiveGains(_ trackMix: TrackMixGains, for track: Track, in project: Project) -> TrackMixGains {
        guard let b = outputBus(for: track, in: project) else { return trackMix }
        return trackMix.multiplied(by: b.mix)
    }

    /// 解消したセンド(未知・空のバスは落とす)。量は 0〜2 に丸める。
    public static func resolvedSends(for track: Track, in project: Project) -> [(bus: MixerBus, level: Double, preFader: Bool)] {
        track.busSends.compactMap { send in
            guard let b = bus(id: send.busId, in: project) else { return nil }
            return (bus: b, level: send.levelOrDefault, preFader: send.isPreFader)
        }
    }

    /// バスまわりの問題(重複 id・未知の出力先・未知のセンド先)。UI・レポート用。
    public static func problems(in project: Project) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        for b in project.mixerBuses where !seen.insert(b.id).inserted {
            out.append("バス id の重複: \(b.id)「\(b.name)」")
        }
        for t in project.tracks {
            if let id = t.outputBusId, !id.isEmpty, bus(id: id, in: project) == nil {
                out.append("レイヤー「\(t.name)」の出力先バスが無い: \(id)")
            }
            for s in t.busSends where bus(id: s.busId, in: project) == nil {
                out.append("レイヤー「\(t.name)」のセンド先バスが無い: \(s.busId)")
            }
        }
        return out
    }

    /// このレイヤーをミックス段でまとめ直す必要があるか(出力先バス・センド・トラックFX・オートメーションのどれかがある)。
    /// どれも無ければ従来どおり、クリップ単位でマスターへ直接混ぜる(出力はビット同一)。
    public static func needsRouting(_ track: Track, in project: Project) -> Bool {
        outputBus(for: track, in: project) != nil
            || !resolvedSends(for: track, in: project).isEmpty
            || TrackAutomation.hasActiveFx(track.trackFx)
            || !(track.trackFx?.enabledAUSlots.isEmpty ?? true)
            || !(track.trackFx?.enabledVST3Slots.isEmpty ?? true)
            || TrackAutomation.hasAutomation(track.trackAutomation)
    }

    /// 再生キャッシュの鍵に足す材料。ルーティングが何も無ければ空(既存の鍵を変えない)。
    public static func cacheToken(in project: Project) -> String {
        var parts: [String] = []
        for (i, t) in project.tracks.enumerated() where needsRouting(t, in: project) {
            var s = "R\(i)"
            if let b = outputBus(for: t, in: project) { s += "|out=\(b.id),\(b.busGainOrDefault),\(b.busPanOrDefault)" }
            for x in resolvedSends(for: t, in: project) { s += "|send=\(x.bus.id),\(x.bus.busGainOrDefault),\(x.bus.busPanOrDefault),\(x.level),\(x.preFader ? 1 : 0)" }
            if let fx = t.trackFx, fx.isActive { s += "|fx=\(fx.cacheToken)" }
            if let fx = t.trackFx, !fx.auCacheToken.isEmpty { s += "|au=\(fx.auCacheToken)" }
            if let fx = t.trackFx, !fx.vst3CacheToken.isEmpty { s += "|vst3=\(fx.vst3CacheToken)" }
            let ks = t.trackAutomation.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }
            for (k, v) in ks { s += "|auto.\(k)=" + v.map { "\($0.t):\($0.v):\($0.ease.token)" }.joined(separator: ",") }
            parts.append(s)
        }
        return parts.joined(separator: "\n")
    }
}
