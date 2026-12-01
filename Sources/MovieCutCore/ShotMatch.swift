import Foundation

// ショットマッチ(第7波 項目3dの仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: 色調転写(`ColorTransfer`)は参照画像の統計へ寄せる仕組みで、隣接ショット同士の
//   自動マッチは無かった。カラーチャート補正も無い(この版では作らない)。
// - 考え方: クリップに「前のショット／次のショットに寄せる」設定を持たせ、同じレイヤーの
//   前後のクリップを参照先にする。写像自体は ColorTransfer と同じ(平均・標準偏差の合わせ込み)。
//   参照先クリップの統計の取得と描画への配線は Claude の統合時に行う。
// - 文字まわりには触らない。

/// クリップのショットマッチ設定(前のショット／次のショットの色に寄せる)。
public struct ShotMatchSettings: Codable, Equatable, Sendable {
    /// 参照する隣のショット("previous" / "next")。未知の文字列はそのまま残し、previous として扱う。
    public var source: String = "previous"
    /// 寄せる強さ(0〜1)。未設定は 1。
    public var strength: Double? = nil
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["source", "strength"]

    public init() {}
    public init(source: String = "previous", strength: Double? = nil) {
        self.source = source
        self.strength = strength
    }

    /// 解消した参照先。未知の文字列は previous。
    public var resolvedSource: ShotMatch.Source {
        ShotMatch.Source(rawValue: source) ?? .previous
    }

    /// 寄せる強さ(0〜1)。未設定・有限でない値は 1。
    public var strengthOrDefault: Double {
        guard let s = strength, s.isFinite else { return 1 }
        return min(max(s, 0), 1)
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        source = l.string("source") ?? source
        strength = l.double("strength")
        extra = l.extra()
        if strength == nil, let raw: JSONValue = l.value("strength") { extra["strength"] = raw }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra {
            if k == "strength" && strength != nil { continue }
            try c.encode(v, forKey: AnyKey(k))
        }
        try c.encode(source, forKey: AnyKey("source"))
        try c.encodeIfPresent(strength, forKey: AnyKey("strength"))
    }
}

/// 隣接ショットへの色合わせ。参照先の決め方と LUT の作り方だけを決める。
public enum ShotMatch {
    public enum Source: String, Codable, Sendable { case previous, next }

    /// 同じレイヤーで対象の前後にあるクリップ(開始時刻で並べ、隙間があっても最も近いもの)。
    public static func neighbors(for clip: Clip, in project: Project) -> (previous: Clip?, next: Clip?) {
        guard let track = project.tracks.first(where: { $0.clips.contains(where: { $0.id == clip.id }) }) else {
            return (nil, nil)
        }
        let ordered = track.clips.sorted { $0.start < $1.start }
        guard let idx = ordered.firstIndex(where: { $0.id == clip.id }) else { return (nil, nil) }
        let prev = idx > 0 ? ordered[idx - 1] : nil
        let next = idx + 1 < ordered.count ? ordered[idx + 1] : nil
        return (prev, next)
    }

    /// 設定の source に従う参照先クリップ。設定が無い・参照先が無いときは nil。
    public static func referenceClip(for clip: Clip, in project: Project) -> Clip? {
        guard let settings = clip.shotMatch else { return nil }
        let n = neighbors(for: clip, in: project)
        switch settings.resolvedSource {
        case .previous: return n.previous
        case .next: return n.next
        }
    }

    /// 統計から LUT を作る(ColorTransfer と同じ写像。strength 0 は恒等)。
    public static func cubeData(src: ColorTransfer.Stats, ref: ColorTransfer.Stats, strength: Double) -> Data {
        ColorTransfer.cubeData(src: src, ref: ref, strength: strength)
    }
}
