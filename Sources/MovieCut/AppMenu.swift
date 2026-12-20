import SwiftUI
import MovieCutCore

/// メニューバーの項目が呼ぶ操作(ツールバーと同じモデルの関数に行き着く)。
enum MenuCommand: Hashable {
    case about, settings, videoSettings
    case checkForUpdates
    // ヘルプ ▸ システムレポートを書き出す…(診断情報の zip。ショートカットは持たない)
    case systemReport
    case addMedia, screenRecord, captureRecord, importPSD, importSVG, importMIDI, importImageSequence, importRigFolder, importRigPSD, export, exportPreset(ExportPreset), exportCustomPreset(String), saveCustomPreset, importFcpXml, importPrproj, importOtio, importYmmp, importEdl, importExo
    // 字幕(B3)とチャプター
    case importSubtitles, exportSubtitles, generateSubtitles, copyChapters, copyChaptersColor(MarkerColor)
    // 字幕を AI で翻訳して SRT に書き出す(ショートカットは持たない)
    case translateSubtitles
    // クリップ ▸ ロール編集… / スリップ編集…(シートでコマ数を指定。ショートカットは持たない)
    case rollEdit, slipEdit
    // クリップ ▸ スライド編集… / J/Lカット…(シートでコマ数を指定。ショートカットは持たない)
    case slideEdit, splitEdit
    // クリップ ▸ リップルトリム(頭 / 尻を再生位置へ。後ろを詰める)と、その対象を全レイヤーにする設定(ショートカットは持たない)
    case rippleTrimHead, rippleTrimTail, rippleAllLayersToggle
    // クリップ ▸ マルチカメラ: 作る… / 切替…(シート)/ 再生位置からアングル N(0 始まりの番号)に切り替える(ショートカットは持たない。1〜9 のキーは切替シートの中だけ)
    case multicamCreate, multicamSwitch, multicamCut(Int)
    // 音声から字幕を作る(オンデバイスの音声認識。選んでいるクリップ)
    case transcribeSubtitles
    // 音声から字幕を作る(Whisper。外部の whisper.cpp を使う第 2 のエンジン)
    case transcribeWhisper
    // 文字起こしを書き出す(txt / srt。Apple・Whisper の 2 種。字幕レイヤーへ入れるかは確認で聞く。ショートカットなし)
    case transcribeExport, transcribeExportWhisper
    // 素材の内容を検索(メディアインテリジェンス検索 第 1 段。文字起こし文で素材を横断検索。ショートカットなし)
    case mediaSearch
    // 素材(欠落の再指定)
    case relinkMedia
    // ファイル ▸ 未使用の素材…(ショートカットは持たない)
    case unusedMedia
    case restoreVersion
    case packageSave
    case addFont
    case addSubtitle
    // クリップ ▸ 立ち絵を追加…(シート)/ 立ち絵クリップを声の長さに合わせる(ショートカットは持たない)
    case addTachie, fitTachieToVoice
    case removeBackground
    case imageChroma
    // 範囲ループ再生(再生メニュー)
    case toggleRangeLoop
    // トリム点 / 選択クリップの反復再生と、前後の幅(秒。0.5 / 1 / 2)
    case toggleTrimLoop, toggleClipLoop
    case trimLoopWidth(Double)
    // 再生 ▸ 重なったクリップの音だけ試聴(オン/オフ)・次のクリップへ(ショートカットは持たない)
    case toggleAudition, cycleAudition
    // クリップ ▸ 音声の作り直しで後続を詰める(アプリの設定のオン/オフ。ショートカットなし)
    case toggleVoiceRipple
    case aiScript, aiChapters, aiTitles, aiRewrite, aiSettings
    // AIテキスト生成(W3-08)と話者分離(W3-27。ショートカットは持たない)
    case dialogueSuggestions, textGenerationSettings, speakerDiarization
    // AIラフカット(第 1 版。ショートカットは持たない)
    case aiRoughCut
    // 生成メディア(API): 画像生成の直接連携とその設定(ショートカットは持たない)
    case generateImageAPI, imageGenerationSettings
    // 生成メディア(API) W5-4: 動画/効果音/音楽/サウンドスケープ生成と生成延長(ショートカットは持たない)
    case generateVideoAPI, generateAudioAPI, generateMusicAPI, generateSoundscapeAPI, generativeExtend
    // 書き出し範囲(イン / アウト / 解除)と、静止画・連番画像の書き出し
    case rangeIn, rangeOut, rangeClear, exportStill, exportSequence
    // 書き出し範囲の中身を全レイヤーから削除(リップルは後ろを詰める)
    case rangeDelete, rangeRippleDelete
    // 範囲選択(ルーラーの ⌥ ドラッグ)内のクリップを選ぶ / 選択を解除する
    case selectClipsInRange, clearRangeSelection
    // タイムラインの問い合わせ: 前後の空白(黒穴)へ・再生位置のクリップを選ぶ・短いクリップを選ぶ・選んだ範囲を書き出し範囲に
    case prevGap, nextGap, selectClipAtPlayhead, cycleOverlapping, selectShortClips, rangeFromSelection, speechShare
    // 選んだクリップの元素材の使用範囲(ソースの使用範囲)を表示し、その頭へ移す
    case sourceUsage
    // 出力 ▸ 使用クリップ一覧…(表・TSV コピー・CSV 書き出し。ショートカットは持たない)
    case clipList
    // 出力 ▸ 台本を書き出す(声のセリフを「名前: セリフ」で)/ 絵コンテを書き出す(代表フレームの PNG)。ショートカットなし
    case exportScript, exportStoryboard
    // 出力 ▸ 注記一覧…(注記のあるクリップの表・テキストと CSV。ショートカットは持たない)
    case noteList
    // 出力 ▸ サムネイル画像を書き出す…(1280×720。ショートカットは持たない)
    case exportThumbnail
    // 出力 ▸ サムネイル候補を書き出す…(点数の高いコマを 5 枚。ショートカットは持たない)
    case exportThumbnailCandidates
    // 第5波: クリップ ▸ マッチフレーム / 素材を挿入・上書き… / 自動色補正(ショートカットは持たない)
    case matchFrame, sourceEdit, autoColor
    case makeThumbnail
    // 出力 ▸ GIFとして書き出す…(ショートカットは持たない)
    case exportGIF, exportAPNG
    // 出力 ▸ YMM4形式(.ymmp)で書き出す… / WebM・AV1・WebPで書き出す…(ショートカットは持たない)
    case exportYmmp, exportWebVideo
    // 出力 ▸ 連番PNG+WAVで書き出す… / exo形式(.exo)で書き出す…(ショートカットは持たない)
    case exportPngWav, exportExo, exportStems
    // 出力 ▸ FCP XML形式(.xml)で書き出す… / EDL形式(.edl)で書き出す…(ショートカットは持たない)
    case exportFcpXml, exportEdl, exportOtio
    // 出力 ▸ プラグイン形式で書き出す ▸ 形式(形式識別子。F-1 配線。ショートカットは持たない)
    case exportPluginFormat(String)
    // 出力 ▸ 書き出しキュー(今の設定の MP4 を積む / キューを表示)と、ファイル ▸ 素材ブラウザ(ショートカットは持たない)
    case queueExport, showExportQueue, audioLibrary
    // 出力 ▸ ラウドネスを測る…、表示 ▸ スコープ…(ショートカットは持たない)
    case measureLoudness, showScopes, toggleScopePanel
    // 位置合わせガイド（マッチカット支援、仕様 06）: シートを開く / プレビュー表示の切り替え
    case matchGuideSheet, matchGuideVisibilityToggle, matchGuideImageToggle
    // 擬似カメラロール（仕様 07）: シートを開く
    case pseudoCameraSheet
    // 出力 ▸ トラックミキサー…(レイヤーごとの音量・パン・ミュート・ソロ。ショートカットは持たない)
    case trackMixer
    // ファイル ▸ プロジェクトテンプレート(テンプレートとして保存 / テンプレートから新規作成。ショートカットは持たない)
    case saveTemplate, newFromTemplate(String)
    // A6: クリップのコピー / 切り取り / 貼り付け / 全選択(ショートカットは持たない: ⌘C ⌘X ⌘V ⌘A は responder chain が受ける)と、レイヤー
    case copyClips, cutClips, pasteClips, selectAllClips, layerLock, layerSolo, layerSyncLock, layerTarget, layerDelete, layerHeight(LayerHeight)
    case clipLock
    // クリップ ▸ クリップを消音 / 消音を解除(音のあるクリップと複合クリップ。ショートカットなし)
    case clipMute
    // クリップ ▸ 音声 ▸ 声として扱う / 声として扱うのをやめる(音声クリップ。BGM の自動ダッキングの引き金。ショートカットなし)
    case treatAsVoice
    case split, delete, addText, addBlur, addAdjustment, addVisualizer, addQRCode, addCharacter, makeVoices
    // 図形(クリップ ▸ 図形を追加 ▸ 種類。ショートカットは持たない)
    case addShape(FigureKind)
    // スタンプ(クリップ ▸ スタンプを追加 ▸ 絵文字。ショートカットは持たない)
    case addStamp(String)
    // クリップ(M7)
    case duplicate, rippleDelete, trimBefore, trimAfter, prevClip, nextClip, moveLayerUp, moveLayerDown, addLayer, regenerateVoice
    // クリップ ▸ 選択クリップを再生ヘッドに揃える / つなげて並べる(ショートカットは持たない。1 回の Undo)
    case alignToPlayhead, concatenateClips
    // クリップ ▸ 分割点を統合(連続する同じ素材の分割点を一括で。選んでいればその周り、無ければ全体。ショートカットなし)
    case mergeSplits
    // クリップ ▸ 同じセリフのテイクを比較…(シート。ショートカットなし)
    case compareTakes
    // クリップ ▸ 候補クリップを比較して差し替え…(シート。ショートカットなし)
    case candidateSwap
    // クリップ ▸ 選択クリップを別プロジェクトへ複製…(元の配置のまま。ショートカットなし)
    case transferClips
    // クリップ ▸ 範囲を指定してサブクリップを一括作成…(シート。ショートカットなし)
    case subclipBatch
    case playPause, toStart, stepBack, stepForward
    // 移動(M7)
    case goStart, goEnd, prevEdit, nextEdit, prevLine, nextLine, jumpToTime
    case addMarker, renameMarker, prevMarker, nextMarker, deleteMarker, clearMarkers, jumpToMarker(String)
    // レビューコメント(追加はシート、読み書きはファイル)
    case addReviewComment, reviewCommentList, exportReviewComments, importReviewComments, jumpToReviewComment(String)
    // マーカーの色(再生位置のマーカー)
    case markerColor(MarkerColor)
    // キーフレーム / アニメーション
    case toggleKeyframe, prevKeyframe, nextKeyframe, clearKeyframes, animationPreset(AnimationPreset), beatKeyframe(BeatKeyframePreset), beatCut(BeatCut.CutTransition?)
    // トランジション(kind が nil = なし)
    case transitionIn(TransitionKind?), transitionOut(TransitionKind?), fadeBoth, clearTransitions, crossfade, overlapCrossfade, fadeInOut
    // エフェクト
    case effectAdd(EffectKind), effectPreset(EffectPreset), effectClear, effectCopy, effectPaste, lutLoad, colorTransferLoad, autoWhiteBalance
    // エフェクト ▸ プラグインのエフェクト(エフェクト識別子。F-1 配線。ショートカットは持たない)
    case effectAddPlugin(String)
    // エフェクト ▸ 顔ぼかしの一括付与 / 一括解除(F-2 配線。Core の FaceBlurBulk へ。ショートカットは持たない)
    case faceBlurApplyAll, faceBlurRemoveAll
    // 文字(スタイルを適用 = id、文字アニメーション)
    case textStyleApply(String), textStyleApplyAll(String), textAnim(TextAnimKind), toggleCounter, toggleVertical, togglePerChar
    // 配置(ピクチャー・イン・ピクチャーの角)
    case pip(PipCorner)
    // 画面分割(V6。分割の種類・余白あり)
    case splitLayout(SplitPreset, Bool)
    // 速度・逆再生・フリーズフレーム
    case speed(Double), toggleReverse, freezeFrame
    // 音声(ノーマライズ・音量の段階・エフェクトを外す)
    case audioNormalize, audioVolumeUp, audioVolumeDown, audioClear
    // 無音カット(シートを開く)と、BGM の自動ダッキングの切り替え
    case silenceCut, fillerCut, transcriptEdit, audioDuckToggle, audioAutoSync
    // クリップ ▸ シーンで分割…(映像のカット点を検出して割る。ショートカットは持たない)
    case sceneSplit
    // ビートにマーカーを打つ(選んでいる音のクリップ。ショートカットは持たない)
    case beatMarkers, scaleDuplicate, beatPlace, intervalPlace, sequencePlace
    // 画像の切り抜き(静止画クリップの一部を新しい素材にする。ショートカットは持たない)
    case imageCrop
    case videoCrop
    // Remixツール(選んでいる音楽クリップを目標尺へつなぎ直す。ショートカットは持たない)
    case remix
    // 手ぶれ補正の切り替え(映像クリップ。ショートカットは持たない)
    case stabilizeToggle
    // 縦動画に自動リフレーム(映像・画像。ショートカットは持たない)
    case autoReframe
    // 動きに追従させる(文字・図形・画像。ショートカットは持たない)
    case motionTrack
    // 3D カメラ解析(映像クリップ。ショートカットは持たない)
    case cameraAnalyze
    // 複合クリップ: まとめる・解除(ショートカットは持たない)
    case compoundGroup, compoundUngroup, compoundEnter, compoundExit
    // シーン(W3-01): 一覧・開く・出る(ショートカットは持たない)
    case sceneList, sceneEnter, sceneExit
    // シーン(R2-3): 選択からシーンを作成(ショートカットは持たない)
    case sceneCreateFromSelection
    // グループ制御(緩いグループ): 付ける・外す・有効/無効・複合化で合成(ショートカットは持たない)
    case groupClips, ungroupClips, groupToggleDisabled, groupToCompound
    // 編集 ▸ 検索と置換(テロップとセリフの一括置換。ショートカットは持たない)
    case findReplace
    // クリップ ▸ 読み辞書を編集…(台本から声を作るときの読み替え。プロジェクトに保存。ショートカットは持たない)
    case readingDictionary
    // クリップ ▸ 台本を編集…(ボイスクリップの一覧編集シート。ショートカットは持たない)
    case scriptTable
    // 出力 ▸ 台本CSVを読み込む… / 台本をCSVで書き出す…(ショートカットは持たない)
    case importScriptCSV, exportScriptCSV
    // クリップ ▸ アイテムテンプレート(選択クリップを保存 / 適用 / テンプレートから作成。ショートカットは持たない)
    case saveItemTemplate, applyItemTemplate(String), createFromItemTemplate(String)
    case zoomIn, zoomOut, zoomFit, zoomSelection
    // クリップ ▸ 1 コマ前へ / 後ろへ(ショートカットは持たない: ⌥← は文字欄の単語移動と競合するため)
    case nudgeEarlier, nudgeLater
    case resolution(String), swapResolution, fps(Double), fpsCustom, codec(String), background(String)
    case fullScreen
    // プロキシ編集(表示 ▸ プロキシで編集・取り込み時に自動作成 は設定の切り替え、出力 ▸ プロキシを作成・プロキシを管理… はショートカットなし)
    case previewProxyToggle, proxyAutoCreateToggle, makeProxies, manageProxies
    // クリップ ▸ AIで画像を作る…(ショートカットは持たない)
    case aiImage
    // 表示 ▸ プレビューの背景(アプリ全体の設定)
    case previewBackground(PreviewBackground)
    // 表示 ▸ プレビュー画質(自動・フル・中間・低メモリ。アプリ全体の設定)
    case previewTier(PreviewTierOverride)
    // 表示 ▸ ガイド線(プレビューだけ。ショートカットは持たない)
    case guide(PreviewGuide)
    // 表示 ▸ スナップ(プレビューの直接操作の吸着。アプリ全体の設定。ショートカットは持たない)
    case previewSnapToggle
    // 表示 ▸ ガイド線を表示(ガイド全体の表示 ON/OFF。種類の選択とは独立。ショートカットは持たない)
    case previewGuidesVisibilityToggle
    // 画面のドッキング(パネルの表示と、配置のプリセット)
    case dockPanel(DockPanel), dockLayout(DockPreset)
    // ファイル ▸ 最近使った項目 / 起動時の画面を表示(書類がなくても使える。ショートカットは持たない)
    case openRecent(String), clearRecents, welcomeAtLaunchToggle
    case helpShortcuts, helpVoicevox, helpAquestalk, helpLicense, helpThirdParty
}

/// メニューのショートカット(キーと修飾キー)。
struct MenuShortcut: Hashable {
    var key: Swift.Character
    var modifiersRaw: Int
    init(key: KeyEquivalent, modifiers: EventModifiers) {
        self.key = key.character
        self.modifiersRaw = modifiers.rawValue
    }
    var modifiers: EventModifiers { EventModifiers(rawValue: modifiersRaw) }
    var keyboardShortcut: KeyboardShortcut { KeyboardShortcut(KeyEquivalent(key), modifiers: modifiers) }

    /// 表示用(⇧⌘T)。
    var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + Self.keyName(key)
    }

    /// キー 1 つの表示名(矢印・⏎・⌫ などは記号に)。
    static func keyName(_ key: Swift.Character) -> String {
        switch key {
        case KeyEquivalent.return.character: return "⏎"
        case KeyEquivalent.leftArrow.character: return "←"
        case KeyEquivalent.rightArrow.character: return "→"
        case KeyEquivalent.upArrow.character: return "↑"
        case KeyEquivalent.downArrow.character: return "↓"
        case KeyEquivalent.delete.character: return "⌫"
        case KeyEquivalent.space.character: return "Space"
        default: return String(key).uppercased()
        }
    }
}

/// メニュー 1 項目の見た目と状態。
struct MenuItemSpec: Equatable {
    var command: MenuCommand
    var title: String
    var shortcut: MenuShortcut?
    var enabled: Bool
    /// nil = チェックなしの普通の項目、true/false = ラジオ(✓)。
    var checked: Bool?
    /// 通常キーのヒント(S・Home など)。メニューの文字の後ろに添えるだけで、ショートカットは登録しない(KeyRouter が受ける)。
    var hint: String? = nil

    /// メニューに出す題(ヒントつき)。
    var displayTitle: String { hint.map { "\(title)  (\($0))" } ?? title }
    /// 画面に出す名前(言語に合わせる。日本語のときは `displayTitle` と同じ)。訳の無いヒントは日本語のまま。
    var localizedTitle: String { hint.map { "\(L10n.t(title))  (\(L10n.t($0)))" } ?? L10n.t(title) }

    static func == (a: MenuItemSpec, b: MenuItemSpec) -> Bool {
        a.command == b.command && a.title == b.title && a.shortcut == b.shortcut && a.enabled == b.enabled && a.checked == b.checked && a.hint == b.hint
    }
}

