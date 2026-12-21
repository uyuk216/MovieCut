import Foundation
import MovieCutCore

/// カメラアンカー(3D カメラ フェーズ2-B)の実行まわり。計算・焼き込みは MovieCutCore
/// (`CameraAnchorMath`)、ここは検証・Undo・文言だけ。作法は `ProjectModel+Physics` に揃える。
/// アンカー座標は適用時点のコピーを保持し、再適用でも出典を引き直さない(設計 §5)。
extension ProjectModel {
    /// カメラアンカーの出典にできるクリップ(有効な 3D トラックを持つもの。対象自身は除く)。
    func cameraAnchorSourceCandidates(for clipId: String) -> [Clip] {
        project.allClips.filter { $0.id != clipId && ($0.cameraTrack3D?.hasValidSamples ?? false) }
    }

    /// カメラアンカーを適用する(3D トラックの復元点を対象に固定し、動きを焼き込む)。
    @discardableResult
    func applyCameraAnchor(toClip id: String, sourceClipId: String, pointId: String, withScale: Bool, withRotation: Bool) -> Bool {
        guard !isLocked, let target = clip(id) else { return false }
        // 適用済みなら再適用として扱う(焼き込み後の姿を開始姿と取り違えない)
        if target.cameraAnchor != nil { return reapplyCameraAnchor(toClip: id) }
        guard CameraAnchorMath.canApply(target) else {
            return cameraAnchorError(L10n.t("位置を持つクリップを選んでください。"))
        }
        guard let source = clip(sourceClipId), let track = source.cameraTrack3D, track.hasValidSamples,
              let point = track.points.first(where: { $0.id == pointId }) else {
            return cameraAnchorError(L10n.t("元の3Dトラックが見つかりません。"))
        }
        let info = ClipCameraAnchor(
            anchor: [point.position.x, point.position.y, point.position.z],
            sourcePointId: point.id, sourceClipId: source.id,
            withScale: withScale, withRotation: withRotation,
            bakedFrom: 0, bakedTo: 0)
        // 編集を始める前に、可視区間が取れるかを確認する
        guard CameraAnchorMath.visibleRange(track: track, anchor: info.anchor, sourceStart: source.start, target: target, referenceLocal: 0) != nil else {
            return cameraAnchorError(L10n.t("この点は、対象クリップの区間ではカメラに映らないため固定できません。"))
        }
        let applied = edit(L10n.t("カメラアンカーを適用")) { proj in
            guard let loc = ClipEditing.locate(id, in: proj) else { return }
            _ = CameraAnchorMath.apply(anchor: info, track: track, sourceStart: source.start, to: &proj.tracks[loc.track].clips[loc.index])
        }
        guard applied else { return false }
        statusText = L10n.t("カメラアンカーを適用しました")
        return true
    }

    /// 保存済みの適用情報のまま焼き直す。出典のトラックは現在のものを使うが、
    /// アンカー座標は適用時点のコピーのまま(引き直さない)。
    @discardableResult
    func reapplyCameraAnchor(toClip id: String) -> Bool {
        guard !isLocked, let target = clip(id), let saved = target.cameraAnchor else { return false }
        guard let source = clip(saved.sourceClipId), let track = source.cameraTrack3D, track.hasValidSamples else {
            return cameraAnchorError(L10n.t("元の3Dトラックが見つかりません。"))
        }
        let applied = edit(L10n.t("カメラアンカーを再適用")) { proj in
            guard let loc = ClipEditing.locate(id, in: proj) else { return }
            _ = CameraAnchorMath.apply(anchor: saved, track: track, sourceStart: source.start, to: &proj.tracks[loc.track].clips[loc.index])
        }
        guard applied else { return false }
        statusText = L10n.t("カメラアンカーを再適用しました")
        return true
    }

    /// 焼き込みを消して、適用前の姿に戻す。
    @discardableResult
    func clearCameraAnchor(fromClip id: String) -> Bool {
        guard !isLocked, let target = clip(id), target.cameraAnchor != nil else { return false }
        let cleared = edit(L10n.t("カメラアンカーを消す")) { proj in
            guard let loc = ClipEditing.locate(id, in: proj) else { return }
            _ = CameraAnchorMath.clearAnchor(from: &proj.tracks[loc.track].clips[loc.index])
        }
        guard cleared else { return false }
        statusText = L10n.t("カメラアンカーを消しました")
        return true
    }

    private func cameraAnchorError(_ message: String) -> Bool {
        errorTitle = L10n.t("カメラアンカーを適用できません")
        errorMessage = message
        return false
    }
}
