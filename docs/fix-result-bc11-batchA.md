# BC11 修正バッチA 結果(ブランチ bugfix-mac-bc11-1204)

全7件を修正・コミット済み。`PseudoCameraSheet.swift` には触っていない。

| ID | コミット | 変更ファイル | 追加テスト |
|---|---|---|---|
| BC11-01 | `BC11-01:` | ProjectModel+FindReplace.swift | FindReplaceAppTests(+2: testScriptReplaceTargetsLiveScriptAndReachesSave / testScriptOnlyMatchStillReplaces) |
| BC11-02 | `BC11-02:` | MenuStateCaches.swift(ExistsMemo)、ProjectModel.swift、ProjectModel+Menu.swift(hasMissingMedia)、AppMenu.swift | BC11MissingMediaCacheTests(3) |
| BC11-03 | `BC11-03:` | ProjectModel.swift、ProjectModel+Menu.swift、ContentView.swift | BC11ScriptExpressionCacheTests(1) |
| BC11-11 | `BC11-11:` | WelcomeWindow.swift(RecentProjectsController) | BC11RecentMissingCacheTests(1) |
| BC11-12 | `BC11-12:` | GenerativeConfigCache.swift、AppMenu.swift、GenerativeMediaDialogs.swift | BC11GenerativeConfigCacheTests(1) |
| BC11-10 | `BC11-10:` | ProjectModel+MediaSearch.swift、MediaSearchSheet.swift | BC11MediaSearchBackgroundTests(3) |
| BC11-08 | `BC11-08:` | ProxyManagementSheet.swift | BC11ProxySheetSnapshotTests(2) |

## 修正の要点
- **01**: 検索・置換は `project.scriptText`(古い)ではなくモデルの `scriptText` を対象にし、置換後は `self.scriptText` へ書き戻す(→ mirror → 保存・画面)。`edit` 内の `p.scriptText = …` は削除(台本は元々 Undo 対象外)。クリップ側(音声作り直し・Undo 1回・ロック表示)は変更なし。
- **02/03**: 存在確認を `ExistsMemo`(5秒TTL・クロージャ注入可)経由にし、結果を `projectRevision`(02)／`projectRevision`+`scriptRevision`(03)で見張るキャッシュに。再生 tick(プロジェクトが変わらない)では再計算しない。編集直後は revision が進むので反映される。ContentView の2回読みは1回に。
- **11**: `RecentProjectsController.isMissing` を一覧が変わったとき・アプリが前面に戻ったときだけ破棄するキャッシュに。
- **12**: `GenerativeConfigCache`(画像・動画・音声の「設定済みか」)。設定ダイアログで保存したときに `invalidate()`。MenuState.init はキーチェーンを読まない。
- **10**: 索引構築本体を `nonisolated static buildMediaSearchIndex` に切り出し、`mediaSearchIndexInBackground()`(Task.detached＋取り消し連動)で実行。シートの `.task`／再読み込みはこれを使い、閉じる(onDisappear)と取り消す。同期版 `mediaSearchIndex()` は残した。
- **08**: `ProxySheetSnapshot` を `@State` に保持。作成は onAppear・操作ボタン直後・作成完了(busyMessage の nil 切替)・proxyAssets／proxyLinks 変化時のみ。進捗文字列の更新では作り直さない。

## テスト実行と結果
- `swift test --filter FindReplaceAppTests` → 10件合格
- `swift test --filter BC11`(新規テスト一式) → 全合格
- `swift test --filter "BC11|FindReplaceAppTests|MenuTests|MenuDisabledReasonTests|RecentProjectsTests|MediaSearchAppTests|ProxyWorkflowAppTests|MissingMediaTests|PartAWiringTests"` → 失敗0
- 全体テストは未実行(統括が実施)。

## 残したもの・注意(判断を要する点)
- 全7件、残した件なし。
- **コミット分割の注記**: BC11-02/03/11/12 は同じファイルを触っており、最初に一括で作ったあと ID ごとに復元して4コミットに分け直した(各コミット単体でのビルドは未確認。最終状態はビルド・テスト確認済み)。
- 02 の ExistsMemo は TTL 5秒。外部でファイルが復活しても、プロジェクトが変わらないかぎりメニューは次の編集まで古いまま(指示の「再生 tick では再計算しない」を優先)。
- 11 の見つからない判定は、アプリ前面復帰か一覧変更で更新(ウェルカム画面表示中にファイルが現れても即は反映されない)。
- 12 の `ProjectModel+GenerativeMedia` 内の `*.load()`(実際の生成時の読み)は対象外のまま。設定を設定ダイアログ以外(テストなど)から保存した場合は `GenerativeConfigCache.shared.invalidate()` が必要。
- 10: `isBuilding` は再読み込み中はボタンを無効化して重複を避けている。