/// 前面のドキュメントの、メニューの有効・チェックに効く状態。
struct MenuState: Equatable {
    var hasDocument = false
    var isLocked = false
    /// 生成メディア(API)の画像生成が設定済みか(未設定なら生成の項目は無効表示)。
    var imageGenerationConfigured = false
    /// 生成メディア(API)の動画生成 / 音声・音楽生成が設定済みか(W5-4)。
    var videoGenerationConfigured = false
    var audioGenerationConfigured = false
    /// 選択クリップが生成延長の対象か / 種類側の設定までそろっているか(W5-4)。
    var canGenerativeExtend = false
    var generativeExtendConfigured = false
    var canExport = false
    /// 書き出し範囲を指定できる / ルーラーに印がある
    var canMarkRange = false
    var hasRange = false
    /// 範囲選択(ルーラーの ⌥ ドラッグ)がある
    var hasRangeSelection = false
    var rangeLoop = false
    /// 反復再生中(トリム点 / 選択クリップ)と、設定の半幅(秒)
    var trimLoopActive = false
    var trimLoopHalfWidth = TrimLoop.defaultHalfWidth
    /// 音だけの試聴がオン / 再生位置で鳴っているクリップの数
    var auditionActive = false
    var auditionCandidateCount = 0
    /// 音声を作り直したとき後ろのクリップをずらす設定
    var voiceRipple = false
    var hasSelection = false
    /// 文字クリップかボイスクリップがある(検索と置換の対象)
    var hasTextTargets = false
    /// 文字クリップがある(スタイルの一括適用の対象)
    var hasTextClips = false
    /// A6: 選んでいるクリップの数 / 貼り付けられるものがある / クリップが 1 つでもある
    var selectionCount = 0
    var canPasteClips = false
    var hasClips = false
    /// 注記のあるクリップが 1 つ以上ある(注記一覧を押せる)。
    var hasNotes = false
    /// B3: 書き出せる字幕がある / マーカーがある
    var canExportSubtitles = false
    var canGenerateSubtitles = false
    /// 選んでいるクリップが音声認識の対象(音のある素材で、速度・逆再生なし)
    var canTranscribe = false
    var hasMissingMedia = false
    var hasUnusedMedia = false
    var hasSavedFile = false         // 保存先のあるプロジェクト(世代バックアップがある)
    var hasGaps = false
    /// 再生位置に画面で重なって見えているクリップの数(巡回選択は 2 つ以上で使える)
    var overlapCount = 0
    /// 立ち絵クリップを選んでいて、連動する声がある。
    var canFitTachie = false
    var hasShortClips = false
    /// 統合できる分割点がある(選んでいればその周り、無ければ全体)
    var hasMergeableSplits = false
    /// 同じセリフのボイスクリップが 2 つ以上ある(テイクの比較)
    var hasTakeGroups = false
    /// 選んだクリップに、差し替えの候補(同じ種類の素材)がある
    var canCandidateSwap = false
    /// 選んでいるクリップ 1 つが、元素材の使用範囲を持つ(動画・音声・画像で、フリーズでない)。
    var hasSourceUsage = false
    /// 声のクリップが 1 つ以上ある(台本の書き出し)。
    var hasVoiceClips = false
    var hasSelectionSpan = false
    /// 選んでいるのが src のある静止画(背景抜き・クロマキーに使える)。
    var selectedIsStill = false
    var hasMarkers = false
    var markerColorCounts: [MarkerColor: Int] = [:]   // 色ごとのマーカーの数(チャプターを色でコピー)
    /// ファイル ▸ テンプレートから新規作成 の一覧(保存されている名前・名前順)
    var templateNames: [String] = []
    /// クリップ ▸ アイテムテンプレートの名前(組み込み + 保存したもの)
    var itemTemplateNames: [String] = []
    /// ファイル ▸ 最近使った項目(新しい順)と、起動時の画面を出す設定
    var recentItems: [RecentMenuItem] = []
    var welcomeAtLaunch = true
    /// A6: メニューの対象のレイヤー(選んだクリップのレイヤー、無ければヘッダーで選んだレイヤー)の状態
    var hasLayerTarget = false
    var layerLocked = false
    /// 選んだクリップが全部ロック済み(メニューは「ロックを解除」になる)
    var clipsLocked = false
    /// 選んだクリップに消音できるもの(音のある型・複合クリップ)があるか / それが全部消音済みか(メニューは「消音を解除」になる)
    var canMuteClip = false
    var clipsMuted = false
    /// 選んだクリップに声として扱う指定ができるもの(音声クリップ)があるか / それが全部指定済みか(メニューは「声として扱うのをやめる」になる)
    var canTreatAsVoice = false
    var clipsTreatedAsVoice = false
    var layerSolo = false
    var layerSyncLocked = true
    var canMatchFrame = false        // 選んだクリップの上に再生ヘッドがあり、素材の時刻を逆引きできる
    var hasMediaPool = false         // 素材リストに置ける素材がある(挿入・上書き)
    /// 対象のレイヤーがトラックターゲット(新しく足すクリップの行き先)
    var layerIsTarget = false
    /// 選んだクリップ 1 つが、隣り合うクリップとのロールができる / スリップできる
    var canRoll = false
    var canSlip = false
    /// 選んだクリップ 1 つが、前後に挟まれたスライドができる / その境界で J/Lカットができる
    var canSlide = false
    var canSplitEdit = false
    /// リップルトリム: 頭 / 尻を再生位置へトリムできる、対象はすべてのレイヤーか
    var canRippleHead = false
    var canRippleTail = false
    var rippleAllLayers = false
    /// マルチカメラ: 選んだクリップから作れる / グループがある / 再生位置のグループの角度の数(無ければ 0)
    var canMulticamCreate = false
    var hasMulticam = false
    var multicamAngleCount = 0
    /// 対象のレイヤーを消せない理由(消せるなら nil)。レイヤーがなければ nil で hasLayerTarget が false
    var layerDeleteBlocked: String?
    var layerHeight = LayerHeight.normal
    var canSplit = false
    var resolutionKey = ""
    var fps = 0.0
    /// 「最近使ったカスタム」(新しい順・最大 3 件)。
    var recentResolutions: [String] = []
    var recentFps: [Double] = []
    /// 今のサイズが H.264 の上限を超える(書き出しは HEVC になる)。
    var h264Unsupported = false
    var codec = ""
    var bg = ""
    /// 画面に出ているパネル(ドッキング or 別ウインドウ)。アプリ全体の設定。
    var dockVisible = Set(DockPanel.allCases)
    // クリップ(M7)
    var canTrim = false              // 再生位置が選択クリップの中
    var isVoiceSelected = false
    var canMoveUp = false
    var canMoveDown = false
    var hasPrevClip = false
    var hasNextClip = false
    // 移動(M7)
    var hasPrevEdit = false
    var hasNextEdit = false
    var hasPrevLine = false
    var hasNextLine = false
    struct ReviewCommentItem: Equatable { var id: String; var time: Double; var body: String; var resolved: Bool }
    var reviewComments: [ReviewCommentItem] = []
    var markers: [MarkerItem] = []
    var markerAtPlayhead = false
    /// 再生位置のマーカーの色(無ければ既定の色)。
    var playheadMarkerColor = MarkerColor.default
    var hasPrevMarker = false
    var hasNextMarker = false
    // キーフレーム
    var canKeyframe = false          // 選択クリップが動かせる種類で、再生位置がその中
    var hasKeyframes = false         // 選択クリップにキーが 1 つでもある
    var hasPrevKeyframe = false
    var hasNextKeyframe = false
    var canAnimatePreset = false     // 画像・動画・文字のクリップを選んでいる
    var hasBeatsInClip = false       // 選んでいるクリップの範囲にマーカー(拍)がある
    var canBeatCut = false           // 映像・画像・音声のクリップを選んでいる(拍でカット)
    var hasBeatCutPoints = false     // 選んでいるクリップを割れる拍(頭・終わりから離れたマーカー)がある
    // トランジション
    var canTransition = false        // 映像のクリップ(画像・動画・文字)を選んでいる
    var hasTransitions = false
    var canFadeInOut = false         // 映像か音声のクリップを選んでいる
    var transitionInKind: String?    // 選択クリップの頭・終わりの種類(なければ nil)
    var transitionOutKind: String?
    // エフェクト
    var canEffect = false            // 映像のクリップ(画像・動画・文字)を選んでいる
    /// プラグインエフェクトの記述子 / プラグイン書き出し形式(F-1。組み込み分は AppServices の静的一覧)
    var pluginEffectDescriptors: [PluginEffectDescriptor] = AppServices.pluginEffectDescriptors
    var pluginExportFormats: [ExportFormatDescriptor] = AppServices.pluginExportFormats
    /// 顔ぼかしが付いているクリップの総数(F-2。一括解除の有効判定とヒント。複合の中も数える)
    var faceBlurCount = 0
    var hasEffects = false           // 選択クリップにエフェクトが 1 つでもある
    var canPasteEffects = false      // コピーしたエフェクトがある
    var canAutoColor = false         // 画像か動画のクリップを選んでいる(自動ホワイトバランスの対象)
    // 文字
    var isTextClip = false           // 文字クリップを選んでいる
    var isTextLikeClipFlag = false   // 字幕(ボイス)を選んでいる(縦書き・文字アニメーション)
    var isTextLikeClip: Bool { isTextClip || isTextLikeClipFlag }  // 文字クリップか字幕
    var isVertical = false           // 縦書きになっている
    var perCharInterval: Double?     // 1 文字ずつ動かす間隔(無ければ nil)
    var textAnimKind: TextAnimKind = .none
    var hasCounter = false           // 選択中の文字クリップにカウントダウンが付いている
    var canSplitLayout = false       // ロックされていない映像・画像を選んでいる(画面分割。モデル側の対象判定と同じ)
    var splitLayoutLockedOut = false // 映像・画像は選んでいるが、すべてロックされたレイヤー・クリップ上(無効理由の出し分け用)
    var canPip = false               // 映像に見える素材(画像・動画・文字)を選んでいる
    var textStyleChoices: [TextStyleChoice] = []
    struct TextStyleChoice: Equatable { var id: String; var name: String; var builtin: Bool }
    // 速度
    var canSpeed = false             // 動画か音声のクリップ(フリーズ以外)を選んでいる
    var speedValue = 1.0             // 選択クリップの速度
    var isReversed = false
    var canFreezeFrame = false       // 動画クリップを選び、再生位置がその中
    // 音声
    var canAudioFx = false           // 音声・ボイス・動画(フリーズ以外)のクリップを選んでいる
    var hasAudioFx = false           // 選択クリップに音声エフェクトかパンがある
    var canSilenceCut = false        // 無音カットできるクリップ(音のある素材。速度・逆再生・ランプも可)を選んでいる
    var canSceneSplit = false        // シーン分割できる動画クリップ(速度・逆再生・フリーズなし)を選んでいる
    var canAudioAutoSync = false     // 動画 1 つと音声 1 つを選んでいる(音で自動同期できる)
    var canPitchLayout = false       // 音程を変えて並べられるクリップ(音のある・ロックでない)を選んでいる
    var canIntervalPlace = false     // 等間隔に並べられる(音のある・ロックでないクリップを 1 つ選んでいる)
    var canVideoCrop = false         // 区間を切り出せる動画クリップを 1 つ選んでいる
    var canImageCrop = false         // 切り抜ける静止画クリップを 1 つ選んでいる
    var canSequencePlace = false     // 複数素材の一括配置に使えるクリップ(ロックでない・長さがある・ボイスでない)を選んでいる
    var sequencePlaceVoiceOnly = false // 選んでいるのがボイスだけ(量産配置の対象外。無効理由の出し分け用)
    var canBeatPlace = false         // 上に加えて、クリップの位置以降にマーカーがある
    var canBeatMarkers = false       // ビートを測れるクリップ(無音カットと同じ条件)を選んでいる
    var canRemix = false             // Remixできるクリップ(ビート検出と同じ条件)を選んでいる
    var canDuck = false              // BGM(音声クリップ)を選んでいる
    var isDucking = false            // 選択クリップの自動ダッキングがオン
    var canStabilize = false         // 映像クリップを選んでいる(手ぶれ補正ができる)
    var isStabilized = false         // 選択クリップの手ぶれ補正がオン
    var canAutoReframe = false       // 映像・画像を選んでいる(縦動画に自動リフレームできる)
    var canMotionTrack = false       // 文字・図形・画像を選んでいて、下に映像・画像のレイヤーがある(動きに追従できる)
    var canCameraAnalyze = false     // 映像クリップを選んでいる(3D カメラ解析ができる)
    var selectionHasGroup = false    // 選択中のクリップがグループに入っている
    var selectionGroupDisabled = false   // 選択のグループ全員が無効化されている
    var canCompoundGroup = false     // 2 つ以上のクリップを選んでいる(まとめられる)
    var canCompoundUngroup = false   // 選択が複合クリップ(解除できる)
    var canCompoundEnter = false     // 選択が中身のある複合クリップ(中に入って編集できる)
    var isInsideCompound = false     // いま複合クリップの中を編集している(出られる)
    var canSceneEnter = false        // 選択がシーンクリップ(シーンを開いて編集できる)
    var isInsideScene = false        // いまシーンの中を編集している(出られる)
    var canSceneCreate = false       // クリップを 1 つ以上選んでいる(選択からシーンを作成できる)
    /// 表示 ▸ プレビューの背景(アプリ全体の設定)。
    var previewBackground = PreviewBackground.default
    /// 表示 ▸ プレビュー画質: 上書き(アプリ全体の設定。auto は予算から決める)。
    var previewTier = PreviewTierOverride.auto
    /// 表示 ▸ ガイド線: 出しているガイド(アプリ全体の設定)。
    var previewGuides: Set<PreviewGuide> = []
    /// 表示 ▸ スナップ: プレビューの直接操作で吸着するか(アプリ全体の設定。既定は ON で、ストアの既定と合わせる)。
    var previewSnapEnabled = true
    /// 表示 ▸ ガイド線を表示: ガイド全体の表示(既定は ON で、ストアの既定と合わせる)。
    var previewGuidesVisible = true
    /// 表示 ▸ スコープパネル: 常駐パネルを出しているか(アプリ全体の設定)。
    var scopePanelVisible = false
    /// 位置合わせガイド: 登録済みか / プレビューに出しているか / 基準画像を重ねているか。
    var hasMatchGuide = false
    var matchGuideVisible = true
    var matchGuideImageVisible = false
    /// プロキシ編集: 表示のチェック / 映像の素材があって作れる
    var previewProxyEnabled = false
    var proxyAutoCreateEnabled = false
    var canMakeProxies = false

    struct MarkerItem: Equatable {
        var id: String
        var time: Double
        var name: String
    }

    init() {}

