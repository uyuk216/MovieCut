import SwiftUI
import MovieCutCore

/// 項目表(MenuItemSpec)を SwiftUI のメニュー項目にする。ラジオは Toggle(✓)で表す。
struct MenuItemView: View {
    let spec: MenuItemSpec
    let perform: (MenuCommand) -> Void

    /// 項目表の値に、ユーザーの上書き(ショートカット一覧の画面で変更)を重ねた実効のショートカット。
    private var effectiveShortcut: MenuShortcut? {
        ShortcutStore.shared.menuOverride(for: ShortcutStore.id(for: spec.command)) ?? spec.shortcut
    }

    /// 使えないときの理由(ツールチップ)。有効なら nil。
    private var reason: String? { AppMenuSpec.disabledReason(for: spec, state: ActiveDocument.shared.state) }

    var body: some View {
        if let checked = spec.checked {
            Toggle(spec.localizedTitle, isOn: Binding(get: { checked }, set: { _ in perform(spec.command) }))
                .keyboardShortcut(effectiveShortcut?.keyboardShortcut)
                .disabled(!spec.enabled)
                .help(reason.map(L10n.t) ?? "")
        } else {
            Button(spec.localizedTitle) { perform(spec.command) }
                .keyboardShortcut(effectiveShortcut?.keyboardShortcut)
                .disabled(!spec.enabled)
                .help(reason.map(L10n.t) ?? "")
        }
    }
}

/// メニューの中身を作る View。前面のドキュメント(ActiveDocument)の状態が変わると描き直される。
/// (Commands 自身の @ObservedObject は更新が届かないので、中身を View にして観察する。)
struct MenuSection<Content: View>: View {
    @ObservedObject var active = ActiveDocument.shared
    @ViewBuilder let content: (MenuState, @escaping (MenuCommand) -> Void) -> Content

    var body: some View {
        let _ = DebugHooks.trace("MenuSection body hasDocument=\(active.state.hasDocument)")
        content(active.state) { c in AppMenu.perform(c, model: ActiveDocument.shared.model) }
    }
}

private func items(_ list: [MenuItemSpec], _ run: @escaping (MenuCommand) -> Void) -> some View {
    ForEach(Array(list.enumerated()), id: \.offset) { _, s in MenuItemView(spec: s, perform: run) }
}

