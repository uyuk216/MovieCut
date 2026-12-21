import SwiftUI
import MovieCutCore

/// カメラアンカー(3D カメラ フェーズ2-B)のプロパティ欄。3D トラックの復元点を
/// 選んで対象クリップに固定し、カメラの動きを位置(任意で大きさ・回転)の
/// キーフレームに焼き込む。作法は `PhysicsSection` に揃える。
struct CameraAnchorSection: View {
    @ObservedObject var model: ProjectModel
    let clip: Clip

    @State private var sourceId: String = ""
    @State private var pointId: String = ""
    @State private var withScale = false
    @State private var withRotation = false

    var body: some View {
        if CameraAnchorMath.canApply(clip) || clip.cameraAnchor != nil {
            InspectorTopSection("inspector.cameraAnchor") {
                VStack(alignment: .leading, spacing: 6) {
                    if let a = clip.cameraAnchor {
                        Text(String(format: L10n.t("カメラアンカーを適用中（%.2f〜%.2f 秒）"), a.bakedFrom, a.bakedTo))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button(L10n.t("再適用")) { _ = model.reapplyCameraAnchor(toClip: clip.id) }
                            Button(L10n.t("カメラアンカーを消す")) { _ = model.clearCameraAnchor(fromClip: clip.id) }
                        }
                        Text(L10n.t("固定した点の座標は、適用した時点のまま保持されます。"))
                            .font(.caption).foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        applyForm
                    }
                }
                .disabled(model.isLocked)
            }
        }
    }

    private var applyForm: some View {
        let sources = model.cameraAnchorSourceCandidates(for: clip.id)
        let source = sources.first { $0.id == sourceId } ?? sources.first
        let points = source?.cameraTrack3D?.points ?? []
        return VStack(alignment: .leading, spacing: 6) {
            if sources.isEmpty {
                Text(L10n.t("3Dカメラ解析済みのクリップがありません。先に映像クリップを3Dカメラ解析してください。"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Picker(L10n.t("解析済みクリップ"), selection: Binding(
                    get: { source?.id ?? "" },
                    set: { sourceId = $0; pointId = "" }
                )) {
                    ForEach(sources, id: \.id) { s in
                        Text(label(s)).tag(s.id)
                    }
                }
                .controlSize(.small)
                Picker(L10n.t("固定する点"), selection: Binding(
                    get: { points.contains { $0.id == pointId } ? pointId : (points.first?.id ?? "") },
                    set: { pointId = $0 }
                )) {
                    ForEach(points, id: \.id) { p in
                        Text(String(format: "%@ (%.2f, %.2f, %.2f)", p.id, p.position.x, p.position.y, p.position.z)).tag(p.id)
                    }
                }
                .controlSize(.small)
                Toggle(L10n.t("大きさも合わせる"), isOn: $withScale).controlSize(.small)
                Toggle(L10n.t("回転も合わせる"), isOn: $withRotation).controlSize(.small)
                Button(L10n.t("カメラアンカーを適用")) {
                    guard let source, let point = points.first(where: { $0.id == pointId }) ?? points.first else { return }
                    _ = model.applyCameraAnchor(toClip: clip.id, sourceClipId: source.id, pointId: point.id,
                                                withScale: withScale, withRotation: withRotation)
                }
                Text(L10n.t("選んだ点に固定され、カメラの動きに合わせて動きます。"))
                    .font(.caption).foregroundStyle(.secondary)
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
