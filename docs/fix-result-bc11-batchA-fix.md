# BC11 バッチA 全体テスト新規失敗の修正

## 失敗1 BC11-12(コミット済み)
- 原因: `GenerativeConfigCache` の invalidate がダイアログ保存時のみで、`save()` 直呼びでは写しが古いままだった。
- 修正: Image/Video/Audio の `save()` 末尾で `Notification.Name.generativeSettingsDidSave` を post。キャッシュが init で購読し invalidate(メインスレッドなら即時、それ以外はメインへ hop)。ダイアログ側の既存 invalidate は残置。
- 変更: `MovieCutCore/ImageGeneration.swift`, `MovieCutCore/GenerativeMediaProviders.swift`, `MovieCut/GenerativeConfigCache.swift`

## 失敗2 BC11-01(コミット済み)
- 原因: 置換結果の台本がモデルの scriptText にしか入らず、`project.scriptText` と Undo の対象から外れていた。
- 修正: 入力は従来どおりモデルの台本。結果は `edit` 内で `p.scriptText = newScript` に書き(Undo 1回で戻る)、直後にモデルの scriptText(→mirror)へも反映。
- 変更: `MovieCut/ProjectModel+FindReplace.swift`

## テスト
`swift test --filter "BC11|GenerativeMediaAppTests|GenerativeMediaAVAppTests|EditSupportAppTests|FindReplaceAppTests"` → 38件 失敗0。Core側 Generative* 26件も失敗0。全体テストの再実行は統括側で。
- 指示書は結果を `docs/fix-result-bc11-batchA.md` 末尾へ追記と書いていたが、依頼側の指定に従い本ファイルに記載。
- `PseudoCameraSheet.swift` は未変更。
