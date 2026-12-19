import Foundation
import MovieCutCore

extension ProjectModel {
    /// 自分以外の、位置・大きさ・回転を持つクリップを追従先にできる。
    func followCandidates(for clipId: String) -> [Clip] {
        project.allClips.filter {
            $0.id != clipId && ClipFollowMath.canFollow($0)
        }
    }

    /// 選んだ親の動きを焼き込む。親を選び直したときは現在の見た目を基準にする。
    @discardableResult
    func applyClipFollow(toClip id: String, sourceId: String) -> Bool {
        guard !isLocked else { return false }
        guard let follower = clip(id), ClipFollowMath.canFollow(follower) else {
            return clipFollowError(
                L10n.t("位置を持つクリップを選んでください。")
            )
        }
        guard let source = clipFollowSource(sourceId, for: id) else {
            return false
        }

        let f = ClipFollowMath.makeFollow(
            follower: follower,
            source: source,
            followScale: follower.follow?.followScale ?? false,
            followRotation: follower.follow?.followRotation ?? false
        )

        return commitClipFollow(
            f,
            source: source,
            toClip: id,
            undoName: L10n.t("クリップに追従させる"),
            status: L10n.t("クリップに追従させました")
        )
    }

    /// 大きさ・回転の追従だけを変える。最初に取った基準値は変えない。
    @discardableResult
    func setClipFollowOptions(
        toClip id: String,
        followScale: Bool,
        followRotation: Bool
    ) -> Bool {
        guard !isLocked,
              let follower = clip(id),
              ClipFollowMath.canFollow(follower),
              var f = follower.follow else { return false }

        guard f.followScale != followScale ||
              f.followRotation != followRotation else { return false }
        guard let source = clipFollowSource(f.sourceClipId, for: id) else {
            return false
        }

        f.followScale = followScale
        f.followRotation = followRotation

        return commitClipFollow(
            f,
            source: source,
            toClip: id,
            undoName: L10n.t("クリップ追従の設定を変更"),
            status: L10n.t("クリップ追従の設定を変更しました")
        )
    }

    /// 親の位置などを編集したあと、保存した基準値で焼き直す。
    @discardableResult
    func reapplyClipFollow(toClip id: String) -> Bool {
        guard !isLocked,
              let follower = clip(id),
              ClipFollowMath.canFollow(follower),
              let f = follower.follow else { return false }
        guard let source = clipFollowSource(f.sourceClipId, for: id) else {
            return false
        }

        return commitClipFollow(
            f,
            source: source,
            toClip: id,
            undoName: L10n.t("クリップ追従を再適用"),
            status: L10n.t("クリップ追従を再適用しました")
        )
    }

    /// 親が削除されていても、子だけで追従を消せる。
    @discardableResult
    func clearClipFollow(clipId: String) -> Bool {
        guard !isLocked, let c = clip(clipId), c.follow != nil else {
            return false
        }

        let cleared = edit(L10n.t("クリップ追従を消す")) { p in
            guard let loc = ClipEditing.locate(clipId, in: p) else { return }
            _ = ClipFollowMath.clearFollow(
                from: &p.tracks[loc.track].clips[loc.index]
            )
        }
        guard cleared else { return false }
        statusText = L10n.t("クリップ追従を消しました")
        return true
    }

    /// 保存後に親が消えている場合も、焼き込み済みのキーはそのまま残す。
    private func clipFollowSource(_ sourceId: String, for id: String) -> Clip? {
        guard sourceId != id else {
            _ = clipFollowError(
                L10n.t("自分自身を追従先にはできません。")
            )
            return nil
        }
        guard !sourceId.isEmpty, let source = clip(sourceId) else {
            _ = clipFollowError(
                L10n.t("追従先のクリップが見つかりません。別のクリップを選んでください。")
            )
            return nil
        }
        guard ClipFollowMath.canFollow(source) else {
            _ = clipFollowError(
                L10n.t("このクリップは追従先にできません。")
            )
            return nil
        }
        return source
    }

    /// キーの置き換えと再適用の情報を、同じUndoにまとめる。
    private func commitClipFollow(
        _ follow: ClipFollow,
        source: Clip,
        toClip id: String,
        undoName: String,
        status: String
    ) -> Bool {
        guard follow.hasValid else {
            return clipFollowError(
                L10n.t("クリップ追従の基準値が正しくありません。")
            )
        }

        let applied = edit(undoName) { p in
            guard let loc = ClipEditing.locate(id, in: p) else { return }
            _ = ClipFollowMath.apply(
                follow: follow,
                source: source,
                to: &p.tracks[loc.track].clips[loc.index]
            )
        }
        guard applied else { return false }
        statusText = status
        return true
    }

    private func clipFollowError(_ message: String) -> Bool {
        errorTitle = L10n.t("クリップに追従できません")
        errorMessage = message
        return false
    }
}
