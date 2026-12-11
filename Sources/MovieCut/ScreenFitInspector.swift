import SwiftUI
import MovieCutCore

/// 当てはめ(仕様12)のプロパティ欄。土台クリップ(映像・画像)を選ぶと出る。
/// 用語は平たく:「当てはめ」「当てはめ先」「当てる素材」「画面を自動で見つける」
/// 「画面いっぱい」「全体を収める」「ここから再追従」。Windows と揃え、迷ったら Mac が正。
/// 普段使うものを前に、細かい調整は折りたたみの中。数値入力でも変えられる。
struct ScreenFitSection: View {
    @ObservedObject var model: ProjectModel
    let clip: Clip

    var body: some View {
        if model.canScreenFit(clip) {
            VStack(alignment: .leading, spacing: 6) {
                InspectorSection(title: "当てはめ")
                if let p = model.objectTrackingProgress {
                    ProgressView(value: p) { Text(L10n.t("画面を探しています…")) }
                    Button(L10n.t("中止")) { model.cancelObjectTracking() }
                } else {
                    HStack(spacing: 8) {
                        Button(L10n.t("画面を自動で見つける")) {
                            model.detectScreenFitCandidates(clipId: clip.id)
                        }
                        .help(L10n.t("いまのコマから、テレビやモニターらしい四角形を候補として出します"))
                    }
                    HStack(spacing: 8) {
                        Text(L10n.t("当てはめ先を追加")).font(.caption).foregroundStyle(.secondary)
                        Button(L10n.t("四角")) { model.addScreenFitRegion(kind: .quad, baseClipId: clip.id) }
                        Button(L10n.t("多角形")) { model.addScreenFitRegion(kind: .polygon, baseClipId: clip.id) }
                        Button(L10n.t("メッシュ")) { model.addScreenFitRegion(kind: .mesh, baseClipId: clip.id) }
                        Button(L10n.t("丸")) { model.addScreenFitRegion(kind: .ellipse, baseClipId: clip.id) }
                    }
                    .controlSize(.small)
                }
                candidateList
                regionList
                if let region = selectedRegion {
                    regionDetail(region)
                }
            }
            .disabled(model.isLocked && model.objectTrackingProgress == nil)
        } else if !ScreenFitAssignments.forClip(clip.id, in: model.project).isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                InspectorSection(title: "当てはめ")
                Text(L10n.t("この素材は当てはめ先に割り当てられています。調整は土台の映像を選んでください。"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var selectedRegion: ScreenFitRegion? {
        let regions = clip.screenFitRegions ?? []
        if let id = model.screenFitSelectedRegionId, let r = regions.first(where: { $0.id == id }) {
            return r
        }
        return regions.first
    }

    @ViewBuilder private var candidateList: some View {
        if model.screenFitCandidateClipId == clip.id, !model.screenFitCandidates.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("画面の候補（選ぶと当てはめ先になります）"))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(Array(model.screenFitCandidates.enumerated()), id: \.element.id) { index, candidate in
                    HStack(spacing: 8) {
                        Button(String(format: L10n.t("候補 %d"), index + 1)) {
                            model.addScreenFitRegion(candidate: candidate, baseClipId: clip.id)
                        }
                        Text(String(format: L10n.t("確からしさ %.0f%%"), candidate.confidence * 100))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .controlSize(.small)
                }
                Button(L10n.t("候補を消す")) { model.clearScreenFitCandidates() }
                    .controlSize(.small)
            }
        }
    }

    @ViewBuilder private var regionList: some View {
        let regions = clip.screenFitRegions ?? []
        if !regions.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(regions) { region in
                    HStack(spacing: 8) {
                        Button(region.name) { model.screenFitSelectedRegionId = region.id }
                            .fontWeight(region.id == selectedRegion?.id ? .bold : .regular)
                        Spacer()
                        Toggle(L10n.t("表示"), isOn: binding(region, { $0.visible },
                                                             { $0.visible = $1 }, name: "当てはめ先の表示"))
                            .labelsHidden()
                            .help(L10n.t("表示/非表示"))
                        Toggle(L10n.t("追従"), isOn: binding(region, { $0.trackingEnabled },
                                                             { $0.trackingEnabled = $1 }, name: "当てはめ先の追従"))
                            .labelsHidden()
                            .help(L10n.t("追従ON/OFF"))
                        Button(L10n.t("削除")) {
                            model.removeScreenFitRegion(baseClipId: clip.id, regionId: region.id)
                        }
                    }
                    .controlSize(.small)
                }
                Text(L10n.t("左のスイッチが表示、右が追従です。プレビューで点をドラッグしても合わせられます。"))
                    .font(.caption).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func regionDetail(_ region: ScreenFitRegion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 8) {
                Text(L10n.t("当てる素材")).font(.caption)
                Picker("", selection: binding(region, { $0.assignedClipId ?? "" },
                                               { $0.assignedClipId = $1.isEmpty ? nil : $1 },
                                               name: "当てる素材")) {
                    Text(L10n.t("なし")).tag("")
                    ForEach(model.screenFitMaterialClips(for: clip), id: \.id) { material in
                        Text(materialLabel(material)).tag(material.id)
                    }
                }
                .labelsHidden().controlSize(.small)
            }
            HStack(spacing: 8) {
                Text(L10n.t("収め方")).font(.caption)
                Picker("", selection: binding(region, { $0.fitMode }, { $0.fitMode = $1 }, name: "収め方")) {
                    Text(L10n.t("画面いっぱい")).tag("fill")
                    Text(L10n.t("全体を収める")).tag("fit")
                }
                .labelsHidden().controlSize(.small).frame(width: 150)
            }
            if region.shapeKind == .quad {
                HStack(spacing: 8) {
                    Text(L10n.t("四角の合わせ方")).font(.caption)
                    Picker("", selection: binding(region, { $0.quadMode }, { $0.quadMode = $1 },
                                                   name: "四角の合わせ方")) {
                        Text(L10n.t("奥行きに合わせる")).tag("perspective")
                        Text(L10n.t("見え方そのまま収める")).tag("flat")
                    }
                    .labelsHidden().controlSize(.small).frame(width: 190)
                }
            }
            if region.shapeKind == .ellipse {
                HStack(spacing: 8) {
                    Text(L10n.t("丸の合わせ方")).font(.caption)
                    Picker("", selection: binding(region, { $0.curveMode }, { $0.curveMode = $1 },
                                                   name: "丸の合わせ方")) {
                        Text(L10n.t("形にくり抜く")).tag("clip")
                        Text(L10n.t("曲がりに合わせて巻く")).tag("wrap")
                    }
                    .labelsHidden().controlSize(.small).frame(width: 190)
                }
                if region.curveMode == "wrap" {
                    numberRow("曲がりの強さ", region, { $0.curveStrengthOrDefault },
                              { $0.curveStrength = $1 }, step: 0.05, range: 0...1)
                }
            }
            HStack(spacing: 8) {
                Button(L10n.t("ここから再追従")) {
                    model.runScreenFitTracking(baseClipId: clip.id, regionId: region.id, fromCurrent: true)
                }
                .disabled(!region.trackingEnabled || model.objectTrackingProgress != nil)
                Button(L10n.t("検出をやり直す")) {
                    model.detectScreenFitCandidates(clipId: clip.id)
                }
                .disabled(model.objectTrackingProgress != nil)
            }
            .controlSize(.small)
            if region.isLost(at: model.currentTime - clip.start) {
                Text(L10n.t("ここは追従で見失った区間です。最後の形で止めています。四隅を合わせて「ここから再追従」してください。"))
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            pointFields(region)
            DisclosureGroup(L10n.t("細かい調整")) {
                VStack(alignment: .leading, spacing: 6) {
                    numberRow("位置の横ずれ", region, { $0.adjustXOrDefault }, { $0.adjustX = $1 },
                              step: 0.01, range: -1...1)
                    numberRow("位置の縦ずれ", region, { $0.adjustYOrDefault }, { $0.adjustY = $1 },
                              step: 0.01, range: -1...1)
                    numberRow("拡大", region, { $0.adjustScaleOrDefault }, { $0.adjustScale = $1 },
                              step: 0.05, range: 0.1...10)
                    numberRow("回転（度）", region, { $0.adjustRotationOrDefault }, { $0.adjustRotation = $1 },
                              step: 1, decimals: 1, range: -180...180)
                    numberRow("余白の幅", region, { $0.marginOrDefault }, { $0.margin = $1 },
                              step: 0.01, range: 0...0.4)
                    HStack(spacing: 8) {
                        Text(L10n.t("余白の見せ方")).font(.caption)
                        Picker("", selection: binding(region, { $0.marginMode }, { $0.marginMode = $1 },
                                                       name: "余白の見せ方")) {
                            Text(L10n.t("透明")).tag("transparent")
                            Text(L10n.t("背景色")).tag("color")
                            Text(L10n.t("ぼかし")).tag("blur")
                        }
                        .labelsHidden().controlSize(.small).frame(width: 120)
                    }
                    numberRow("縁のぼかし", region, { $0.featherOrDefault }, { $0.feather = $1 },
                              step: 0.01, range: 0...0.2)
                    numberRow("不透明度", region, { $0.opacityOrDefault }, { $0.opacity = $1 },
                              step: 0.05, range: 0...1)
                    numberRow("明るさ", region, { $0.brightnessOrDefault }, { $0.brightness = $1 },
                              step: 0.05, range: -1...1)
                    numberRow("色味を土台に寄せる", region, { $0.tintStrengthOrDefault },
                              { $0.tintStrength = $1 }, step: 0.05, range: 0...1)
                    numberRow("反射・映り込み", region, { $0.reflectionOrDefault }, { $0.reflection = $1 },
                              step: 0.05, range: 0...1)
                    numberRow("追従の滑らかさ", region, { $0.trackingSmoothnessOrDefault },
                              { $0.trackingSmoothness = $1 }, step: 0.05, range: 0...1)
                    numberRow("素材の開始位置（秒）", region, { $0.sourceOffsetOrDefault },
                              { $0.sourceOffset = $1 }, step: 0.1, decimals: 2, range: -3600...3600)
                    numberRow("素材の再生速度", region, { $0.sourceSpeedOrDefault },
                              { $0.sourceSpeed = $1 }, step: 0.05, range: 0.05...20)
                }
            }
            .font(.caption)
        }
    }

    /// 現在の形の点の数値入力(ドラッグの代わり・微調整用)。
    @ViewBuilder private func pointFields(_ region: ScreenFitRegion) -> some View {
        if let points = region.shapePoints(at: model.currentTime - clip.start) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("形の点（いまの位置）")).font(.caption).foregroundStyle(.secondary)
                ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                    HStack(spacing: 6) {
                        Text(pointLabel(region: region, index: index)).font(.caption).frame(width: 64, alignment: .leading)
                        NumField(value: point.x, step: 0.01, decimals: 3,
                                 clamp: { min(max($0, -1), 2) },
                                 onCommit: { setPoint(region, index: index, x: $0, y: point.y) },
                                 onStep: { setPoint(region, index: index, x: $0, y: point.y) })
                        NumField(value: point.y, step: 0.01, decimals: 3,
                                 clamp: { min(max($0, -1), 2) },
                                 onCommit: { setPoint(region, index: index, x: point.x, y: $0) },
                                 onStep: { setPoint(region, index: index, x: point.x, y: $0) })
                    }
                }
            }
        }
    }

    private func pointLabel(region: ScreenFitRegion, index: Int) -> String {
        switch region.shapeKind {
        case .quad:
            return ["左上", "右上", "右下", "左下"][min(index, 3)]
        case .ellipse:
            return index == 0 ? "中心" : "半径の端"
        case .polygon, .mesh:
            return "点\(index + 1)"
        }
    }

    private func setPoint(_ region: ScreenFitRegion, index: Int, x: Double, y: Double) {
        let t = model.currentTime - clip.start
        let tolerance = model.keyTolerance
        model.updateScreenFitRegion(baseClipId: clip.id, regionId: region.id, name: "当てはめ先の形") { r in
            r = ScreenFitEditing.settingPoint(r, index: index, to: PlanePoint(x: x, y: y),
                                              at: t, tolerance: tolerance)
        }
    }

    private func materialLabel(_ material: Clip) -> String {
        if let src = material.src, let last = src.split(separator: "/").last {
            return String(last)
        }
        return material.id
    }

    private func binding<T>(_ region: ScreenFitRegion, _ get: @escaping (ScreenFitRegion) -> T,
                            _ set: @escaping (inout ScreenFitRegion, T) -> Void,
                            name: String) -> Binding<T> {
        Binding(get: { get(region) },
                set: { value in
                    model.updateScreenFitRegion(baseClipId: clip.id, regionId: region.id, name: name) { r in
                        set(&r, value)
                    }
                })
    }

    private func numberRow(_ label: String, _ region: ScreenFitRegion,
                           _ get: @escaping (ScreenFitRegion) -> Double,
                           _ set: @escaping (inout ScreenFitRegion, Double) -> Void,
                           step: Double, decimals: Int = 2,
                           range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(L10n.t(label)).font(.caption).frame(width: 150, alignment: .leading)
            NumField(value: get(region), step: step, decimals: decimals,
                     clamp: { min(max($0, range.lowerBound), range.upperBound) },
                     onCommit: { value in
                         model.updateScreenFitRegion(baseClipId: clip.id, regionId: region.id, name: label) { r in
                             set(&r, value)
                         }
                     },
                     onStep: { value in
                         model.updateScreenFitRegion(baseClipId: clip.id, regionId: region.id, name: label) { r in
                             set(&r, value)
                         }
                     })
        }
    }
}
