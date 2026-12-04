# BC11 バッチA 精査指摘の修正 結果

ブランチ: bugfix-mac-bc11-1204 / 実装は直接実施(サブエージェント不使用)。`PseudoCameraSheet.swift` は未変更。

## 直した ID

### BC11-01(コミット f46a788)
- 変更: `Sources/MovieCut/ProjectModel+FindReplace.swift`
  - クリップに実変更があるときだけ `edit` を呼ぶ。台本のみ一致では `edit` を呼ばず `scriptText` だけ書く(Undo 項目を積まない)。
  - `edit` が false(複合クリップのロック等)なら台本も書かず、成功表示も出さず 0 を返す(理由表示は `edit` 側のものが残る)。
  - `edit` 内の `p.scriptText = newScript` と誤ったコメントを削除し、「台本は Undo 対象外なのでここで直接書く」に訂正。
- 追加テスト(`FindReplaceAppTests`): `testScriptOnlyMatchRegistersNoUndoStep`、`testEditRefusedLeavesScriptAndStatusUntouched`
- 実行: `swift test --filter FindReplaceAppTests` → 12 件合格

### BC11-02/03(コミット「BC11-02/03: アプリ前面復帰…」)
- 変更: `ProjectModel.swift`(`NSApplication.didBecomeActiveNotification` の観測と deinit での解除)、`ProjectModel+Menu.swift`(`invalidateExistenceCaches()`: `existsMemo`／`missingMediaCache`／`scriptMissingCache` を破棄)。MenuState の再生成は次回に委ねた(BC11-11 と同じ)。
- 追加テスト(`BC11MissingMediaCacheTests`): `testActivationDiscardsExistenceCaches`(通知で再計算)、`testActivationRecomputesScriptMissingExpressions`
- 実行: `swift test --filter BC11MissingMediaCacheTests` → 5 件合格

### BC11-10(コミット 52a8992)
- 変更: `ProjectModel+MediaSearch.swift`
  - `buildMediaSearchIndex` を `throws` にし、素材ごとに `Task.checkCancellation()`。取り消しで途中停止。テスト用に `beforeEachSource` フックを追加。
  - `mediaSearchIndexInBackground` は取り消し時 nil。同期版 `mediaSearchIndex()` は失敗時に文字起こし無しの索引へフォールバック。
- テスト(`BC11MediaSearchBackgroundTests`): `testBuildRunsOffMainThread`(自前 Task.detached で実経路を見ていなかった)を `testBackgroundPathRunsOffMainThread`(実経路を呼ぶ)に置換。`testCancelMidBuildStopsWorkAndDropsResult`(途中取り消しで残り素材を処理せず nil)、`testBuildThrowsWhenCancelledBeforeStart` を追加。
- 実行: `swift test --filter BC11MediaSearchBackgroundTests` → 5 件合格

### BC11-12
- 追加テスト(`BC11GenerativeConfigCacheTests.testSaveNotificationInvalidatesCache`): 画像・動画・音声の `save()` → 通知 → 写し破棄を、`invalidate()` を直接呼ばずに検証(隔離した UserDefaults と InMemory の SecretStore を使用)。
- 実行: `swift test --filter BC11GenerativeConfigCacheTests` → 2 件合格
- `grep -rn "\.save()" Sources` の結果: 生成設定の書き込みは `GenerativeMediaDialogs.swift:83/90/94`(画像・動画・音声。直後に `invalidate()` も呼ぶ)のみ。他は `TextGenerationDialogs.swift:45`(テキスト生成)と `AIDialogs.swift:113`(AI 設定)で、キャッシュ対象外。生成設定の `save()` は 3 箇所とも通知を post(`ImageGeneration.swift:234`、`GenerativeMediaProviders.swift:468,566`)。**キャッシュを迂回する書き込み経路は無し。**
- 初回キーチェーン同期読みの起動時先読み(任意項目)は**見送り**: キャッシュが `@MainActor` で `load()` を同期で呼ぶ作りのため、先読みするには非同期化(状態管理の変更)が要り、新機能の範囲になる。必要なら別途設計判断。

## 残したもの・親の判断待ち
- **BC11-01: 台本を Undo 対象に含めるか** — 親の判断待ち。現状は「台本は Undo で戻らない」仕様のままで、コメントにも明記した。
- BC11-08 の初回1フレームの空表示、BC11-11 の前面復帰で MenuState 再生成を誘発しない点は、精査が「対応必須ではない」としたため対応しない。
- 注意: バッチAのコミット(02／03／11／12 は一括作成後に分け直し)は各コミット単体のビルドが未確認。bisect 時に壊れうる。

## テスト
上記の絞った実行のみ(全体テストは統括が後で回す)。ビルド警告は既存テストのもので、今回の変更に起因するものは無し。
