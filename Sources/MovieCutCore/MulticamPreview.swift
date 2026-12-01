import Foundation

/// マルチカムの全アングル同時プレビュー(第6波 A-6、まず静止サムネイル版)。
///
/// 時刻 t で全アングルが「どの素材の・どの時刻」を見せているかを解決する。
/// アプリ側はこの結果で各アングルの静止画を取り、並べて出す(動画の同時再生は
/// 専用のデコード経路が要るため、まず静止画で揃える)。
public extension Multicam {
    /// 同時プレビューの 1 アングル分。
    struct AngleFrame: Equatable, Sendable {
        /// 角度の番号(0 が基準)。
        public var index: Int
        public var name: String
        /// 素材のパス(角度の元クリップの src)。
        public var src: String
        /// そのアングルの素材内時刻(秒)。
        public var sourceTime: Double
    }

    /// 時刻 `t` の各アングルの素材と時刻。グループの範囲外なら空。
    /// アングルの使う区間(素材の offset〜offset+duration)を超えるものは含めない
    /// (そのアングルは、その瞬間には映っていない)。
    static func angleFrames(in project: Project, at t: Double) -> [AngleFrame] {
        guard let group = activeGroup(in: project, at: t), let ref = group.angles.first else { return [] }
        let refSource = ref.clip.offset + (t - ref.clip.start)
        var out: [AngleFrame] = []
        for (i, angle) in group.angles.enumerated() {
            let s = refSource + angle.syncOffset
            let lo = angle.clip.offset
            let hi = angle.clip.offset + angle.clip.duration
            guard s >= lo, s < hi, let src = angle.clip.src, !src.isEmpty else { continue }
            if let sd = angle.clip.srcDuration, s >= sd { continue }
            out.append(AngleFrame(index: i, name: angle.name, src: src, sourceTime: s))
        }
        return out
    }
}
