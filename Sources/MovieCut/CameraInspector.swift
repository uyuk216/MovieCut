import SwiftUI
import MovieCutCore

/// カメラ(W3-02 / 監査 #54)のプロパティ欄。プロジェクト設定なので、クリップ未選択のときと
/// クリップ選択時の末尾の両方に出す。値の編集・キーフレームはクリップの項目と同じ作法。
struct CameraSection: View {
    @ObservedObject var model: ProjectModel

    private static let positionKeys = ["x", "y", "targetX", "targetY"]

    var body: some View {
        InspectorTopSection("inspector.camera") {
        VStack(alignment: .leading, spacing: 6) {
            if model.project.camera == nil {
                Text(L10n.t("未設定（従来どおりの描画です）。値を変えるとカメラが付きます。"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Self.positionKeys, id: \.self) { key in field(key, step: 0.01, decimals: 2) }
            field("orbit", step: 1, decimals: 1)
            field("fov", step: 1, decimals: 0)
            HStack(spacing: 8) {
                Button(L10n.t("カメラをリセット")) { model.resetCamera() }
                    .disabled(model.project.camera == nil)
                Text(L10n.t("注目点は回り込み・拡大の軸、視野角は小さいほど拡大です。"))
                    .font(.caption).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(model.isLocked)
        }
    }

    private func field(_ key: String, step: Double, decimals: Int) -> some View {
        let range = CameraSettings.range(of: key)
        return InspectorField(label: CameraSettings.label(of: key),
                              key: KeyframeControl(state: model.cameraKeyState(key),
                                                   canPrev: model.cameraKeyTimes(key).contains { $0 < model.currentTime - model.keyTolerance },
                                                   canNext: model.cameraKeyTimes(key).contains { $0 > model.currentTime + model.keyTolerance },
                                                   toggle: { model.toggleCameraKeyframe(key) },
                                                   prev: { model.seekCameraKeyframe(key, forward: false) },
                                                   next: { model.seekCameraKeyframe(key, forward: true) })) {
            NumField(value: model.cameraValue(key), step: step, decimals: decimals,
                     clamp: { CameraSettings.clamp(key, $0) },
                     onCommit: { model.setCameraValue(key, $0) },
                     onStep: { model.setCameraValue(key, $0) })
        }
    }
}

/// トラッキング(W3-03 / 監査 #53)のプロパティ欄。追従の実行・進捗・中止・解除と、
/// 映像クリップ自身を元にした「ぼかし範囲の追従」の追加。
struct TrackingSection: View {
    @ObservedObject var model: ProjectModel
    let clip: Clip

    var body: some View {
        let canFollow = model.canObjectTrack(clip)
        let isSource = (clip.type == .video || clip.type == .image) && clip.src != nil
        if canFollow || isSource || clip.tracking != nil || clip.planarTrack != nil || clip.screenText != nil || model.canPlanarTrack(clip) || ClipFollowMath.canFollow(clip) || clip.follow != nil {
            InspectorTopSection("inspector.tracking") {
            VStack(alignment: .leading, spacing: 6) {
                if let p = model.objectTrackingProgress {
                    ProgressView(value: p) { Text(L10n.t("対象を追跡しています…")) }
                    Button(L10n.t("追跡を中止")) { model.cancelObjectTracking() }
                } else {
                    if canFollow {
                        Button(clip.type == .blur ? "この範囲を対象に追従させる" : "対象に追従させる（位置・大きさ）") {
                            model.runObjectTracking(clipId: clip.id)
                        }
                        .help(L10n.t("下のレイヤーの映像の中央の対象を追い、位置と大きさのキーフレームを作ります"))
                    }
                    if isSource {
                        Button(L10n.t("この映像の対象をぼかしで追従")) { model.addBlurFollower(clipId: clip.id) }
                            .help(L10n.t("映像の中央の対象を追うぼかし範囲クリップを新しく作ります"))
                    }
                    if isSource { ClipCorrectionRows(model: model, clip: clip) }
                    // 平面トラッキング(第7波): 下の映像の平面へコーナーピンで貼って追う
                    if model.canPlanarTrack(clip) {
                        Button(L10n.t("平面に貼り付けて追従（4隅）")) { model.runPlanarTracking(clipId: clip.id) }
                            .help(L10n.t("下の映像の中央にある平面を 4 隅で追い、この絵をコーナーピンで貼ります"))
                    }
                    if let pt = clip.planarTrack {
                        Text(String(format: L10n.t("平面追従中: %d サンプル"), pt.samples.count)).font(.caption).foregroundStyle(.secondary)
                        if let lostAt = pt.lostAt {
                            Text(String(format: L10n.t("%.1f 秒で見失ったため、平面追従はそこまでです"), lostAt))
                                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        }
                        Button(L10n.t("平面追従を消す")) { model.clearPlanarTrack(clipId: clip.id) }
                    }
                    // 画面内の文字(OCR)
                    if model.canDetectScreenText(clip) {
                        Button(L10n.t("画面内の文字を検出")) { model.runScreenTextDetection(clipId: clip.id) }
                            .help(L10n.t("映像は 1 秒おき(最大 30 コマ)、画像は 1 コマから文字を読みます(確信度 0.5 未満は除く)"))
                    }
                    if let st = clip.screenText, st.hasLines {
                        Text(String(format: L10n.t("検出した文字: %d 行"), st.lines.count)).font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button(L10n.t("文字をコピー")) { model.copyScreenText(clipId: clip.id) }
                            Button(L10n.t("縦書きでコピー")) { model.copyScreenText(clipId: clip.id, vertical: true) }
                                .help(L10n.t("右の列から左へ読む順につなぎます"))
                            Button(L10n.t("結果を消す")) { model.clearScreenText(clipId: clip.id) }
                        }
                    }
                    if let track = clip.tracking {
                        Text(String(format: L10n.t("追従中: %d サンプル（元クリップ %@）"), track.samples.count, L10n.t(track.sourceClipId == clip.id ? "自身" : "下のレイヤー")))
                            .font(.caption).foregroundStyle(.secondary)
                        if let lostAt = track.lostAt {
                            Text(String(format: L10n.t("%.1f 秒で対象を見失ったため、追従はそこまでです"), lostAt))
                                .font(.caption).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button(L10n.t("追従を消す")) { model.clearObjectFollow(clipId: clip.id) }
                    } else if !canFollow && !isSource {
                        Text(L10n.t("追従には、このクリップより下のレイヤーに映像・画像が必要です。"))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if ClipFollowMath.canFollow(clip) || clip.follow != nil {
                        Divider()
                        ClipFollowControls(model: model, clip: clip)
                            .id(clip.id)
                    }

                    if model.canAnalyzeCamera(clip) || clip.cameraTrack3D != nil {
                        Divider()
                        CameraTrackControls(model: model, clip: clip)
                    }
                }
            }
            .disabled(model.isLocked && model.objectTrackingProgress == nil)
            }
        }
    }
}

/// 3D カメラ解析(フェーズ1)の入口: 解析・進捗・取消・結果消去。
struct CameraTrackControls: View {
    @ObservedObject var model: ProjectModel
    let clip: Clip

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let p = model.cameraAnalysisProgress {
                ProgressView(value: p) { Text(L10n.t("3Dカメラ解析をしています…")) }
                Button(L10n.t("解析を中止")) { model.cancelCameraAnalysis() }
            } else {
                if model.canAnalyzeCamera(clip) {
                    Button(L10n.t("3Dカメラ解析")) { model.analyzeCameraTrack(clipId: clip.id) }
                        .help(L10n.t("映像の特徴点を追って、カメラの動き（3D）を解析します"))
                }
                if let track = clip.cameraTrack3D {
                    Text(String(format: L10n.t("解析済み: %d サンプル"), track.poses.count))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(L10n.t("解析結果を消す")) { _ = model.clearCameraTrack(clipId: clip.id) }
                }
            }
        }
    }
}

/// 映像・画像クリップの補正(第7波 配線): ショットマッチ・ローリングシャッター補正・レンズ歪み補正。
/// 「効かない値(強さ 0・係数 0)は未設定へ戻す」ので、触らなければファイルに新しいキーは増えない。
struct ClipCorrectionRows: View {
    @ObservedObject var model: ProjectModel
    let clip: Clip

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L10n.t("ショットマッチ(隣のショットの色へ寄せる)"), isOn: Binding(
                get: { clip.shotMatch != nil },
                set: { on in model.setClipProperty({ $0.shotMatch = on ? ShotMatchSettings() : nil }, name: "ショットマッチ", clipId: clip.id) }))
            if let sm = clip.shotMatch {
                HStack {
                    Picker("", selection: Binding(get: { sm.resolvedSource.rawValue }, set: { v in
                        model.setClipProperty({ var s = sm; s.source = v; $0.shotMatch = s }, name: "ショットマッチの参照先", clipId: clip.id) })) {
                        Text(L10n.t("前のショット")).tag("previous")
                        Text(L10n.t("次のショット")).tag("next")
                    }.labelsHidden().controlSize(.small).frame(width: 130)
                    Text(L10n.t("強さ")).font(.caption)
                    NumField(value: sm.strengthOrDefault, step: 0.05, decimals: 2, clamp: { min(max($0, 0), 1) },
                             onCommit: { v in model.setClipProperty({ var s = sm; s.strength = v == 1 ? nil : v; $0.shotMatch = s }, name: "ショットマッチの強さ", clipId: clip.id) },
                             onStep: { v in model.setClipProperty({ var s = sm; s.strength = v == 1 ? nil : v; $0.shotMatch = s }, name: "ショットマッチの強さ", clipId: clip.id) })
                }
            }
            if clip.type == .video {
                HStack {
                    Text(L10n.t("ローリングシャッター補正")).font(.caption)
                    NumField(value: clip.rollingShutter?.strengthOrDefault ?? 0, step: 0.05, decimals: 2, clamp: { min(max($0, 0), 1) },
                             onCommit: { setRS($0) }, onStep: { setRS($0) })
                    Picker("", selection: Binding(get: { clip.rollingShutter?.resolvedDirection.rawValue ?? "topToBottom" }, set: { d in
                        model.setClipProperty({ if var r = $0.rollingShutter { r.direction = d; $0.rollingShutter = r } }, name: "ローリングシャッターの向き", clipId: clip.id) })) {
                        Text(L10n.t("上から下へ読む")).tag("topToBottom")
                        Text(L10n.t("下から上へ読む")).tag("bottomToTop")
                    }.labelsHidden().controlSize(.small).frame(width: 130).disabled(clip.rollingShutter == nil)
                }
            }
            HStack {
                Text(L10n.t("レンズ補正 k1")).font(.caption)
                NumField(value: clip.lensCorrection?.k1OrDefault ?? 0, step: 0.01, decimals: 3, clamp: { min(max($0, -1), 1) },
                         onCommit: { setLens(k1: $0) }, onStep: { setLens(k1: $0) })
                Text("k2").font(.caption)
                NumField(value: clip.lensCorrection?.k2OrDefault ?? 0, step: 0.01, decimals: 3, clamp: { min(max($0, -1), 1) },
                         onCommit: { setLens(k2: $0) }, onStep: { setLens(k2: $0) })
            }
            .help(L10n.t("中心からの距離 r の点を r × (1 + k1 r² + k2 r⁴) の位置から読んで歪みを直します(0 で補正なし)"))
        }
    }

