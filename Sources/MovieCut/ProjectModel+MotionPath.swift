import Foundation
import MovieCutCore

extension ProjectModel {
    /// 経路モード（位置を曲線の経路でつなぐ）のオン／オフ。
    ///
    /// 書き換えるのは `positionPath` だけ。x / y のキー列・キー時刻・各キーの
    /// Ease・静的な設定値は一切変換しない（評価方法の切替であり、データの
    /// 変換ではない）。したがってオン⇔オフは可逆で、往復してもキーは壊れない。
    /// 未知値が `extra` に保持されているクリップではオンにしない（原文を
    /// 黙って上書きしない）。オフ方向は常に行える。
    @discardableResult
    func setPositionPath(clipId: String, on: Bool) -> Bool {
        guard !isLocked, let c = clip(clipId) else { return false }
        guard (c.positionPath == "spline") != on else { return false }
        if on, c.extra["positionPath"] != nil { return false }
        let name = on ? L10n.t("経路モードにする") : L10n.t("経路モードをやめる")
        return edit(name) { p in
            guard let loc = ClipEditing.locate(clipId, in: p) else { return }
            p.tracks[loc.track].clips[loc.index].positionPath = on ? "spline" : nil
        }
    }
}