/// メニューバー。前面のドキュメントの ProjectModel(ActiveDocument)を操作する。
struct AppCommands: Commands {
    var body: some Commands {
        // アプリメニュー
        CommandGroup(replacing: .appInfo) {
            MenuSection { _, run in
                MenuItemView(spec: AppMenuSpec.about, perform: run)
                if AppUpdater.isAvailable { MenuItemView(spec: AppMenuSpec.checkForUpdates, perform: run) }
            }
        }
        CommandGroup(replacing: .appSettings) {
            MenuSection { s, run in MenuItemView(spec: AppMenuSpec.settings(s), perform: run) }
        }

        // ファイル(⌘P のプリントは使わない。その場所に素材追加などを置く)
        CommandGroup(replacing: .printItem) {
            MenuSection { s, run in
                items(AppMenuSpec.file(s), run)
                MenuItemView(spec: AppMenuSpec.otioImport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.ymmpImport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.edlImport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.exoImport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.subtitleImport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.mediaRelink(s), perform: run)
                MenuItemView(spec: AppMenuSpec.unusedMediaItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.restoreVersionItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.packageSave(s), perform: run)
                MenuItemView(spec: AppMenuSpec.addSubtitle(s), perform: run)
                Divider()
                Menu(L10n.t("最近使った項目")) {
                    if s.recentItems.isEmpty {
                        Text(L10n.t("履歴はありません"))
                    } else {
                        items(AppMenuSpec.recentItems(s), run)
                    }
                    Divider()
                    MenuItemView(spec: AppMenuSpec.recentClear(s), perform: run)
                }
                MenuItemView(spec: AppMenuSpec.welcomeToggle(s), perform: run)
                Divider()
                MenuItemView(spec: AppMenuSpec.templateSave(s), perform: run)
                Menu(L10n.t("テンプレートから新規作成")) {
                    if s.templateNames.isEmpty {
                        Text(L10n.t("テンプレートはありません"))
                    } else {
                        items(AppMenuSpec.templateNewItems(s), run)
                    }
                }
                Divider()
                MenuItemView(spec: AppMenuSpec.aiScript(s), perform: run)
                MenuItemView(spec: AppMenuSpec.aiSettings(s), perform: run)
                MenuItemView(spec: AppMenuSpec.textGenerationSettingsItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.imageGenerationSettingsItem(s), perform: run)
            }
        }

        // 編集(分割・削除などクリップの操作はクリップメニューへ移した)
        CommandGroup(after: .pasteboard) {
            MenuSection { s, run in
                Divider()
                items(AppMenuSpec.clipboardItems(s), run)
                Divider()
                MenuItemView(spec: AppMenuSpec.findReplace(s), perform: run)
                Divider()
                items(AppMenuSpec.editAdd(s), run)
            }
        }

        // クリップ / 再生 / 移動 / 出力。SwiftUI は CommandMenu を「表示」の後ろへ置くので、順番は MenuOrder が起動後に直す。
        CommandMenu(L10n.t("クリップ")) {
            MenuSection { s, run in
                let groups = AppMenuSpec.clipMenu(s)
                ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
                    if i > 0 { Divider() }
                    items(g, run)
                }
                Divider()
                Menu(L10n.t("図形を追加")) { items(AppMenuSpec.shapeItems(s), run) }
                Menu(L10n.t("スタンプを追加")) { items(AppMenuSpec.stampItems(s), run) }
                Divider()
                Menu(L10n.t("マルチカメラ")) { items(AppMenuSpec.multicamItems(s), run) }
                Divider()
                Menu(L10n.t("レイヤー")) {
                    items(AppMenuSpec.layerItems(s), run)
                    items([AppMenuSpec.layerDeleteItem(s)], run)
                    Divider()
                    items(AppMenuSpec.layerHeightItems(s), run)
                }
                Divider()
                Menu(L10n.t("キーフレーム")) { items(AppMenuSpec.keyframeItems(s), run) }
                Menu(L10n.t("アニメーション")) { items(AppMenuSpec.animationItems(s), run) }
                Menu(L10n.t("ビートでアニメーション")) { items(AppMenuSpec.beatKeyframeItems(s), run) }
                Menu(L10n.t("ビートでカット")) { items(AppMenuSpec.beatCutItems(s), run) }
                Menu(L10n.t("画面分割")) {
                    let all = AppMenuSpec.splitLayoutItems(s)
                    items(Array(all.prefix(SplitPreset.allCases.count)), run)
                    Divider()
                    items(Array(all.suffix(SplitPreset.allCases.count)), run)
                }
                Menu(L10n.t("配置")) { items(AppMenuSpec.pipItems(s), run) }
                Divider()
                Menu(L10n.t("トランジション")) {
                    Menu(L10n.t("開始")) { items(AppMenuSpec.transitionKindItems(s, edge: .in), run) }
                    Menu(L10n.t("終了")) { items(AppMenuSpec.transitionKindItems(s, edge: .out), run) }
                    Divider()
                    items(AppMenuSpec.transitionActions(s), run)
                }
                items(AppMenuSpec.transitionQuick(s), run)
                Divider()
                Menu(L10n.t("速度")) {
                    items(AppMenuSpec.speedItems(s), run)
                    Divider()
                    MenuItemView(spec: AppMenuSpec.freezeFrameItem(s), perform: run)
                }
                MenuItemView(spec: AppMenuSpec.freezeFrameItem(s), perform: run)
                Divider()
                Menu(L10n.t("音声")) { items(AppMenuSpec.audioItems(s), run) }
                MenuItemView(spec: AppMenuSpec.sceneSplitItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.silenceCutItem(s), perform: run)
                items(AppMenuSpec.rangeDeleteItems(s), run)
                MenuItemView(spec: AppMenuSpec.audioAutoSyncItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.beatMarkersItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.scaleDuplicateItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.beatPlaceItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.intervalPlaceItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.sequencePlaceItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.imageCropItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.videoCropItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.remixItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.fillerCutItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.transcriptEditItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.speakerDiarizationItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.dictionaryItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.scriptTableItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.dialogueSuggestionsItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.aiRoughCutItem(s), perform: run)
                Divider()
                MenuItemView(spec: AppMenuSpec.saveItemTemplateItem(s), perform: run)
                Menu(L10n.t("アイテムテンプレートを適用")) { items(AppMenuSpec.itemTemplateApplyItems(s), run) }
                Menu(L10n.t("テンプレートからクリップを作成")) { items(AppMenuSpec.itemTemplateCreateItems(s), run) }
                Divider()
                Menu(L10n.t("テキスト")) {
                    Menu(L10n.t("スタイルを適用")) { items(AppMenuSpec.textStyleItems(s), run) }
                    Menu(L10n.t("スタイルを一括適用")) { items(AppMenuSpec.textStyleAllItems(s), run) }
                    Menu(L10n.t("文字アニメーション")) { items(AppMenuSpec.textAnimItems(s), run) }
                    MenuItemView(spec: AppMenuSpec.textVerticalItem(s), perform: run)
                    MenuItemView(spec: AppMenuSpec.textPerCharItem(s), perform: run)
                    MenuItemView(spec: AppMenuSpec.textCounterItem(s), perform: run)
                }
                Divider()
                Menu(L10n.t("エフェクト")) {
                    items(AppMenuSpec.effectKindItems(s), run)
                    if !s.pluginEffectDescriptors.isEmpty {
                        Divider()
                        items(AppMenuSpec.pluginEffectItems(s), run)
                    }
                    Divider()
                    Menu(L10n.t("プリセット")) { items(AppMenuSpec.effectPresetItems(s), run) }
                    Divider()
                    items(AppMenuSpec.effectActions(s), run)
                    Divider()
                    items(AppMenuSpec.faceBlurItems(s), run)
                }
                MenuItemView(spec: AppMenuSpec.lutLoadItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.colorTransferItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.autoWhiteBalanceItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.autoColorItem(s), perform: run)
                items(AppMenuSpec.cutoutItems(s), run)
            }
        }

