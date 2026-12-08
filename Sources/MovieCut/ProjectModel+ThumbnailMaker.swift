import Foundation
import AppKit
import UniformTypeIdentifiers
import MovieCutCore

/// 「サムネイルを作成」シートの入力。シートを開いている間だけ持つ(プロジェクトは変えない・Undo の対象外)。
struct ThumbnailMakerSession: Equatable {
    var time: Double
    var size: ThumbnailSize = .landscape
    var fit: ThumbnailFit = .cover
    var format: StillFormat = .png
    var useText = true
    var text = ""
    var position: ThumbnailTextPosition = .bottom
    var sizeRatio = ThumbnailText.defaultSizeRatio
    var colorHex = "#ffffff"
    var outline = true
    /// 候補(点数の高い順)。
    var candidates: [ThumbnailCandidate] = []

    var spec: ThumbnailSpec {
        let t = ThumbnailText(text: text, position: position, sizeRatio: sizeRatio, colorHex: colorHex, outline: outline)
        return ThumbnailSpec(size: size, fit: fit, text: useText && !text.isEmpty ? t : nil)
    }
}

/// 出力 ▸ サムネイルを作成…: 元コマ(再生位置・候補・時刻の数値)+ 大きさ + 文字 1 つ → 画像ファイル。
extension ProjectModel {
    func openThumbnailMaker() {
        guard canExport, thumbnailMaker == nil else { return }
        thumbnailMaker = ThumbnailMakerSession(time: stillTime)
    }

    /// 時刻の数値指定(コマに合わせ、範囲の中に収める)。
    func setThumbnailMakerTime(_ t: Double) {
        guard thumbnailMaker != nil else { return }
        thumbnailMaker?.time = clampedThumbnailTime(t)
    }

    /// 時刻をコマに合わせて現在のプロジェクト範囲に収める(設定時・プレビュー・書き出しの直前で共通)。
    private func clampedThumbnailTime(_ t: Double) -> Double {
        let last = max(0, project.endTime - project.frameRate.frameDuration)
        return min(max(0, project.frameRate.snapped(t)), last)
    }

    /// 既存の採点(`ThumbnailCandidateFinder`)で候補を探して、セッションに入れる。
    func findThumbnailMakerCandidates(detector: FaceDetecting = VisionFaceDetector()) {
        guard thumbnailMaker != nil else { return }
        let range = thumbnailCandidateRange
        thumbnailMaker?.candidates = ThumbnailCandidateFinder.find(project: project, start: range.start, duration: range.duration,
                                                                  count: ThumbnailScoring.defaultCount,
                                                                  pluginEffectProviders: AppServices.pluginEffectProviders, detector: detector)
    }

    /// プレビュー作り直しの契機になる入力(時刻はコマに合わせ済み)。これが変わったときだけ描き直す。
    struct ThumbnailMakerPreviewInput: Equatable {
        var time: Double
        var spec: ThumbnailSpec
        var width: Int
        var height: Int
        /// 描画が実際に使う背景色(`project.bg`)。
        var bg: String
    }

    var thumbnailMakerPreviewInput: ThumbnailMakerPreviewInput? {
        guard let s = thumbnailMaker else { return nil }
        return ThumbnailMakerPreviewInput(time: clampedThumbnailTime(s.time), spec: s.spec, width: project.width, height: project.height, bg: project.bg)
    }

    /// テスト用: 描画関数が実行されたスレッド(メインか)を記録する仕掛け。本番では nil。
    nonisolated(unsafe) static var renderThreadProbe: (@Sendable (Bool) -> Void)?

    /// プレビューを 1 枚描く(出力と同じ処理)。重いので背景から呼ぶ(メインアクターに依存しない)。
    nonisolated static func renderThumbnailMakerPreview(project: Project, time: Double, spec: ThumbnailSpec, pluginEffectProviders: [any VideoEffectProviding]) -> CGImage? {
        renderThreadProbe?(Thread.isMainThread)
        guard project.width > 0, project.height > 0,
              let frame = Renderer(project: project, assets: RenderAssets(), pluginEffectProviders: pluginEffectProviders).renderImage(t: time) else { return nil }
        return ThumbnailMaker.make(frame: frame, spec: spec, background: parseHexColor(project.bg))
    }

    /// シート用のプレビューを背景で描く。描き終えるまでに入力が変わって取り消されたら nil。
    func thumbnailMakerPreviewInBackground() async -> CGImage? {
        guard let input = thumbnailMakerPreviewInput else { return nil }
        let project = self.project
        let providers = AppServices.pluginEffectProviders
        let image = await Task.detached(priority: .userInitiated) {
            Self.renderThumbnailMakerPreview(project: project, time: input.time, spec: input.spec, pluginEffectProviders: providers)
        }.value
        return Task.isCancelled ? nil : image
    }

    /// シート用のプレビュー(同期版。テスト・確認用。シートの body からは呼ばない)。
    func thumbnailMakerPreview() -> CGImage? {
        guard let input = thumbnailMakerPreviewInput else { return nil }
        return Self.renderThumbnailMakerPreview(project: project, time: input.time, spec: input.spec, pluginEffectProviders: AppServices.pluginEffectProviders)
    }

    func chooseAndExportMadeThumbnail() {
        guard let s = thumbnailMaker, canExport else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = UTType(filenameExtension: s.format.fileExtension).map { [$0] } ?? StillFormat.contentTypes
        panel.nameFieldStringValue = documentName + "_thumbnail." + s.format.fileExtension
        panel.canCreateDirectories = true
        panel.title = L10n.t("サムネイルを書き出す")
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                if await self.exportMadeThumbnailInBackground(to: url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// シートの設定どおりに `url` へ書く(背景で実行し、完了後に状態へ反映)。書けたらシートを閉じる。
    func exportMadeThumbnailInBackground(to url: URL) async -> Bool {
        guard canExport, let s = thumbnailMaker else { return false }
        let format = StillFormat(pathExtension: url.pathExtension) ?? s.format
        let project = self.project, t = clampedThumbnailTime(s.time), spec = s.spec
        let providers = AppServices.pluginEffectProviders
        busyMessage = "サムネイルを書き出しています…"
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
            Result { try ThumbnailMaker.write(project: project, at: t, spec: spec, format: format, to: url, pluginEffectProviders: providers) }
        }.value
        busyMessage = nil
        switch result {
        case .success:
            statusText = "サムネイル（\(s.size.width)×\(s.size.height)）を \(url.lastPathComponent) に書き出しました"
            thumbnailMaker = nil
            return true
        case .failure(let error):
            statusText = "サムネイルの書き出しに失敗しました"
            errorTitle = "書き出せませんでした"
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// シートの設定どおりに `url` へ書く(形式は拡張子、未知なら選んだ形式)。書けたらシートを閉じる。
    @discardableResult
    func exportMadeThumbnail(to url: URL) -> Bool {
        guard canExport, let s = thumbnailMaker else { return false }
        let format = StillFormat(pathExtension: url.pathExtension) ?? s.format
        do {
            try ThumbnailMaker.write(project: project, at: clampedThumbnailTime(s.time), spec: s.spec, format: format, to: url, pluginEffectProviders: AppServices.pluginEffectProviders)
            statusText = "サムネイル（\(s.size.width)×\(s.size.height)）を \(url.lastPathComponent) に書き出しました"
            thumbnailMaker = nil
            return true
        } catch {
            statusText = "サムネイルの書き出しに失敗しました"
            errorTitle = "書き出せませんでした"
            errorMessage = error.localizedDescription
            return false
        }
    }
}
