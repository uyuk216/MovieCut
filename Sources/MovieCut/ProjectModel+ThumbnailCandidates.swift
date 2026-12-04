import Foundation
import AppKit
import MovieCutCore

/// 出力 ▸ サムネイル候補を書き出す…: 選んでいる動画クリップ(無ければ全体)から、鮮明さ・明るさ・顔で点数の高いコマを選んで、
/// 選んだフォルダに PNG で書く。プロジェクトは変えない(Undo の対象外)。
extension ProjectModel {
    static let thumbnailCandidateCount = ThumbnailScoring.defaultCount

    /// 調べる範囲: 動画クリップを選んでいればその範囲、そうでなければ全体。
    var thumbnailCandidateRange: (start: Double, duration: Double) {
        if let c = selectedClip, c.type == .video, c.duration > 0 { return (c.start, c.duration) }
        return (0, project.endTime)
    }

    func chooseAndExportThumbnailCandidates() {
        guard canExport else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = L10n.t("サムネイル候補の書き出し先")
        panel.message = String(format: L10n.t("点数の高いコマを %d 枚、1280×720 の PNG で書き出します"), Self.thumbnailCandidateCount)
        panel.prompt = L10n.t("書き出す")
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                if await self.exportThumbnailCandidatesInBackground(to: url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// 書き出しの結果(背景で決め、状態への反映はメイン側で行う)。
    enum ThumbnailCandidateOutcome {
        case nothingFound
        case wrote(count: Int)
        case failed(Error)
    }

    /// 探索(全コマ描画＋顔検出)と PNG 書き出し。重いので背景から呼ぶ(メインアクターに依存しない)。
    nonisolated static func runThumbnailCandidateExport(project: Project, range: (start: Double, duration: Double), baseName: String, folder: URL,
                                                        pluginEffectProviders: [any VideoEffectProviding], detector: FaceDetecting) -> ThumbnailCandidateOutcome {
        let found = ThumbnailCandidateFinder.find(project: project, start: range.start, duration: range.duration,
                                                  count: thumbnailCandidateCount, pluginEffectProviders: pluginEffectProviders, detector: detector)
        guard !found.isEmpty else { return .nothingFound }
        do {
            let urls = try ThumbnailCandidateFinder.write(found, project: project, baseName: baseName, pluginEffectProviders: pluginEffectProviders, to: folder)
            return .wrote(count: urls.count)
        } catch {
            return .failed(error)
        }
    }

    private func applyThumbnailCandidateOutcome(_ outcome: ThumbnailCandidateOutcome, folder: URL) -> Bool {
        switch outcome {
        case .nothingFound:
            statusText = "サムネイルの候補が見つかりませんでした"
            return false
        case .wrote(let count):
            statusText = "サムネイル候補 \(count) 枚を \(folder.lastPathComponent) に書き出しました"
            return true
        case .failed(let error):
            statusText = "サムネイル候補の書き出しに失敗しました"
            errorTitle = "書き出せませんでした"
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// 候補を選んで `folder` に書く(背景で実行し、完了後に状態へ反映)。1 枚も選べなければ何も書かず false。
    func exportThumbnailCandidatesInBackground(to folder: URL, detector: FaceDetecting = VisionFaceDetector()) async -> Bool {
        guard canExport else { return false }
        let project = self.project, range = thumbnailCandidateRange, name = documentName
        let providers = AppServices.pluginEffectProviders
        busyMessage = "サムネイル候補を探しています…"
        let outcome = await Task.detached(priority: .userInitiated) {
            Self.runThumbnailCandidateExport(project: project, range: range, baseName: name, folder: folder, pluginEffectProviders: providers, detector: detector)
        }.value
        busyMessage = nil
        return applyThumbnailCandidateOutcome(outcome, folder: folder)
    }

    /// 候補を選んで `folder` に書く(同期版)。1 枚も選べなければ何も書かず false。
    @discardableResult
    func exportThumbnailCandidates(to folder: URL, detector: FaceDetecting = VisionFaceDetector()) -> Bool {
        guard canExport else { return false }
        let outcome = Self.runThumbnailCandidateExport(project: project, range: thumbnailCandidateRange, baseName: documentName, folder: folder,
                                                       pluginEffectProviders: AppServices.pluginEffectProviders, detector: detector)
        return applyThumbnailCandidateOutcome(outcome, folder: folder)
    }
}
