import Foundation

/// 音MAD 向けの「拍でカット」(T2)。選んだクリップを、範囲内のマーカー(拍。V7 と同じ取り方)すべてで分割し、
/// 必要なら各カット点に色へ抜ける系・クロスディゾルブのトランジションを付ける。UI にも Undo にも依存しない純粋な計算。
/// 分割は手動カットと同じ `ClipEditing.split`(キーフレーム・効果の振り分けもそのまま)。
public enum BeatCut {
    /// 付けられるトランジション(色へ抜ける 3 種 + クロスディゾルブ = フェード)。
    public enum CutTransition: String, CaseIterable, Sendable {
        case whiteOut, blackOut, flash, crossDissolve

        public var kind: TransitionKind {
            switch self {
            case .whiteOut: return .whiteOut
            case .blackOut: return .blackOut
            case .flash: return .flash
            case .crossDissolve: return .fade
            }
        }
        public var title: String {
            switch self {
            case .crossDissolve: return "クロスディゾルブ"
            default: return kind.label
            }
        }
    }

    /// 拍でカットできるクリップの種類(映像・画像・音声)。
    public static func supports(_ c: Clip) -> Bool {
        [ClipType.video, .image, .audio].contains(c.type) && c.duration > 0
    }

    /// トランジションを付けられるクリップか(映像側。音声は付けない)。
    public static func supportsTransition(_ c: Clip) -> Bool { TransitionEditing.supportsVideo(c.type) }

    /// 切れ目になる拍: プロジェクトのマーカーのうち、クリップの頭・終わりから `ClipEditing.minDuration` 以上離れたもの
    /// (クリップの頭からの秒。昇順・5 ms 未満は同じ拍。頭ちょうど・終わり近くの拍では割らない)。
    public static func cutTimes(in project: Project, clip c: Clip) -> [Double] {
        let m = ClipEditing.minDuration
        return BeatKeyframes.markerBeats(in: project, clip: c).filter { $0 >= m - 1e-9 && c.duration - $0 >= m - 1e-9 }
    }

    public enum Result: Equatable {
        /// 割れた。`clipIds` は断片の id(頭から順)。`cuts` は割った数、`transitions` は付けたカット点の数。
        case applied(Project, clipIds: [String], cuts: Int, transitions: Int)
        /// 範囲内に切れ目になる拍が無い。
        case noBeats
        /// 拍でカットできない(クリップが無い・種類が違う)。
        case unsupported
    }

    /// クリップを拍で分割し、`transition` があれば各カット点に付ける。
    /// トランジションは前の断片の終わり(out)と次の断片の頭(in)に同じ種類・同じ長さ(既定 0.5 秒を、隣り合う 2 つの短いほうの半分までに収めたもの)で付ける。
    /// 音声クリップにはトランジションは付けない(割るだけ)。
    public static func cut(in project: Project, clipId: String, transition: CutTransition? = nil) -> Result {
        guard let loc = ClipEditing.locate(clipId, in: project) else { return .unsupported }
        let c = project.tracks[loc.track].clips[loc.index]
        guard supports(c) else { return .unsupported }
        let times = cutTimes(in: project, clip: c)
        guard !times.isEmpty, let r = SceneDetector.splitAtScenes(in: project, clipId: clipId, cuts: times) else { return .noBeats }
        var p = r.project
        var count = 0
        if let transition, supportsTransition(c), let ti = p.tracks.firstIndex(where: { $0.clips.contains { $0.id == clipId } }) {
            let ids = r.clipIds
            for (a, b) in zip(ids, ids.dropFirst()) {
                guard let ia = p.tracks[ti].clips.firstIndex(where: { $0.id == a }),
                      let ib = p.tracks[ti].clips.firstIndex(where: { $0.id == b }) else { continue }
                var left = p.tracks[ti].clips[ia], right = p.tracks[ti].clips[ib]
                let d = min(Transition.clampedDuration(Transition.defaultDuration, clipDuration: left.duration),
                            Transition.clampedDuration(Transition.defaultDuration, clipDuration: right.duration))
                TransitionEditing.edit(&left) {
                    _ = TransitionEditing.setKind(&$0, edge: .out, kind: transition.kind)
                    _ = TransitionEditing.setDuration(&$0, edge: .out, d)
                }
                TransitionEditing.edit(&right) {
                    _ = TransitionEditing.setKind(&$0, edge: .in, kind: transition.kind)
                    _ = TransitionEditing.setDuration(&$0, edge: .in, d)
                }
                p.tracks[ti].clips[ia] = left
                p.tracks[ti].clips[ib] = right
                count += 1
            }
        }
        return .applied(p, clipIds: r.clipIds, cuts: r.clipIds.count - 1, transitions: count)
    }
}
