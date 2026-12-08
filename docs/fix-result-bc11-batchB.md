# BC11 修正バッチB 結果(ブランチ bugfix-mac-bc11-1204)

push はしていない。PseudoCameraSheet.swift には触れていない。全 ID を直した(残したものなし)。

## 直した ID とコミット
| ID | 内容 | 変更ファイル |
|---|---|---|
| BC11-24 | JSON 化失敗は書かず・成功文言を出さずエラー表示。書き出しを `writeReviewComments(to:)` に切り出し | ProjectModel+ReviewComments.swift |
| BC11-25 | `edit` の戻り値を見て、断られたら成功文言を出さず ids も返さない | ProjectModel+PSD.swift |
| BC11-26 | 適用を `applyObjectTrack` に切り出し、`edit` 成功時のみ成功文言。同型の `addBlurFollower` も同コミットで修正 | ProjectModel+ObjectTracking.swift |
| BC11-32 | 失敗(nil)ならシートを閉じず理由を赤字表示。理由判定は `roughCutApplyBlockReason` に寄せた | ProjectModel+RoughCut.swift, AIRoughCutSheet.swift |
| BC11-34 | 0 件のとき `lastSubclipFailure` をシート内に表示(シートは開いたまま) | ProjectModel+Subclips.swift, SubclipBatchSheet.swift, ProjectModel.swift |
| BC11-38 | 0 行なら閉じず、シート内に通知。1 行以上は従来どおり閉じる | ProjectModel+TextGeneration.swift, DialogueSuggestionSheet.swift |
| BC11-16 | `addRecordedMedia` で 0 件なら理由を返し、シートは成功ラベルでなく赤字の失敗表示 | ProjectModel+Editing.swift, ScreenRecordingSheet.swift |
| BC11-18/46 | `videoCropInFlight`(モデル)と `cropping`(シート)で再入防止・ボタン無効化。失敗理由 `videoCropFailure` をシート内表示 | ProjectModel.swift, ProjectModel+VideoCrop.swift, VideoCropSheet.swift |

### 指示書の範囲を少し超えた点(同じ根の修正)
- `addMedia` も `edit` の戻り値を見ていなかった(断られても ids 代入済みで「N 個追加しました」)。BC11-16 の「0件」検出に必要なため、BC11-16 のコミットで直した。
- `addBlurFollower` の `_ = edit(...)` を BC11-26 と同コミットで直した。
- BC11-32/34/38 のテストは同じテストファイルに入れたため、BC11-38 のコミットにまとめて入っている(ソースはID別コミット)。

## 追加テスト
`Tests/MovieCutTests/BC11BatchBFailureDisplayTests.swift`(12 件)
- 24: JSON 化失敗で未書き込み・エラー表示・成功文言なし／正常時は成功
- 25: ロックされた複合クリップ内の PSD 読み込みで、成功文言なし・プロジェクト不変・ロック通知が残る(修正を外すと失敗することを確認済み)
- 26: クリップロックで適用拒否→成功文言なし／通常は適用して成功
- 32: 複合の中・処理中は理由つきで nil
- 34: 0 件で理由が記録される
- 38: 空の取り込みは 0 を返し通知文言がある
- 16: ロック・非対応拡張子で理由を返す／ロックされた複合内の addMedia は何も置かない
- 18/46: 再入は無視されて状態を壊さない／失敗で理由が入りフラグが戻る

シートの表示分岐そのもの(SwiftUI)は自動テストしておらず、判定・理由文をモデル側に寄せてテストした。実画面での目視確認は未実施。

## テスト実行(すべて合格)
- `swift test --filter BC11BatchBFailureDisplayTests` → 12 件 0 失敗
- 回帰確認(`--filter`): PSDImportAppTests / VideoCrop / Subclip / RoughCut / ObjectTracking / ReviewComment / MenuUndoSweep / AddMedia / ScreenRecording → いずれも 0 失敗
- 全体テストは統括が実行する想定(未実施)。
