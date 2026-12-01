import Foundation

// スコープの常時表示(第7波 項目3cの仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: スコープ(ヒストグラム・波形・ベクトルスコープ・RGB パレード)は `ScopeSheet` の
//   シート表示だけで、再生中に常時出す仕組みは無かった。計算自体は `VideoScope` 等の純粋関数で揃っている。
// - 考え方: 常時表示は「どのスコープを出すか」の設定と「再生ヘッドを追うか・何秒おきに測り直すか」の
//   間引きで足りる。描画への常駐パネルの配線は Claude の統合時に行う。
// - 文字まわりには触らない。

/// 常時表示できるスコープの種類。
public enum ScopeKind: String, CaseIterable, Codable, Sendable {
    case histogram
    case waveform
    case vectorscope
    case parade

    public var displayName: String {
        switch self {
        case .histogram: return "ヒストグラム"
        case .waveform: return "波形"
        case .vectorscope: return "ベクトルスコープ"
        case .parade: return "RGB パレード"
        }
    }
}

/// スコープの常時表示の設定(アプリ側の保持を想定し、プロジェクトファイルには書かない)。
public struct ScopePanelSettings: Codable, Equatable, Sendable {
    /// 出すスコープ。既定はヒストグラムと波形。
    public var visible: [ScopeKind] = [.histogram, .waveform]
    /// 再生ヘッドを追って測り直すか。
    public var followPlayhead: Bool = true
    /// 再計算の間隔(秒)。未設定は 0.25。
    public var updateInterval: Double? = nil

    public init() {}
    public init(visible: [ScopeKind] = [.histogram, .waveform], followPlayhead: Bool = true, updateInterval: Double? = nil) {
        self.visible = visible
        self.followPlayhead = followPlayhead
        self.updateInterval = updateInterval
    }

    /// 再計算の間隔(秒)。未設定・不正な値は 0.25、5 秒で頭打ち。
    public var intervalOrDefault: Double {
        guard let v = updateInterval, v.isFinite, v > 0 else { return 0.25 }
        return min(v, 5)
    }
}

/// スコープの再計算の間引き。毎コマ測り直すと重いので、間隔が空くまで前回の結果を使い回す。
public struct ScopeRefreshGate {
    public var lastComputedAt: Date?
    public var interval: TimeInterval

    public init(interval: TimeInterval) {
        self.interval = interval
    }

    /// 再生ヘッドのシーク・停止中のスクラブ・素材の差し替えなど、前回の結果が無効になったとき。
    /// 次の `shouldRecompute` は間隔に関係なく true になる(追従を間引きで遅らせない)。
    public mutating func invalidate() { lastComputedAt = nil }

    /// 今測り直すか。初回は必ず true。間隔内は false(前回の結果を使い回す)。
    public mutating func shouldRecompute(now: Date) -> Bool {
        guard let last = lastComputedAt else {
            lastComputedAt = now
            return true
        }
        let elapsed = now.timeIntervalSince(last)
        // 時計が巻き戻ったとき(elapsed < 0)は、間隔が空くのを待たず測り直す
        guard elapsed < 0 || elapsed >= interval else { return false }
        lastComputedAt = now
        return true
    }
}
