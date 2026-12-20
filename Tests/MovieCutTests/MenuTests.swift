import XCTest
import SwiftUI
import MovieCutCore
@testable import MovieCut

/// M5: メニューバーの構成・有効/無効・ラジオ、依存バナー、Dock、ヘルプ文書、About。
@MainActor
final class MenuTests: XCTestCase {
    override func setUp() {
        super.setUp()
        SettingsWindowController.suppressWindow = true   // 実ウィンドウは出さない(要求の回数だけ数える)
    }

    private func makeModel() -> ProjectModel {
        let m = ProjectModel(project: .new())
        m.voiceProviderFactory = { _ in ToneVoiceProvider() }
        m.notices = OneTimeNotices()
        return m
    }

    private func state(_ configure: (inout MenuState) -> Void = { _ in }) -> MenuState {
        var s = MenuState()
        s.hasDocument = true
        s.canExport = true
        s.resolutionKey = "1920x1080"; s.fps = 60; s.codec = "h264"; s.bg = "#000000"
        configure(&s)
        return s
    }

    private func item(_ list: [MenuItemSpec], _ c: MenuCommand) -> MenuItemSpec? { list.first { $0.command == c } }

    // MARK: 構成(menu.js と同じ題・キー)

    func testLabelsAndAcceleratorsMatchMenuJs() {
        let s = state()
        func sc(_ k: KeyEquivalent, _ m: EventModifiers) -> MenuShortcut { MenuShortcut(key: k, modifiers: m) }
        XCTAssertEqual(AppMenuSpec.about.title, "Movie Cut について")
        XCTAssertEqual(AppMenuSpec.settings(s).title, "設定…")
        XCTAssertEqual(AppMenuSpec.settings(s).shortcut, sc(",", .command))
        let file = AppMenuSpec.file(s)
        XCTAssertEqual(file.map(\.title), ["素材を追加…", "画面を収録…", "ボイスオーバー・カメラを収録…", "PSDを読み込む…", "SVGを読み込む…", "MIDIを読み込む…", "連番画像を読み込む…", "立ち絵パーツのフォルダを読み込む…", "PSDから立ち絵を作る…", "FCP XMLを読み込む…", "Premiere Pro プロジェクト(.prproj)を読み込む…", "素材ブラウザを開く…", "フォントを追加…"])
        XCTAssertEqual(file.map(\.shortcut), [sc("i", .command), nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil])
        XCTAssertEqual(AppMenuSpec.exportCurrent(s).title, "MP4 を書き出す…")
        XCTAssertEqual(AppMenuSpec.exportCurrent(s).shortcut, sc("e", .command))
        XCTAssertEqual(AppMenuSpec.clipEdit(s).map(\.title), ["クリップを分割", "クリップを複製", "クリップをロック", "クリップを消音", "立ち絵クリップを声の長さに合わせる", "クリップを削除", "すき間を詰めて削除", "選択クリップを再生ヘッドに揃える", "選択クリップをつなげて並べる", "1 コマ前へ動かす", "1 コマ後ろへ動かす", "手ぶれ補正（映像を滑らかにする）", "縦動画に自動リフレーム", "動きに追従させる", "3Dカメラ解析", "擬似カメラロール…", "複合クリップにまとめる", "複合クリップを解除", "複合クリップの中を編集", "複合クリップから出る", "選択からシーンを作成", "シーン一覧…", "シーンを開く", "シーンから出る", "グループにする", "グループを解除", "グループを無効にする", "グループを複合クリップにまとめる(画像を合成)"])
        // 編集メニューに残るのはキャラクターと台本だけ。テキスト・ぼかし範囲はクリップメニューへ移った
        let add = AppMenuSpec.editAdd(s)
        XCTAssertEqual(add.map(\.title), ["キャラクターを追加", "台本から音声を作る"])
        XCTAssertEqual(add.map(\.shortcut), [sc("c", [.command, .shift]), sc(.return, .command)])
        let clipAdd = AppMenuSpec.clipAdd(s)
        XCTAssertEqual(clipAdd.map(\.title), ["テキストを追加", "ぼかし範囲を追加", "調整レイヤーを追加", "音声ビジュアライザを追加", "QRコードを追加…", "AIで画像を作る…", "AIで画像を生成(API)…", "AIで動画を生成(API)…", "AIで効果音を生成(API)…", "AIで音楽を生成(API)…", "AIでサウンドスケープを生成(API)…", "生成延長(API)…", "立ち絵を追加…"])
        XCTAssertEqual(clipAdd.map(\.shortcut), [sc("t", [.command, .shift]), sc("b", [.command, .shift]), nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil])
        XCTAssertEqual(AppMenuSpec.playback(s).map(\.title), ["再生 / 停止", "先頭へ戻る", "1コマ戻る", "1コマ進む", "範囲をループ再生", "トリム点を反復再生", "選択クリップを反復再生", "重なったクリップの音だけ試聴", "次の重なったクリップを試聴"])
        let zoom = AppMenuSpec.zoom(s)
        XCTAssertEqual(zoom.map(\.title), ["タイムラインを拡大", "タイムラインを縮小", "タイムラインを全体表示", "選択クリップにズーム"])
        XCTAssertEqual(zoom.map(\.shortcut), [sc("+", .command), sc("-", .command), sc("0", .command), nil])
        XCTAssertEqual(AppMenuSpec.resolutions(s).map(\.title), ["1366×768", "HD 1280×720", "FHD 1920×1080", "WQHD 2560×1440", "4K 3840×2160", "5K 5120×2880", "8K 7680×4320"])
        XCTAssertEqual(AppMenuSpec.customResolution(s).title, "カスタム…")
        XCTAssertEqual(AppMenuSpec.swapResolution(s).title, "縦横を入れ替える")
        XCTAssertEqual(AppMenuSpec.fpsItems(s).map(\.title), ["24 fps", "30 fps", "48 fps", "60 fps", "120 fps", "240 fps"])
        XCTAssertEqual(AppMenuSpec.customFps(s).title, "カスタム…")
        XCTAssertEqual(AppMenuSpec.codecItems(s).map(\.title), ["H.264", "HEVC", "ProRes 422（.mov）", "ProRes 422 HQ（.mov）", "ProRes 422 LT（.mov）", "ProRes 422 Proxy（.mov・下書き用）", "ProRes 4444（.mov・透明を残せる）"])
        XCTAssertEqual(AppMenuSpec.backgroundItems(s).map(\.title), ["黒", "白", "緑（クロマキー）", "透明（ProRes 4444・APNG 用）"])
        XCTAssertEqual(AppMenuSpec.help.map { $0.map(\.title) }, [["キーボードショートカット一覧"], ["VOICEVOX 公式サイト", "AquesTalkPlayer 公式サイト"], ["ライセンス", "第三者の規約"], ["システムレポートを書き出す…"]])
    }

