import Foundation

// トラックミキサーのエフェクト＋オートメーション(第7波 項目3aの仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: トラックミキサーはレイヤー単位の音量・パン・ミュート・ソロだけで、レイヤー単位の
//   エフェクトと、プロジェクト時刻で動くオートメーションは無かった(音量・パンのキーはクリップ単位のみ)。
// - 考え方: レイヤーに AudioFx を 1 つ(クリップの audioFx と同じ型)と、プロジェクト時刻基準の
//   キーフレーム(キー "volume" / "pan")を持たせる。ミックス段では、クリップの音をレイヤーで
//   まとめたあとにこの FX とオートメーションをかける(配線は Claude の統合時に行う)。
// - 文字まわりには触らない。

public enum TrackAutomation {
    public static let volumeKey = Animation.volumeKey
    public static let panKey = Animation.panKey

    /// プロジェクト時刻 t でのレイヤー音量。キーが無ければレイヤーの音量(base)。0〜2 に丸める。
    public static func volume(at t: Double, keys: [String: [Keyframe]], base: Double) -> Double {
        guard let ks = keys[volumeKey], let v = Animation.interpolate(ks, at: t) else {
            return clampVolume(base)
        }
        return clampVolume(v)
    }

    /// プロジェクト時刻 t でのレイヤーパン。キーが無ければレイヤーのパン(base)。-1〜1 に丸める。
    public static func pan(at t: Double, keys: [String: [Keyframe]], base: Double) -> Double {
        guard let ks = keys[panKey], let v = Animation.interpolate(ks, at: t) else {
            return clampPan(base)
        }
        return clampPan(v)
    }

    /// レイヤーの FX が何か効くか(nil・空の AudioFx は false)。
    public static func hasActiveFx(_ fx: AudioFx?) -> Bool { fx?.isActive ?? false }

    /// レイヤーにオートメーションのキーがあるか(空の列だけなら false)。
    public static func hasAutomation(_ keys: [String: [Keyframe]]) -> Bool {
        keys.values.contains { !$0.isEmpty }
    }

    private static func clampVolume(_ v: Double) -> Double {
        guard v.isFinite else { return 1 }
        return min(max(v, 0), 2)
    }

    private static func clampPan(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        return min(max(v, -1), 1)
    }
}
