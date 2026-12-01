import SwiftUI
import MovieCutCore

/// 表示 ▸ スコープパネル: 画面の下に常駐するスコープ(第7波 配線)。シートと違い、再生ヘッドを追って測り直す。
/// 間引きは `ScopeRefreshGate`: 再生中は間隔(既定 0.25 秒)ごと、停止中のシーク・素材やプロジェクトの変更は即(invalidate)。
struct ScopePanelStrip: View {
    @ObservedObject var model: ProjectModel
    @State private var settings = ScopePanelSettings()
    @State private var gate = ScopeRefreshGate(interval: ScopePanelSettings().intervalOrDefault)
    @State private var result: VideoScope.Result?
    @State private var vectorResult: VectorScope.Result?
    @State private var paradeResult: RGBParade.Result?
    /// 追い越された計算の結果を捨てるための世代
    @State private var generation = 0

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(alignment: .top, spacing: 12) {
                if result == nil {
                    Text(L10n.t("スコープ(このコマを読めません)")).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 90)
                } else if let r = result {
                    ForEach(settings.visible, id: \.self) { kind in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.t(kind.displayName)).font(.caption2).foregroundStyle(.secondary)
                            switch kind {
                            case .histogram: HistogramView(result: r).frame(height: 90)
                            case .waveform: WaveformView(result: r).frame(height: 90)
                            case .vectorscope:
                                if let v = vectorResult { VectorScopeView(result: v).frame(width: 90, height: 90) }
                            case .parade:
                                if let p = paradeResult { ParadeView(result: p).frame(height: 90) }
                            }
                        }
                    }
                }
                VStack(alignment: .trailing, spacing: 4) {
                    Menu {
                        ForEach(ScopeKind.allCases, id: \.self) { kind in
                            Toggle(L10n.t(kind.displayName), isOn: Binding(
                                get: { settings.visible.contains(kind) },
                                set: { on in
                                    if on { if !settings.visible.contains(kind) { settings.visible.append(kind) } }
                                    else { settings.visible.removeAll { $0 == kind } }
                                    gate.invalidate(); recompute()
                                }))
                        }
                    } label: { Image(systemName: "slider.horizontal.3") }
                        .menuStyle(.borderlessButton).fixedSize()
                    Button { model.showScopePanel = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .background(MCDesign.Color.background)
        .onAppear { gate.invalidate(); recompute() }
        // 再生ヘッド: 再生中は間引き、停止中(シーク・スクラブ)は必ず追う
        .onReceive(model.$currentTime) { _ in
            guard settings.followPlayhead else { return }
            if !model.isPlaying { gate.invalidate() }
            recompute()
        }
        // 素材・プロジェクトの変更(差し替え・色の調整など)は前回の結果が無効
        .onReceive(model.$project.dropFirst()) { _ in gate.invalidate(); recompute() }
    }

    private func recompute() {
        guard gate.shouldRecompute(now: Date()) else { return }
        generation += 1
        let gen = generation
        let project = model.project, assets = model.assets, t = model.currentTime
        let needVector = settings.visible.contains(.vectorscope), needParade = settings.visible.contains(.parade)
        Task {
            let scoped = await Task.detached(priority: .utility) { () -> (VideoScope.Result?, VectorScope.Result?, RGBParade.Result?) in
                guard let img = Renderer(project: project, assets: assets).renderImage(t: t) else { return (nil, nil, nil) }
                return (VideoScope.analyze(img, columns: 128), needVector ? VectorScope.analyze(img) : nil, needParade ? RGBParade.analyze(img, columns: 128) : nil)
            }.value
            guard gen == generation else { return }
            result = scoped.0; vectorResult = scoped.1; paradeResult = scoped.2
        }
    }
}
