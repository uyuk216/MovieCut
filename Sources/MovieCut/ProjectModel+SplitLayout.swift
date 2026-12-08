import AVFoundation
import Foundation
import MovieCutCore

/// クリップ ▸ 画面分割。選んだ映像・画像クリップを格子のセルに全面表示(cover)で並べる。全体で 1 回の Undo。
extension ProjectModel {
    static func splitLayoutUndoName(_ preset: SplitPreset, gap: Bool) -> String {
        L10n.t("画面分割") + "：" + L10n.t(preset.label) + (gap ? L10n.t("（余白あり）") : "")
    }

    /// 素材の縦横比(向きを直した後)。画像は読み込んだ大きさ、動画は映像トラックの大きさ。読めなければ nil(キャンバスと同じ比として扱う)。
    /// `path` は解決済みのパス(`MediaResolver.resolve` 済み)。ファイルを開くので背景から呼ぶ(メインアクターに依存しない)。
    nonisolated static func sourceAspect(path: String, type: ClipType, assets: RenderAssets) async -> Double? {
        var size: CGSize?
        if type == .image {
            if let img = assets.image(at: path) { size = CGSize(width: img.width, height: img.height) }
        } else if type == .video {
            size = assets.knownVideoSize(path: path)
            if size == nil {
                let asset = AVURLAsset(url: URL(fileURLWithPath: path))
                if let t = try? await asset.loadTracks(withMediaType: .video).first,
                   let natural = try? await t.load(.naturalSize), let transform = try? await t.load(.preferredTransform) {
                    let r = CGRect(origin: .zero, size: natural).applying(transform)
                    size = CGSize(width: abs(r.width), height: abs(r.height))
                }
            }
        }
        guard let s = size, s.width > 0, s.height > 0 else { return nil }
        return Double(s.width / s.height)
    }

    /// メニューの入口。縦横比の取得は背景なので、適用は取得が終わってから(`splitLayoutTask` で完了を待てる)。
    func applySplitLayoutSelected(_ preset: SplitPreset, gap: Bool = false) {
        guard splitLayoutTask == nil else { return }   // 取得中の再入は断る
        splitLayoutTask = Task { @MainActor [weak self] in
            await self?.applySplitLayout(preset, gap: gap)
            self?.splitLayoutTask = nil
        }
    }

    /// 選んだ映像・画像クリップ(ロックされたレイヤーは除く)をセルに置く。対象が無いときは何も積まず false。
    /// 素材の縦横比は背景で調べ、全部そろってから 1 回の編集で適用する。
    @discardableResult
    func applySplitLayout(_ preset: SplitPreset, gap: Bool = false) async -> Bool {
        guard !isLocked else { return false }
        let editable = LayerEditing.editableIds(selectedClipIDs, in: project)
        let targets = Set(SplitLayout.orderedTargets(in: project, clipIds: editable))
        guard !targets.isEmpty else {
            statusText = LayerEditing.editableIds(selectedClipIDs, in: project).isEmpty && !selectedClipIDs.isEmpty ? Self.lockedNotice : "映像か画像のクリップを選んでください"
            return false
        }
        // 他の経路(画像の切り抜きなど)と同じ解決済みパスで調べる(プロジェクト相対の素材も大きさが取れる)
        let projectDir = mirror.projectFolder
        var probes: [(id: String, path: String, type: ClipType)] = []
        for id in targets {
            guard let c = clip(id), let src = c.src else { continue }
            probes.append((id, MediaResolver.resolve(src: src, projectDir: projectDir) ?? src, c.type))
        }
        let assets = self.assets
        busyMessage = "素材の大きさを調べています…"   // 調べている間は編集を止める(適用時に対象が変わらないように)
        let aspects: [String: Double] = await Task.detached(priority: .userInitiated) { () -> [String: Double] in
            var out: [String: Double] = [:]
            for p in probes { if let a = await Self.sourceAspect(path: p.path, type: p.type, assets: assets) { out[p.id] = a } }
            return out
        }.value
        busyMessage = nil
        guard let r = SplitLayout.apply(preset, gap: gap ? SplitLayout.gap : 0, to: project, clipIds: targets, sourceAspects: aspects) else { return false }
        guard edit(Self.splitLayoutUndoName(preset, gap: gap), { $0 = r.project }) else { return false }
        var msg = String(format: L10n.t("%d 個のクリップを画面分割に並べました"), r.placed)
        if r.skipped > 0 { msg += String(format: L10n.t("（セルが足りないため、残り %d 個はそのままです）"), r.skipped) }
        if r.keyframed > 0 { msg += L10n.t("。位置・拡大にキーフレームがあるクリップは、そのキーの値が優先されます") }
        statusText = msg
        return true
    }
}