    @MainActor
    init(model: ProjectModel?) {
        previewBackground = PreviewBackgroundStore.current
        previewTier = PreviewTierStore.current
        previewGuides = PreviewGuideStore.current
        previewSnapEnabled = PreviewSnapStore.current
        previewGuidesVisible = PreviewGuideStore.isVisible
        scopePanelVisible = model?.showScopePanel ?? DataLocations.current.defaults.bool(forKey: "scopePanelVisible")
        hasMatchGuide = model?.project.matchGuide != nil
        matchGuideVisible = model?.matchGuideShown ?? true
        matchGuideImageVisible = model?.matchGuideImageShown ?? false
        templateNames = ProjectTemplateLibrary.names
        let rc = RecentProjectsController.shared
        recentItems = rc.recents.entries.map { RecentMenuItem(path: $0.path, name: $0.name, missing: rc.isMissing($0)) }
        welcomeAtLaunch = WelcomeSettings.showAtLaunch()
        // キーチェーンの同期読みを含むので、保存時にだけ更新するキャッシュから読む(BC11-12)
        imageGenerationConfigured = GenerativeConfigCache.shared.image
        videoGenerationConfigured = GenerativeConfigCache.shared.video
        audioGenerationConfigured = GenerativeConfigCache.shared.audio
        previewProxyEnabled = ProxySettings.enabled()
        proxyAutoCreateEnabled = ProxySettings.autoCreateEnabled()
        dockVisible = Set(DockPanel.allCases.filter { AppServices.panelDock.layout.isVisible($0) })
        guard let m = model else { return }
        itemTemplateNames = ItemTemplateLibraryCache.names
        hasDocument = true
        isLocked = m.isLocked
        canExport = m.canExport
        faceBlurCount = FaceBlurBulk.count(in: m.project)
        canMarkRange = m.canMarkRange
        hasRange = m.hasRangeMarks
        hasRangeSelection = m.rangeSelection != nil
        rangeLoop = m.rangeLoop
        trimLoopActive = m.trimLoop != nil
        trimLoopHalfWidth = TrimLoopSettings.halfWidth
        voiceRipple = VoiceRippleSettings.enabled
        auditionActive = m.auditionOn
        auditionCandidateCount = m.auditionCandidates.count
        hasSelection = m.selectedClip != nil
        canGenerativeExtend = m.canGenerativeExtendSelected
        generativeExtendConfigured = m.generativeExtendConfigured
        hasTextTargets = m.project.allClips.contains { $0.type == .text || $0.type == .voice }
        hasTextClips = m.project.allClips.contains { $0.type == .text }
        canMakeProxies = !m.videoSourcePaths.isEmpty
        selectionCount = m.selectedClipIDs.count
        canSplitLayout = !SplitLayout.orderedTargets(in: m.project, clipIds: LayerEditing.editableIds(m.selectedClipIDs, in: m.project)).isEmpty
        canImageCrop = m.imageCropTarget != nil
        canVideoCrop = m.videoCropTarget != nil
        canSequencePlace = !MassPlacement.materials(in: m.project, clipIds: m.selectedClipIDs).isEmpty
        sequencePlaceVoiceOnly = !canSequencePlace && m.selectedClipIDs.contains { id in m.project.allClips.contains { $0.id == id && $0.type == .voice } }
        splitLayoutLockedOut = !canSplitLayout && !SplitLayout.orderedTargets(in: m.project, clipIds: m.selectedClipIDs).isEmpty
        canPasteClips = m.canPasteClips
        hasClips = !m.project.allClips.isEmpty
        hasNotes = m.project.allClips.contains { $0.note != nil }
        canExportSubtitles = m.canExportSubtitles
        canGenerateSubtitles = SubtitleGeneration.hasTargets(m.project)
        hasMissingMedia = m.hasMissingMedia   // 素材構成が変わったときだけ計算するキャッシュ(BC11-02)
        hasUnusedMedia = !UnusedMedia.find(in: m.project).isEmpty
        hasMediaPool = m.project.mediaPool.contains { ClipEditing.isSupportedMedia(path: $0) }
        canMatchFrame = m.selectedClip.flatMap { InsertEditing.sourceTime(of: $0, at: m.currentTime) } != nil
        hasSavedFile = m.fileURL != nil
        hasGaps = !TimelineQuery.gapStarts(in: m.project).isEmpty
        overlapCount = PreviewPicking.stack(in: m.project, at: m.currentTime).count
        canFitTachie = m.canFitTachieToVoice
        hasShortClips = !TimelineQuery.shortClipIds(in: m.project).isEmpty
        hasMergeableSplits = ClipMerge.hasMergeable(in: m.project, scope: m.mergeScope)
        hasTakeGroups = !TakeCompare.groups(in: m.project).isEmpty
        canCandidateSwap = m.canOpenCandidateSwap
        hasSourceUsage = m.selectedClip.flatMap { SourceUsage.range(of: $0) } != nil
        hasVoiceClips = m.project.allClips.contains { $0.type == .voice }
        hasSelectionSpan = TimelineQuery.span(ofClipIds: m.selectedClipIDs, in: m.project) != nil
        selectedIsStill = m.selectedClip.map { $0.type == .image && $0.src != nil } ?? false
        hasMarkers = !m.project.markers.isEmpty
        markerColorCounts = Chapters.colorCounts(m.project.markers)
        if let li = m.targetLayerIndex, m.project.tracks.indices.contains(li) {
            hasLayerTarget = true
            layerLocked = m.project.tracks[li].isLocked
            layerSolo = m.project.tracks[li].isSolo
            layerSyncLocked = m.project.tracks[li].isSyncLocked
            layerIsTarget = m.project.targetTrackId == m.project.tracks[li].id
            layerDeleteBlocked = LayerEditing.deleteBlockedReason(in: m.project, index: li)
            layerHeight = LayerHeight.of(m.project.tracks[li])
        }
        clipsLocked = LayerEditing.allClipsLocked(m.selectedClipIDs, in: m.project)
        selectionHasGroup = m.selectionHasGroup
        selectionGroupDisabled = m.selectionGroupAllDisabled
        canMuteClip = ClipEditing.hasMutable(m.selectedClipIDs, in: m.project)
        clipsMuted = ClipEditing.allMuted(m.selectedClipIDs, in: m.project)
        canTreatAsVoice = ClipEditing.hasVoiceDesignatable(m.selectedClipIDs, in: m.project)
        clipsTreatedAsVoice = ClipEditing.allTreatedAsVoice(m.selectedClipIDs, in: m.project)
        canSplit = m.canSplit
        canRoll = m.canRoll
        canSlip = m.canSlip
        canSlide = m.canSlide
        canSplitEdit = m.canSplitEdit
        canRippleHead = m.canRipple(edge: .head)
        canRippleTail = m.canRipple(edge: .tail)
        rippleAllLayers = m.rippleTrimAllLayers
        canMulticamCreate = m.canMulticamCreate
        hasMulticam = !m.project.multicams.isEmpty
        multicamAngleCount = m.multicamCutAngleCount
        resolutionKey = m.resolutionKey
        fps = m.project.fps
        recentResolutions = RecentCustoms.resolutions().items
        recentFps = RecentCustoms.frameRates().rates
        h264Unsupported = !OutputPlan.h264Supports(width: m.project.width, height: m.project.height)
        codec = m.project.codec
        bg = m.project.bg
        let p = m.project, t = m.currentTime
        if let c = m.selectedClip {
            canTrim = ClipEditing.canTrim(c, at: t)
            isVoiceSelected = c.type == .voice
            if let loc = ClipEditing.locate(c.id, in: p) {
                canMoveUp = loc.track > 0
                canMoveDown = loc.track < p.tracks.count - 1
            }
        }
        if let c = m.selectedClip {
            let ks = m.keyframeTargetKey
            canKeyframe = !Animation.keys(for: c).isEmpty && t >= c.start - ClipEditing.timeEpsilon && t <= c.start + c.duration + ClipEditing.timeEpsilon
            hasKeyframes = c.hasKeyframes
            let tol = m.keyTolerance, rel = t - c.start
            hasPrevKeyframe = KeyframeEditing.previousKeyTime(c, key: ks, before: rel, tolerance: tol) != nil
            hasNextKeyframe = KeyframeEditing.nextKeyTime(c, key: ks, after: rel, tolerance: tol) != nil
            canAnimatePreset = [ClipType.image, .video, .text].contains(c.type)
            hasBeatsInClip = !BeatKeyframes.markerBeats(in: p, clip: c).isEmpty
            canBeatCut = BeatCut.supports(c)
            hasBeatCutPoints = canBeatCut && !BeatCut.cutTimes(in: p, clip: c).isEmpty
            canTransition = TransitionEditing.supportsVideo(c.type)
            hasTransitions = c.hasTransition
            canFadeInOut = TransitionEditing.supportsVideo(c.type) || TransitionEditing.supportsAudio(c.type)
            transitionInKind = c.transitionIn?.kind
            transitionOutKind = c.transitionOut?.kind
            canEffect = EffectEditing.supports(c.type)
            hasEffects = !c.effects.isEmpty
            canAutoColor = c.type == .image || c.type == .video
            isTextClip = c.type == .text
            isTextLikeClipFlag = c.type == .voice
            isVertical = c.textStyle?.verticalOrDefault ?? false
            perCharInterval = c.textAnim?.perCharOrNil
            textAnimKind = c.textAnim?.known ?? .none
            hasCounter = c.counter != nil
            canPip = PictureInPicture.supports(c.type)
            canSpeed = SpeedEditing.supports(c)
            speedValue = c.effectiveSpeed
            isReversed = c.effectiveReverse
            canFreezeFrame = SpeedEditing.canFreeze(c, at: t)
            canAudioFx = AudioFxEditing.supports(c)
            hasAudioFx = AudioFxEditing.hasAnyFx(c)
            canSilenceCut = SilenceDetector.supports(c)
            canSceneSplit = SceneDetector.supports(c)
            canBeatMarkers = BeatDetector.supports(c)
            canRemix = Remix.supports(c)
            canPitchLayout = m.selectedClipIDs.count <= 1 && PitchLayout.supports(c, in: p)
            canIntervalPlace = canPitchLayout
            canBeatPlace = canPitchLayout && !PitchLayout.markerTimes(in: p, from: c.start, beatsOnly: false).isEmpty
            canTranscribe = TranscriptionSupport.supports(c)
            canDuck = DuckEditing.supports(c)
            isDucking = c.hasDuck
            canStabilize = StabilizeEditing.supports(c)
            isStabilized = c.stabilizeStrength > 0
            canAutoReframe = m.canAutoReframe(c)
            canMotionTrack = m.canTrackMotion(c)
            canCameraAnalyze = m.canAnalyzeCamera(c)
            canCompoundUngroup = CompoundEditing.supports(c)
            canCompoundEnter = CompoundEditing.supports(c) && c.tracks != nil
        }
        canCompoundGroup = m.selectedClipIDs.count >= 2
        isInsideCompound = m.isInsideCompound
        canSceneEnter = m.selectedSceneClipId != nil
        isInsideScene = m.isInsideScene
        canSceneCreate = !m.selectedClipIDs.isEmpty
        canAudioAutoSync = AudioSyncEditing.isAvailable(in: p, ids: m.selectedClipIDs)
        canPasteEffects = !m.effectClipboard.isEmpty
        textStyleChoices = m.textStyles.all.map { TextStyleChoice(id: $0.id, name: $0.name, builtin: $0.isBuiltin) }
        hasPrevClip = ClipEditing.hasAdjacentClip(in: p, from: m.selectedClipId, forward: false, playhead: t)
        hasNextClip = ClipEditing.hasAdjacentClip(in: p, from: m.selectedClipId, forward: true, playhead: t)
        hasPrevEdit = ClipEditing.hasEditPoint(p, before: t)
        hasNextEdit = ClipEditing.hasEditPoint(p, after: t)
        var firstVoice = Double.infinity, lastVoice = -Double.infinity
        for c in p.allClips where c.type == .voice { firstVoice = min(firstVoice, c.start); lastVoice = max(lastVoice, c.start) }
        hasPrevLine = firstVoice < t - ClipEditing.timeEpsilon
        hasNextLine = lastVoice > t + ClipEditing.timeEpsilon
        markers = p.markers.map { MarkerItem(id: $0.id, time: $0.time, name: $0.name) }
        reviewComments = p.reviewComments.map { ReviewCommentItem(id: $0.id, time: $0.time, body: $0.body, resolved: $0.resolved) }
        markerAtPlayhead = m.markerNearPlayhead != nil
        playheadMarkerColor = MarkerColor.resolved(m.markerNearPlayhead?.color)
        hasPrevMarker = p.markers.contains { $0.time < t - MarkerEditing.epsilon }
        hasNextMarker = p.markers.contains { $0.time > t + MarkerEditing.epsilon }
    }

    /// 編集してよい状態(ドキュメントがあり、書き出し・音声生成の最中でない)。
    var canEdit: Bool { hasDocument && !isLocked }
}

/// menu.js と同じ構成の項目表。表示(SwiftUI)と試験の両方がこれを見る。
enum AppMenuSpec {
    static let backgrounds: [(key: String, label: String)] = [("#000000", "黒"), ("#ffffff", "白"), ("#00b140", "緑（クロマキー）"), (Project.transparentBackground, "透明（ProRes 4444・APNG 用）")]
    static let codecs: [(key: String, label: String)] = [("h264", "H.264"), ("hevc", "HEVC"), (OutputPlan.proRes422, "ProRes 422（.mov）"), (OutputPlan.proRes422HQ, "ProRes 422 HQ（.mov）"), (OutputPlan.proRes422LT, "ProRes 422 LT（.mov）"), (OutputPlan.proRes422Proxy, "ProRes 422 Proxy（.mov・下書き用）"), (OutputPlan.proRes4444, "ProRes 4444（.mov・透明を残せる）")]

    private static func cmd(_ k: KeyEquivalent, shift: Bool = false) -> MenuShortcut {
        MenuShortcut(key: k, modifiers: shift ? [.command, .shift] : .command)
    }

    static let about = MenuItemSpec(command: .about, title: "Movie Cut について", shortcut: nil, enabled: true, checked: nil)

    /// アプリメニュー ▸ アップデートを確認…(配布版だけ。メニューへ出すかは AppUpdater.isAvailable で決める)。
    static let checkForUpdates = MenuItemSpec(command: .checkForUpdates, title: "アップデートを確認…", shortcut: nil, enabled: true, checked: nil)

    /// ヘルプ ▸ システムレポートを書き出す…(版数・環境・直近のクラッシュレポート・設定の要約の zip。書類がなくても使える)。
    static let systemReport = MenuItemSpec(command: .systemReport, title: "システムレポートを書き出す…", shortcut: nil, enabled: true, checked: nil)

