# BC11 バッチD reviewfix 結果(2026-12-04)

ブランチ `bugfix-mac-bc11-1204`。push はしていない(`BC10` の `PseudoCameraSheet.swift` にも触れていない)。

## 対応内容

### 1. BC11-13: 回帰テストに検出能力を持たせた(コミット済み)
- `testPlayStillBeginsWhenEditedWhilePreparingMix` を作り直した。ミックス作成を**全呼び出しで番号順に止める門**(`CallGate`)にし、編集側(debounce)の作成が先にキャッシュを作れない形にした。
  - 流れ: 再生 → 1回目の作成が止まる → 編集 → 編集側の作成(2回目)も止まる → 1回目だけ解放(古い版なので捨てられる) → 準備が2周目に入り3回目の作成を始める → 全解放 → `begin()`。再生が始まること、読み込みは最新版の1回だけ、`start` は1回を確認する。
- 追加テスト:
  - `testPreparationGivesUpAfterMaxAttemptsAndDisarms`: 鍵が毎回変わり収束しない状況で、試行がちょうど `maxPreparationAttempts`(5)回で止まる。状態欄が「編集が続いたため再生を開始できませんでした。…」になる。再生は始まらない。`armed` が下りて、以後の編集で再構築が走らない(`rebuildCount` 不変)ことを確認する。
  - ループの再試行(2周目で `begin()` する経路)は、上の強化したテストと下の項目2のテストが通る。
- **実地確認**: 一時 worktree(`3c0634c^`)に新しい `PlaybackTests.swift` を載せて実行した(5回の定数だけ `5` に置換)。強化したテストは**失敗**した(作成が2回で止まり、`isPlaying` が false、読み込み0)。修正後コードでは**通る**。worktree は削除済み。
- 旧コードの確認で、旧テスト(`MixGate`)が検出できなかった理由は指示書のとおり。

### 2. BC11-13: 状態欄「音声を準備しています…」の残り(コミット済み)
- `PlaybackController.swift` の2周目先頭の判定(`key == cacheKey || key == failedKey` で `begin()` する経路)にも、末尾判定と同じガード付きクリア(文言が「音声を準備しています…」のときだけ消す)を入れた。
- 回帰テスト `testPreparingStatusClearedWhenSecondLapBeginsAtTheHead`: 鍵の計算の門で2周目先頭を止め、その間に編集側の作成を完了させてから先頭判定で `begin()` させ、状態欄が空になることを確認する。**修正前のコードでは失敗**(「音声を準備しています…」が残る)、修正後は通る。旧コード(worktree)でも失敗したが、これは旧コードにそもそも再試行が無いため。

### 3. BC11-27: 失敗経路のテスト(コミット済み)
- `BC11MatchGuideRegisterTests.testRegisterFailsAndKeepsGuideWhenTheEditIsRefusedByALock`: ロックされた複合クリップの中で基準登録を試みると `false`、`matchGuide` は nil のまま、状態欄にロックの理由が残る。
- 残したもの: シート上の赤字エラー表示そのもの(`MatchGuideSheet` の `@State registerError`)は SwiftUI の状態なので単体テストでは見ない。シートは `false` を受けて赤字を出す1行の分岐で、テストはモデルが `false` を返すところまで。

## 対応しなかったもの
- **BC11-20(直していない)**: 統括の裏取りどおり問題なし。`threePoint()` は `sourceIn: inPoint` をそのまま渡すが、モデル側 `placeSourceThreePoint`(`ProjectModel+InsertEdit.swift:162-`)が `ClipEditing.hasSourceTimeline(kind)` で静止画を却下し、「3点編集: 動画・音声の素材を選んでください」と表示して false を返すので誤配置は起きない。`place()`/`replace()` の `hasTimeline ? inPoint : 0` との非対称は、動作に差を生まない。
- BC11-14/15/19/28/33、および BC11-13 の5回ループ・再試行の作り直し: 指示どおり触れていない。

## テスト
- `swift test --filter "BC11|PlaybackTests"`: **91件、失敗0**(PlaybackTests 24件を含む)。

## 再開手順
停止なし(完了)。