    func testNoDuplicateAcceleratorsAndNoClashWithSystemOnes() {
        let all = AppMenuSpec.all(state())
        let used = all.compactMap(\.shortcut)
        XCTAssertEqual(used.count, Set(used).count, "ショートカットが重複しています")
        // DocumentGroup / AppKit が受け持つキー
        let system: [MenuShortcut] = [
            MenuShortcut(key: "n", modifiers: .command), MenuShortcut(key: "o", modifiers: .command), MenuShortcut(key: "w", modifiers: .command),
            MenuShortcut(key: "s", modifiers: .command), MenuShortcut(key: "s", modifiers: [.command, .shift]), MenuShortcut(key: "s", modifiers: [.command, .shift, .option]),
            MenuShortcut(key: "z", modifiers: .command), MenuShortcut(key: "z", modifiers: [.command, .shift]),
            MenuShortcut(key: "x", modifiers: .command), MenuShortcut(key: "c", modifiers: .command), MenuShortcut(key: "v", modifiers: .command),
            MenuShortcut(key: "a", modifiers: .command), MenuShortcut(key: "q", modifiers: .command), MenuShortcut(key: "h", modifiers: .command),
            MenuShortcut(key: "m", modifiers: .command),
        ]
        XCTAssertTrue(Set(used).isDisjoint(with: Set(system)))
    }

    func testPlainKeyItemsHaveNoAccelerator() {
        // S / Delete / Space / Home / ← / → は KeyRouter が受ける(登録すると入力欄で打てなくなる)
        let s = state()
        for c in [MenuCommand.split, .delete, .playPause, .toStart, .stepBack, .stepForward] {
            let spec = (AppMenuSpec.clipEdit(s) + AppMenuSpec.playback(s)).first { $0.command == c }
            XCTAssertNotNil(spec)
            XCTAssertNil(spec?.shortcut, "\(c) にショートカットがあります")
        }
        // 通常キー(修飾キー無し)のショートカットは 1 つも無い
        XCTAssertTrue(AppMenuSpec.all(s).compactMap(\.shortcut).allSatisfy { !$0.modifiers.isEmpty })
    }

    func testShortcutDisplay() {
        XCTAssertEqual(MenuShortcut(key: "t", modifiers: [.command, .shift]).display, "⇧⌘T")
        XCTAssertEqual(MenuShortcut(key: .return, modifiers: .command).display, "⌘⏎")
        XCTAssertEqual(MenuShortcut(key: "f", modifiers: [.command, .control]).display, "⌃⌘F")
    }

    // MARK: 有効 / 無効

    func testNoDocumentDisablesEverythingButAboutAndHelp() {
        let s = MenuState()
        XCTAssertFalse(s.hasDocument)
        for spec in AppMenuSpec.all(s) {
            switch spec.command {
            // 設定… はアプリ設定のため、プロジェクト無しでも常時有効
            case .settings, .about, .checkForUpdates, .welcomeAtLaunchToggle, .helpShortcuts, .helpVoicevox, .helpAquestalk, .helpLicense, .helpThirdParty, .systemReport, .previewBackground, .previewTier, .previewProxyToggle, .proxyAutoCreateToggle, .guide, .previewSnapToggle, .previewGuidesVisibilityToggle, .addFont: XCTAssertTrue(spec.enabled, "\(spec.title)")
            default: XCTAssertFalse(spec.enabled, "\(spec.title) が有効です")
            }
        }
    }