    static func settings(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .settings, title: "設定…", shortcut: cmd(","), enabled: true, checked: nil)
    }

    /// 出力 ▸ 動画の設定…(設定シート。⌘, の「設定…」と同じ操作でショートカットは持たない)。
    static func videoSettings(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .videoSettings, title: "動画の設定…", shortcut: nil, enabled: s.canEdit, checked: nil)
    }

    static let fpsPresets = FrameRate.presets

    static func fpsTitle(_ v: Double) -> String { "\(FrameRate.label(v)) fps" }

    /// FPS のラジオ(定番のレート)。今のレートに ✓。
    static func fpsItems(_ s: MenuState) -> [MenuItemSpec] {
        fpsPresets.map {
            MenuItemSpec(command: .fps($0), title: fpsTitle($0), shortcut: nil, enabled: s.canEdit, checked: s.hasDocument && FrameRate.same($0, s.fps))
        }
    }

    /// 「最近使ったカスタム」のレート。今のレートが定番でも履歴にもなければ、✓ 付きでここに足す。
    static func recentFpsItems(_ s: MenuState) -> [MenuItemSpec] {
        var list = s.recentFps.filter { v in !fpsPresets.contains { FrameRate.same($0, v) } }
        if s.hasDocument, s.fps > 0, !fpsPresets.contains(where: { FrameRate.same($0, s.fps) }), !list.contains(where: { FrameRate.same($0, s.fps) }) {
            list.insert(s.fps, at: 0)
        }
        return list.map {
            MenuItemSpec(command: .fps($0), title: fpsTitle($0), shortcut: nil, enabled: s.canEdit, checked: s.hasDocument && FrameRate.same($0, s.fps))
        }
    }

    static func customFps(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .fpsCustom, title: "カスタム…", shortcut: nil, enabled: s.canEdit, checked: nil)
    }

    static func file(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .addMedia, title: "素材を追加…", shortcut: cmd("i"), enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .screenRecord, title: "画面を収録…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "画面・ウィンドウ・範囲を動画に"),
         MenuItemSpec(command: .captureRecord, title: "ボイスオーバー・カメラを収録…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "マイク・Webカメラで録って再生位置へ"),
         MenuItemSpec(command: .importPSD, title: "PSDを読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "レイヤーごとに画像クリップへ"),
         MenuItemSpec(command: .importSVG, title: "SVGを読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "指定解像度で画像化して配置"),
         MenuItemSpec(command: .importMIDI, title: "MIDIを読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "音声化して配置、ノートはマーカーに"),
         MenuItemSpec(command: .importImageSequence, title: "連番画像を読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "APNGにまとめてアニメーション素材に"),
         MenuItemSpec(command: .importRigFolder, title: "立ち絵パーツのフォルダを読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "眉・目・口などを重ねて動かす"),
         MenuItemSpec(command: .importRigPSD, title: "PSDから立ち絵を作る…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "グループ名からパーツに分ける"),
         MenuItemSpec(command: .importFcpXml, title: "FCP XMLを読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "Premiere 等のタイムラインを取り込む"),
         MenuItemSpec(command: .importPrproj, title: "Premiere Pro プロジェクト(.prproj)を読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "Premiere Pro のタイムラインを取り込む"),
         MenuItemSpec(command: .audioLibrary, title: "素材ブラウザを開く…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "BGM・効果音のフォルダ"),
         MenuItemSpec(command: .addFont, title: "フォントを追加…", shortcut: nil, enabled: true, checked: nil, hint: "テキストで使えるようにする")]
    }

    /// ファイル ▸ 字幕を読み込む…(ショートカットは持たない)。
    static func subtitleImport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .importSubtitles, title: "字幕を読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil)
    }

    /// 出力 ▸ 字幕を書き出す… / チャプターをコピー(ショートカットは持たない)。
    static func subtitleExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportSubtitles, title: "字幕を書き出す…", shortcut: nil, enabled: s.canEdit && s.canExportSubtitles, checked: nil, hint: "SRT / VTT / SCC / STL")
    }

    /// 出力 ▸ 字幕を翻訳して書き出す…(AI。送る前と保存の前に内容を見せる)
    static func subtitleTranslate(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .translateSubtitles, title: "字幕を翻訳して書き出す…", shortcut: nil, enabled: s.canEdit && s.canExportSubtitles, checked: nil, hint: "AI で訳して SRT")
    }

    /// 出力 ▸ 字幕を自動生成(台本のセリフから字幕の文字クリップを作る。ショートカットなし)。
    static func subtitleGenerate(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .generateSubtitles, title: "字幕を自動生成", shortcut: nil, enabled: s.canEdit && s.canGenerateSubtitles, checked: nil, hint: "セリフから")
    }

    /// 出力 ▸ 音声から字幕を作る…(選んでいる音のあるクリップを音声認識し、字幕レイヤーに文字クリップを足す。ショートカットなし)。
    static func transcribeSubtitles(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .transcribeSubtitles, title: "音声から字幕を作る…", shortcut: nil, enabled: s.canEdit && s.canTranscribe, checked: nil, hint: "音声認識")
    }

    /// 出力 ▸ 音声から字幕を作る（Whisper）…(同じ条件。外部の whisper.cpp で認識する。ショートカットなし)。
    static func transcribeWhisperSubtitles(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .transcribeWhisper, title: "音声から字幕を作る（Whisper）…", shortcut: nil, enabled: s.canEdit && s.canTranscribe, checked: nil, hint: "Whisper")
    }

    /// 出力 ▸ 文字起こしを書き出す…(選んでいる音のあるクリップを認識し、txt か srt で保存。ショートカットなし)。
    static func transcribeExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .transcribeExport, title: "文字起こしを書き出す…", shortcut: nil, enabled: s.canEdit && s.canTranscribe, checked: nil, hint: "txt / SRT")
    }

    /// 出力 ▸ 文字起こしを書き出す（Whisper）…(同じ。外部の whisper.cpp で認識する。ショートカットなし)。
    static func transcribeExportWhisper(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .transcribeExportWhisper, title: "文字起こしを書き出す（Whisper）…", shortcut: nil, enabled: s.canEdit && s.canTranscribe, checked: nil, hint: "Whisper・高精度")
    }

    /// 出力 ▸ 素材の内容を検索…(メディアインテリジェンス検索 第 1 段。文字起こし済みの素材を話している内容で検索する。ショートカットなし)。
    static func mediaSearchItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .mediaSearch, title: "素材の内容を検索…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "文字起こしから検索")
    }

    /// ファイル ▸ 素材の場所を再指定…(欠けている素材があるときだけ。フォルダを選んで探し直す)。
    static func mediaRelink(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .relinkMedia, title: "素材の場所を再指定…", shortcut: nil, enabled: s.canEdit && s.hasMissingMedia, checked: nil, hint: "欠けた素材")
    }

    /// ファイル ▸ 未使用の素材…(どのクリップにも使われていない取り込み済みの素材を整理する。ショートカットなし)。
    static func unusedMediaItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .unusedMedia, title: "未使用の素材…", shortcut: nil, enabled: s.canEdit && s.hasUnusedMedia, checked: nil, hint: "使っていない素材を整理")
    }

    /// 静止画の背景抜き(Vision)と、色で抜く(クロマキー)。どちらも静止画のクリップを選んでいるときだけ使える。
    static func cutoutItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .removeBackground, title: "静止画の背景を抜く", shortcut: nil, enabled: s.canEdit && s.selectedIsStill, checked: nil, hint: "人物などを自動で切り抜く"),
         MenuItemSpec(command: .imageChroma, title: "静止画の背景を色で抜く(クロマキー)", shortcut: nil, enabled: s.canEdit && s.selectedIsStill, checked: nil, hint: "緑などの背景を透明に")]
    }

    /// 字幕 ▸ 字幕を追加…(再生位置に字幕を足す。選んだ文字クリップがあれば、その文を直す)。
    static func addSubtitle(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .addSubtitle, title: "字幕を追加…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "再生位置に字幕")
    }

    /// ファイル ▸ 過去の版から復元…(保存のたびに残した世代を、新しい無題の書類として開く。元のファイルは変わらない。ショートカットなし)。
    static func restoreVersionItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .restoreVersion, title: "過去の版から復元…", shortcut: nil, enabled: s.hasDocument && s.hasSavedFile, checked: nil, hint: "保存のたびの世代からコピーを開く")
    }

    /// ファイル ▸ パッケージとして保存…(プロジェクトと使っている素材を 1 つのフォルダへ)。
    static func packageSave(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .packageSave, title: "パッケージとして保存…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "素材ごとフォルダへ")
    }

    /// ファイル ▸ 最近使った項目 ▸ 各プロジェクト(見つからないものは無効)。
    static func recentItems(_ s: MenuState) -> [MenuItemSpec] {
        s.recentItems.map { MenuItemSpec(command: .openRecent($0.path), title: $0.name, shortcut: nil, enabled: !$0.missing, checked: nil, hint: $0.missing ? "見つかりません" : nil) }
    }

    /// ファイル ▸ 最近使った項目 ▸ メニューを消去(履歴があるときだけ有効)。
    static func recentClear(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .clearRecents, title: "メニューを消去", shortcut: nil, enabled: !s.recentItems.isEmpty, checked: nil)
    }

    /// ファイル ▸ 起動時の画面を表示(✓ のとき、起動時に最近使ったプロジェクトの画面を出す。書類がなくても使える)。
    static func welcomeToggle(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .welcomeAtLaunchToggle, title: "起動時の画面を表示", shortcut: nil, enabled: true, checked: s.welcomeAtLaunch)
    }

    /// ファイル ▸ テンプレートとして保存…(含める項目を選べる。ショートカットなし)。
    static func templateSave(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .saveTemplate, title: "テンプレートとして保存…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "含める項目を選べる")
    }

    /// ファイル ▸ テンプレートから新規作成 ▸ の各テンプレート(開くと無題の書類になる)。
    static func templateNewItems(_ s: MenuState) -> [MenuItemSpec] {
        s.templateNames.map { MenuItemSpec(command: .newFromTemplate($0), title: $0, shortcut: nil, enabled: true, checked: nil) }
    }

    /// 出力 ▸ チャプターを色でコピー ▸ ○○のマーカーだけ(その色のマーカーが 1 つ以上あるときだけ有効)。ショートカットなし。
    static func chapterColorItems(_ s: MenuState) -> [MenuItemSpec] {
        MarkerColor.allCases.map { c in
            MenuItemSpec(command: .copyChaptersColor(c), title: "\(c.title)のマーカーだけ", shortcut: nil,
                         enabled: s.canEdit && (s.markerColorCounts[c] ?? 0) > 0, checked: nil, hint: (s.markerColorCounts[c] ?? 0) > 0 ? "\(s.markerColorCounts[c] ?? 0) 件" : nil)
        }
    }

    static func chapterCopy(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .copyChapters, title: "チャプターをコピー", shortcut: nil, enabled: s.canEdit && s.hasMarkers, checked: nil, hint: "YouTube")
    }

    /// AI 連携(ショートカットなし。どれもメニューを選んだときだけ働く)。
    static func aiScript(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .aiScript, title: "AIで台本を作る…", shortcut: nil, enabled: s.canEdit, checked: nil)
    }
    static func aiSettings(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .aiSettings, title: "AI の設定…", shortcut: nil, enabled: s.canEdit, checked: nil)
    }
    static func aiChapters(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .aiChapters, title: "チャプター案をAIで作る…", shortcut: nil, enabled: s.canEdit && s.canExportSubtitles, checked: nil)
    }
    static func aiTitles(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .aiTitles, title: "タイトル案をAIで作る…", shortcut: nil, enabled: s.canEdit && (s.canExportSubtitles || s.hasMarkers), checked: nil)
    }
    static func aiRewrite(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .aiRewrite, title: "AIでセリフを直す…", shortcut: nil, enabled: s.canEdit && s.isVoiceSelected, checked: nil)
    }
    /// ファイル ▸ AIテキスト生成の設定…(W3-08。接続情報はユーザーが入れる。未設定なら生成は無効)。
    static func textGenerationSettingsItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .textGenerationSettings, title: "AIテキスト生成の設定…", shortcut: nil, enabled: s.canEdit, checked: nil)
    }

    /// 出力 ▸ MP4 を書き出す…(⌘E)と、書き出しプリセット。
    static func exportCurrent(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .export, title: "MP4 を書き出す…", shortcut: cmd("e"), enabled: s.canEdit && s.canExport, checked: nil)
    }

    /// 出力 ▸ 書き出し範囲(開始 / 終了を現在位置に・解除)。ショートカットは持たない。
    static func rangeItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .rangeIn, title: "書き出し開始を現在位置に", shortcut: nil, enabled: s.canEdit && s.canMarkRange, checked: nil),
         MenuItemSpec(command: .rangeOut, title: "書き出し終了を現在位置に", shortcut: nil, enabled: s.canEdit && s.canMarkRange, checked: nil),
         MenuItemSpec(command: .rangeClear, title: "範囲を解除", shortcut: nil, enabled: s.canEdit && s.canMarkRange && s.hasRange, checked: nil),
         MenuItemSpec(command: .rangeFromSelection, title: "選択クリップの範囲を書き出し範囲に", shortcut: nil, enabled: s.canEdit && s.canMarkRange && s.hasSelectionSpan, checked: nil, hint: "頭から終わりまで")]
    }

    /// クリップ ▸ 範囲を削除 / 範囲をリップル削除(書き出し範囲のイン・アウトの間を全レイヤーから取り除く)。ショートカットは持たない。
    static func rangeDeleteItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .rangeDelete, title: "範囲を削除", shortcut: nil, enabled: s.canEdit && s.canMarkRange && (s.hasRange || s.hasRangeSelection), checked: nil, hint: s.hasRangeSelection ? "範囲選択" : "イン点〜アウト点"),
         MenuItemSpec(command: .rangeRippleDelete, title: "範囲をリップル削除", shortcut: nil, enabled: s.canEdit && s.canMarkRange && (s.hasRange || s.hasRangeSelection), checked: nil, hint: "後ろを詰める"),
         MenuItemSpec(command: .selectClipsInRange, title: "範囲内のクリップを選択", shortcut: nil, enabled: s.canEdit && s.hasRangeSelection, checked: nil, hint: "範囲選択"),
         MenuItemSpec(command: .clearRangeSelection, title: "範囲選択を解除", shortcut: nil, enabled: s.hasRangeSelection, checked: nil)]
    }

    /// 出力 ▸ 現在のフレームを画像で書き出す… / 連番画像を書き出す…
    static func imageExportItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .exportStill, title: "現在のフレームを画像で書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "PNG / JPEG / HEIC / TIFF"),
         MenuItemSpec(command: .exportSequence, title: "連番画像を書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "name_00001.png"),
         MenuItemSpec(command: .exportThumbnail, title: "サムネイル画像を書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "1280×720"),
         MenuItemSpec(command: .exportThumbnailCandidates, title: "サムネイル候補を書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "自動で 5 枚"),
         MenuItemSpec(command: .makeThumbnail, title: "サムネイルを作成…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "文字入れ・縦/正方形")]
    }

    /// 出力 ▸ GIFとして書き出す…(保存パネルで fps・幅・範囲を決める。ショートカットは持たない)。
    static func apngExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportAPNG, title: "APNGとして書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "アニメーション PNG（透明を残せる）")
    }

    static func gifExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportGIF, title: "GIFとして書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "アニメーション GIF")
    }

    static func ymmpExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportYmmp, title: "YMM4形式(.ymmp)で書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "ゆっくりMovieMaker4 のプロジェクト")
    }

    static func webVideoExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportWebVideo, title: "WebM / AV1 / WebP / DNxHR で書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "ffmpeg があるときだけ")
    }

    static func pngWavExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportPngWav, title: "連番PNG+WAVで書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "frame_000001.png + WAV")
    }

    static func stemExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportStems, title: "レイヤーごとの音声(ステム)を書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "レイヤー名.wav(DAW 用)")
    }

    static func exoExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportExo, title: "exo形式(.exo)で書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "AviUtl 拡張編集用")
    }

    static func fcpXmlExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportFcpXml, title: "FCP XML形式(.xml)で書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "Premiere 等とタイムラインをやり取り")
    }

    static func edlExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportEdl, title: "EDL形式(.edl)で書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "CMX 3600 のカットリスト")
    }

    static func otioImport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .importOtio, title: "OTIO を読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "OpenTimelineIO(.otio)のタイムラインを取り込む")
    }

    static func ymmpImport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .importYmmp, title: "YMM4プロジェクト(.ymmp)を読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "ゆっくりMovieMaker4 のプロジェクトを取り込む")
    }

    static func edlImport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .importEdl, title: "EDLを読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "CMX 3600(.edl)のカットリストを取り込む")
    }

    static func exoImport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .importExo, title: "AviUtl プロジェクト(.exo)を読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "AviUtl 拡張編集(.exo)のタイムラインを取り込む")
    }

    static func otioExport(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .exportOtio, title: "OTIO で書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "OpenTimelineIO(.otio)。Resolve 等とやり取り")
    }

    /// 出力 ▸ プラグイン形式で書き出す ▸ 各形式(F-1。登録済みプラグインが提供する形式だけが並ぶ)。
    static func pluginExportItems(_ s: MenuState) -> [MenuItemSpec] {
        s.pluginExportFormats.map {
            MenuItemSpec(command: .exportPluginFormat($0.id), title: $0.name, shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: $0.detail ?? "プラグイン形式")
        }
    }

    /// 出力 ▸ 書き出しキューに追加… / 書き出しキューを表示…(ショートカットは持たない)。
    static func scopeItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .showScopes, title: "スコープ…", shortcut: nil, enabled: true, checked: nil, hint: "波形・ヒストグラム(今のコマ)")
    }

    /// 表示 ▸ スコープパネル(画面の下に常駐。チェックで出し入れ)。
    static func scopePanelItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .toggleScopePanel, title: "スコープパネル", shortcut: nil, enabled: true, checked: s.scopePanelVisible, hint: "画面の下に常駐するスコープ(再生ヘッドを追う)")
    }

    /// 出力 ▸ 使用クリップ一覧…(クリップが 1 つ以上あるとき。ショートカットは持たない)。
    static func noteListItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .noteList, title: "注記一覧…", shortcut: nil, enabled: s.hasNotes, checked: nil, hint: "クリップのメモの表")
    }

    /// 出力 ▸ 台本を書き出す… / 絵コンテを書き出す…(ショートカットなし)。
    static func scriptStoryboardItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .exportScript, title: "台本を書き出す…", shortcut: nil, enabled: s.hasVoiceClips, checked: nil, hint: "声のセリフを「名前: セリフ」で"),
         MenuItemSpec(command: .exportStoryboard, title: "絵コンテを書き出す…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "代表フレーム 12 枚の PNG")]
    }

    /// 出力 ▸ 台本CSVを読み込む… / 台本をCSVで書き出す…(ショートカットなし)。
    static func scriptCSVItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .importScriptCSV, title: "台本CSVを読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "CSV を台本欄へ"),
         MenuItemSpec(command: .exportScriptCSV, title: "台本をCSVで書き出す…", shortcut: nil, enabled: s.hasVoiceClips, checked: nil, hint: "キャラ・セリフ・読み・字幕・表情")]
    }

    static func clipListItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .clipList, title: "使用クリップ一覧…", shortcut: nil, enabled: s.hasClips, checked: nil, hint: "レイヤー・時間・素材の表")
    }

    static func loudnessItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .measureLoudness, title: "ラウドネスを測る…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "LUFS と真のピーク")
    }

    static func trackMixerItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .trackMixer, title: "トラックミキサー…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "レイヤーごとの音量・パン・ミュート・ソロ")
    }

    static func exportQueueItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .queueExport, title: "書き出しキューに追加…", shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: "今の設定で MP4"),
         MenuItemSpec(command: .showExportQueue, title: "書き出しキューを表示…", shortcut: nil, enabled: s.canEdit, checked: nil)]
    }

    /// 出力 ▸ 書き出しプリセット: 組み込み + 保存したプリセット(`custom` は呼び出し側が読んで渡す)。
    static func exportPresets(_ s: MenuState, custom: [CustomExportPreset] = []) -> [MenuItemSpec] {
        ExportPreset.allCases.map {
            MenuItemSpec(command: .exportPreset($0), title: $0.title, shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil, hint: $0.summary)
        } + custom.map {
            MenuItemSpec(command: .exportCustomPreset($0.name), title: $0.name, shortcut: nil, enabled: s.canEdit && s.canExport, checked: nil,
                         hint: "\($0.width)×\($0.height) · \(OutputPlan.codecLabel($0.codec))")
        }
    }

    /// 出力 ▸ 書き出しプリセット ▸ 現在の設定をプリセットに保存…(ショートカットは持たない)。
    static func saveCustomPreset(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .saveCustomPreset, title: "現在の設定をプリセットに保存…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "名前を付けて保存")
    }

    // MARK: クリップメニュー

    /// 追加(テキスト・ぼかし範囲)。
    static func addQRCode(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .addQRCode, title: "QRコードを追加…", shortcut: nil, enabled: s.canEdit, checked: nil)
    }
    /// クリップ ▸ 立ち絵を追加…(立ち絵素材を選ぶ / フォルダ・PSD を取り込む。再生位置に立ち絵クリップを置く。ショートカットなし)
    static func addTachie(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .addTachie, title: "立ち絵を追加…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "再生位置に立ち絵クリップ")
    }

    /// クリップ ▸ 立ち絵クリップを声の長さに合わせる(連動する声の最初〜最後に。ショートカットなし)
    static func fitTachie(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .fitTachieToVoice, title: "立ち絵クリップを声の長さに合わせる", shortcut: nil, enabled: s.canEdit && s.canFitTachie, checked: nil, hint: "連動する声の範囲に")
    }

    static func clipAdd(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .addText, title: "テキストを追加", shortcut: cmd("t", shift: true), enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .addBlur, title: "ぼかし範囲を追加", shortcut: cmd("b", shift: true), enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .addAdjustment, title: "調整レイヤーを追加", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "下の全レイヤーに効く"),
         MenuItemSpec(command: .addVisualizer, title: "音声ビジュアライザを追加", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "合成音声の大きさで動く"),
         addQRCode(s),
         aiImage(s),
         generatedImageItem(s),
         generatedVideoItem(s),
         generatedAudioItem(s),
         generatedMusicItem(s),
         generatedSoundscapeItem(s),
         generativeExtendItem(s),
         addTachie(s)]
    }

    /// クリップ ▸ 図形を追加 ▸ 四角形・楕円・線・矢印・星(ショートカットは持たない)。
    static func shapeItems(_ s: MenuState) -> [MenuItemSpec] {
        FigureKind.allCases.map {
            MenuItemSpec(command: .addShape($0), title: $0.title, shortcut: nil, enabled: s.canEdit, checked: nil)
        }
    }

    /// クリップ ▸ スタンプを追加 ▸ 組み込みの 24 種(ショートカットは持たない)。
    static func stampItems(_ s: MenuState) -> [MenuItemSpec] {
        StampCatalog.items.map {
            MenuItemSpec(command: .addStamp($0.emoji), title: "\($0.emoji) \($0.title)", shortcut: nil, enabled: s.canEdit, checked: nil)
        }
    }

    /// クリップ ▸ AIで画像を作る…(ローカルのコマンドが画像を書く。送る前に内容を確認。ショートカットは持たない)
    static func aiImage(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .aiImage, title: "AIで画像を作る…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "ローカルのコマンド")
    }

    /// クリップ ▸ AIで画像を生成(API)…(ユーザーの API アカウントで生成。未設定のあいだは無効表示。ショートカットは持たない)
    static func generatedImageItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .generateImageAPI, title: "AIで画像を生成(API)…", shortcut: nil,
                     enabled: s.canEdit && s.imageGenerationConfigured, checked: nil,
                     hint: s.imageGenerationConfigured ? "クラウドの画像生成API" : "未設定のため使えません")
    }

    /// クリップ ▸ AIで動画を生成(API)…(W5-4。非同期ジョブをポーリング。未設定のあいだは無効表示)
    static func generatedVideoItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .generateVideoAPI, title: "AIで動画を生成(API)…", shortcut: nil,
                     enabled: s.canEdit && s.videoGenerationConfigured, checked: nil,
                     hint: s.videoGenerationConfigured ? "クラウドの動画生成API" : "未設定のため使えません")
    }

    /// クリップ ▸ AIで効果音を生成(API)…(W5-4。音声生成の設定を使う)
    static func generatedAudioItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .generateAudioAPI, title: "AIで効果音を生成(API)…", shortcut: nil,
                     enabled: s.canEdit && s.audioGenerationConfigured, checked: nil,
                     hint: s.audioGenerationConfigured ? "クラウドの音声生成API" : "未設定のため使えません")
    }

    /// クリップ ▸ AIで音楽を生成(API)…(W5-4。音声生成の設定を使う)
    static func generatedMusicItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .generateMusicAPI, title: "AIで音楽を生成(API)…", shortcut: nil,
                     enabled: s.canEdit && s.audioGenerationConfigured, checked: nil,
                     hint: s.audioGenerationConfigured ? "クラウドの音声生成API" : "未設定のため使えません")
    }

    /// クリップ ▸ AIでサウンドスケープを生成(API)…(W5-4。音声生成の設定を使う)
    static func generatedSoundscapeItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .generateSoundscapeAPI, title: "AIでサウンドスケープを生成(API)…", shortcut: nil,
                     enabled: s.canEdit && s.audioGenerationConfigured, checked: nil,
                     hint: s.audioGenerationConfigured ? "クラウドの音声生成API" : "未設定のため使えません")
    }

    /// クリップ ▸ 生成延長(API)…(W5-4。選択クリップが動画/音声で、その種類の設定が済んでいるときだけ有効)
    static func generativeExtendItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .generativeExtend, title: "生成延長(API)…", shortcut: nil,
                     enabled: s.canEdit && s.canGenerativeExtend && s.generativeExtendConfigured, checked: nil,
                     hint: s.generativeExtendConfigured ? "選択クリップの前後に生成" : "未設定のため使えません")
    }

    /// ファイル ▸ 生成メディア(API)の設定…(エンドポイント・モデル・APIキー。ショートカットは持たない)
    static func imageGenerationSettingsItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .imageGenerationSettings, title: "生成メディア(API)の設定…", shortcut: nil, enabled: s.canEdit, checked: nil)
    }

    /// 分割・複製・削除(S / Delete は KeyRouter が受けるので、メニューにはキーを付けずヒントだけ添える)。
    static func clipEdit(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .split, title: "クリップを分割", shortcut: nil, enabled: s.canEdit && s.canSplit, checked: nil, hint: "S"),
         MenuItemSpec(command: .duplicate, title: "クリップを複製", shortcut: cmd("d"), enabled: s.canEdit && s.hasSelection, checked: nil),
         clipLockItem(s),
         clipMuteItem(s),
         fitTachie(s),
         MenuItemSpec(command: .delete, title: "クリップを削除", shortcut: nil, enabled: s.canEdit && s.hasSelection, checked: nil, hint: "⌫"),
         MenuItemSpec(command: .rippleDelete, title: "すき間を詰めて削除", shortcut: MenuShortcut(key: .delete, modifiers: [.option, .command]), enabled: s.canEdit && s.hasSelection, checked: nil),
         MenuItemSpec(command: .alignToPlayhead, title: "選択クリップを再生ヘッドに揃える", shortcut: nil, enabled: s.canEdit && s.hasSelection, checked: nil, hint: "一番手前の頭を再生ヘッドへ"),
         MenuItemSpec(command: .concatenateClips, title: "選択クリップをつなげて並べる", shortcut: nil, enabled: s.canEdit && s.selectionCount >= 2, checked: nil, hint: "2 つ以上選ぶ"),
         MenuItemSpec(command: .nudgeEarlier, title: "1 コマ前へ動かす", shortcut: nil, enabled: s.canEdit && s.hasSelection, checked: nil),
         MenuItemSpec(command: .nudgeLater, title: "1 コマ後ろへ動かす", shortcut: nil, enabled: s.canEdit && s.hasSelection, checked: nil),
         MenuItemSpec(command: .stabilizeToggle, title: "手ぶれ補正（映像を滑らかにする）", shortcut: nil, enabled: s.canEdit && s.canStabilize, checked: s.canStabilize ? s.isStabilized : nil),
         MenuItemSpec(command: .autoReframe, title: "縦動画に自動リフレーム", shortcut: nil, enabled: s.canEdit && s.canAutoReframe, checked: nil),
         MenuItemSpec(command: .motionTrack, title: "動きに追従させる", shortcut: nil, enabled: s.canEdit && s.canMotionTrack, checked: nil),
         MenuItemSpec(command: .cameraAnalyze, title: "3Dカメラ解析", shortcut: nil, enabled: s.canEdit && s.canCameraAnalyze, checked: nil),
         MenuItemSpec(command: .pseudoCameraSheet, title: "擬似カメラロール…", shortcut: nil, enabled: s.canEdit && s.hasSelection, checked: nil, hint: "被写体を追う仮想カメラ"),
         MenuItemSpec(command: .compoundGroup, title: "複合クリップにまとめる", shortcut: nil, enabled: s.canEdit && s.canCompoundGroup, checked: nil),
         MenuItemSpec(command: .compoundUngroup, title: "複合クリップを解除", shortcut: nil, enabled: s.canEdit && s.canCompoundUngroup, checked: nil),
         MenuItemSpec(command: .compoundEnter, title: "複合クリップの中を編集", shortcut: nil, enabled: s.canEdit && s.canCompoundEnter, checked: nil, hint: "タイムラインで複合クリップをダブルクリックしても入れます"),
         MenuItemSpec(command: .compoundExit, title: "複合クリップから出る", shortcut: nil, enabled: s.hasDocument && s.isInsideCompound, checked: nil),
         MenuItemSpec(command: .sceneCreateFromSelection, title: "選択からシーンを作成", shortcut: nil, enabled: s.canEdit && s.canSceneCreate, checked: nil, hint: "選んだクリップを新しいシーンにまとめて置き換える"),
         MenuItemSpec(command: .sceneList, title: "シーン一覧…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "名前付きの独立タイムラインを作成・配置・再利用"),
         MenuItemSpec(command: .sceneEnter, title: "シーンを開く", shortcut: nil, enabled: s.canEdit && s.canSceneEnter, checked: nil, hint: "シーンの中身をタイムラインで編集"),
         MenuItemSpec(command: .sceneExit, title: "シーンから出る", shortcut: nil, enabled: s.hasDocument && s.isInsideScene, checked: nil),
         MenuItemSpec(command: .groupClips, title: "グループにする", shortcut: nil, enabled: s.canEdit && s.selectionCount >= 2, checked: nil, hint: "レイヤーをまたいで、まとめて移動・複製・削除"),
         MenuItemSpec(command: .ungroupClips, title: "グループを解除", shortcut: nil, enabled: s.canEdit && s.selectionHasGroup, checked: nil),
         groupDisabledItem(s),
         MenuItemSpec(command: .groupToCompound, title: "グループを複合クリップにまとめる(画像を合成)", shortcut: nil, enabled: s.canEdit && s.selectionHasGroup, checked: nil, hint: "合成は複合クリップの描画が担当")]
    }

    /// クリップ ▸ グループを無効にする / 有効にする(選択のグループの状態でラベルが変わる。ショートカットなし)。
    static func groupDisabledItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .groupToggleDisabled, title: s.selectionGroupDisabled ? "グループを有効にする" : "グループを無効にする", shortcut: nil,
                     enabled: s.canEdit && s.selectionHasGroup, checked: nil, hint: "無効にすると絵も音も出ません")
    }

    /// クリップ ▸ クリップをロック / ロックを解除(選択の状態でラベルが変わる。ショートカットなし)。
    static func clipLockItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .clipLock, title: s.clipsLocked ? "クリップのロックを解除" : "クリップをロック", shortcut: nil,
                     enabled: s.canEdit && s.hasSelection, checked: nil, hint: "移動・トリム・分割・削除を防ぐ")
    }

    /// クリップ ▸ クリップを消音 / 消音を解除(選択の状態でラベルが変わる。ショートカットなし)。
    static func clipMuteItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .clipMute, title: s.clipsMuted ? "クリップの消音を解除" : "クリップを消音", shortcut: nil,
                     enabled: s.canEdit && s.canMuteClip, checked: nil, hint: "このクリップだけ鳴らさない")
    }

    /// クリップ ▸ 音声 ▸ 声として扱う / 声として扱うのをやめる(選択の状態でラベルが変わる。ショートカットなし)。
    static func treatAsVoiceItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .treatAsVoice, title: s.clipsTreatedAsVoice ? "声として扱うのをやめる" : "声として扱う", shortcut: nil,
                     enabled: s.canEdit && s.canTreatAsVoice, checked: nil, hint: "録音した話し声で BGM を下げる")
    }

    static func clipTrim(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .trimBefore, title: "再生位置より前を切り落とす", shortcut: MenuShortcut(key: "[", modifiers: [.option, .command]), enabled: s.canEdit && s.canTrim, checked: nil),
         MenuItemSpec(command: .trimAfter, title: "再生位置より後ろを切り落とす", shortcut: MenuShortcut(key: "]", modifiers: [.option, .command]), enabled: s.canEdit && s.canTrim, checked: nil),
         rollEditItem(s), slipEditItem(s), slideEditItem(s), splitEditItem(s)] + rippleItems(s) + [
         MenuItemSpec(command: .mergeSplits, title: "分割点を統合", shortcut: nil, enabled: s.canEdit && s.hasMergeableSplits, checked: nil, hint: "同じ素材の続きを 1 つに")]
    }

    /// クリップ ▸ ロール編集…(隣り合う 2 つのクリップの境界を動かす)。タイムラインでは境界を ⌥ ドラッグでも。
    static func rollEditItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .rollEdit, title: "ロール編集…", shortcut: nil, enabled: s.canEdit && s.canRoll, checked: nil, hint: "境界を動かす。⌥ ドラッグでも")
    }

    /// クリップ ▸ スリップ編集…(位置と長さはそのままで、使う素材の区間をずらす)。タイムラインではクリップ本体を ⌥⇧ ドラッグでも。
    static func slipEditItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .slipEdit, title: "スリップ編集…", shortcut: nil, enabled: s.canEdit && s.canSlip, checked: nil, hint: "素材の区間をずらす。⌥⇧ ドラッグでも")
    }

    /// クリップ ▸ スライド編集…(前後に挟まれたクリップを滑らせ、前後のクリップが連動する)。タイムラインではクリップ本体を ⌥ ドラッグでも。
    static func slideEditItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .slideEdit, title: "スライド編集…", shortcut: nil, enabled: s.canEdit && s.canSlide, checked: nil, hint: "前後のクリップが連動。⌥ ドラッグでも")
    }

    /// クリップ ▸ J/Lカット…(映像の境界はそのままに、音だけのクリップの境界をずらす)。
    static func splitEditItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .splitEdit, title: "J/Lカット…", shortcut: nil, enabled: s.canEdit && s.canSplitEdit, checked: nil, hint: "音の境界だけをずらす")
    }

    /// クリップ ▸ リップルトリム(頭 / 尻を再生位置へ。同じレイヤーの後ろを詰める)と、すべてのレイヤーを対象にする設定。タイムラインでは端を ⌘ ドラッグでも。
    static func rippleItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .rippleTrimHead, title: "リップルトリム(頭)を再生位置へ", shortcut: nil, enabled: s.canEdit && s.canRippleHead, checked: nil, hint: "後ろのクリップを詰める。端を ⌘ ドラッグでも"),
         MenuItemSpec(command: .rippleTrimTail, title: "リップルトリム(尻)を再生位置へ", shortcut: nil, enabled: s.canEdit && s.canRippleTail, checked: nil, hint: "後ろのクリップを詰める。端を ⌘ ドラッグでも"),
         MenuItemSpec(command: .rippleAllLayersToggle, title: "リップルトリムをすべてのレイヤーに", shortcut: nil, enabled: s.canEdit, checked: s.rippleAllLayers, hint: "オフは同じレイヤーだけ")]
    }

    /// クリップ ▸ マルチカメラ(サブメニュー): 作る… / 切替… / 再生位置からアングル 1〜9 に切り替える。ショートカットは付けない(1〜9 のキーは切替シートの中だけ)。
    static func multicamItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .multicamCreate, title: "マルチカメラを作る…", shortcut: nil, enabled: s.canEdit && s.canMulticamCreate, checked: nil, hint: "映像クリップを 2〜9 個選ぶ。音で同期"),
         MenuItemSpec(command: .multicamSwitch, title: "マルチカメラ切替…", shortcut: nil, enabled: s.canEdit && s.hasMulticam, checked: nil, hint: "再生しながら 1〜9 のキーで切り替える")]
            + (0..<Multicam.maxAngles).map { i in
                MenuItemSpec(command: .multicamCut(i), title: "再生位置からアングル \(i + 1) に切り替え", shortcut: nil, enabled: s.canEdit && s.multicamAngleCount > i, checked: nil)
            }
    }

    static func clipNavigate(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .prevClip, title: "前のクリップを選択", shortcut: MenuShortcut(key: "[", modifiers: .command), enabled: s.canEdit && s.hasPrevClip, checked: nil),
         MenuItemSpec(command: .nextClip, title: "次のクリップを選択", shortcut: MenuShortcut(key: "]", modifiers: .command), enabled: s.canEdit && s.hasNextClip, checked: nil),
         MenuItemSpec(command: .moveLayerUp, title: "選択クリップを上のレイヤーへ", shortcut: MenuShortcut(key: "[", modifiers: [.shift, .command]), enabled: s.canEdit && s.canMoveUp, checked: nil),
         MenuItemSpec(command: .moveLayerDown, title: "選択クリップを下のレイヤーへ", shortcut: MenuShortcut(key: "]", modifiers: [.shift, .command]), enabled: s.canEdit && s.canMoveDown, checked: nil),
         MenuItemSpec(command: .selectClipAtPlayhead, title: "再生位置のクリップを選ぶ", shortcut: MenuShortcut(key: .upArrow, modifiers: [.control, .option]), enabled: s.canEdit && s.hasClips, checked: nil, hint: "手前のクリップ"),
         MenuItemSpec(command: .cycleOverlapping, title: "重なったクリップを巡回選択", shortcut: nil, enabled: s.canEdit && s.overlapCount >= 2, checked: nil, hint: "プレビューを ⌥ クリックでも"),
         MenuItemSpec(command: .selectShortClips, title: "短いクリップを選ぶ", shortcut: nil, enabled: s.canEdit && s.hasShortClips, checked: nil, hint: "6 コマ未満"),
         MenuItemSpec(command: .sourceUsage, title: "元素材の使用範囲を表示", shortcut: nil, enabled: s.hasSourceUsage, checked: nil, hint: "選んだクリップが使う素材の区間"),
         MenuItemSpec(command: .matchFrame, title: "マッチフレーム", shortcut: nil, enabled: s.canEdit && s.canMatchFrame, checked: nil, hint: "再生位置のコマを素材側で開く"),
         MenuItemSpec(command: .sourceEdit, title: "素材を挿入・上書き…", shortcut: nil, enabled: s.canEdit && s.hasMediaPool, checked: nil, hint: "素材リストから再生位置へ")]
    }

    static func clipLayerAndVoice(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .addLayer, title: "レイヤーを追加", shortcut: cmd("l", shift: true), enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .regenerateVoice, title: "選択クリップの音声を作り直す", shortcut: MenuShortcut(key: "r", modifiers: [.command, .option]), enabled: s.canEdit && s.isVoiceSelected, checked: nil),
         MenuItemSpec(command: .toggleVoiceRipple, title: "音声の作り直しで後続を詰める", shortcut: nil, enabled: s.canEdit, checked: s.voiceRipple, hint: "尺が変わった分だけ後ろをずらす"),
         aiRewrite(s),
         MenuItemSpec(command: .speechShare, title: "話者ごとの発話時間を表示", shortcut: nil, enabled: s.canEdit && s.hasClips, checked: nil, hint: "セリフの長さから")]
    }

    /// クリップ ▸ 比べる・写す・まとめて作る(テイク比較・候補の差し替え・別プロジェクトへ複製・サブクリップの一括作成。ショートカットなし)。
    static func clipCompareAndTransfer(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .compareTakes, title: "同じセリフのテイクを比較…", shortcut: nil, enabled: s.canEdit && s.hasTakeGroups, checked: nil, hint: "長さ・音量・無音を並べて試聴"),
         MenuItemSpec(command: .candidateSwap, title: "候補クリップを比較して差し替え…", shortcut: nil, enabled: s.canEdit && s.canCandidateSwap, checked: nil, hint: "素材だけを取り替えて見比べる"),
         MenuItemSpec(command: .transferClips, title: "選択クリップを別プロジェクトへ複製…", shortcut: nil, enabled: s.canEdit && s.selectionCount > 0, checked: nil, hint: "レイヤーと時刻をそのまま"),
         MenuItemSpec(command: .subclipBatch, title: "範囲を指定してサブクリップを一括作成…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "複数の素材から、再生位置へ順に並べる")]
    }

    /// クリップメニューの全項目(区切りごとのグループ)。
    static func clipMenu(_ s: MenuState) -> [[MenuItemSpec]] {
        [clipAdd(s), clipEdit(s), clipTrim(s), clipNavigate(s), clipLayerAndVoice(s), clipCompareAndTransfer(s)]
    }

    /// 編集メニューのクリップのコピー / 切り取り / 貼り付け / 全選択。ショートカットは付けない(⌘C ⌘X ⌘V ⌘A は標準の項目が responder chain で
    /// 受けるので、入力欄のコピーと貼り付けを壊さない)。このメニュー項目は、フォーカスがどこにあってもクリップに対して働く。
    static func clipboardItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .copyClips, title: "クリップをコピー", shortcut: nil, enabled: s.canEdit && s.selectionCount > 0, checked: nil),
         MenuItemSpec(command: .cutClips, title: "クリップを切り取り", shortcut: nil, enabled: s.canEdit && s.selectionCount > 0, checked: nil),
         MenuItemSpec(command: .pasteClips, title: "クリップを貼り付け", shortcut: nil, enabled: s.canEdit && s.canPasteClips, checked: nil),
         MenuItemSpec(command: .selectAllClips, title: "すべてのクリップを選択", shortcut: nil, enabled: s.canEdit && s.hasClips, checked: nil)]
    }

    /// クリップメニュー ▸ レイヤー(ロック・ソロ・高さ)。対象は選んだクリップのレイヤー(無ければヘッダーで選んだレイヤー)。
    static func layerItems(_ s: MenuState) -> [MenuItemSpec] {
        let on = s.canEdit && s.hasLayerTarget
        return [MenuItemSpec(command: .layerLock, title: "レイヤーをロック", shortcut: nil, enabled: on, checked: on ? s.layerLocked : false),
                MenuItemSpec(command: .layerSolo, title: "レイヤーをソロ", shortcut: nil, enabled: on, checked: on ? s.layerSolo : false),
                MenuItemSpec(command: .layerSyncLock, title: "同期ロック", shortcut: nil, enabled: on, checked: on ? s.layerSyncLocked : false, hint: "挿入編集で一緒に後ろへずらす"),
                MenuItemSpec(command: .layerTarget, title: "トラックターゲットにする", shortcut: nil, enabled: on, checked: on ? s.layerIsTarget : false, hint: "素材・テキスト・字幕の行き先")]
    }

    /// クリップメニュー ▸ レイヤー ▸ レイヤーを削除…(確認ダイアログが出る。ショートカットなし)。
    static func layerDeleteItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .layerDelete, title: "レイヤーを削除…", shortcut: nil,
                     enabled: s.canEdit && s.hasLayerTarget && s.layerDeleteBlocked == nil, checked: nil)
    }

    static func layerHeightItems(_ s: MenuState) -> [MenuItemSpec] {
        let on = s.canEdit && s.hasLayerTarget
        return LayerHeight.allCases.map {
            MenuItemSpec(command: .layerHeight($0), title: "高さ: \($0.title)", shortcut: nil, enabled: on, checked: on && s.layerHeight == $0)
        }
    }

    /// 編集 ▸ 検索と置換…(文字とセリフの一括置換)。⌘F は標準の検索に任せ、ショートカットは付けない。
    static func findReplace(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .findReplace, title: "検索と置換…", shortcut: nil, enabled: s.canEdit && s.hasTextTargets, checked: nil)
    }

    /// 編集メニューに残すもの(キャラクターと台本)。
    static func editAdd(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .addCharacter, title: "キャラクターを追加", shortcut: cmd("c", shift: true), enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .makeVoices, title: "台本から音声を作る", shortcut: cmd(.return), enabled: s.canEdit, checked: nil)]
    }

    /// 再生(Space / Home / ← / → は KeyRouter が受けるので、キーは付けない)。
    static func playback(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .playPause, title: "再生 / 停止", shortcut: nil, enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .toStart, title: "先頭へ戻る", shortcut: nil, enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .stepBack, title: "1コマ戻る", shortcut: nil, enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .stepForward, title: "1コマ進む", shortcut: nil, enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .toggleRangeLoop, title: "範囲をループ再生", shortcut: nil, enabled: s.canEdit && s.hasRange, checked: s.rangeLoop, hint: "書き出し範囲")]
            + trimLoopItems(s) + auditionItems(s)
    }

    /// 再生 ▸ 重なったクリップの音だけ試聴(スクラブで対象だけが鳴る)・次の重なったクリップへ(ショートカットなし)。
    static func auditionItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .toggleAudition, title: "重なったクリップの音だけ試聴", shortcut: nil,
                      enabled: s.canEdit && (s.auditionActive || s.auditionCandidateCount >= 1), checked: s.auditionActive ? true : nil,
                      hint: "再生位置を動かすと、選んだクリップだけが鳴る"),
         MenuItemSpec(command: .cycleAudition, title: "次の重なったクリップを試聴", shortcut: nil,
                      enabled: s.canEdit && s.auditionCandidateCount >= 2, checked: nil)]
    }

    /// 再生 ▸ トリム点 / 選択クリップの反復再生(ショートカットなし)。
    static func trimLoopItems(_ s: MenuState) -> [MenuItemSpec] {
        let w = TrimLoop.normalizedHalfWidth(s.trimLoopHalfWidth)
        let wl = w == 0.5 ? "0.5" : String(Int(w))
        return [MenuItemSpec(command: .toggleTrimLoop, title: "トリム点を反復再生", shortcut: nil, enabled: s.canEdit && s.hasClips, checked: s.trimLoopActive ? true : nil, hint: "再生位置の前後 \(wl) 秒"),
                MenuItemSpec(command: .toggleClipLoop, title: "選択クリップを反復再生", shortcut: nil, enabled: s.canEdit && s.hasSelection, checked: nil)]
    }

    /// 再生 ▸ 反復再生の幅(前後 0.5 / 1 / 2 秒。現在の選択にチェック)。
    static func trimLoopWidthItems(_ s: MenuState) -> [MenuItemSpec] {
        let cur = TrimLoop.normalizedHalfWidth(s.trimLoopHalfWidth)
        return TrimLoop.halfWidthChoices.map { w in
            MenuItemSpec(command: .trimLoopWidth(w), title: "前後 \(w == 0.5 ? "0.5" : String(Int(w))) 秒", shortcut: nil, enabled: s.canEdit, checked: w == cur)
        }
    }

    // MARK: 移動メニュー

    private static func opt(_ k: KeyEquivalent, command: Bool = false) -> MenuShortcut {
        MenuShortcut(key: k, modifiers: command ? [.option, .command] : .option)
    }

    /// 先頭・末尾(Home / End は KeyRouter が受けるのでヒントだけ)。
    static func gotoEnds(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .goStart, title: "先頭へ", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "Home"),
         MenuItemSpec(command: .goEnd, title: "末尾へ", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "End")]
    }

    static func gotoNeighbours(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .prevEdit, title: "前のクリップの境目へ", shortcut: opt(.leftArrow, command: true), enabled: s.canEdit && s.hasPrevEdit, checked: nil),
         MenuItemSpec(command: .nextEdit, title: "次のクリップの境目へ", shortcut: opt(.rightArrow, command: true), enabled: s.canEdit && s.hasNextEdit, checked: nil),
         MenuItemSpec(command: .prevGap, title: "前の空白へ", shortcut: MenuShortcut(key: .leftArrow, modifiers: [.control, .option]), enabled: s.canEdit && s.hasGaps, checked: nil, hint: "何も映らない区間"),
         MenuItemSpec(command: .nextGap, title: "次の空白へ", shortcut: MenuShortcut(key: .rightArrow, modifiers: [.control, .option]), enabled: s.canEdit && s.hasGaps, checked: nil, hint: "何も映らない区間"),
         MenuItemSpec(command: .prevLine, title: "前のセリフへ", shortcut: MenuShortcut(key: .leftArrow, modifiers: [.control, .command]), enabled: s.canEdit && s.hasPrevLine, checked: nil),
         MenuItemSpec(command: .nextLine, title: "次のセリフへ", shortcut: MenuShortcut(key: .rightArrow, modifiers: [.control, .command]), enabled: s.canEdit && s.hasNextLine, checked: nil)]
    }

    static func gotoTime(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .jumpToTime, title: "時間を指定して移動…", shortcut: cmd("j"), enabled: s.canEdit, checked: nil)
    }

    static func markerItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .addMarker, title: "マーカーを追加", shortcut: MenuShortcut(key: "m", modifiers: [.control, .command]), enabled: s.canEdit && !s.markerAtPlayhead, checked: nil),
         MenuItemSpec(command: .renameMarker, title: "マーカーを名前変更…", shortcut: nil, enabled: s.canEdit && s.markerAtPlayhead, checked: nil),
         MenuItemSpec(command: .prevMarker, title: "前のマーカーへ", shortcut: opt(.upArrow, command: true), enabled: s.canEdit && s.hasPrevMarker, checked: nil),
         MenuItemSpec(command: .nextMarker, title: "次のマーカーへ", shortcut: opt(.downArrow, command: true), enabled: s.canEdit && s.hasNextMarker, checked: nil),
         MenuItemSpec(command: .deleteMarker, title: "マーカーを削除", shortcut: nil, enabled: s.canEdit && s.markerAtPlayhead, checked: nil),
         MenuItemSpec(command: .clearMarkers, title: "すべてのマーカーを消去", shortcut: nil, enabled: s.canEdit && !s.markers.isEmpty, checked: nil)]
    }

    /// マーカー一覧の 1 項目の題(時刻と名前)。
    static func markerTitle(_ m: MenuState.MarkerItem) -> String { "\(timecode(m.time))  \(m.name)" }

    /// 移動 ▸ マーカーの色(再生位置のマーカーに効く。ショートカットは持たない)。
    static func markerColorItems(_ s: MenuState) -> [MenuItemSpec] {
        MarkerColor.allCases.map { c in
            MenuItemSpec(command: .markerColor(c), title: c.title, shortcut: nil, enabled: s.canEdit && s.markerAtPlayhead,
                         checked: s.markerAtPlayhead && s.playheadMarkerColor == c)
        }
    }

    static func reviewCommentItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .addReviewComment, title: "レビューコメントを追加…", shortcut: nil, enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .reviewCommentList, title: "レビューコメント一覧…", shortcut: nil, enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .exportReviewComments, title: "レビューコメントを書き出す…", shortcut: nil, enabled: s.canEdit && !s.reviewComments.isEmpty, checked: nil),
         MenuItemSpec(command: .importReviewComments, title: "レビューコメントを読み込む…", shortcut: nil, enabled: s.canEdit, checked: nil)]
    }

    static func reviewCommentTitle(_ c: MenuState.ReviewCommentItem) -> String {
        "\(timecode(c.time))  \(c.body)" + (c.resolved ? " ✓" : "")
    }

    static func reviewCommentList(_ s: MenuState) -> [MenuItemSpec] {
        s.reviewComments.map { MenuItemSpec(command: .jumpToReviewComment($0.id), title: reviewCommentTitle($0), shortcut: nil, enabled: s.canEdit, checked: $0.resolved) }
    }

    static func markerList(_ s: MenuState) -> [MenuItemSpec] {
        s.markers.map { MenuItemSpec(command: .jumpToMarker($0.id), title: markerTitle($0), shortcut: nil, enabled: s.canEdit, checked: nil) }
    }

    // MARK: キーフレーム / アニメーション(クリップメニューのサブメニュー)

    static func keyframeItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .toggleKeyframe, title: "キーフレームを追加/削除", shortcut: MenuShortcut(key: "k", modifiers: [.option, .command]), enabled: s.canEdit && s.canKeyframe, checked: nil),
         MenuItemSpec(command: .prevKeyframe, title: "前のキーフレームへ", shortcut: MenuShortcut(key: ",", modifiers: [.option, .command]), enabled: s.canEdit && s.hasPrevKeyframe, checked: nil),
         MenuItemSpec(command: .nextKeyframe, title: "次のキーフレームへ", shortcut: MenuShortcut(key: ".", modifiers: [.option, .command]), enabled: s.canEdit && s.hasNextKeyframe, checked: nil),
         MenuItemSpec(command: .clearKeyframes, title: "すべてのキーフレームを消去", shortcut: nil, enabled: s.canEdit && s.hasKeyframes, checked: nil)]
    }

    static func animationItems(_ s: MenuState) -> [MenuItemSpec] {
        AnimationPreset.allCases.map {
            MenuItemSpec(command: .animationPreset($0), title: $0.title, shortcut: nil, enabled: s.canEdit && s.canAnimatePreset, checked: nil)
        }
    }

    /// クリップ ▸ ビートでアニメーション(拍パルスはクリップの範囲にマーカーがあるとき、シェイクは画像・動画・文字なら。1 回の Undo)。
    /// クリップ ▸ ビートでカット: 範囲内のマーカー(拍)すべてで割る。トランジション付きは映像・画像のみ(音声は割るだけ)。1 回の Undo。
    static func beatCutItems(_ s: MenuState) -> [MenuItemSpec] {
        let base = s.canEdit && s.canBeatCut && s.hasBeatCutPoints
        let plain = MenuItemSpec(command: .beatCut(nil), title: "拍でカット", shortcut: nil, enabled: base, checked: nil, hint: "音MAD")
        let withTr = BeatCut.CutTransition.allCases.map {
            MenuItemSpec(command: .beatCut($0), title: "拍でカット＋\($0.title)", shortcut: nil, enabled: base && s.canTransition, checked: nil, hint: "音MAD")
        }
        return [plain] + withTr
    }

    static func beatKeyframeItems(_ s: MenuState) -> [MenuItemSpec] {
        BeatKeyframePreset.allCases.map {
            MenuItemSpec(command: .beatKeyframe($0), title: $0.title, shortcut: nil, enabled: s.canEdit && s.canAnimatePreset && (!$0.needsBeats || s.hasBeatsInClip), checked: nil, hint: "音MAD")
        }
    }

    // MARK: トランジション(クリップメニューのサブメニュー)

    /// 開始 / 終了の種類の選択(なし + 全種類。いまの種類に ✓)。
    static func transitionKindItems(_ s: MenuState, edge: TransitionEdge) -> [MenuItemSpec] {
        let current = edge == .in ? s.transitionInKind : s.transitionOutKind
        func cmd(_ k: TransitionKind?) -> MenuCommand { edge == .in ? .transitionIn(k) : .transitionOut(k) }
        let none = MenuItemSpec(command: cmd(nil), title: "なし", shortcut: nil, enabled: s.canEdit && s.canTransition, checked: current == nil)
        return [none] + TransitionKind.allCases.map {
            MenuItemSpec(command: cmd($0), title: $0.label, shortcut: nil, enabled: s.canEdit && s.canTransition, checked: current == $0.rawValue)
        }
    }

    static func transitionActions(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .fadeBoth, title: "両方にフェードを付ける", shortcut: MenuShortcut(key: "f", modifiers: [.option, .command]), enabled: s.canEdit && s.canTransition, checked: nil),
         MenuItemSpec(command: .clearTransitions, title: "トランジションをすべて外す", shortcut: nil, enabled: s.canEdit && s.hasTransitions, checked: nil)]
    }

    /// クリップメニュー直下の 2 項目。
    static func transitionQuick(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .crossfade, title: "クロスフェードにする", shortcut: nil, enabled: s.canEdit && s.canTransition, checked: nil),
         MenuItemSpec(command: .overlapCrossfade, title: "重ねてクロスフェード", shortcut: nil, enabled: s.canEdit && s.canTransition, checked: nil),
         MenuItemSpec(command: .fadeInOut, title: "フェードイン・アウトを付ける", shortcut: nil, enabled: s.canEdit && s.canFadeInOut, checked: nil)]
    }

    // MARK: エフェクト(クリップメニューのサブメニュー。ショートカットは付けない: ⌘C/⌘V は文字入力と衝突するため)

    static func effectKindItems(_ s: MenuState) -> [MenuItemSpec] {
        EffectKind.allCases.map { MenuItemSpec(command: .effectAdd($0), title: $0.label, shortcut: nil, enabled: s.canEdit && s.canEffect, checked: nil) }
    }

    /// クリップ ▸ エフェクト ▸ プラグインのエフェクト(F-1。登録済みプラグインが提供する種類だけが並ぶ)。
    static func pluginEffectItems(_ s: MenuState) -> [MenuItemSpec] {
        s.pluginEffectDescriptors.map {
            MenuItemSpec(command: .effectAddPlugin($0.id), title: $0.label, shortcut: nil, enabled: s.canEdit && s.canEffect, checked: nil, hint: "プラグイン")
        }
    }

    /// クリップ ▸ エフェクト ▸ 顔ぼかしの一括付与 / 一括解除(F-2。プロジェクト全体が対象で、選択は問わない)。
    static func faceBlurItems(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .faceBlurApplyAll, title: "すべてのクリップに顔ぼかしを付ける", shortcut: nil, enabled: s.canEdit && s.hasClips, checked: nil, hint: "映像・画像・複合が対象"),
         MenuItemSpec(command: .faceBlurRemoveAll, title: "顔ぼかしをすべて外す", shortcut: nil, enabled: s.canEdit && s.faceBlurCount > 0, checked: nil, hint: s.faceBlurCount > 0 ? "\(s.faceBlurCount) 件に付いています" : nil)]
    }

    static func effectPresetItems(_ s: MenuState) -> [MenuItemSpec] {
        EffectPreset.allCases.map { MenuItemSpec(command: .effectPreset($0), title: $0.title, shortcut: nil, enabled: s.canEdit && s.canEffect, checked: nil) }
    }

    /// クリップ ▸ テキスト ▸ スタイルを適用(組み込み → 保存したもの)。文字クリップを選んでいるときだけ使える。
    static func textStyleItems(_ s: MenuState) -> [MenuItemSpec] {
        s.textStyleChoices.map { MenuItemSpec(command: .textStyleApply($0.id), title: $0.name, shortcut: nil, enabled: s.canEdit && s.isTextClip, checked: nil) }
    }

    /// テキスト ▸ 一括適用 ▸ ○○(文字クリップすべて。複数選んでいればその分だけ)。
    static func textStyleAllItems(_ s: MenuState) -> [MenuItemSpec] {
        s.textStyleChoices.map { MenuItemSpec(command: .textStyleApplyAll($0.id), title: $0.name, shortcut: nil, enabled: s.canEdit && s.hasTextClips, checked: nil) }
    }

    /// クリップ ▸ テキスト ▸ 文字アニメーション(ラジオ)。
    /// クリップ ▸ 配置 ▸ 右上・右下・左上・左下に小さく(ショートカットは付けない)。
    static func pipItems(_ s: MenuState) -> [MenuItemSpec] {
        PipCorner.allCases.map { MenuItemSpec(command: .pip($0), title: $0.label, shortcut: nil, enabled: s.canEdit && s.canPip, checked: nil) }
    }

    /// クリップ ▸ 画面分割: 余白なし(上段)と余白あり(下段)。複数選んだ映像・画像を、トラック番号→開始時刻の順にセルへ(選択順ではない)。1 回の Undo。
    static func splitLayoutItems(_ s: MenuState) -> [MenuItemSpec] {
        [false, true].flatMap { gap in
            SplitPreset.allCases.map {
                MenuItemSpec(command: .splitLayout($0, gap), title: $0.label + (gap ? "（余白あり）" : ""), shortcut: nil, enabled: s.canEdit && s.canSplitLayout, checked: nil, hint: "音MAD")
            }
        }
    }

    /// テキスト ▸ カウントダウンにする(チェックで付いている表示。ショートカットは付けない)。
    static func textCounterItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .toggleCounter, title: "カウントダウンにする", shortcut: nil, enabled: s.canEdit && s.isTextClip, checked: s.isTextClip ? s.hasCounter : nil)
    }

    /// 字幕(ボイス)も同じ動きが使える(スクロールだけは文字クリップのみ)。入場メニューなのでループ専用の種類は出さない。
    static func textAnimItems(_ s: MenuState) -> [MenuItemSpec] {
        TextAnimKind.allCases.filter { !$0.isLoopOnly }.map { k in
            MenuItemSpec(command: .textAnim(k), title: k.label, shortcut: nil, enabled: s.canEdit && s.isTextLikeClip && (s.isTextClip || !k.isScroll), checked: s.isTextLikeClip && s.textAnimKind == k)
        }
    }

    static func textVerticalItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .toggleVertical, title: "縦書き", shortcut: nil, enabled: s.canEdit && s.isTextLikeClip, checked: s.isTextLikeClip ? s.isVertical : nil)
    }

    static func textPerCharItem(_ s: MenuState) -> MenuItemSpec {
        let usable = s.textAnimKind != .none && !s.textAnimKind.isScroll
        return MenuItemSpec(command: .togglePerChar, title: "1文字ずつ動かす", shortcut: nil, enabled: s.canEdit && s.isTextLikeClip && usable, checked: s.isTextLikeClip ? s.perCharInterval != nil : nil)
    }

    static func effectActions(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .effectClear, title: "エフェクトをすべて外す", shortcut: nil, enabled: s.canEdit && s.hasEffects, checked: nil),
         MenuItemSpec(command: .effectCopy, title: "エフェクトのコピー", shortcut: nil, enabled: s.canEdit && s.hasEffects, checked: nil),
         MenuItemSpec(command: .effectPaste, title: "エフェクトの貼り付け", shortcut: nil, enabled: s.canEdit && s.canEffect && s.canPasteEffects, checked: nil)]
    }

    // MARK: 速度(クリップメニューのサブメニュー。ショートカットは付けない)

    static let speedChoices: [(value: Double, title: String)] = [(0.25, "0.25倍"), (0.5, "0.5倍"), (1, "通常（1倍）"), (2, "2倍"), (4, "4倍")]

    static func speedItems(_ s: MenuState) -> [MenuItemSpec] {
        speedChoices.map { MenuItemSpec(command: .speed($0.value), title: $0.title, shortcut: nil, enabled: s.canEdit && s.canSpeed, checked: s.canSpeed ? abs(s.speedValue - $0.value) < 1e-9 : nil) }
        + [MenuItemSpec(command: .toggleReverse, title: "逆再生にする", shortcut: nil, enabled: s.canEdit && s.canSpeed, checked: s.canSpeed ? s.isReversed : nil)]
    }

    static func freezeFrameItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .freezeFrame, title: "フリーズフレーム（静止画にする）", shortcut: nil, enabled: s.canEdit && s.canFreezeFrame, checked: nil)
    }

    // MARK: 音声(クリップメニューのサブメニュー。ショートカットは付けない)

    static func audioItems(_ s: MenuState) -> [MenuItemSpec] {
        let on = s.canEdit && s.canAudioFx
        return [MenuItemSpec(command: .audioNormalize, title: "ノーマライズ（ピーク −1 dB）", shortcut: nil, enabled: on, checked: nil),
                MenuItemSpec(command: .audioVolumeUp, title: "音量を上げる（+3 dB）", shortcut: nil, enabled: on, checked: nil),
                MenuItemSpec(command: .audioVolumeDown, title: "音量を下げる（−3 dB）", shortcut: nil, enabled: on, checked: nil),
                MenuItemSpec(command: .audioDuckToggle, title: "自動ダッキングを切り替え（声があるとき BGM を下げる）", shortcut: nil, enabled: s.canEdit && s.canDuck, checked: s.canDuck ? s.isDucking : nil),
                treatAsVoiceItem(s),
                MenuItemSpec(command: .audioClear, title: "音声エフェクトをすべて外す", shortcut: nil, enabled: s.canEdit && s.hasAudioFx, checked: nil)]
    }

    /// クリップ ▸ 無音をカット…(シートを開く)。
    /// クリップ ▸ LUT を読み込む…(.cube を選ぶ)。
    static func autoWhiteBalanceItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .autoWhiteBalance, title: "自動ホワイトバランス", shortcut: nil, enabled: s.canEdit && s.canAutoColor, checked: nil)
    }

    /// クリップ ▸ 自動色補正(選んだ画像・動画の再生位置のコマから、露出とコントラストを決める。1 回の Undo)。
    static func autoColorItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .autoColor, title: "自動色補正", shortcut: nil, enabled: s.canEdit && s.canAutoColor, checked: nil, hint: "露出とコントラスト")
    }

    static func lutLoadItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .lutLoad, title: "LUT を読み込む…", shortcut: nil, enabled: s.canEdit && s.canEffect, checked: nil)
    }

    /// クリップ ▸ 色調転写の参照画像…(参照画像を選ぶ)。
    static func colorTransferItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .colorTransferLoad, title: "色調転写の参照画像…", shortcut: nil, enabled: s.canEdit && s.canEffect, checked: nil)
    }

    /// クリップ ▸ フィラー語をカット…(音声認識を使うのでメニューの音声の項目と同じ条件。ショートカットは付けない)。
    static func fillerCutItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .fillerCut, title: "フィラー語をカット…", shortcut: nil, enabled: s.canEdit && s.canTranscribe, checked: nil)
    }

    /// クリップ ▸ 文字起こしで編集…(音声認識を使うのでフィラー語と同じ条件。ショートカットは付けない)。
    static func transcriptEditItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .transcriptEdit, title: "文字起こしで編集…", shortcut: nil, enabled: s.canEdit && s.canTranscribe, checked: nil)
    }
    /// クリップ ▸ 音声で映像と音声を自動同期(動画 1 つ + 音声 1 つを選んでいるとき。1 回の Undo。ショートカットなし)。
    static func audioAutoSyncItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .audioAutoSync, title: "音声で映像と音声を自動同期", shortcut: nil, enabled: s.canEdit && s.canAudioAutoSync, checked: nil)
    }
    /// クリップ ▸ 読み辞書を編集…(ドキュメントがあればいつでも。シートで編集して保存する)。
    static func dictionaryItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .readingDictionary, title: "読み辞書を編集…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "セリフの読み替え")
    }

    /// クリップ ▸ 台本を編集…(ボイスクリップが 1 つ以上あるとき。シートで一覧編集する)。
    static func scriptTableItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .scriptTable, title: "台本を編集…", shortcut: nil, enabled: s.canEdit && s.hasVoiceClips, checked: nil, hint: "セリフの一覧編集")
    }

    /// クリップ ▸ AIでセリフ案を作る…(W3-08。台本欄・台本編集ウィンドウからも開ける。ショートカットは持たない)。
    static func dialogueSuggestionsItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .dialogueSuggestions, title: "AIでセリフ案を作る…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "AIテキスト生成")
    }
    /// クリップ ▸ AIでラフカットを作る…(第 1 版。接続は AIテキスト生成の設定を共有)。
    static func aiRoughCutItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .aiRoughCut, title: "AIでラフカットを作る…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "AIテキスト生成")
    }

    /// クリップ ▸ 話者分離…(W3-27。音声認識を使うので文字起こしと同じ条件。音響特徴による簡易判定。ショートカットは持たない)。
    static func speakerDiarizationItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .speakerDiarization, title: "話者分離…", shortcut: nil, enabled: s.canEdit && s.canTranscribe, checked: nil, hint: "簡易判定")
    }

    /// クリップ ▸ 選択クリップをアイテムテンプレートとして保存…(クリップを選んでいるとき)。
    static func saveItemTemplateItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .saveItemTemplate, title: "選択クリップをアイテムテンプレートとして保存…", shortcut: nil, enabled: s.canEdit && s.hasSelection, checked: nil, hint: "設定一式を保存")
    }

    /// クリップ ▸ アイテムテンプレートを適用 ▸ 名前(選んでいるクリップと同じ種類のものへ当てる)。
    static func itemTemplateApplyItems(_ s: MenuState) -> [MenuItemSpec] {
        s.itemTemplateNames.map { MenuItemSpec(command: .applyItemTemplate($0), title: $0, shortcut: nil, enabled: s.canEdit && s.hasSelection, checked: nil) }
    }

    /// クリップ ▸ テンプレートからクリップを作成 ▸ 名前(再生ヘッドの位置に置く)。
    static func itemTemplateCreateItems(_ s: MenuState) -> [MenuItemSpec] {
        s.itemTemplateNames.map { MenuItemSpec(command: .createFromItemTemplate($0), title: $0, shortcut: nil, enabled: s.canEdit, checked: nil) }
    }

    /// クリップ ▸ シーンで分割…(映像のカット点で割る。シートでしきい値を調整)。
    static func sceneSplitItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .sceneSplit, title: "シーンで分割…", shortcut: nil, enabled: s.canEdit && s.canSceneSplit, checked: nil, hint: "カット点を検出")
    }

    static func silenceCutItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .silenceCut, title: "無音をカット…", shortcut: nil, enabled: s.canEdit && s.canSilenceCut, checked: nil)
    }
    /// クリップ ▸ ビートにマーカーを打つ(音のクリップを選んでいるとき。1 回の Undo。ショートカットは持たない)。
    static func beatMarkersItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .beatMarkers, title: "ビートにマーカーを打つ", shortcut: nil, enabled: s.canEdit && s.canBeatMarkers, checked: nil, hint: "テンポを測る")
    }

    /// クリップ ▸ Remixツール…(音楽クリップを目標の尺へつなぎ直す。シートで目標尺を決める。ショートカットは持たない)。
    static func remixItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .remix, title: "Remixツール…", shortcut: nil, enabled: s.canEdit && s.canRemix, checked: nil, hint: "目標の尺に音楽を合わせる")
    }

    /// クリップ ▸ 選択クリップを音階で複製…(音MAD 用。シートで音階・移調・個数を選ぶ。1 回の Undo。ショートカットは持たない)。
    static func scaleDuplicateItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .scaleDuplicate, title: "選択クリップを音階で複製…", shortcut: nil, enabled: s.canEdit && s.canPitchLayout, checked: nil, hint: "音MAD")
    }
    /// クリップ ▸ 動画の区間を切り出して素材にする…(X2。素材の秒で区間を指定し、新しい動画ファイルとして素材に取り込む。1 回の Undo)。
    static func videoCropItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .videoCrop, title: "動画の区間を切り出して素材にする…", shortcut: nil, enabled: s.canEdit && s.canVideoCrop, checked: nil, hint: "音MAD")
    }
    /// クリップ ▸ 画像を切り抜いて素材にする…(X1。静止画クリップの範囲を数値で決め、新しい画像として素材に取り込む。1 回の Undo)。
    static func imageCropItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .imageCrop, title: "画像を切り抜いて素材にする…", shortcut: nil, enabled: s.canEdit && s.canImageCrop, checked: nil, hint: "音MAD")
    }
    /// クリップ ▸ 等間隔にクリップを並べる…(T3。秒・コマ・マーカーおきで N 個。1 回の Undo。ショートカットは持たない)。
    static func intervalPlaceItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .intervalPlace, title: "等間隔にクリップを並べる…", shortcut: nil, enabled: s.canEdit && s.canIntervalPlace, checked: nil, hint: "音MAD")
    }
    /// クリップ ▸ 複数素材を複製して並べる…(T3。順番・ランダム順、長さをそろえる。元のクリップは動かさない。1 回の Undo)。
    static func sequencePlaceItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .sequencePlace, title: "選択クリップを複製して量産配置…", shortcut: nil, enabled: s.canEdit && s.canSequencePlace, checked: nil, hint: "音MAD")
    }
    /// クリップ ▸ ビートに合わせてクリップを並べる…(マーカーの位置に繰り返し置く。1 回の Undo。ショートカットは持たない)。
    static func beatPlaceItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .beatPlace, title: "ビートに合わせてクリップを並べる…", shortcut: nil, enabled: s.canEdit && s.canBeatPlace, checked: nil, hint: "音MAD")
    }

    static func zoom(_ s: MenuState) -> [MenuItemSpec] {
        [MenuItemSpec(command: .zoomIn, title: "タイムラインを拡大", shortcut: cmd("+"), enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .zoomOut, title: "タイムラインを縮小", shortcut: cmd("-"), enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .zoomFit, title: "タイムラインを全体表示", shortcut: cmd("0"), enabled: s.canEdit, checked: nil),
         MenuItemSpec(command: .zoomSelection, title: "選択クリップにズーム", shortcut: nil, enabled: s.canEdit && s.hasSelection, checked: nil)]
    }

    /// 解像度のラジオ(定番のサイズ)。今のサイズに ✓。
    static func resolutions(_ s: MenuState) -> [MenuItemSpec] {
        ResolutionPresets.items.map {
            MenuItemSpec(command: .resolution($0.key), title: $0.label, shortcut: nil, enabled: s.canEdit, checked: s.hasDocument && $0.key == s.resolutionKey)
        }
    }

    /// 「最近使ったカスタム」のサイズ。今のサイズが定番でも履歴にもなければ、✓ 付きでここに足す。
    static func recentResolutions(_ s: MenuState) -> [MenuItemSpec] {
        var list = s.recentResolutions.filter { !ResolutionPresets.isPreset($0) }
        if s.hasDocument, !s.resolutionKey.isEmpty, !ResolutionPresets.isPreset(s.resolutionKey), !list.contains(s.resolutionKey) {
            list.insert(s.resolutionKey, at: 0)
        }
        return list.map {
            MenuItemSpec(command: .resolution($0), title: $0.replacingOccurrences(of: "x", with: "×"), shortcut: nil, enabled: s.canEdit, checked: s.hasDocument && $0 == s.resolutionKey)
        }
    }

    static func customResolution(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .resolution(ResolutionPresets.customKey), title: "カスタム…", shortcut: nil, enabled: s.canEdit, checked: nil)
    }

    static func swapResolution(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .swapResolution, title: "縦横を入れ替える", shortcut: nil, enabled: s.canEdit, checked: nil)
    }

    static func codecItems(_ s: MenuState) -> [MenuItemSpec] {
        codecs.map {
            // 今のサイズが H.264 の上限を超えるときは、H.264 の横に注意を添える(書き出しは自動で HEVC になる)
            let hint = ($0.key == "h264" && s.hasDocument && s.h264Unsupported) ? "このサイズは HEVC で書き出し" : nil
            return MenuItemSpec(command: .codec($0.key), title: $0.label, shortcut: nil, enabled: s.canEdit, checked: s.codec == $0.key, hint: hint)
        }
    }

    static func backgroundItems(_ s: MenuState) -> [MenuItemSpec] {
        backgrounds.map { MenuItemSpec(command: .background($0.key), title: $0.label, shortcut: nil, enabled: s.canEdit, checked: s.bg.lowercased() == $0.key) }
    }

    /// 表示 ▸ パネル: 出ていれば ✓。選ぶと閉じる / 開く。
    static func dockPanels(_ s: MenuState) -> [MenuItemSpec] {
        DockPanel.allCases.map { MenuItemSpec(command: .dockPanel($0), title: $0.title, shortcut: nil, enabled: s.canEdit, checked: s.dockVisible.contains($0)) }
    }

    /// 表示 ▸ レイアウト: 初期配置に戻す / 1つのタブにまとめる / すべて分離 / プレビューを大きく。
    static func dockLayouts(_ s: MenuState) -> [MenuItemSpec] {
        DockPreset.allCases.map { MenuItemSpec(command: .dockLayout($0), title: $0.title, shortcut: nil, enabled: s.canEdit, checked: nil) }
    }

    /// 表示 ▸ プレビューの背景: 暗い灰色 / 黒 / 白 / 中間グレー / 緑 / 青(ラジオ)。
    /// 表示 ▸ プロキシで編集(チェック付き。アプリ全体の設定。プレビューだけに効き、書き出しは元の素材)。
    static func previewProxy(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .previewProxyToggle, title: "プロキシで編集", shortcut: nil, enabled: true, checked: s.previewProxyEnabled, hint: "プレビューを軽く")
    }

    /// 表示 ▸ 取り込み時にプロキシを自動作成(チェック付き。既定はオフ。アプリ全体の設定)。
    static func proxyAutoCreateItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .proxyAutoCreateToggle, title: "取り込み時にプロキシを自動作成", shortcut: nil, enabled: true, checked: s.proxyAutoCreateEnabled, hint: "映像の取り込み時")
    }

    /// 出力 ▸ プロキシを作成(映像の素材ごとに 540p。作成中は編集をロック)。
    static func makeProxies(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .makeProxies, title: "プロキシを作成", shortcut: nil, enabled: s.canEdit && s.canMakeProxies, checked: nil, hint: "540p・背景で")
    }

    /// 出力 ▸ プロキシを管理…(素材ごとの作成・関連付け・削除のシート)。
    static func manageProxiesItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .manageProxies, title: "プロキシを管理…", shortcut: nil, enabled: s.canEdit && s.canMakeProxies, checked: nil, hint: "関連付け・削除")
    }

    /// 表示 ▸ ガイド線 ▸ タイトルセーフ・アクションセーフ・中心線・分割グリッド(チェックで出す。ショートカットは持たない)。
    static func guideItems(_ s: MenuState) -> [MenuItemSpec] {
        PreviewGuide.allCases.map { MenuItemSpec(command: .guide($0), title: $0.title, shortcut: nil, enabled: true, checked: s.previewGuides.contains($0)) }
    }

    /// 位置合わせガイド…(シートを開く。基準の登録・線と枠の編集・合わせ込み)。
    static func matchGuideItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .matchGuideSheet, title: "位置合わせガイド…", shortcut: nil, enabled: s.canEdit, checked: nil, hint: "マッチカットの位置合わせ")
    }

    /// 位置合わせガイドを表示(プレビューへの表示 ON/OFF。チェックで切り替える)。
    static func matchGuideVisibilityItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .matchGuideVisibilityToggle, title: "位置合わせガイドを表示", shortcut: nil, enabled: s.hasMatchGuide, checked: s.matchGuideVisible)
    }

    /// 基準画像を重ねる(プレビューへ基準の静止画を半透明で重ねる。チェックで切り替える)。
    static func matchGuideImageItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .matchGuideImageToggle, title: "基準画像を重ねる", shortcut: nil, enabled: s.hasMatchGuide, checked: s.matchGuideImageVisible)
    }

    /// 表示 ▸ ガイド線を表示(ガイド全体の表示 ON/OFF。種類の選択とは独立。チェックで切り替える。ショートカットは持たない)。
    static func previewGuidesVisibilityItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .previewGuidesVisibilityToggle, title: "ガイド線を表示", shortcut: nil, enabled: true, checked: s.previewGuidesVisible)
    }

    /// 表示 ▸ スナップ(プレビューの直接操作の吸着。チェックで切り替える。ショートカットは持たない)。
    static func previewSnapItem(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .previewSnapToggle, title: "スナップ", shortcut: nil, enabled: true, checked: s.previewSnapEnabled, hint: "プレビューで吸着")
    }

    static func previewBackgroundItems(_ s: MenuState) -> [MenuItemSpec] {
        PreviewBackground.allCases.map { MenuItemSpec(command: .previewBackground($0), title: $0.title, shortcut: nil, enabled: true, checked: s.previewBackground == $0) }
    }

    /// 表示 ▸ プレビュー画質(ラジオ項目。チェックは現在の上書き。ショートカットは持たない)。
    static func previewTierItems(_ s: MenuState) -> [MenuItemSpec] {
        PreviewTierOverride.allCases.map { MenuItemSpec(command: .previewTier($0), title: $0.title, shortcut: nil, enabled: true, checked: s.previewTier == $0) }
    }

    /// 標準の「全画面表示」(⌃⌘F)。ウィンドウがあれば使える(書き出し中でも構わない)。
    static func fullScreen(_ s: MenuState) -> MenuItemSpec {
        MenuItemSpec(command: .fullScreen, title: "全画面表示", shortcut: MenuShortcut(key: "f", modifiers: [.command, .control]), enabled: s.hasDocument, checked: nil)
    }

    static var help: [[MenuItemSpec]] {
        [[MenuItemSpec(command: .helpShortcuts, title: "キーボードショートカット一覧", shortcut: nil, enabled: true, checked: nil)],
         [MenuItemSpec(command: .helpVoicevox, title: "VOICEVOX 公式サイト", shortcut: nil, enabled: true, checked: nil),
          MenuItemSpec(command: .helpAquestalk, title: "AquesTalkPlayer 公式サイト", shortcut: nil, enabled: true, checked: nil)],
         [MenuItemSpec(command: .helpLicense, title: "ライセンス", shortcut: nil, enabled: true, checked: nil),
          MenuItemSpec(command: .helpThirdParty, title: "第三者の規約", shortcut: nil, enabled: true, checked: nil)],
         [systemReport]]
    }

    /// 字幕と素材の項目(ファイル ▸ 字幕・素材のまとまり。式が長すぎて型検査が遅くなるので分けてある)。
    static func mediaSubtitleItems(_ s: MenuState) -> [MenuItemSpec] {
        [subtitleImport(s), mediaRelink(s), unusedMediaItem(s), restoreVersionItem(s), packageSave(s), addSubtitle(s), subtitleExport(s), subtitleTranslate(s), subtitleGenerate(s), transcribeSubtitles(s), transcribeWhisperSubtitles(s), transcribeExport(s), transcribeExportWhisper(s), mediaSearchItem(s), chapterCopy(s)]
            + cutoutItems(s)
    }

    /// 私たちが足す項目すべて(重複するショートカットが無いかの確認用)。
    static func all(_ s: MenuState) -> [MenuItemSpec] {
        [about, checkForUpdates, settings(s), videoSettings(s)] + file(s) + recentItems(s) + [recentClear(s), welcomeToggle(s)] + mediaSubtitleItems(s) + chapterColorItems(s) + [ aiScript(s), aiSettings(s), textGenerationSettingsItem(s), imageGenerationSettingsItem(s), aiChapters(s), aiTitles(s), exportCurrent(s)] + rangeItems(s) + imageExportItems(s) + [gifExport(s), apngExport(s), ymmpExport(s), webVideoExport(s), pngWavExport(s), stemExport(s), exoExport(s), fcpXmlExport(s), edlExport(s), otioExport(s), otioImport(s), ymmpImport(s), edlImport(s), exoImport(s)] + pluginExportItems(s) + exportPresets(s, custom: CustomExportPresetCache.presets) + exportQueueItems(s) + [loudnessItem(s), trackMixerItem(s), clipListItem(s), noteListItem(s)] + scriptStoryboardItems(s) + scriptCSVItems(s) + [makeProxies(s), manageProxiesItem(s)] + [] + clipMenu(s).flatMap { $0 } + multicamItems(s) + keyframeItems(s) + animationItems(s) + beatKeyframeItems(s) + beatCutItems(s) + transitionKindItems(s, edge: .in) + transitionKindItems(s, edge: .out) + transitionActions(s) + transitionQuick(s) + effectKindItems(s) + pluginEffectItems(s) + effectPresetItems(s) + effectActions(s) + faceBlurItems(s) + textStyleItems(s) + textStyleAllItems(s) + textAnimItems(s) + [textVerticalItem(s), textPerCharItem(s), textCounterItem(s), dictionaryItem(s), scriptTableItem(s), dialogueSuggestionsItem(s), aiRoughCutItem(s), saveItemTemplateItem(s)] + itemTemplateApplyItems(s) + itemTemplateCreateItems(s) + pipItems(s) + splitLayoutItems(s) + speedItems(s) + [freezeFrameItem(s)] + audioItems(s) + [sceneSplitItem(s), silenceCutItem(s)] + rangeDeleteItems(s) + [audioAutoSyncItem(s), beatMarkersItem(s), remixItem(s), scaleDuplicateItem(s), beatPlaceItem(s), intervalPlaceItem(s), sequencePlaceItem(s), imageCropItem(s), videoCropItem(s), fillerCutItem(s), transcriptEditItem(s), speakerDiarizationItem(s), lutLoadItem(s), colorTransferItem(s), autoWhiteBalanceItem(s), autoColorItem(s)] + editAdd(s) + clipboardItems(s) + [findReplace(s)] + layerItems(s) + [layerDeleteItem(s)] + layerHeightItems(s) + playback(s) + trimLoopWidthItems(s)
            + gotoEnds(s) + gotoNeighbours(s) + [gotoTime(s)] + markerItems(s) + markerColorItems(s) + markerList(s) + reviewCommentItems(s) + reviewCommentList(s)
            + zoom(s) + resolutions(s) + recentResolutions(s) + [customResolution(s), swapResolution(s)] + fpsItems(s) + recentFpsItems(s) + [customFps(s)] + codecItems(s) + backgroundItems(s)
            + dockPanels(s) + dockLayouts(s) + previewBackgroundItems(s) + previewTierItems(s) + [previewGuidesVisibilityItem(s)] + guideItems(s) + [previewSnapItem(s), previewProxy(s), proxyAutoCreateItem(s), fullScreen(s)] + help.flatMap { $0 }
    }
}

