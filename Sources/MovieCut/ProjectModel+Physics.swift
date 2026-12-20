import Foundation
import MovieCutCore

/// 物理演算 2D(第2段)の実行まわり。計算・焼き込み・矩形の取り込みは MovieCutCore
/// (`ClipPhysicsMath` / `PhysicsCapture`)、ここは検証・Undo・文言だけ。
/// 障害物の矩形はスナップショットで、再適用では取り直さない(設計 round14 §13.5)。
extension ProjectModel {
    /// 障害物に選べるクリップ(対象自身を除き、対象の開始時刻が出典の表示区間内に
    /// あるもの)。並びはトラック順 → 開始時刻順(タイムラインの見た目に合わせる)。
    func physicsObstacleCandidates(for clipId: String) -> [Clip] {
        guard let target = clip(clipId) else { return [] }
        // 図形は Renderer.objectSize が nil を返すため、現状では候補に入れない
        // (設計 §13.3 の想定との差異。objectSize の図形対応は別件)
        let types: Set<ClipType> = [.video, .image, .text, .tachie, .compound]
        let renderer = Renderer(project: project, assets: assets)
        var out: [Clip] = []
        for tr in project.tracks {
            for c in tr.clips.sorted(by: { $0.start < $1.start }) {
                guard c.id != clipId, types.contains(c.type) else { continue }
                // 候補と取り込みの可否を一致させる(区間判定も capture 側に一本化する)
                guard PhysicsCapture.obstacle(source: c, target: target, renderer: renderer) != nil else { continue }
                out.append(c)
            }
        }
        return out
    }

    /// 物理を適用する(開始時点の姿から適用情報を組み立てて焼き込む)。
    @discardableResult
    func applyPhysics(toClip id: String) -> Bool {
        guard !isLocked, let target = clip(id) else { return false }
        // 適用済みなら再適用として扱う(焼き込み後の姿を開始姿勢と取り違えない)
        if target.physics != nil { return reapplyPhysics(toClip: id) }
        guard ClipPhysicsMath.canApply(target) else {
            return physicsError(L10n.t("位置を持つクリップを選んでください。"))
        }
        let renderer = Renderer(project: project, assets: assets)
        guard let p = PhysicsCapture.makePhysics(for: target, renderer: renderer) else {
            return physicsError(L10n.t("このクリップの大きさが取れないため、物理演算を適用できません。"))
        }
        let applied = edit(L10n.t("物理演算を適用")) { proj in
            guard let loc = ClipEditing.locate(id, in: proj) else { return }
            _ = ClipPhysicsMath.apply(physics: p, to: &proj.tracks[loc.track].clips[loc.index])
        }
        guard applied else { return false }
        statusText = L10n.t("物理演算を適用しました")
        return true
    }

    /// 保存済みの適用情報のまま焼き直す。障害物の矩形は取り直さない。
    @discardableResult
    func reapplyPhysics(toClip id: String) -> Bool {
        guard !isLocked, let target = clip(id), let saved = target.physics else { return false }
        let applied = edit(L10n.t("物理演算を再適用")) { proj in
            guard let loc = ClipEditing.locate(id, in: proj) else { return }
            _ = ClipPhysicsMath.apply(physics: saved, to: &proj.tracks[loc.track].clips[loc.index])
        }
        guard applied else { return false }
        statusText = L10n.t("物理演算を再適用しました")
        return true
    }

    /// 物理を消す(適用前のキー列・静的値・経路モードを復元する)。
    @discardableResult
    func clearPhysics(clipId: String) -> Bool {
        guard !isLocked, let c = clip(clipId), c.physics != nil else { return false }
        let cleared = edit(L10n.t("物理演算を消す")) { proj in
            guard let loc = ClipEditing.locate(clipId, in: proj) else { return }
            _ = ClipPhysicsMath.clearPhysics(from: &proj.tracks[loc.track].clips[loc.index])
        }
        guard cleared else { return false }
        statusText = L10n.t("物理演算を消しました")
        return true
    }

