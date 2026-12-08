# BC11 バッチE 修正結果

ブランチ bugfix-mac-bc11-1204(push はしていない)。対象 17 件すべて修正済み。残したものなし。
各 ID は個別コミット(`BC11-XX: …`)。回帰テストは `Tests/MovieCutTests/BC11BatchETests.swift` にまとめた(同ファイルは同じ日のコミットを跨ぐため、テストは 40・36・29・17・21・30・35 のコミットに分けて入っている)。

| ID | 変更ファイル | 追加テスト(BC11BatchETests) |
|---|---|---|
| BC11-17 | AudioLibrarySheet.swift(走査 `scanLibrary` と `BuiltInLibrary.ensureInstalled` を Task.detached へ。`LibraryReloadGate` の世代で古い結果を捨てる) | ScanLibraryRunsOffMain…, ReloadGateDropsStaleGenerations |
| BC11-21 | ProjectModel+SplitLayout.swift(`sourceAspect` を解決済みパス+`loadTracks`/`load` の非同期 API に。`applySplitLayout` を async 化し、調べる間 busy で編集を止めて取得後に 1 回の編集で適用)、AppMenu.swift(`applySplitLayoutSelected`)、ProjectModel.swift(`splitLayoutTask`)、SplitLayoutAppTests(await 化) | SourceAspectReadsImageOffMain, ProjectRelativeSourceUsesItsRealAspect, ApplyWaitsForAspectsAndIsOneUndo |
| BC11-22 | ProjectModel+ScriptExport.swift(`exportStoryboard(to:) async`。描画と書き出しを背景、状態反映はメイン) | StoryboardExportRunsInBackgroundAndWrites / ReportsFailure |
| BC11-23 | ProjectModel+Thumbnail.swift(`exportThumbnail(to:) async`。BC11-06 と同じ作り) | ThumbnailExportRunsInBackgroundAndWrites / ReportsFailure |
| BC11-29 | MediaThumbnail.swift(`decodeImage` を nonisolated にして Task.detached。ImageIO で長辺 maxSide×2 に縮めてデコード) | DecodeImageDownsamplesOffMain |
| BC11-30 | SettingsView.swift(`ExternalToolLookup` を @State に保持。`.task` と、各パス設定の変更時だけ背景で探索) | ToolLookupMatchesLocatorsAndRunsOffMain |
| BC11-31 | ProjectModel.swift(`applySettings`: 適用前後の大きさを比べ、実際に変わったときだけ project の大きさを記録) | SettingsDoNotRememberRejectedSize, SettingsRememberAppliedSizeOnly |
| BC11-35 | ProjectModel+Menu.swift(`CustomExportPresetCache`)、SharedPresetSection.swift・AppMenu.swift・AppCommands.swift(キャッシュを読むだけに。保存・取り込みで invalidate。アイテムテンプレートは既存の `ItemTemplateLibraryCache`) | PresetListIsCachedUntilInvalidated |
| BC11-36 | ProjectModel+Motion.swift・ProjectModel.swift(`isMotionTracking` ガード。物体追跡と同じく再入は黙って断る) | MotionTrackingRefusesReentry |
| BC11-37 | AIDialogs.swift(`TimeoutFieldValue.resolve`)・TextGenerationDialogs.swift・GenerativeMediaDialogs.swift(3 箇所とも既存値を保つ) | NonNumericTimeoutKeepsCurrent |
| BC11-39 | ImageCropSheet.swift(`initialRect`: 初期範囲が無ければ画像全体) | InitialRectFallsBackToWholeImage |
| BC11-40 | ProjectModel+Editing.swift(`psdIds` を 3 つの戻りすべてに合算)、ProjectModel+PSD.swift・ProjectModel.swift(テスト用の差し替え口 `psdModeOverride`/`psdCacheRootOverride`) | DropWithPSDAndPlainFileReturnsBothIds |
| BC11-41 | ProjectModel+Menu.swift(`setFps` が受理したかを返し、受理時だけ記録) | InvalidCustomFpsIsNotRemembered |
| BC11-42 | MovieCutCore/TextStyle.swift(`saveUser` が Bool を返す。@discardableResult で既存呼び出しは無変更)、TextStyleStore.swift(`lastPersistFailed`)、ProjectModel+TextStyle.swift(失敗時にエラー表示。成功文言は出さない) | SaveUserReportsFailure, ModelShowsErrorWhenSaveFails, ModelNoErrorOnNormalSave |
| BC11-43 | moviecut-cli/main.swift(`exitCleanups` を `fail()` が実行してから exit。4 箇所の defer と同じ場所で登録) | (下記の手順) |
| BC11-44 | moviecut-cli/main.swift(パーツ 0 件は `fail`) | (下記の手順) |
| BC11-45 | moviecut-cli/main.swift(crop が有限でなければ `fail`)。44 とは別コミット | (下記の手順) |

