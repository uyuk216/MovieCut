import Foundation
import MovieCutCore

/// 音MAD 向け(T3): 等間隔配置・複数素材の量産配置(メニュー・シートが呼ぶ)。計算は `MassPlacement`(Core)と `PitchLayout.apply`。
/// ここは Undo(1 操作 = 1 回)・選択・状態表示だけ。何も変わらない操作は Undo に積まない。
extension ProjectModel {
    static let intervalPlaceUndoName = "等間隔にクリップを並べる"
    static let sequencePlaceUndoName = "クリップを複製して量産配置"

    private var massSelectionIds: Set<String> {
        var ids = selectedClipIDs
        if let id = selectedClipId { ids.insert(id) }
        return ids
    }

    func openIntervalPlaceSheet() {
        guard !isLocked, selectedClipIDs.count <= 1, let c = selectedClip, PitchLayout.supports(c, in: project) else { return }
        intervalPlaceClipId = c.id
        showIntervalPlaceSheet = true
    }

    func openSequencePlaceSheet() {
        guard !isLocked else { return }
        let ids = massSelectionIds
        guard !MassPlacement.materials(in: project, clipIds: ids).isEmpty else { return }
        sequencePlaceClipIds = ids
        showSequencePlaceSheet = true
    }

    /// 等間隔に並べる。全体で 1 回の Undo。並べるものが無ければ false。
    @discardableResult
    func applyIntervalPlace(clipId: String, value: Double, unit: MassPlacement.IntervalUnit, count: Int, beatsOnly: Bool, pitchStep: Double) -> Bool {
        guard !isLocked, let c = clip(clipId) else { return false }
        let plan = MassPlacement.intervalPlan(clip: c, in: project, value: value, unit: unit, count: count, beatsOnly: beatsOnly, pitchStep: pitchStep)
        guard let r = PitchLayout.apply(in: project, clipId: clipId, steps: plan.steps, truncated: plan.truncated) else { return false }
        guard edit(Self.intervalPlaceUndoName, { $0 = r.project }) else { return false }
        setSelection(ClipSelection(ids: Set(r.newIds + [clipId]), primary: clipId))
        var msg = "\(plan.steps.count) 個のクリップを並べました（等間隔）"
        if r.movedToOtherLayer { msg += "。元のレイヤーが塞がっていたので別のレイヤーに置きました" }
        if r.truncated > 0 { msg += "。音程が ±24 半音を超える \(r.truncated) 個は作りませんでした" }
        statusText = msg
        return true
    }

    /// 選んだクリップを複製して `start`(秒)から並べる。元のクリップは動かさない。全体で 1 回の Undo。
    @discardableResult
    func applySequencePlace(clipIds: Set<String>, start: Double, options: MassPlacement.SequenceOptions) -> Bool {
        guard !isLocked, let r = MassPlacement.sequence(in: project, clipIds: clipIds, start: start, options: options) else { return false }
        guard edit(Self.sequencePlaceUndoName, { $0 = r.project }) else { return false }
        if let first = r.newIds.first { setSelection(ClipSelection(ids: Set(r.newIds), primary: first)) }
        var msg = "\(r.newIds.count) 個のクリップを複製して並べました"
        if r.movedToOtherLayer > 0 { msg += "。元のレイヤーが塞がっていた \(r.movedToOtherLayer) 個は別のレイヤーに置きました" }
        statusText = msg
        return true
    }
}
