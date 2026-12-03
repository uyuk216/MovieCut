import Foundation
import MovieCutCore

/// クリップ ▸ ビートにマーカーを打つ: 選んでいる音のクリップのビートに、マーカーを足す(1 回で Undo)。
extension ProjectModel {
    static let beatUndoName = "ビートにマーカー"

    /// 選んでいるクリップのビートを測ってマーカーを足す。測るのは別のタスク(画面を止めない)。
    /// 音が読めない・ビートが取れない・足すものが無いときは何もしない(Undo にも載せない)。
    func addBeatMarkersToSelectedClip() {
        guard !isLocked, let c = selectedClip, BeatDetector.supports(c) else { return }
        let clipId = c.id
        Task { [weak self] in
            let grid: BeatGrid? = await Task.detached(priority: .userInitiated) { () -> BeatGrid? in
                BeatDetector.analyze(clip: c)
            }.value
            guard let self, let grid, let current = self.clip(clipId) else { return }
            _ = self.applyBeatMarkers(BeatDetector.projectTimes(grid, clip: current), bpm: grid.bpm)
        }
    }

    /// 足すビートの時刻(プロジェクトの時刻)をマーカーにする。1 回の Undo。足すものが無ければ false。
    @discardableResult
    func applyBeatMarkers(_ times: [Double], bpm: Double) -> Bool {
        guard !isLocked else { return false }
        let r = MarkerEditing.addBeats(in: project, times: times, tolerance: markerTolerance)
        guard r.added > 0 else {
            statusText = "ビートが見つかりませんでした"
            return false
        }
        let ok = edit(Self.beatUndoName) { $0 = r.project }
        if ok { statusText = String(format: L10n.t("ビート %d 個にマーカーを打ちました（約 %.0f BPM）"), r.added, bpm) }
        return ok
    }
}

/// クリップ ▸ ビートでカット: 選択クリップを範囲内のマーカー(拍)すべてで割る(1 回で Undo)。トランジション付きなら各カット点に付ける。
extension ProjectModel {
    static func beatCutUndoName(_ t: BeatCut.CutTransition?) -> String {
        t.map { String(format: L10n.t("拍でカット＋%@"), L10n.t($0.title)) } ?? L10n.t("拍でカット")
    }

    /// 拍が無い・割れないときは何も積まず、理由をステータスに出す。割れたら断片を選ぶ(左端が選択のまま)。
    @discardableResult
    func beatCutSelected(transition: BeatCut.CutTransition? = nil) -> Bool {
        guard !isLocked, let id = selectedClipId else { return false }
        guard !LayerEditing.editableIds([id], in: project).isEmpty else { statusText = Self.lockedNotice; return false }
        switch BeatCut.cut(in: project, clipId: id, transition: transition) {
        case .applied(let p, _, let cuts, let trs):
            guard edit(Self.beatCutUndoName(transition), { $0 = p }) else { return false }
            statusText = trs > 0 ? String(format: L10n.t("拍で %d か所カットし、トランジションを付けました"), cuts)
                                 : String(format: L10n.t("拍で %d か所カットしました"), cuts)
            return true
        case .noBeats:
            statusText = "クリップの範囲にマーカー（拍）がありません。先に「ビートにマーカーを打つ」かマーカーを置いてください"
            return false
        case .unsupported:
            statusText = "映像・画像・音声のクリップを選んでください"
            return false
        }
    }
}
