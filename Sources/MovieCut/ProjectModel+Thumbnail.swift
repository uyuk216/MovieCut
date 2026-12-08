import Foundation
import AppKit
import MovieCutCore

/// 出力 ▸ サムネイル画像を書き出す…: 今の再生位置のコマを 1280×720 の PNG / JPEG / HEIC / TIFF にする。
extension ProjectModel {
    func chooseAndExportThumbnail() {
        guard canExport else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = StillFormat.contentTypes
        panel.nameFieldStringValue = documentName + "_thumbnail.png"
        panel.canCreateDirectories = true
        panel.title = L10n.t("サムネイル画像を書き出す(1280×720)")
        panel.message = L10n.t("拡張子で形式が決まります(.png / .jpg / .heic / .tiff)。縦横比が違うときは余白を背景色で埋めます")
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                if await self.exportThumbnail(to: url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// 今の再生位置のコマを 1280×720 で `url` に書く(形式は拡張子。未知の拡張子は PNG)。
    /// 描画と書き込みは重いので背景で実行し、結果の反映だけをメインで行う。
    @discardableResult
    func exportThumbnail(to url: URL) async -> Bool {
        guard canExport else { return false }
        busyMessage = "サムネイルを書き出しています…"
        let format = StillFormat(pathExtension: url.pathExtension) ?? .png
        let project = self.project, time = stillTime
        let providers = AppServices.pluginEffectProviders
        let failure: Error? = await Task.detached(priority: .userInitiated) { () -> Error? in
            do {
                try ThumbnailExporter.write(project: project, at: time, format: format, to: url, pluginEffectProviders: providers)
                return nil
            } catch { return error }
        }.value
        busyMessage = nil
        if let error = failure {
            statusText = "サムネイルの書き出しに失敗しました"
            errorTitle = "書き出せませんでした"
            errorMessage = error.localizedDescription
            return false
        }
        statusText = "サムネイル（1280×720）を \(url.lastPathComponent) に書き出しました"
        return true
    }
}