        CommandMenu(L10n.t("再生")) {
            MenuSection { s, run in
                items(AppMenuSpec.playback(s), run)
                Menu(L10n.t("反復再生の幅")) { items(AppMenuSpec.trimLoopWidthItems(s), run) }
            }
        }

        CommandMenu(L10n.t("移動")) {
            MenuSection { s, run in
                items(AppMenuSpec.gotoEnds(s), run)
                Divider()
                items(AppMenuSpec.gotoNeighbours(s), run)
                Divider()
                MenuItemView(spec: AppMenuSpec.gotoTime(s), perform: run)
                Divider()
                items(AppMenuSpec.markerItems(s), run)
                Menu(L10n.t("マーカーの色")) { items(AppMenuSpec.markerColorItems(s), run) }
                Menu(L10n.t("マーカー一覧")) {
                    if s.markers.isEmpty {
                        Text(L10n.t("マーカーはありません"))
                    } else {
                        items(AppMenuSpec.markerList(s), run)
                    }
                }
                Divider()
                items(AppMenuSpec.reviewCommentItems(s), run)
                Menu(L10n.t("レビューコメント")) {
                    if s.reviewComments.isEmpty {
                        Text(L10n.t("レビューコメントはありません"))
                    } else {
                        items(AppMenuSpec.reviewCommentList(s), run)
                    }
                }
            }
        }