    func testEmptyDocumentEnablesAddItemsButNotSelectionOnes() {
        let s = state { $0.canExport = false }
        XCTAssertTrue(AppMenuSpec.settings(s).enabled)
        XCTAssertTrue(item(AppMenuSpec.file(s), .addMedia)!.enabled)
        XCTAssertFalse(AppMenuSpec.exportCurrent(s).enabled, "中身が無いと書き出せない")
        XCTAssertTrue(AppMenuSpec.exportPresets(s).allSatisfy { !$0.enabled }, "プリセットも同じ")
        XCTAssertFalse(item(AppMenuSpec.clipEdit(s), .split)!.enabled)
        XCTAssertFalse(item(AppMenuSpec.clipEdit(s), .delete)!.enabled)
        XCTAssertTrue(AppMenuSpec.editAdd(s).allSatisfy(\.enabled))
        let genCommands: [MenuCommand] = [.generateImageAPI, .generateVideoAPI, .generateAudioAPI, .generateMusicAPI, .generateSoundscapeAPI, .generativeExtend]
        XCTAssertTrue(AppMenuSpec.clipAdd(s).filter { !genCommands.contains($0.command) }.allSatisfy(\.enabled))
        for c in genCommands {
            XCTAssertFalse(item(AppMenuSpec.clipAdd(s), c)!.enabled, "生成メディア(API)が未設定/対象外のあいだは無効表示: \(c)")
        }
        var configured = s
        configured.imageGenerationConfigured = true
        XCTAssertTrue(item(AppMenuSpec.clipAdd(configured), .generateImageAPI)!.enabled, "設定済みなら有効")
        configured.videoGenerationConfigured = true
        configured.audioGenerationConfigured = true
        configured.canGenerativeExtend = true
        configured.generativeExtendConfigured = true
        for c in genCommands {
            XCTAssertTrue(item(AppMenuSpec.clipAdd(configured), c)!.enabled, "設定済みなら有効: \(c)")
        }
        XCTAssertTrue(AppMenuSpec.playback(s).filter { $0.command != .toggleRangeLoop && $0.command != .toggleTrimLoop && $0.command != .toggleClipLoop && $0.command != .toggleAudition && $0.command != .cycleAudition }.allSatisfy(\.enabled))
        XCTAssertFalse(item(AppMenuSpec.playback(s), .toggleTrimLoop)!.enabled, "空のタイムラインでは反復再生できない")
        XCTAssertFalse(item(AppMenuSpec.playback(s), .toggleClipLoop)!.enabled)
        XCTAssertFalse(item(AppMenuSpec.playback(s), .toggleRangeLoop)!.enabled, "範囲が無いとループ再生は使えない")
    }

    func testSelectionEnablesDeleteAndSplitNeedsPlayheadInside() {
        var s = state { $0.hasSelection = true }
        XCTAssertTrue(item(AppMenuSpec.clipEdit(s), .delete)!.enabled)
        XCTAssertFalse(item(AppMenuSpec.clipEdit(s), .split)!.enabled, "再生ヘッドがクリップの外")
        s.canSplit = true
        XCTAssertTrue(item(AppMenuSpec.clipEdit(s), .split)!.enabled)
    }

    func testEverythingWithADocumentIsDisabledWhileLocked() {
        let s = state { $0.isLocked = true; $0.hasSelection = true; $0.canSplit = true }
        for spec in AppMenuSpec.all(s) {
            switch spec.command {
            // 設定… はアプリ設定のため、書き出し中でも常時有効
            case .settings, .about, .checkForUpdates, .welcomeAtLaunchToggle, .helpShortcuts, .helpVoicevox, .helpAquestalk, .helpLicense, .helpThirdParty, .systemReport, .fullScreen, .previewBackground, .previewTier, .previewProxyToggle, .proxyAutoCreateToggle, .guide, .previewSnapToggle, .previewGuidesVisibilityToggle, .addFont: XCTAssertTrue(spec.enabled, "\(spec.title)")
            default: XCTAssertFalse(spec.enabled, "\(spec.title) が書き出し中も有効です")
            }
        }
    }

    func testMenuStateFromModelFollowsSelectionAndExport() {
        let m = makeModel()
        var noModel = MenuState()
        noModel.welcomeAtLaunch = WelcomeSettings.showAtLaunch()   // 起動時の画面の設定は本人の環境の値を読む
        noModel.previewTier = PreviewTierStore.current              // プレビュー画質も保存された値を読む
        noModel.previewSnapEnabled = PreviewSnapStore.current       // スナップも保存された値を読む
        noModel.previewGuidesVisible = PreviewGuideStore.isVisible   // ガイド線の表示 ON/OFF も保存された値を読む
        noModel.proxyAutoCreateEnabled = ProxySettings.autoCreateEnabled()   // プロキシの自動作成も保存された値を読む
        XCTAssertEqual(MenuState(model: nil), noModel)
        var s = MenuState(model: m)
        XCTAssertTrue(s.hasDocument); XCTAssertFalse(s.canExport); XCTAssertFalse(s.hasSelection)
        let id = m.addTextClip()
        XCTAssertNotNil(id)
        m.currentTime = 1
        s = MenuState(model: m)
        XCTAssertTrue(s.canExport); XCTAssertTrue(s.hasSelection); XCTAssertTrue(s.canSplit)
        m.isExporting = true
        s = MenuState(model: m)
        XCTAssertTrue(s.isLocked); XCTAssertFalse(s.canExport)
        XCTAssertFalse(s.canEdit)
    }

    // MARK: ラジオ(✓)

    func testResolutionRadioChecksCurrentPreset() {
        for (key, _) in ResolutionPresets.items {
            let list = AppMenuSpec.resolutions(state { $0.resolutionKey = key })
            XCTAssertEqual(list.count, ResolutionPresets.items.count)
            XCTAssertEqual(list.filter { $0.checked == true }.map(\.command), [.resolution(key)])
        }
    }

