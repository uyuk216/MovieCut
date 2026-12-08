import Foundation
import AppKit
import UniformTypeIdentifiers
import MovieCutCore

/// 一度だけ出すお知らせの入れ物(キーごとに最初の 1 回だけ true を返す)。
final class OneTimeNotices {
    private var shown = Set<String>()
    func claim(_ key: String) -> Bool { shown.insert(key).inserted }
}

/// 声を作ったときに、AquesTalkPlayer の代わりに say(Kyoko)を使ったかを知らせる。
protocol VoiceFallbackReporting: AnyObject {
    var didUseFallback: Bool { get }
}

extension RealVoiceProvider: VoiceFallbackReporting {
    var didUseFallback: Bool { enginesUsed.contains("say") }
}

extension PluginVoiceRoutingProvider: VoiceFallbackReporting {
    var didUseFallback: Bool {
        if (fallbackProvider as? VoiceFallbackReporting)?.didUseFallback ?? false { return true }
        // AquesTalk プラグイン経由で合成した場合は内蔵の記録が残らないので、読み込み済みのプラグイン側の記録も見る。
        guard host.isLoaded(pluginID: AquesTalkPlugin.manifest.id),
              let provider = try? host.voiceProviderIfAvailable(forEngine: "aquestalk"),
              let aq = provider as? AquesTalkPluginProvider else { return false }
        return aq.enginesUsed.contains("say")
    }
}

/// メニュー(M5)とツールバーが共有する操作。ロジックはここに 1 つだけ置く。
extension ProjectModel {
    static let kyokoWarning = "AquesTalkPlayer が見つからないので、macOS の Kyoko で代わりに読み上げます。"

    /// 書き出せる状態か(編集中でなく、中身がある)。
    var canExport: Bool { !isLocked && project.endTime > 0 }

    /// 設定ウィンドウ(アプリ全体の設定+前面プロジェクトの動画設定)を開く。独立ウィンドウなのでロック中でも開ける。
    func openSettings() { SettingsWindowController.show() }