    /// 障害物の集合を指定し直す。新しく選ばれたものだけその場で取り込み、
    /// 指定済みのものは保存済み矩形のままにする。取り込みと再適用は 1 つの Undo。
    @discardableResult
    func setPhysicsObstacles(toClip id: String, sourceIds: [String]) -> Bool {
        guard !isLocked, let target = clip(id), var p = target.physics else { return false }
        let renderer = Renderer(project: project, assets: assets)
        // 既存分は並びを保ったまま残す(出典 ID を持たないものはこの指定 UI の
        // 管理外なので温存。衝突解決が配列順に依存しても結果が変わらないように)
        var obstacles: [PhysicsObstacle] = []
        var used = Set<String>()
        for ob in p.obstacles {
            guard let sid = ob.sourceClipId else { obstacles.append(ob); continue }
            if sourceIds.contains(sid) { obstacles.append(ob); used.insert(sid) }
        }
        var failed = false
        for sid in sourceIds where !used.contains(sid) {
            used.insert(sid)
            guard let source = clip(sid),
                  let ob = PhysicsCapture.obstacle(source: source, target: target, renderer: renderer) else {
                failed = true
                continue
            }
            obstacles.append(ob)
        }
        p.obstacles = obstacles
        let applied = edit(L10n.t("物理演算の障害物を変更")) { proj in
            guard let loc = ClipEditing.locate(id, in: proj) else { return }
            _ = ClipPhysicsMath.apply(physics: p, to: &proj.tracks[loc.track].clips[loc.index])
        }
        // 取り込みが全部失敗すると結果が同一で edit が false を返すが、
        // 失敗した事実は通知する(黙って何も起きない状態にしない)
        if failed {
            statusText = L10n.t("一部のクリップは障害物として取り込めませんでした")
            return applied
        }
        guard applied else { return false }
        statusText = L10n.t("障害物を変更しました")
        return true
    }

    /// 障害物 1 件の矩形を取り直して再適用する(1 つの Undo)。
    /// 取り直せない場合は保存済み矩形を保持し、その旨を知らせる。
    @discardableResult
    func recapturePhysicsObstacle(toClip id: String, sourceId: String) -> Bool {
        guard !isLocked, let target = clip(id), var p = target.physics,
              let idx = p.obstacles.firstIndex(where: { $0.sourceClipId == sourceId }) else { return false }
        let renderer = Renderer(project: project, assets: assets)
        guard let source = clip(sourceId),
              let ob = PhysicsCapture.obstacle(source: source, target: target, renderer: renderer) else {
            statusText = L10n.t("矩形を取り直せませんでした（保存済みの矩形で計算します）")
            return false
        }
        p.obstacles[idx] = ob
        let applied = edit(L10n.t("障害物の矩形を取り直す")) { proj in
            guard let loc = ClipEditing.locate(id, in: proj) else { return }
            _ = ClipPhysicsMath.apply(physics: p, to: &proj.tracks[loc.track].clips[loc.index])
        }
        guard applied else { return false }
        statusText = L10n.t("障害物の矩形を取り直しました")
        return true
    }

    /// 障害物 1 件の指定を外して再適用する。
    @discardableResult
    func removePhysicsObstacle(toClip id: String, sourceId: String) -> Bool {
        guard !isLocked, let target = clip(id), var p = target.physics else { return false }
        let before = p.obstacles.count
        p.obstacles.removeAll { $0.sourceClipId == sourceId }
        guard p.obstacles.count != before else { return false }
        let applied = edit(L10n.t("障害物を削除")) { proj in
            guard let loc = ClipEditing.locate(id, in: proj) else { return }
            _ = ClipPhysicsMath.apply(physics: p, to: &proj.tracks[loc.track].clips[loc.index])
        }
        guard applied else { return false }
        statusText = L10n.t("障害物を削除しました")
        return true
    }

    /// 障害物 1 件を位置で指定して外し、再適用する(出典 ID を持たない障害物用)。
    @discardableResult
    func removePhysicsObstacle(toClip id: String, at index: Int) -> Bool {
        guard !isLocked, let target = clip(id), var p = target.physics,
              p.obstacles.indices.contains(index) else { return false }
        p.obstacles.remove(at: index)
        let applied = edit(L10n.t("障害物を削除")) { proj in
            guard let loc = ClipEditing.locate(id, in: proj) else { return }
            _ = ClipPhysicsMath.apply(physics: p, to: &proj.tracks[loc.track].clips[loc.index])
        }
        guard applied else { return false }
        statusText = L10n.t("障害物を削除しました")
        return true
    }

    private func physicsError(_ message: String) -> Bool {
        errorTitle = L10n.t("物理演算を適用できません")
        errorMessage = message
        return false
    }
}