    func testCustomResolutionGetsCheckedRecentEntry() {
        let list = AppMenuSpec.resolutions(state { $0.resolutionKey = "1234x567" })
        XCTAssertEqual(list.count, ResolutionPresets.items.count)
        XCTAssertTrue(list.allSatisfy { $0.checked == false })
        let recent = AppMenuSpec.recentResolutions(state { $0.resolutionKey = "1234x567" })
        XCTAssertEqual(recent.map(\.title), ["1234×567"])
        XCTAssertEqual(recent.first?.command, .resolution("1234x567"))
        XCTAssertEqual(recent.first?.checked, true)
        // 履歴: 現在のものに ✓、定番は重ねない、最大 3 件
        let r2 = AppMenuSpec.recentResolutions(state { $0.resolutionKey = "1000x500"; $0.recentResolutions = ["1000x500", "1920x1080", "900x400", "800x300"] })
        XCTAssertEqual(r2.map(\.title), ["1000×500", "900×400", "800×300"])
        XCTAssertEqual(r2.map(\.checked), [true, false, false])
    }

    func testSwapResolutionIsOneUndoStepAndScalesText() {
        let m = makeModel()
        m.applyVideoSize(1280, 720)
        let before = m.project
        AppMenu.perform(.swapResolution, model: m)
        XCTAssertEqual(m.resolutionKey, "720x1280")
        XCTAssertEqual(m.project.tracks[0].clips.count, before.tracks[0].clips.count)
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project, before)
        XCTAssertFalse(AppMenuSpec.swapResolution(MenuState()).enabled)
        XCTAssertFalse(AppMenuSpec.swapResolution(state { $0.isLocked = true }).enabled)
    }

    func testResolutionPresetsRadioIncludesNewSizes() {
        for key in ["1366x768", "1280x720", "5120x2880", "7680x4320"] {
            let list = AppMenuSpec.resolutions(state { $0.resolutionKey = key })
            XCTAssertEqual(list.filter { $0.checked == true }.map(\.command), [.resolution(key)])
        }
    }

    func testFpsRadioChecksCurrentValueAndRecentCustoms() {
        for f in AppMenuSpec.fpsPresets {
            let list = AppMenuSpec.fpsItems(state { $0.fps = f })
            XCTAssertEqual(list.filter { $0.checked == true }.map(\.command), [.fps(f)])
            XCTAssertTrue(AppMenuSpec.recentFpsItems(state { $0.fps = f }).isEmpty)
        }
        let odd = state { $0.fps = 29.97; $0.recentFps = [12.5, 24, 29.97] }
        XCTAssertTrue(AppMenuSpec.fpsItems(odd).allSatisfy { $0.checked == false })
        let recent = AppMenuSpec.recentFpsItems(odd)
        XCTAssertEqual(recent.map(\.title), ["12.5 fps", "29.97 fps"])
        XCTAssertEqual(recent.map(\.checked), [false, true])
        XCTAssertEqual(AppMenuSpec.recentFpsItems(state { $0.fps = 25 }).map(\.title), ["25 fps"], "履歴になくても現在のレートは ✓ 付きで出る")
        XCTAssertTrue(AppMenuSpec.fpsItems(MenuState()).allSatisfy { !$0.enabled && $0.checked != true }, "書類なしは無効")
        XCTAssertTrue(AppMenuSpec.fpsItems(state { $0.isLocked = true }).allSatisfy { !$0.enabled }, "書き出し中は無効")
        XCTAssertFalse(AppMenuSpec.customFps(MenuState()).enabled)
        XCTAssertFalse(AppMenuSpec.customFps(state { $0.isLocked = true }).enabled)
    }

    func testCustomFpsOpensSheetAndAppliesInOneUndoStep() {
        // applyCustomFps は「最近使ったカスタム fps」(本番と同じ recentCustomFrameRates キー)に書く。
        // 本人の履歴を消さないよう、開始時に退避し、終了時に元へ戻す(無かったときはキーごと削除)。
        let recent = RecentCustoms.frameRates()
        let savedRecent = recent.defaults.object(forKey: recent.key)
        defer { if let savedRecent { recent.defaults.set(savedRecent, forKey: recent.key) } else { recent.clear() } }
        recent.clear()
        let m = makeModel()
        AppMenu.perform(.fpsCustom, model: m)
        XCTAssertTrue(m.showFpsSheet)
        m.applyCustomFps(29.97)
        XCTAssertEqual(m.project.fps, 29.97)
        XCTAssertEqual(m.project.frameRate, FrameRate(num: 30000, den: 1001))
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project.fps, 60)
        m.setFps(500)
        XCTAssertEqual(m.project.fps, 60); XCTAssertNotNil(m.errorMessage)
    }

    func testCodecItemShowsCautionForHugeSizes() {
        XCTAssertNil(AppMenuSpec.codecItems(state()).first?.hint)
        XCTAssertNotNil(AppMenuSpec.codecItems(state { $0.h264Unsupported = true }).first?.hint)
        XCTAssertNil(AppMenuSpec.codecItems(state { $0.h264Unsupported = true })[1].hint)
    }

    func testFpsMenuIsUndoableThroughModel() {
        let m = makeModel()
        XCTAssertEqual(m.project.fps, 60)
        AppMenu.perform(.fps(30), model: m)
        XCTAssertEqual(m.project.fps, 30)
        XCTAssertEqual(MenuState(model: m).fps, 30)
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project.fps, 60)
    }

    func testSettingsItemIsAlwaysEnabledAndOpensTheWindow() {
        XCTAssertTrue(AppMenuSpec.settings(MenuState()).enabled, "プロジェクト無しでも開ける")
        XCTAssertTrue(AppMenuSpec.settings(state { $0.isLocked = true }).enabled, "ロック中でも開ける(アプリ設定のため)")
        let n = SettingsWindowController.showRequestCount
        AppMenu.perform(.settings, model: nil)
        XCTAssertEqual(SettingsWindowController.showRequestCount, n + 1, "モデルが無くても設定ウィンドウを開く")
    }

    func testVideoSettingsItemOpensTheWindowLikeSettings() {
        let s = state()
        XCTAssertEqual(AppMenuSpec.videoSettings(s).title, "動画の設定…")
        XCTAssertNil(AppMenuSpec.videoSettings(s).shortcut, "⌘, は設定…が持つ")
        XCTAssertFalse(AppMenuSpec.videoSettings(MenuState()).enabled)
        XCTAssertFalse(AppMenuSpec.videoSettings(state { $0.isLocked = true }).enabled)
        let m = makeModel()
        let n = SettingsWindowController.showRequestCount
        AppMenu.perform(.videoSettings, model: m)
        XCTAssertEqual(SettingsWindowController.showRequestCount, n + 1)
    }

    func testOutputMenuOrderIsBetweenGoAndView() {
        XCTAssertEqual(MenuOrder.desired, ["ファイル", "編集", "クリップ", "再生", "移動", "出力", "表示", "ウィンドウ", "ヘルプ"])
        XCTAssertEqual(MenuOrder.ordered(["Movie Cut", "ヘルプ", "表示", "出力", "ウィンドウ", "移動", "再生", "クリップ", "編集", "ファイル"]),
                       ["Movie Cut", "ファイル", "編集", "クリップ", "再生", "移動", "出力", "表示", "ウィンドウ", "ヘルプ"])
    }

    func testCodecAndBackgroundRadios() {
        XCTAssertEqual(AppMenuSpec.codecItems(state { $0.codec = "hevc" }).map(\.checked), [false, true, false, false, false, false, false])
        XCTAssertEqual(AppMenuSpec.codecItems(state { $0.codec = "h264" }).map(\.checked), [true, false, false, false, false, false, false])
        XCTAssertEqual(AppMenuSpec.backgroundItems(state { $0.bg = "#FFFFFF" }).map(\.checked), [false, true, false, false], "大文字小文字は区別しない")
        XCTAssertEqual(AppMenuSpec.backgroundItems(state { $0.bg = "#00b140" }).map(\.checked), [false, false, true, false])
        XCTAssertEqual(AppMenuSpec.backgroundItems(state { $0.bg = "Transparent" }).map(\.checked), [false, false, false, true], "透明（ProRes 4444・APNG 用）")
        XCTAssertEqual(AppMenuSpec.backgroundItems(state { $0.bg = "#123456" }).map(\.checked), [false, false, false, false], "自由な色はどれにも付かない")
    }

    // MARK: メニューの操作がモデルの関数に届く

    func testPerformReachesModelFunctions() {
        let m = makeModel()
        AppMenu.perform(.resolution("1080x1920"), model: m)
        XCTAssertEqual(m.resolutionKey, "1080x1920")
        AppMenu.perform(.background("#ffffff"), model: m)
        XCTAssertEqual(m.project.bg, "#ffffff")
        AppMenu.perform(.codec("hevc"), model: m)
        XCTAssertEqual(m.project.codec, "hevc")
        AppMenu.perform(.addText, model: m)
        AppMenu.perform(.addBlur, model: m)
        XCTAssertEqual(m.project.allClips.count, 2)
        let chars = m.project.characters.count
        AppMenu.perform(.addCharacter, model: m)
        XCTAssertEqual(m.project.characters.count, chars + 1)
        AppMenu.perform(.resolution(ResolutionPresets.customKey), model: m)
        XCTAssertTrue(m.showResolutionSheet)
        m.showResolutionSheet = false
        let n = SettingsWindowController.showRequestCount
        AppMenu.perform(.settings, model: m)
        XCTAssertEqual(SettingsWindowController.showRequestCount, n + 1)
        AppMenu.perform(.addText, model: nil)
    }

    func testBackgroundAndCodecAreUndoable() {
        let m = makeModel()
        let um = m.effectiveUndoManager
        m.setBackground("#00b140")
        XCTAssertEqual(um.undoActionName, "背景色の変更")
        m.setCodec("hevc")
        um.undo(); XCTAssertEqual(m.project.codec, "h264")
        um.undo(); XCTAssertEqual(m.project.bg, "#000000")
        um.redo(); XCTAssertEqual(m.project.bg, "#00b140")
        m.setCodec("av1")   // 知らない形式は無視
        XCTAssertEqual(m.project.codec, "h264")
    }

    func testMenuDoesNothingWhileLocked() {
        let m = makeModel()
        m.isExporting = true
        AppMenu.perform(.addText, model: m)
        AppMenu.perform(.background("#ffffff"), model: m)
        AppMenu.perform(.codec("hevc"), model: m)
        let n = SettingsWindowController.showRequestCount
        AppMenu.perform(.settings, model: m)   // 設定ウィンドウはロック中でも開ける(アプリ設定のため)
        XCTAssertEqual(SettingsWindowController.showRequestCount, n + 1)
        XCTAssertTrue(m.project.allClips.isEmpty)
        XCTAssertEqual(m.project.bg, "#000000")
        XCTAssertEqual(m.project.codec, "h264")
    }

    func testSplitAndDeleteThroughMenu() {
        let m = makeModel()
        AppMenu.perform(.addText, model: m)
        m.currentTime = 1
        AppMenu.perform(.split, model: m)
        XCTAssertEqual(m.project.allClips.count, 2)
        AppMenu.perform(.delete, model: m)
        XCTAssertEqual(m.project.allClips.count, 1)
    }

    func testZoomClampsAndSteps() {
        let m = makeModel()
        let p0 = m.pps
        AppMenu.perform(.zoomIn, model: m)
        XCTAssertEqual(m.pps, p0 * AppMenu.zoomStep, accuracy: 1e-9)
        AppMenu.perform(.zoomOut, model: m)
        XCTAssertEqual(m.pps, p0, accuracy: 1e-9)
        for _ in 0..<60 { AppMenu.perform(.zoomIn, model: m) }
        XCTAssertEqual(m.pps, TimelineLayout.maxPps)
        for _ in 0..<80 { AppMenu.perform(.zoomOut, model: m) }
        XCTAssertEqual(m.pps, TimelineLayout.minPps)
    }

    func testMakeVoicesFromScriptUsesScriptField() async {
        let m = makeModel()
        await m.generateVoicesFromScript()
        XCTAssertTrue(m.project.allClips.isEmpty)
        XCTAssertEqual(m.statusText, "左の台本欄にセリフを書いてください")
        m.scriptText = "キャラ1: こんにちは\nキャラ2: やあ"
        await m.generateVoicesFromScript()
        XCTAssertEqual(m.project.allClips.filter { $0.type == .voice }.count, 2)
    }

    func testCommandEqualsKeyDetection() {
        XCTAssertTrue(KeyRouter.isCommandEquals(modifiers: .command, charactersIgnoringModifiers: "="))
        XCTAssertTrue(KeyRouter.isCommandEquals(modifiers: [.command, .shift], charactersIgnoringModifiers: "=", characters: "+"))
        XCTAssertTrue(KeyRouter.isCommandEquals(modifiers: [.command, .shift], charactersIgnoringModifiers: ";", characters: "+"))
        XCTAssertFalse(KeyRouter.isCommandEquals(modifiers: [], charactersIgnoringModifiers: "="))
        XCTAssertFalse(KeyRouter.isCommandEquals(modifiers: [.command, .option], charactersIgnoringModifiers: "="))
        XCTAssertFalse(KeyRouter.isCommandEquals(modifiers: .command, charactersIgnoringModifiers: "-"))
    }

    // MARK: 前面のドキュメント

    func testActiveDocumentTracksFrontModelState() async {
        let a = ActiveDocument()
        XCTAssertFalse(a.state.hasDocument)
        let m = makeModel()
        a.activate(m)
        XCTAssertTrue(a.state.hasDocument)
        XCTAssertEqual(a.state.codec, "h264")
        m.setCodec("hevc")
        // 状態の更新は main キューの次の周回(DispatchQueue.main.async)。固定の待ちでなく、反映されるまで最大 2 秒だけ待つ。
        for _ in 0..<100 where a.state.codec != "hevc" { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(a.state.codec, "hevc")
        let other = makeModel()
        a.deactivate(other)             // 前面でないものを外しても変わらない
        XCTAssertTrue(a.state.hasDocument)
        a.deactivate(m)
        XCTAssertFalse(a.state.hasDocument)
        XCTAssertNil(a.model)
    }

    // MARK: 依存バナー

    private func status(vv: Bool = true, running: Bool = false, aq: Bool = true) -> DependencyStatus {
        DependencyStatus(voicevoxInstalled: vv, voicevoxRunning: running, aquestalkPlayerInstalled: aq)
    }

    func testBannerContentLogic() {
        XCTAssertNil(DependencyBannerContent.make(from: status()))
        let vv = DependencyBannerContent.make(from: status(vv: false))
        XCTAssertEqual(vv?.links, [.init(title: "VOICEVOX を入手", url: "https://voicevox.hiroshiba.jp/")])
        XCTAssertEqual(vv?.messages.count, 1)
        XCTAssertTrue(vv?.messages[0].contains("VOICEVOX が見つかりません") ?? false)
        let aq = DependencyBannerContent.make(from: status(aq: false))
        XCTAssertEqual(aq?.links, [.init(title: "AquesTalkPlayer を入手", url: "https://www.a-quest.com/products/aquestalkplayer.html")])
        let both = DependencyBannerContent.make(from: status(vv: false, aq: false))
        XCTAssertEqual(both?.links.count, 2)
        XCTAssertEqual(both?.messages.count, 2)
        // VOICEVOX が入っていなくても、別の場所で動いていれば案内しない
        XCTAssertNil(DependencyBannerContent.make(from: status(vv: false, running: true)))
        // ffmpeg の案内は無い
        XCTAssertFalse((both?.messages.joined() ?? "").lowercased().contains("ffmpeg"))
    }

    func testBannerShowsOnceAndStaysDismissed() async {
        var current = status(vv: false)
        let center = DependencyNoticeCenter(checker: { _ in current })
        XCTAssertNil(center.content)
        await center.refresh(project: .new())
        XCTAssertNotNil(center.content)
        XCTAssertEqual(center.checkCount, 1)
        center.dismiss()
        XCTAssertNil(center.content)
        XCTAssertTrue(center.dismissedThisSession)
        await center.refresh(project: .new())          // 別のウィンドウが開いても出さない
        XCTAssertNil(center.content)
        XCTAssertEqual(center.checkCount, 1, "閉じたあとは確認すらしない")
        current = status()
    }

    func testBannerClearsWhenDependencyAppears() async {
        var current = status(vv: false)
        let center = DependencyNoticeCenter(checker: { _ in current })
        await center.refresh(project: .new())
        XCTAssertNotNil(center.content)
        current = status()
        await center.refresh(project: .new())
        XCTAssertNil(center.content)
    }

    func testDebugCheckerFromEnvironmentOnlyWhenSet() async {
        // 環境変数が無ければ nil(本物のチェックを使う)
        if ProcessInfo.processInfo.environment["MC_DEBUG_DEPS"] == nil { XCTAssertNil(DependencyNoticeCenter.debugChecker()) }
    }

    // MARK: Kyoko の代用の知らせ

    private final class FakeKyokoProvider: VoiceProvider, VoiceFallbackReporting {
        let inner = ToneVoiceProvider()
        var didUseFallback = true
        func synthesize(character: MovieCutCore.Character, text: String, in directory: URL) async throws -> VoiceResult {
            try await inner.synthesize(character: character, text: text, in: directory)
        }
    }

    func testKyokoWarningIsShownOnlyOncePerSession() async {
        let m = makeModel()
        m.voiceProviderFactory = { _ in FakeKyokoProvider() }
        await m.generateVoices(from: "キャラ1: こんにちは")
        XCTAssertEqual(m.errorMessage, "AquesTalkPlayer が見つからないので、macOS の Kyoko で代わりに読み上げます。")
        XCTAssertEqual(m.errorTitle, "ゆっくり音声について")
        m.errorMessage = nil
        await m.generateVoices(from: "キャラ1: もう一度")
        XCTAssertNil(m.errorMessage, "2 回目は出さない")
        // 試し読み上げも同じ入れ物を使うので出ない
        m.playTestAudio = { _ in }
        let id = m.project.characters[0].id
        _ = await m.testSpeak(charId: id)
        XCTAssertNil(m.errorMessage)
    }

    func testKyokoWarningFromTestSpeakAndNotWhenNotUsed() async {
        let m = makeModel()
        m.playTestAudio = { _ in }
        let id = m.project.characters[0].id
        _ = await m.testSpeak(charId: id)
        XCTAssertNil(m.errorMessage, "代用していなければ出さない")
        let p = FakeKyokoProvider()
        m.voiceProviderFactory = { _ in p }
        _ = await m.testSpeak(charId: id)
        XCTAssertEqual(m.errorMessage, ProjectModel.kyokoWarning)
    }

    // MARK: Dock

    private final class FakeTile: DockTiling {
        var contentView: NSView?
        var size = NSSize(width: 128, height: 128)
        var displayCount = 0
        func display() { displayCount += 1 }
    }

    func testDockFractionMapping() {
        XCTAssertEqual(DockProgressController.clamp(-1), 0)
        XCTAssertEqual(DockProgressController.clamp(0.25), 0.25)
        XCTAssertEqual(DockProgressController.clamp(7), 1)
        XCTAssertEqual(DockProgressController.clamp(.nan), 0)
        XCTAssertEqual(DockProgressController.clamp(.infinity), 1)
    }

    func testDockShowsProgressAndResets() {
        let tile = FakeTile()
        let dock = DockProgressController(tile: tile)
        XCTAssertNil(dock.fraction)
        dock.update(0.4)
        XCTAssertEqual(dock.fraction, 0.4)
        let view = tile.contentView as? DockProgressView
        XCTAssertNotNil(view)
        XCTAssertEqual(view?.indicator.doubleValue ?? -1, 0.4, accuracy: 1e-9)
        dock.update(2)
        XCTAssertEqual(dock.fraction, 1)
        XCTAssertTrue(tile.contentView === view, "同じ表示を使い回す")
        XCTAssertEqual(view?.indicator.doubleValue, 1)
        dock.reset()
        XCTAssertNil(dock.fraction)
        XCTAssertNil(tile.contentView)
        XCTAssertGreaterThanOrEqual(tile.displayCount, 3)
        dock.update(0.1)                    // 次の書き出しでまた出る
        XCTAssertNotNil(tile.contentView)
    }

    func testDockFinishBouncesOnlyWhenInactive() {
        let tile = FakeTile()
        let dock = DockProgressController(tile: tile)
        var bounces = 0
        dock.requestAttention = { bounces += 1 }
        dock.isAppActive = { true }
        dock.update(0.5); dock.finish(notify: true)
        XCTAssertEqual(bounces, 0); XCTAssertNil(tile.contentView)
        dock.isAppActive = { false }
        dock.update(0.5); dock.finish(notify: true)
        XCTAssertEqual(bounces, 1)
        dock.update(0.5); dock.finish(notify: false)    // キャンセルでは鳴らさない
        XCTAssertEqual(bounces, 1)
        XCTAssertNil(dock.fraction)
    }

    func testExportDrivesDockProgressAndBounce() async {
        let m = makeModel()
        let tile = FakeTile()
        let dock = DockProgressController(tile: tile)
        var bounces = 0
        var seen: [Double] = []
        dock.isAppActive = { false }
        dock.requestAttention = { bounces += 1 }
        m.dockOverride = dock
        m.applyVideoSize(320, 180)
        await m.generateVoices(from: "キャラ1: こんにちは")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("ye-dock-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        let t = Task { @MainActor in
            while m.isExporting == false && !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000) }
            while m.isExporting && !Task.isCancelled {
                if let f = dock.fraction { seen.append(f) }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
        }
        let outcome = await m.runExport(to: out)
        t.cancel()
        guard case .success = outcome else { return XCTFail("export failed: \(outcome)") }
        XCTAssertNil(dock.fraction, "終わったら進行バーを消す")
        XCTAssertNil(tile.contentView)
        XCTAssertEqual(bounces, 1)
        XCTAssertTrue(seen.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    func testDockMenuHasNewAndOpen() {
        let delegate = AppDelegate()   // メニューの target は弱参照なので、持っておく
        let menu = delegate.makeDockMenu()
        XCTAssertEqual(menu.items.map(\.title), ["新規", "開く…"])
        XCTAssertTrue(menu.items.allSatisfy { $0.action != nil && $0.target === delegate })
        withExtendedLifetime(delegate) {}
    }

    // MARK: ヘルプ文書・About

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("ye-help-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    func testHelpDocPrefersBundleResources() throws {
        let res = try tempDir()
        let repo = try tempDir()
        try Data("a".utf8).write(to: res.appendingPathComponent("LICENSE.ja.md"))
        try Data("b".utf8).write(to: res.appendingPathComponent("第三者の規約.md"))
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try Data("c".utf8).write(to: repo.appendingPathComponent("LICENSE.ja.md"))
        try Data("d".utf8).write(to: repo.appendingPathComponent("docs/第三者の規約.md"))
        XCTAssertEqual(HelpDocs.resolve(.license, resourceDir: res, searchRoots: [repo])?.path, res.appendingPathComponent("LICENSE.ja.md").path)
        XCTAssertEqual(HelpDocs.resolve(.thirdParty, resourceDir: res, searchRoots: [repo])?.path, res.appendingPathComponent("第三者の規約.md").path)
    }

    func testHelpDocFallsBackToRepoWalkingUp() throws {
        let repo = try tempDir()
        let deep = repo.appendingPathComponent("Sources/MovieCut")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try Data("c".utf8).write(to: repo.appendingPathComponent("LICENSE.ja.md"))
        try Data("d".utf8).write(to: repo.appendingPathComponent("docs/第三者の規約.md"))
        let emptyRes = try tempDir()
        XCTAssertEqual(HelpDocs.resolve(.license, resourceDir: emptyRes, searchRoots: [deep])?.path, repo.appendingPathComponent("LICENSE.ja.md").path)
        XCTAssertEqual(HelpDocs.resolve(.thirdParty, resourceDir: nil, searchRoots: [deep])?.path, repo.appendingPathComponent("docs/第三者の規約.md").path)
    }

    func testHelpDocMissingReturnsNil() throws {
        let empty = try tempDir()
        XCTAssertNil(HelpDocs.resolve(.license, resourceDir: empty, searchRoots: [empty]))
        XCTAssertNil(HelpDocs.resolve(.thirdParty, resourceDir: nil, searchRoots: [empty], fileExists: { _ in false }))
    }

    func testHelpDocResolvesRealRepoFiles() {
        // SwiftPM から動かしたときの既定の探し方で、本物のリポジトリのファイルが見つかる
        for d in HelpDoc.allCases {
            let u = HelpDocs.resolve(d, resourceDir: nil)
            XCTAssertNotNil(u, d.fileName)
            XCTAssertTrue(u.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
        }
    }

    func testAboutInfo() {
        XCTAssertEqual(AppInfo.version(info: nil), "0.2.0")
        XCTAssertEqual(AppInfo.version(info: ["CFBundleShortVersionString": "1.2.3"]), "1.2.3")
        let url = URL(fileURLWithPath: "/tmp/LICENSE.ja.md")
        let credits = AppInfo.credits(licenseURL: url)
        XCTAssertTrue(credits.string.contains("VOICEVOX と AquesTalk は同梱していません。利用者がインストールしたものを呼び出します。"))
        var linked = ""
        credits.enumerateAttribute(.link, in: NSRange(location: 0, length: credits.length)) { v, r, _ in
            if v != nil { linked = (credits.string as NSString).substring(with: r) }
        }
        XCTAssertEqual(linked, "ライセンス")
        XCTAssertNil({ () -> Any? in
            var found: Any?
            let c = AppInfo.credits(licenseURL: nil)
            c.enumerateAttribute(.link, in: NSRange(location: 0, length: c.length)) { v, _, _ in if v != nil { found = v } }
            return found
        }())
    }

    func testMakeAppScriptBundlesTheDocsAndDeclaresTheDocumentType() throws {
        // Scripts/make-app.sh が文書を Resources に入れ、.ymproj を関連づけている
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<2 { dir.deleteLastPathComponent() }
        let script = try String(contentsOf: dir.appendingPathComponent("Scripts/make-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("LICENSE.ja.md"))
        XCTAssertTrue(script.contains("第三者の規約.md"))
        XCTAssertTrue(script.contains("CFBundleDocumentTypes"))
        XCTAssertTrue(script.contains("<string>jp.local.moviecut.project</string>"))
        XCTAssertTrue(script.contains("<string>mcpjc</string>"))
        // 旧形式 .ymproj は「インポートする型」として宣言し、新しい型に適合させる
        XCTAssertTrue(script.contains("UTImportedTypeDeclarations"))
        XCTAssertTrue(script.contains("<string>jp.local.yukkuri-editor.project</string>"))
        XCTAssertTrue(script.contains("<string>ymproj</string>"))
        XCTAssertTrue(script.contains("<string>Editor</string>"))
    }
}