    private func setRS(_ v: Double) {
        model.setClipProperty({
            if v <= 0 { $0.rollingShutter = nil }
            else { var r = $0.rollingShutter ?? RollingShutterCorrection(); r.strength = v; $0.rollingShutter = r }
        }, name: "ローリングシャッター補正", clipId: clip.id)
    }

    private func setLens(k1: Double? = nil, k2: Double? = nil) {
        model.setClipProperty({
            var l = $0.lensCorrection ?? LensCorrection()
            if let k1 { l.k1 = k1 == 0 ? nil : k1 }
            if let k2 { l.k2 = k2 == 0 ? nil : k2 }
            $0.lensCorrection = l.isActive ? l : nil
        }, name: "レンズ歪み補正", clipId: clip.id)
    }
}

/// ほかのクリップの動きを焼き込む。追従先が消えても解除はできる。
private struct ClipFollowControls: View {
    @ObservedObject var model: ProjectModel
    let clip: Clip

    @State private var sourceId = ""
    @State private var followScale = false
    @State private var followRotation = false

    var body: some View {
        let candidates = model.followCandidates(for: clip.id)
        let ids = candidates.map(\.id)
        let selected = ids.contains(sourceId) ? sourceId : (ids.first ?? "")

        VStack(alignment: .leading, spacing: 6) {
            if ClipFollowMath.canFollow(clip) {
                if candidates.isEmpty {
                    Text(L10n.t("追従先にできるほかのクリップがありません。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Picker(
                        L10n.t("追従先のクリップ"),
                        selection: Binding(
                            get: { selected },
                            set: { sourceId = $0 }
                        )
                    ) {
                        ForEach(candidates, id: \.id) { candidate in
                            Text(label(candidate)).tag(candidate.id)
                        }
                    }

                    Button(L10n.t("ほかのクリップに追従させる")) {
                        _ = model.applyClipFollow(
                            toClip: clip.id,
                            sourceId: selected
                        )
                    }
                    .disabled(selected.isEmpty)
                }
            }

            if let f = clip.follow {
                let parent = candidates.first { $0.id == f.sourceClipId }
                let name = parent.map { label($0) }
                    ?? L10n.t("追従先が見つかりません")

                Text(String(format: L10n.t("クリップ追従中: %@"), name))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle(
                    L10n.t("大きさも追従"),
                    isOn: Binding(
                        get: { followScale },
                        set: { value in
                            changeOptions(scale: value, rotation: followRotation)
                        }
                    )
                )
                .disabled(parent == nil || !ClipFollowMath.canFollow(clip))

                Toggle(
                    L10n.t("回転も追従"),
                    isOn: Binding(
                        get: { followRotation },
                        set: { value in
                            changeOptions(scale: followScale, rotation: value)
                        }
                    )
                )
                .disabled(parent == nil || !ClipFollowMath.canFollow(clip))

                HStack {
                    Button(L10n.t("再適用")) {
                        _ = model.reapplyClipFollow(toClip: clip.id)
                    }
                    .disabled(parent == nil || !ClipFollowMath.canFollow(clip))

                    Button(L10n.t("追従を消す")) {
                        _ = model.clearClipFollow(clipId: clip.id)
                    }
                }
            }
        }
        .onAppear {
            synchronize(clip.follow, ids: ids)
        }
        .onChange(of: clip.follow) { _, follow in
            synchronize(follow, ids: ids)
        }
        .onChange(of: ids) { _, newIds in
            if !newIds.contains(sourceId) {
                synchronize(clip.follow, ids: newIds)
            }
        }
    }

    // Undo・Redoや選択の変更を表示に反映する。ここから編集は行わない。
    private func synchronize(_ follow: ClipFollow?, ids: [String]) {
        if let f = follow, ids.contains(f.sourceClipId) {
            sourceId = f.sourceClipId
        } else if !ids.contains(sourceId) {
            sourceId = ids.first ?? ""
        }
        followScale = follow?.followScale ?? false
        followRotation = follow?.followRotation ?? false
    }

    private func changeOptions(scale: Bool, rotation: Bool) {
        if model.setClipFollowOptions(
            toClip: clip.id,
            followScale: scale,
            followRotation: rotation
        ) {
            followScale = scale
            followRotation = rotation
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
