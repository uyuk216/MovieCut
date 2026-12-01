import Foundation

/// 挿入編集・上書き編集・マッチフレーム(第5波で追加)。
///
/// 他の編集ソフト(Premiere 等)の基本操作:
/// - 挿入編集: クリップを差し込み、その場所より後ろをすべて後ろへずらす。
///   同期ロックが有効なレイヤーは一緒にずれる(またぐクリップは分割してからずらす)。
/// - 上書き編集: 指定の範囲をクリップで置き換える(重なるクリップは切る・消す)。
/// - マッチフレーム: タイムラインの時刻から、そのコマの素材内時刻を逆引きする。
///
/// どれも Project を受けて新しい Project を返す(ClipEditing と同じ作法)。
/// ロックされたレイヤーへの編集は nil(変更なし)。
public enum InsertEditing {

    // MARK: 挿入編集

    /// `trackIndex` のレイヤーの時刻 `at` に `clip` を差し込む。
    /// 対象レイヤーと、同期ロックが有効な他のレイヤーは、at 以降が clip.duration だけ後ろへずれる。
    /// ロックされたレイヤーは対象にも連動先にもならない(連動先のロックは黙って飛ばす)。
    public static func insert(in project: Project, clip: Clip, trackIndex: Int, at: Double) -> Project? {
        guard project.tracks.indices.contains(trackIndex),
              !project.tracks[trackIndex].isLocked,
              clip.duration > 0, at >= 0 else { return nil }
        var p = project
        var placed = clip
        placed.start = at
        for ti in p.tracks.indices {
            let isTarget = ti == trackIndex
            guard isTarget || p.tracks[ti].isSyncLocked else { continue }
            guard !p.tracks[ti].isLocked else { continue }
            shiftClips(&p.tracks[ti].clips, at: at, by: clip.duration)
        }
        p.tracks[trackIndex].clips.append(placed)
        p.tracks[trackIndex].clips.sort { $0.start < $1.start }
        return p
    }

    /// at をまたぐクリップを分割し、at 以降に始まるクリップを by だけ後ろへずらす。
    static func shiftClips(_ clips: inout [Clip], at: Double, by: Double) {
        var out: [Clip] = []
        for c in clips {
            if c.start < at, at < c.start + c.duration, let (l, r) = ClipEditing.split(c, at: at) {
                out.append(l)
                var shifted = r
                shifted.start += by
                out.append(shifted)
            } else if c.start >= at {
                var shifted = c
                shifted.start += by
                out.append(shifted)
            } else {
                out.append(c)
            }
        }
        clips = out.sorted { $0.start < $1.start }
    }

    // MARK: 上書き編集

    /// `trackIndex` のレイヤーの [at, at + clip.duration) を `clip` で置き換える。
    /// 範囲に重なるクリップは、両端で分割してから範囲内を取り除く。
    public static func overwrite(in project: Project, clip: Clip, trackIndex: Int, at: Double) -> Project? {
        guard project.tracks.indices.contains(trackIndex),
              !project.tracks[trackIndex].isLocked,
              clip.duration > 0, at >= 0 else { return nil }
        var p = project
        let end = at + clip.duration
        var clips = p.tracks[trackIndex].clips
        clips = splitAt(clips, at: at)
        clips = splitAt(clips, at: end)
        clips.removeAll { $0.start >= at && $0.start < end }
        var placed = clip
        placed.start = at
        clips.append(placed)
        p.tracks[trackIndex].clips = clips.sorted { $0.start < $1.start }
        return p
    }

    /// t をまたぐクリップをすべて t で分割する(端ぴったりのクリップはそのまま)。
    static func splitAt(_ clips: [Clip], at t: Double) -> [Clip] {
        var out: [Clip] = []
        for c in clips {
            if c.start < t, t < c.start + c.duration, let (l, r) = ClipEditing.split(c, at: t) {
                out.append(l)
                out.append(r)
            } else {
                out.append(c)
            }
        }
        return out
    }

    // MARK: マッチフレーム

    /// 時刻 `t` にあるクリップと、そのコマの素材内時刻(秒)を返す。
    /// 素材の時間軸を持たないクリップ(文字・図形など)は nil。
    /// 複合クリップ・シーンは offset が中身の時刻を指すので、その窓の時刻を返す。
    public static func matchFrame(in project: Project, trackIndex: Int, at t: Double) -> (clip: Clip, sourceTime: Double)? {
        guard project.tracks.indices.contains(trackIndex) else { return nil }
        guard let clip = project.tracks[trackIndex].clips.first(where: { $0.start <= t && t < $0.start + $0.duration }) else { return nil }
        let local = t - clip.start
        if clip.type == .compound || clip.type == .scene {
            return (clip, clip.offset + local)
        }
        guard ClipEditing.hasSourceTimeline(clip.type) else { return nil }
        if clip.isFreeze { return (clip, clip.offset) }
        if let ramp = clip.rampPoints {
            return (clip, clip.offset + SpeedRamp.integral(ramp, upTo: local))
        }
        if clip.effectiveReverse {
            return (clip, clip.offset + (clip.duration - local) * clip.effectiveSpeed)
        }
        return (clip, clip.offset + local * clip.effectiveSpeed)
    }
}