        // 出力(解像度・FPS・書き出し形式・背景色・動画の設定・書き出し)
        CommandMenu(L10n.t("出力")) {
            MenuSection { s, run in
                Menu(L10n.t("解像度")) {
                    items(AppMenuSpec.resolutions(s), run)
                    Divider()
                    if !AppMenuSpec.recentResolutions(s).isEmpty {
                        Text(L10n.t("最近使ったカスタム"))
                        items(AppMenuSpec.recentResolutions(s), run)
                        Divider()
                    }
                    MenuItemView(spec: AppMenuSpec.customResolution(s), perform: run)
                    MenuItemView(spec: AppMenuSpec.swapResolution(s), perform: run)
                }
                Menu(L10n.t("FPS")) {
                    items(AppMenuSpec.fpsItems(s), run)
                    Divider()
                    if !AppMenuSpec.recentFpsItems(s).isEmpty {
                        Text(L10n.t("最近使ったカスタム"))
                        items(AppMenuSpec.recentFpsItems(s), run)
                        Divider()
                    }
                    MenuItemView(spec: AppMenuSpec.customFps(s), perform: run)
                }
                Menu(L10n.t("書き出し形式")) { items(AppMenuSpec.codecItems(s), run) }
                Menu(L10n.t("背景色")) { items(AppMenuSpec.backgroundItems(s), run) }
                Divider()
                MenuItemView(spec: AppMenuSpec.videoSettings(s), perform: run)
                Divider()
                MenuItemView(spec: AppMenuSpec.exportCurrent(s), perform: run)
                Menu(L10n.t("書き出しプリセット")) {
                    items(AppMenuSpec.exportPresets(s, custom: CustomExportPresetCache.presets), run)
                    Divider()
                    MenuItemView(spec: AppMenuSpec.saveCustomPreset(s), perform: run)
                }
                Divider()
                items(AppMenuSpec.exportQueueItems(s), run)
                Divider()
                MenuItemView(spec: AppMenuSpec.makeProxies(s), perform: run)
                MenuItemView(spec: AppMenuSpec.manageProxiesItem(s), perform: run)
                Divider()
                items(AppMenuSpec.rangeItems(s), run)
                Divider()
                items(AppMenuSpec.imageExportItems(s), run)
                Divider()
                MenuItemView(spec: AppMenuSpec.gifExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.apngExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.ymmpExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.webVideoExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.pngWavExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.stemExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.exoExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.fcpXmlExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.edlExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.otioExport(s), perform: run)
                Menu(L10n.t("プラグイン形式で書き出す")) {
                    if s.pluginExportFormats.isEmpty {
                        Text(L10n.t("プラグイン形式はありません"))
                    } else {
                        items(AppMenuSpec.pluginExportItems(s), run)
                    }
                }
                Divider()
                MenuItemView(spec: AppMenuSpec.loudnessItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.trackMixerItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.clipListItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.noteListItem(s), perform: run)
                items(AppMenuSpec.scriptStoryboardItems(s), run)
                items(AppMenuSpec.scriptCSVItems(s), run)
                Divider()
                MenuItemView(spec: AppMenuSpec.subtitleExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.subtitleTranslate(s), perform: run)
                MenuItemView(spec: AppMenuSpec.subtitleGenerate(s), perform: run)
                MenuItemView(spec: AppMenuSpec.transcribeSubtitles(s), perform: run)
                MenuItemView(spec: AppMenuSpec.transcribeWhisperSubtitles(s), perform: run)
                MenuItemView(spec: AppMenuSpec.transcribeExport(s), perform: run)
                MenuItemView(spec: AppMenuSpec.transcribeExportWhisper(s), perform: run)
                MenuItemView(spec: AppMenuSpec.mediaSearchItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.chapterCopy(s), perform: run)
                Menu(L10n.t("チャプターを色でコピー")) { items(AppMenuSpec.chapterColorItems(s), run) }
                MenuItemView(spec: AppMenuSpec.aiChapters(s), perform: run)
                MenuItemView(spec: AppMenuSpec.aiTitles(s), perform: run)
            }
        }

        // 表示
        CommandGroup(before: .toolbar) {
            MenuSection { s, run in
                items(AppMenuSpec.zoom(s), run)
                Divider()
                Menu(L10n.t("パネル")) { items(AppMenuSpec.dockPanels(s), run) }
                Menu(L10n.t("レイアウト")) { items(AppMenuSpec.dockLayouts(s), run) }
                Divider()
                Menu(L10n.t("プレビューの背景")) { items(AppMenuSpec.previewBackgroundItems(s), run) }
                Menu(L10n.t("プレビュー画質")) { items(AppMenuSpec.previewTierItems(s), run) }
                MenuItemView(spec: AppMenuSpec.previewGuidesVisibilityItem(s), perform: run)
                Menu(L10n.t("ガイド線")) { items(AppMenuSpec.guideItems(s), run) }
                MenuItemView(spec: AppMenuSpec.matchGuideItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.matchGuideVisibilityItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.matchGuideImageItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.previewSnapItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.previewProxy(s), perform: run)
                MenuItemView(spec: AppMenuSpec.proxyAutoCreateItem(s), perform: run)
                Divider()
                MenuItemView(spec: AppMenuSpec.scopeItem(s), perform: run)
                MenuItemView(spec: AppMenuSpec.scopePanelItem(s), perform: run)
                Divider()
            }
        }

        CommandGroup(after: .toolbar) {
            MenuSection { s, run in MenuItemView(spec: AppMenuSpec.fullScreen(s), perform: run) }
        }

        // ヘルプ
        CommandGroup(replacing: .help) {
            MenuSection { _, run in
                ForEach(Array(AppMenuSpec.help.enumerated()), id: \.offset) { i, g in
                    if i > 0 { Divider() }
                    items(g, run)
                }
            }
        }
    }
}