/// 項目を選んだときの処理。ここで model の関数を呼ぶだけ(ロジックは複製しない)。
enum AppMenu {
    static let zoomStep = 1.25

    @MainActor
    static func perform(_ c: MenuCommand, model: ProjectModel?) {
        switch c {
        case .about: AppInfo.showAboutPanel()
        case .checkForUpdates: AppUpdater.shared.checkForUpdates()
        case .systemReport: SystemReportExporter.run(model: model)
        case .helpShortcuts: ShortcutSheet.show()
        case .openRecent(let path): WelcomeActions.open(path: path)
        case .clearRecents: RecentProjectsController.shared.clear()
        case .welcomeAtLaunchToggle:
            WelcomeSettings.setShowAtLaunch(!WelcomeSettings.showAtLaunch())
            ActiveDocument.shared.refresh()
        case .newFromTemplate(let name): ProjectTemplateActions.newDocument(fromTemplate: name)
        case .helpVoicevox: openURL(DependencyStatus.voicevoxURL)
        case .helpAquestalk: openURL(DependencyStatus.aquestalkURL)
        case .helpLicense: HelpDocs.open(.license)
        case .settings, .videoSettings: SettingsWindowController.show()
        case .helpThirdParty: HelpDocs.open(.thirdParty)
        case .dockPanel(let p): AppServices.panelDock.toggle(p)
        case .dockLayout(let pr): AppServices.panelDock.apply(pr)
        case .previewBackground(let b):
            PreviewBackgroundStore.set(b)
            ActiveDocument.shared.refresh()
        case .previewTier(let t):
            PreviewTierStore.set(t)
            ActiveDocument.shared.refresh()
        case .guide(let g):
            PreviewGuideStore.toggle(g)
            ActiveDocument.shared.refresh()
        case .previewGuidesVisibilityToggle:
            PreviewGuideStore.toggleVisibility()
            ActiveDocument.shared.refresh()
        case .previewSnapToggle:
            PreviewSnapStore.toggle()
            ActiveDocument.shared.refresh()
        case .previewProxyToggle:
            ProxySettings.set(!ProxySettings.enabled())
            ActiveDocument.shared.refresh()
        case .proxyAutoCreateToggle:
            ProxySettings.setAutoCreate(!ProxySettings.autoCreateEnabled())
            ActiveDocument.shared.refresh()
        default:
            guard let m = model else { return }
            switch c {
            case .addMedia: m.chooseAndAddMedia()
            case .screenRecord: m.showScreenRecordingSheet = true
            case .captureRecord: m.showCaptureRecordingSheet = true
            case .importPSD: m.chooseAndImportPSD()
            case .importFcpXml: m.chooseAndImportFcpXml()
            case .importPrproj: m.chooseAndImportPrproj()
            case .importOtio: m.chooseAndImportOtio()
            case .importYmmp: m.chooseAndImportYmmp()
            case .importEdl: m.chooseAndImportEdl()
            case .importExo: m.chooseAndImportExo()
            case .importSVG: m.chooseAndImportSVG()
            case .importMIDI: m.chooseAndImportMIDI()
            case .importImageSequence: m.chooseAndImportImageSequence()
            case .importRigFolder: m.chooseAndImportRigFolder()
            case .importRigPSD: m.chooseAndImportRigPSD()
            case .export: m.chooseAndExport()
            case .exportPreset(let p): m.chooseAndExport(preset: p)
            case .exportCustomPreset(let name):
                if let c = CustomExportPresetCache.presets.first(where: { $0.name == name }) { m.chooseAndExport(spec: c.spec) }
            case .saveCustomPreset: m.saveCurrentAsCustomPreset()
            case .importSubtitles: m.chooseAndImportSubtitles()
            case .exportSubtitles: m.chooseAndExportSubtitles()
            case .translateSubtitles: m.openAITranslateSubtitles()
            case .generateSubtitles: m.generateSubtitlesFromScript()
            case .transcribeSubtitles: Task { await m.transcribeSelectedToSubtitles() }
            case .transcribeWhisper: Task { await m.transcribeSelectedToSubtitlesWithWhisper() }
            case .transcribeExport: m.chooseAndExportTranscript()
            case .transcribeExportWhisper: m.chooseAndExportTranscriptWithWhisper()
            case .mediaSearch: m.openMediaSearch()
            case .relinkMedia: m.chooseAndRelinkMedia()
            case .unusedMedia: m.showUnusedMediaSheet = true
            case .manageProxies: m.showProxySheet = true
            case .restoreVersion: m.showVersionRestore()
            case .packageSave: m.saveAsPackage()
            case .addFont: m.chooseAndAddFonts()
            case .addSubtitle: m.openSubtitleSheet()
            case .addTachie: m.openAddTachie()
            case .fitTachieToVoice: m.fitTachieClipToVoice()
            case .rollEdit: m.openRollSheet()
            case .rippleTrimHead: m.rippleTrimSelectedToPlayhead(edge: .head)
            case .rippleTrimTail: m.rippleTrimSelectedToPlayhead(edge: .tail)
            case .rippleAllLayersToggle: m.rippleTrimAllLayers.toggle()
            case .multicamCreate: m.openMulticamCreateSheet()
            case .multicamSwitch: m.openMulticamSwitchSheet()
            case .multicamCut(let i): m.multicamCut(angle: i)
            case .slipEdit: m.openSlipSheet()
            case .slideEdit: m.openSlideSheet()
            case .splitEdit: m.openSplitEditSheet()
            case .removeBackground: m.removeBackgroundSelected()
            case .imageChroma: m.addEffectSelected(.chromaKey)
            case .toggleRangeLoop: m.rangeLoop.toggle()
            case .toggleTrimLoop: m.toggleTrimLoop()
            case .toggleClipLoop: m.toggleClipLoop()
            case .trimLoopWidth(let w): TrimLoopSettings.halfWidth = w
            case .toggleAudition: m.toggleAudition()
            case .cycleAudition: m.cycleAuditionTarget()
            case .toggleVoiceRipple: VoiceRippleSettings.enabled.toggle()
            case .copyChapters: m.copyChapters()
            case .copyChaptersColor(let c): m.copyChapters(color: c)
            case .aiScript: m.openAIScriptDialog()
            case .aiChapters: m.openAIChapters()
            case .aiTitles: m.openAITitles()
            case .aiRewrite: m.openAIRewrite()
            case .aiSettings: AIDialogs.editSettings()
            case .textGenerationSettings: TextGenerationDialogs.editSettings()
            case .imageGenerationSettings: GenerativeMediaDialogs.editImageGenerationSettings()
            case .dialogueSuggestions: m.openDialogueSuggestionSheet()
            case .aiRoughCut: m.openAIRoughCutSheet()
            case .rangeIn: m.setRangeInAtCurrent()
            case .rangeOut: m.setRangeOutAtCurrent()
            case .rangeClear: m.clearExportRange()
            case .rangeDelete: m.deleteRange(ripple: false)
            case .rangeRippleDelete: m.deleteRange(ripple: true)
            case .selectClipsInRange: m.selectClipsInRangeSelection()
            case .clearRangeSelection: m.clearRangeSelection()
            case .rangeFromSelection: m.setRangeFromSelection()
            case .prevGap: m.seekGap(forward: false)
            case .nextGap: m.seekGap(forward: true)
            case .selectClipAtPlayhead: m.selectClipAtPlayhead()
            case .cycleOverlapping: m.cycleOverlappingAtPlayhead()
            case .selectShortClips: m.selectShortClips()
            case .sourceUsage: m.showSourceUsage()
            case .speechShare: m.showSpeechShareStatus()
            case .clipList: m.showClipListSheet = true
            case .exportScript: m.chooseAndExportScript()
            case .exportScriptCSV: m.chooseAndExportScriptCSV()
            case .importScriptCSV: m.chooseAndImportScriptCSV()
            case .exportStoryboard: m.chooseAndExportStoryboard()
            case .noteList: m.showNoteListSheet = true
            case .exportStill: m.chooseAndExportStill()
            case .exportThumbnail: m.chooseAndExportThumbnail()
            case .exportThumbnailCandidates: m.chooseAndExportThumbnailCandidates()
            case .makeThumbnail: m.openThumbnailMaker()
            case .exportSequence: m.chooseAndExportSequence()
            case .exportGIF: m.chooseAndExportGIF()
            case .exportAPNG: m.chooseAndExportAPNG()
            case .exportYmmp: m.chooseAndExportYmmp()
            case .exportWebVideo: m.chooseAndExportWebVideo()
            case .exportPngWav: m.chooseAndExportPngWav()
            case .exportStems: m.chooseAndExportStems()
            case .exportExo: m.chooseAndExportExo()
            case .exportFcpXml: m.chooseAndExportFcpXml()
            case .exportEdl: m.chooseAndExportEdl()
            case .exportOtio: m.chooseAndExportOtio()
            case .exportPluginFormat(let id): m.chooseAndExportPluginFormat(id)
            case .queueExport: m.chooseAndQueueExport()
            case .showExportQueue: m.showExportQueueSheet = true
            case .makeProxies: m.makeProxies()
            case .measureLoudness: m.showLoudnessSheet = true
            case .trackMixer: m.showTrackMixerSheet = true
            case .showScopes: m.showScopeSheet = true
            case .matchGuideSheet: m.showMatchGuideSheet = true
            case .pseudoCameraSheet: m.showPseudoCameraSheet = true
            case .matchGuideVisibilityToggle: m.matchGuideShown.toggle()
            case .matchGuideImageToggle: m.matchGuideImageShown.toggle()
            case .toggleScopePanel: m.showScopePanel.toggle()
            case .aiImage: m.openAIImage()
            case .generateImageAPI: m.openGenerateImageAPI()
            case .generateVideoAPI: m.openGenerateVideoAPI()
            case .generateAudioAPI: m.openGenerateAudioAPI(kind: .audio)
            case .generateMusicAPI: m.openGenerateAudioAPI(kind: .music)
            case .generateSoundscapeAPI: m.openGenerateAudioAPI(kind: .soundscape)
            case .generativeExtend: m.openGenerativeExtend()
            case .audioLibrary: m.showAudioLibrary = true
            case .saveTemplate: m.saveAsTemplate()
            case .split: m.splitSelected()
            case .duplicate: m.duplicateSelected()
            case .rippleDelete: m.rippleDeleteSelected()
            case .alignToPlayhead: m.alignSelectedToPlayhead()
            case .concatenateClips: m.concatenateSelectedClips()
            case .mergeSplits: m.mergeSplitPoints()
            case .compareTakes: m.openTakeCompare()
            case .candidateSwap: m.openCandidateSwap()
            case .transferClips: m.chooseTransferDestination()
            case .subclipBatch: m.openSubclipSheet()
            case .copyClips: m.copySelection()
            case .cutClips: m.cutSelection()
            case .pasteClips: m.pasteClips()
            case .selectAllClips: m.selectAllClips()
            case .clipLock: m.toggleClipLockSelected()
            case .clipMute: m.toggleClipMuteSelected()
            case .treatAsVoice: m.toggleTreatAsVoiceSelected()
            case .layerLock: if let i = m.targetLayerIndex { m.toggleLayerLock(i) }
            case .layerSolo: if let i = m.targetLayerIndex { m.toggleLayerSolo(i) }
            case .layerSyncLock: if let i = m.targetLayerIndex { m.toggleLayerSyncLock(i) }
            case .layerTarget: if let i = m.targetLayerIndex { m.toggleTrackTarget(i) }
            case .layerDelete: if let i = m.targetLayerIndex { m.requestDeleteLayer(i) }
            case .layerHeight(let h): if let i = m.targetLayerIndex { m.setLayerHeight(i, h) }
            case .trimBefore: m.trimSelectedBeforePlayhead()
            case .trimAfter: m.trimSelectedAfterPlayhead()
            case .prevClip: m.selectAdjacentClip(forward: false)
            case .nextClip: m.selectAdjacentClip(forward: true)
            case .moveLayerUp: m.moveSelectedToAdjacentLayer(up: true)
            case .moveLayerDown: m.moveSelectedToAdjacentLayer(up: false)
            case .addLayer: m.addTrack()
            case .regenerateVoice: Task { await m.regenerateSelectedVoice() }
            case .goStart: m.playback.goToStart()
            case .goEnd: m.goToEnd()
            case .prevEdit: m.seekEditPoint(forward: false)
            case .nextEdit: m.seekEditPoint(forward: true)
            case .prevLine: m.seekVoiceLine(forward: false)
            case .nextLine: m.seekVoiceLine(forward: true)
            case .jumpToTime: m.openJumpSheet()
            case .addMarker: m.addMarkerAtPlayhead()
            case .renameMarker: m.openRenameMarker()
            case .prevMarker: m.seekMarker(forward: false)
            case .nextMarker: m.seekMarker(forward: true)
            case .deleteMarker: m.deleteMarkerAtPlayhead()
            case .clearMarkers: m.clearMarkers()
            case .markerColor(let c): m.setMarkerColorAtPlayhead(c)
            case .jumpToMarker(let id): m.jumpToMarker(id: id)
            case .addReviewComment: m.showReviewCommentsSheet = true
            case .reviewCommentList: m.showReviewCommentsSheet = true
            case .exportReviewComments: m.chooseAndExportReviewComments()
            case .importReviewComments: m.chooseAndImportReviewComments()
            case .jumpToReviewComment(let id): m.jumpToReviewComment(id: id)
            case .toggleKeyframe: m.toggleKeyframeFromMenu()
            case .prevKeyframe: m.seekKeyframe(forward: false)
            case .nextKeyframe: m.seekKeyframe(forward: true)
            case .clearKeyframes: m.clearKeyframes()
            case .animationPreset(let p): m.applyAnimationPreset(p)
            case .beatKeyframe(let p): m.applyBeatKeyframe(p)
            case .beatCut(let t): m.beatCutSelected(transition: t)
            case .transitionIn(let k): m.setTransitionKind(k, edge: .in)
            case .transitionOut(let k): m.setTransitionKind(k, edge: .out)
            case .fadeBoth: m.fadeBothSelected()
            case .clearTransitions: m.clearTransitionsSelected()
            case .crossfade: m.crossfadeSelected()
            case .overlapCrossfade: m.overlapCrossfadeSelected()
            case .fadeInOut: m.fadeInOutSelected()
            case .effectAdd(let k): m.addEffectSelected(k)
            case .effectAddPlugin(let id): m.addPluginEffectSelected(id)
            case .faceBlurApplyAll: m.applyFaceBlurToAll()
            case .faceBlurRemoveAll: m.removeAllFaceBlur()
            case .effectPreset(let p): m.applyEffectPreset(p)
            case .effectClear: m.clearEffectsSelected()
            case .effectCopy: m.copyEffectsSelected()
            case .effectPaste: m.pasteEffectsSelected()
            case .lutLoad: m.chooseAndLoadLUT()
            case .colorTransferLoad: m.chooseColorTransferReference()
            case .autoWhiteBalance: m.autoWhiteBalanceSelected()
            case .autoColor: m.autoColorSelected()
            case .matchFrame: m.matchFrameSelected()
            case .sourceEdit: m.openSourceEdit(path: nil, inPoint: nil)
            case .textStyleApply(let id): m.applyTextStyleSelected(id)
            case .textStyleApplyAll(let id): m.applyTextStyleToAll(id: id)
            case .textAnim(let k): m.setTextAnim(k)
            case .toggleCounter: m.toggleCounterSelected()
            case .toggleVertical: m.toggleVerticalSelected()
            case .togglePerChar: m.togglePerCharSelected()
            case .pip(let k): m.setPipCorner(k)
            case .splitLayout(let k, let gap): m.applySplitLayoutSelected(k, gap: gap)
            case .speed(let v): m.setSpeedSelected(v)
            case .toggleReverse: m.toggleReverseSelected()
            case .freezeFrame: m.freezeFrameSelected()
            case .audioNormalize: m.normalizePeakSelected()
            case .audioVolumeUp: m.stepVolumeSelected(db: 3)
            case .audioVolumeDown: m.stepVolumeSelected(db: -3)
            case .audioClear: m.clearAudioFxSelected()
            case .audioDuckToggle: m.toggleDuckSelected()
            case .stabilizeToggle: m.toggleStabilizeSelected()
            case .autoReframe: m.openReframeSheet()
            case .motionTrack: m.trackMotionSelected()
            case .cameraAnalyze: m.analyzeCameraTrack()
            case .groupClips: m.groupSelectedClips()
            case .ungroupClips: m.ungroupSelectedClips()
            case .groupToggleDisabled: m.toggleGroupDisabledSelected()
            case .groupToCompound: m.compoundSelectedGroup()
            case .compoundGroup: m.groupSelectedCompound()
            case .compoundUngroup: m.ungroupSelectedCompound()
            case .compoundEnter: m.enterCompound()
            case .compoundExit: m.exitCompound()
            case .sceneCreateFromSelection: m.createSceneFromSelection()
            case .sceneList: m.openSceneList()
            case .sceneEnter: m.enterSelectedScene()
            case .sceneExit: m.exitSceneScope()
            case .silenceCut: m.openSilenceSheet()
            case .sceneSplit: m.openSceneSheet()
            case .audioAutoSync: m.autoSyncSelectedClips()
            case .beatMarkers: m.addBeatMarkersToSelectedClip()
            case .remix: m.openRemixSheet()
            case .scaleDuplicate: m.openScaleSheet()
            case .beatPlace: m.openBeatPlaceSheet()
            case .intervalPlace: m.openIntervalPlaceSheet()
            case .sequencePlace: m.openSequencePlaceSheet()
            case .imageCrop: m.openImageCropSheet()
            case .videoCrop: m.openVideoCropSheet()
            case .fillerCut: m.openFillerSheet()
            case .transcriptEdit: m.openTranscriptEditSheet()
            case .speakerDiarization: m.openDiarizationSheet()
            case .findReplace: m.openFindReplace()
            case .readingDictionary: m.openDictionarySheet()
            case .scriptTable: m.openScriptTable()
            case .saveItemTemplate: m.saveSelectedAsItemTemplate()
            case .applyItemTemplate(let name): m.applyItemTemplate(named: name)
            case .createFromItemTemplate(let name): m.createClipFromItemTemplate(named: name)
            case .delete: m.deleteSelected()
            case .addText: m.addTextClip()
            case .addBlur: m.addBlurClip()
            case .addAdjustment: m.addAdjustmentClip()
            case .addVisualizer: m.addVisualizerClip()
            case .addShape(let k): m.addShapeClip(kind: k)
            case .addStamp(let e): m.addStampClip(emoji: e)
            case .addQRCode: m.openAddQRCode()
            case .addCharacter: m.addCharacter()
            case .makeVoices: Task { await m.generateVoicesFromScript() }
            case .playPause: m.playback.togglePlay()
            case .toStart: m.playback.goToStart()
            case .stepBack: m.playback.step(frames: -1)
            case .stepForward: m.playback.step(frames: 1)
            case .zoomIn: m.zoomTimeline(by: zoomStep)
            case .zoomOut: m.zoomTimeline(by: 1 / zoomStep)
            case .zoomFit: m.onFitTimeline()
            case .zoomSelection: m.onZoomSelection()
            case .nudgeEarlier: m.nudgeSelectedClips(frames: -1)
            case .nudgeLater: m.nudgeSelectedClips(frames: 1)
            case .resolution(let key): m.selectResolution(key)
            case .swapResolution: m.swapResolution()
            case .fps(let f): m.setFps(f)
            case .fpsCustom: m.openFpsSheet()
            case .codec(let k): m.setCodec(k)
            case .background(let k): m.setBackground(k)
            case .fullScreen: m.window?.toggleFullScreen(nil)
            default: break
            }
        }
    }

    private static func openURL(_ s: String) {
        if let u = URL(string: s) { NSWorkspace.shared.open(u) }
    }
}
