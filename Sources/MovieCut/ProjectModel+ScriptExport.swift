import Foundation
import AppKit
import UniformTypeIdentifiers
import MovieCutCore

/// 出力 ▸ 台本を書き出す… / 絵コンテを書き出す…(どちらも保存パネルを開く。ショートカットなし)。
extension ProjectModel {
    /// 声のセリフを「キャラ名: セリフ」の行にして、テキストで保存する。読み直すと同じキャラの声に戻る。
    func chooseAndExportScript() {
        let result = VoiceScriptExport.make(project)
        guard result.lineCount > 0 else { statusText = "書き出せる声のセリフがありません"; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = documentName + "_台本.txt"
        panel.canCreateDirectories = true
        panel.title = L10n.t("台本を書き出す(テキスト)")
        panel.message = L10n.t("「キャラ名: セリフ」の行で書きます。台本欄に貼ると、同じキャラで読み上げられます")
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            do {
                try (result.text + "\n").write(to: url, atomically: true, encoding: .utf8)
                self.statusText = "台本 \(result.lineCount) 行を \(url.lastPathComponent) に書き出しました"
                    + (result.skipped > 0 ? "(\(result.skipped) 件は書けませんでした)" : "")
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                self.errorTitle = "書き出せませんでした"
                self.errorMessage = error.localizedDescription
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// 全体を 12 等分した各区間の中央のコマを、格子の PNG 1 枚にする(プレビューと同じ描画経路)。
    func chooseAndExportStoryboard() {
        guard canExport else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = documentName + "_絵コンテ.png"
        panel.canCreateDirectories = true
        panel.title = L10n.t("絵コンテを書き出す(PNG)")
        panel.message = String(format: L10n.t("全体を %d 枚に区切った代表フレームを、%d 列で並べます"), Storyboard.defaultCount, Storyboard.defaultColumns)
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                if await self.exportStoryboard(to: url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// 絵コンテを `url` に書く。全体の代表フレーム描画と PNG 書き出しは重いので背景で実行し、結果の反映だけをメインで行う。
    @discardableResult
    func exportStoryboard(to url: URL) async -> Bool {
        guard canExport else { return false }
        busyMessage = "絵コンテを書き出しています…"
        let project = self.project
        let providers = AppServices.pluginEffectProviders
        let failure: Error? = await Task.detached(priority: .userInitiated) { () -> Error? in
            do {
                try Storyboard.write(project: project, pluginEffectProviders: providers, to: url)
                return nil
            } catch { return error }
        }.value
        busyMessage = nil
        if let error = failure {
            statusText = "絵コンテの書き出しに失敗しました"
            errorTitle = "書き出せませんでした"
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
        statusText = "絵コンテを \(url.lastPathComponent) に書き出しました"
        return true
    }
}
