import SwiftUI
import MovieCutCore

/// 物理演算 2D のプロパティ欄(第2段)。適用・再適用・解除と、障害物
/// (他クリップ矩形のスナップショット)の指定・取り直し・削除。
/// 障害物の再取得は「初回指定・明示の取り直し・選び直し」のときだけ
/// (再適用では取り直さない。設計 round14 §13.5)。
struct PhysicsSection: View {
    @ObservedObject var model: ProjectModel
    let clip: Clip

    var body: some View {
        if ClipPhysicsMath.canApply(clip) || clip.physics != nil {
            InspectorTopSection("inspector.physics") {
                VStack(alignment: .leading, spacing: 6) {
                    if let p = clip.physics {
                        Text(String(format: L10n.t("物理演算を適用中（障害物 %d 件）"), p.obstacles.count))
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button(L10n.t("再適用")) { _ = model.reapplyPhysics(toClip: clip.id) }
                            Button(L10n.t("物理演算を消す")) { _ = model.clearPhysics(clipId: clip.id) }
                        }
                        Divider()
                        obstacleList(p)
                    } else {
                        Button(L10n.t("物理演算を適用")) { _ = model.applyPhysics(toClip: clip.id) }
                            .help(L10n.t("重力で落下し、画面の端や障害物に当たって跳ねる動きを、位置のキーフレームに焼き込みます"))
                        Text(L10n.t("重力で落下し、画面の端や障害物に当たって跳ねる動きを、位置のキーフレームに焼き込みます。"))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(model.isLocked)
            }
        }
    }

    /// 障害物節: 指定済みの行(要約・取り直し・削除)と、候補のオンオフ。
    private func obstacleList(_ p: ClipPhysics) -> some View {
        let candidates = model.physicsObstacleCandidates(for: clip.id)
        let selectedIds = p.obstacles.compactMap(\.sourceClipId)
        return VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("障害物"))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(p.obstacles.enumerated()), id: \.offset) { index, ob in
                obstacleRow(ob, index: index)
            }
            if candidates.isEmpty && p.obstacles.isEmpty {
                Text(L10n.t("障害物にできるほかのクリップがありません。"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(candidates, id: \.id) { candidate in
                Toggle(label(candidate), isOn: Binding(
                    get: { selectedIds.contains(candidate.id) },
                    set: { on in
                        var ids = selectedIds
                        if on {
                            if !ids.contains(candidate.id) { ids.append(candidate.id) }
                        } else {
                            ids.removeAll { $0 == candidate.id }
                        }
                        _ = model.setPhysicsObstacles(toClip: clip.id, sourceIds: ids)
                    }
                ))
                .controlSize(.small)
            }
            Text(L10n.t("障害物の矩形は、選んだ時点の姿で固定されます。出典を編集しても、取り直すまで変わりません。"))
                .font(.caption).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func obstacleRow(_ ob: PhysicsObstacle, index: Int) -> some View {
        let source = ob.sourceClipId.flatMap { id in model.project.allClips.first { $0.id == id } }
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(source.map { label($0) } ?? (ob.sourceClipId == nil
                    ? L10n.t("出典なしの障害物")
                    : L10n.t("元のクリップは削除済み")))
                    .font(.caption)
                Spacer()
                Button(L10n.t("取り直す")) {
                    if let sid = ob.sourceClipId { _ = model.recapturePhysicsObstacle(toClip: clip.id, sourceId: sid) }
                }
                .controlSize(.small)
                .disabled(source == nil)
                Button(L10n.t("削除")) {
                    if let sid = ob.sourceClipId {
                        _ = model.removePhysicsObstacle(toClip: clip.id, sourceId: sid)
                    } else {
                        _ = model.removePhysicsObstacle(toClip: clip.id, at: index)
                    }
                }
                .controlSize(.small)
            }
            Text(String(format: L10n.t("中心 %.0f, %.0f ・ %.0f × %.0f px"),
                        ob.centerX, ob.centerY, ob.width, ob.height))
                .font(.caption).foregroundStyle(.secondary)
            if source == nil, ob.sourceClipId != nil {
                Text(L10n.t("元のクリップは削除済み（保存済みの矩形で計算します）"))
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func label(_ c: Clip) -> String {
        if let src = c.src, !src.isEmpty {
            return (src as NSString).lastPathComponent
        }
        if let text = c.text, !text.isEmpty {
            return String(text.prefix(24))
        }
        return L10n.t(c.type.rawValue)
    }
}
