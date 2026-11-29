import AVFoundation
import Foundation
import MovieCutCore

/// クリップ ▸ 画面分割。選んだ映像・画像クリップを格子のセルに全面表示(cover)で並べる。全体で 1 回の Undo。
extension ProjectModel {
    static func splitLayoutUndoName(_ preset: SplitPreset, gap: Bool) -> String {
        L10n.t("画面分割") + "：" + L10n.t(preset.label) + (gap ? L10n.t("（余白あり）") : "")
    }

    /// 素材の縦横比(向きを直した後)。画像は読み込んだ大きさ、動画は映像トラックの大きさ。読めなければ nil(キャンバスと同じ比として扱う)。
    func sourceAspect(of c: Clip) -> Double? {
        guard let src = c.src else { return nil }
        var size: CGSize?
        if c.type == .image {
            if let img = assets.image(at: src) { size = CGSize(width: img.width, height: img.height) }
        } else if c.type == .video {
            size = assets.knownVideoSize(path: src)
            if size == nil, let t = AVURLAsset(url: URL(fileURLWithPath: src)).tracks(withMediaType: .video).first {
                let r = CGRect(origin: .zero, size: t.naturalSize).applying(t.preferredTransform)
                size = CGSize(width: abs(r.width), height: abs(r.height))
            }
        }
        guard let s = size, s.width > 0, s.height > 0 else { return nil }
        return Double(s.width / s.height)
    }

    /// 選んだ映像・画像クリップ(ロックされたレイヤーは除く)をセルに置く。対象が無いときは何も積まず false。
    @discardableResult
    func applySplitLayout(_ preset: SplitPreset, gap: Bool = false) -> Bool {
        guard !isLocked else { return false }
        let editable = LayerEditing.editableIds(selectedClipIDs, in: project)
        let targets = Set(SplitLayout.orderedTargets(in: project, clipIds: editable))
        guard !targets.isEmpty else {
            statusText = LayerEditing.editableIds(selectedClipIDs, in: project).isEmpty && !selectedClipIDs.isEmpty ? Self.lockedNotice : "映像か画像のクリップを選んでください"
            return false
        }
        var aspects: [String: Double] = [:]
        for id in targets { if let c = clip(id), let a = sourceAspect(of: c) { aspects[id] = a } }
        guard let r = SplitLayout.apply(preset, gap: gap ? SplitLayout.gap : 0, to: project, clipIds: targets, sourceAspects: aspects) else { return false }
        guard edit(Self.splitLayoutUndoName(preset, gap: gap), { $0 = r.project }) else { return false }
        var msg = String(format: L10n.t("%d 個のクリップを画面分割に並べました"), r.placed)
        if r.skipped > 0 { msg += String(format: L10n.t("（セルが足りないため、残り %d 個はそのままです）"), r.skipped) }
        if r.keyframed > 0 { msg += L10n.t("。位置・拡大にキーフレームがあるクリップは、そのキーの値が優先されます") }
        statusText = msg
        return true
    }
}