## CLI 3 件の確認方法
単体テストが難しいので再現コマンドで確認した(`BIN=$(swift build --product moviecut-cli --show-bin-path)/moviecut-cli`)。
- BC11-45: 8×8 の PNG 4 枚のフォルダ(体・目・口)に対し
  `$BIN rig-frame <dir> --sheet 体 --crop nan,0.1,0.2,0.2 --out x.png` → 「--crop は有限の数字で指定してください」で exit 1。`inf` も同じ。正常値(`0.1,0.1,0.5,0.5`)は従来どおり書き出して exit 0。
  (修正前は、この小さい画像ではコマが作れず `continue` になるので落ちなかった。実画像で `Int(rect.height)` に nan が渡るとトラップする経路を、入口で止めている)
- BC11-44: 現在の取り込み口(フォルダ・PSD)は空のスロットを作らないため、CLI からは 0 件のスロットを再現できなかった。`rig.slots[si].parts.count == 0` のとき `fail("--sheet <スロット>: このスロットにはパーツがありません")` で exit 1 になる分岐を追加(強制アンラップの前)。通常のスロットで `--sheet` が従来どおり動くことは上のコマンドで確認。
- BC11-43: `speak --text a --out x.wav`(話者指定なし)が従来どおり exit 1 でエラー文を出すこと、ビルドが通ることを確認。VOICEVOX を実際に起動する失敗経路(`speakers` など)は、環境のアプリを起動してしまうので実行していない。`shutdown()` は 2 回呼んでも安全(プロセスを nil にしてから止める)なので、defer と `exitCleanups` の二重登録は問題ない。

## テスト実行(すべて合格)
- `swift test --filter BC11BatchETests` → 22 tests, 0 failures
- `swift test --filter "BC11BatchETests|SplitLayoutAppTests"` → 0 failures(3 回繰り返して安定を確認)
- `swift test --filter "BC11BatchETests|ExportPreset|SharedPreset|CustomPreset|MenuTests"` → 0 failures
- `swift test --filter "BC11BatchETests|SplitLayoutAppTests|TextStyle|PSDImportAppTests|MediaBrowserAppTests|AudioLibrary|ThumbnailAppTests|MotionTrack|ImageCrop"` → 87 tests, 0 failures
全体テストは統括が実施。

## 注意点
- BC11-21: 画面分割は適用が非同期になった(メニュー → 縦横比を調べる間 busy → 適用)。調べている間は `isLocked` なので他の編集は入らない。既存テストは `splitLayoutTask` を待つ形に直した。
- BC11-29: 画像サムネイルは長辺 maxSide×2 に縮めてデコードするようになった(表示の見た目は同じ。メモリは減る)。
- BC11-30: 探索が終わるまでの一瞬は「確認しています…」と出る。
- BC11-35: プリセットファイルを外部のエディタで書き換えた場合は、アプリ内の保存・取り込みを通さない限り再起動まで反映されない(指示どおり変更時だけ再読み込み)。
- BC11-40/31/41 のテスト用差し替え口(`psdModeOverride` など)は通常 nil で、本番の挙動は変わらない。
- 動作確認はユニットテストとビルドまで。画面操作での実機確認(固まりが取れたか)はしていない。