    /// 「現在の設定で書き出す…」/ 書き出しプリセット: 保存パネルで場所を選び、書き出し、終わったら Finder で見せる。
    /// プリセットはプロジェクトの写しに当てるので、ドキュメントは変わらない。保存パネルの提案名は `<書類名>-<プリセット>.mp4|.m4a`。
    func chooseAndExport(preset: ExportPreset? = nil, spec: ExportSpec? = nil) {
        guard canExport else { return }
        // 欠けている素材があれば、保存パネルを出す前に止める
        if reportMissingMediaForExport() { return }
        let initial: ExportChoice = spec.map { .custom($0) } ?? preset.map { .builtin($0) } ?? .current
        let customs = CustomExportPresetCache.presets.map(\.spec)
        let options = ExportPanelOptions(documentName: documentName, initial: initial, custom: customs, projectCodec: project.codec, projectContainer: project.container)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [options.contentType(for: initial)]
        panel.nameFieldStringValue = exportSuggestedName(preset: preset, spec: spec)
        panel.canCreateDirectories = true
        panel.title = initial.spec.map { "書き出し — \($0.name)" } ?? (OutputPlan.isProRes(project.codec) ? "\(OutputPlan.codecLabel(project.codec)) 書き出し" : "\(project.container.title) 書き出し")
        options.panel = panel
        // 範囲があるときは「範囲だけ書き出す」(最初からオン)。
        let range = project.exportRange
        var rangeBox: NSButton?
        if range != nil {
            let box = NSButton(checkboxWithTitle: String(format: L10n.t("範囲だけ書き出す(%.2f〜%.2f 秒)"), range!.start, range!.end), target: nil, action: nil)
            box.state = .on
            box.setAccessibilityIdentifier("export-range-only")
            rangeBox = box
        }
        panel.accessoryView = options.accessoryView(rangeBox: rangeBox)
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            let useRange = rangeBox?.state == .on ? range : nil
            let choice = options.selectedChoice
            let bitrate = options.selectedBitrate
            let loudness = options.selectedLoudness
            let subtitleEmbed = options.selectedSubtitleEmbed
            // 音声チャンネルも保存パネル内の一時選択のみ(ラウドネス・字幕埋め込みと同じく、プロジェクトには保存しない)
            let audioChannels = options.selectedAudioChannels
            let container = options.containerOverride
            Task { @MainActor in
                if case .success(let u) = await self.runExport(to: url, preset: choice.preset, spec: choice.spec, bitrateMbps: bitrate, range: useRange, loudness: loudness, subtitleEmbed: subtitleEmbed, audioChannels: audioChannels, container: container) {
                    NSWorkspace.shared.activateFileViewerSelecting([u])
                }
            }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// 現在の設定(解像度・コーデック・fps)を名前を付けて保存したプリセットにする。同じ名前は置き換える。
    func saveCurrentAsCustomPreset() {
        guard !isLocked else { return }
        let alert = NSAlert()
        alert.messageText = L10n.t("プリセットとして保存")
        alert.informativeText = String(format: L10n.t("%d×%d · %@ · %@ fps を、名前を付けて保存します。"), project.width, project.height, project.codec == "hevc" ? "HEVC" : "H.264", FrameRate.label(project.fps))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = L10n.t("例: 縦動画 8 Mbps")
        alert.accessoryView = field
        alert.addButton(withTitle: L10n.t("保存"))
        alert.addButton(withTitle: L10n.t("キャンセル"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CustomExportPreset.isValidName(name) else {
            errorTitle = "プリセットを保存できません"; errorMessage = "名前は 1〜40 文字で、/ : \\ は使えません。組み込みと同じ名前も使えません。"
            return
        }
        guard CustomExportPreset.isValidSide(project.width), CustomExportPreset.isValidSide(project.height) else {
            errorTitle = "プリセットを保存できません"; errorMessage = "解像度が保存できる範囲(16〜7680 の偶数)ではありません。"
            return
        }
        let url = CustomExportPresetStore.defaultURL()
        let current = CustomExportPresetStore.load(from: url)
        let preset = CustomExportPreset(name: name, width: project.width, height: project.height, codec: OutputPlan.isProRes(project.codec) ? project.codec : (project.codec == "hevc" ? "hevc" : "h264"), fps: project.fps)
        guard let merged = CustomExportPresetStore.upserting(preset, into: current), let url else {
            errorTitle = "プリセットを保存できません"; errorMessage = "保存できるプリセットは \(CustomExportPreset.maxCount) 件までです。"
            return
        }
        defer { CustomExportPresetCache.invalidate() }   // 保存の成否にかかわらず、次に見るときは読み直す
        do { try CustomExportPresetStore.save(merged, to: url) } catch {
            errorTitle = "プリセットを保存できません"; errorMessage = error.localizedDescription
        }
    }

    /// 保存パネルが最初に出す名前。
    func exportSuggestedName(preset: ExportPreset?, spec: ExportSpec? = nil) -> String {
        (spec ?? preset?.spec)?.suggestedFileName(documentName: documentName) ?? documentName + "." + OutputPlan.fileExtension(forCodec: project.codec, container: project.container)
    }

    /// フレームレート(メニューの定番・最近使ったカスタム・シート)。1〜240 の範囲外は断る。Undo は 1 回。
    /// 検証を通った値なら true(いまと同じ値で何も変えなかった場合も true)。弾かれた・ロック中は false。
    @discardableResult
    func setFps(_ fps: Double) -> Bool {
        guard !isLocked else { return false }
        switch FrameRateInput.validated(fps) {
        case .failure(let e):
            errorTitle = "フレームレートを変えられません"; errorMessage = e.message
            return false
        case .success(let v):
            guard !FrameRate.same(v, project.fps) else { return true }
            edit("FPS の変更") { $0.fps = v }
            return true
        }
    }

    /// 「フレームレートを入力」シートの適用。定番でないレートは「最近使ったカスタム」に残す。
    func applyCustomFps(_ fps: Double) {
        guard !isLocked else { return }
        if setFps(fps) { rememberCustomFps(fps) }
    }

    func rememberCustomFps(_ fps: Double) {
        if !FrameRate.presets.contains(where: { FrameRate.same($0, fps) }) { RecentCustoms.frameRates().addRate(fps) }
        ActiveDocument.shared.refresh()
    }

    func openFpsSheet() { if !isLocked { showFpsSheet = true } }

    /// 書き出し形式(メニューの H.264 / HEVC / ProRes 各種)。Undo できる。
    func setCodec(_ codec: String) {
        guard ["h264", "hevc"].contains(codec) || OutputPlan.isProRes(codec), !isLocked else { return }
        edit("書き出し形式の変更") { $0.codec = codec }
    }

    /// 背景色(メニューの黒 / 白 / 緑 / 透明)。Undo できる。
    func setBackground(_ hex: String) {
        guard !isLocked else { return }
        edit("背景色の変更") { $0.bg = hex }
    }

    /// タイムラインの拡大・縮小(factor 倍。範囲内に収める)。
    func zoomTimeline(by factor: Double) {
        pps = TimelineLayout.clampPps(pps * factor)
    }

    /// ファイルの存在に依る写し(欠け素材・台本の表情画像・存在確認の短期記憶)を捨てる。
    /// 外部での変更(ファイルを戻す・ドライブの接続・画像の追加)は編集を伴わないので、アプリが前面に戻ったときに呼ぶ(BC11-02/03)。
    /// メニュー状態の作り直しは次回に委ねる。
    func invalidateExistenceCaches() {
        existsMemo.removeAll()
        missingMediaCache = nil
        scriptMissingCache = nil
    }

    /// 台本で使われている表情タグのうち、表情の画像が無いもの(「キャラ名: 表情名」)。台本欄の下に赤く出す。
    /// 画面の再評価のたびにファイルを確認しないよう、台本かプロジェクトが変わったときだけ計算し直す(BC11-03)。
    var scriptMissingExpressions: [String] {
        if let c = scriptMissingCache, c.project == projectRevision, c.script == scriptRevision { return c.value }
        let v = CharacterPartCheck.missingInScript(scriptText, characters: project.characters) { [existsMemo] in existsMemo.exists($0) }
        scriptMissingCache = (projectRevision, scriptRevision, v)
        return v
    }

    /// 欠けた素材があるか。メニューの状態計算(再生中は毎 tick 走る)から読むので、
    /// プロジェクトが変わったとき(`projectRevision` が進んだとき)だけ計算し直す(BC11-02)。
    var hasMissingMedia: Bool {
        if let c = missingMediaCache, c.revision == projectRevision { return c.value }
        let v = !MissingMedia.find(in: project, exists: { [existsMemo] in existsMemo.exists($0) }).isEmpty
        missingMediaCache = (projectRevision, v)
        return v
    }

    /// 「台本から音声を作る」: 左の台本欄の文字から作る。空なら案内だけ出す。
    func generateVoicesFromScript() async {
        guard !isLocked else { return }
        if scriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            statusText = "左の台本欄にセリフを書いてください"
            return
        }
        await generateVoices(from: scriptText)
    }

    /// AquesTalkPlayer の代わりに Kyoko を使ったら、この起動中に 1 回だけ知らせる。
    func noteFallbackIfUsed(_ provider: VoiceProvider) {
        guard let r = provider as? VoiceFallbackReporting, r.didUseFallback,
              (notices ?? AppServices.notices).claim("kyoko-fallback") else { return }
        errorTitle = "ゆっくり音声について"
        errorMessage = Self.kyokoWarning
    }
}

/// メニューと設定に出す「書き出しプリセット(自分で保存したもの)」。ファイルを読むのは最初の 1 回と、保存・取り込みで変わったあとだけ
/// (メニュー構築や画面の再描画のたびにファイルを読まない)。
enum CustomExportPresetCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: [CustomExportPreset]?
    /// 読み込み口(テストで差し替える。通常は保存ファイルを読む)。
    nonisolated(unsafe) static var loader: () -> [CustomExportPreset] = { CustomExportPresetStore.load(from: CustomExportPresetStore.defaultURL()) }
    /// どのスレッドからでも読める(メニューの組み立ては MainActor の外でも走る)。
    static var presets: [CustomExportPreset] {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let list = loader()
        cached = list
        return list
    }
    static func invalidate() { lock.lock(); cached = nil; lock.unlock() }
}
