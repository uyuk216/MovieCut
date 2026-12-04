# BC11 バッチB 精査指摘の修正 結果

完了(中断なし)。push はしていない。

## 直したもの(1 件 1 コミット)
| ID | コミット | 変更 | 追加テスト |
|---|---|---|---|
| BC11-34 | 5e05cd2 | `ProjectModel+Subclips.swift`: edit 失敗時は固定文言「サブクリップを作成できませんでした」 | `testSubclipEditRefusedUsesFixedReasonNotStaleStatus`(ロックされた複合の中で古い成功文言が残る状態) |
| BC11-38 | 56f7ea8 | テストのみ | `testDialogueImportCountsOnlyNewLines`(重複だけ→0、新規→件数) |
| BC11-16 | ed0d80b | `ProjectModel+Editing.swift`: `addMedia` 前に statusText を空にして文字列比較が前の操作の残りを拾わないようにした / `ScreenRecordingSheet.swift`: onChange で `addFailure = nil` を先に入れる | `testRecordedMediaNonLockFailureDoesNotCarryStaleLockNotice` |
| BC11-18 | 4ca1c09 | `ProjectModel+VideoCrop.swift`: 再入ガードで `videoCropFailure = "切り出し中です。終わるまでお待ちください"`(false を返すまま、フラグは触らない) | `testVideoCropReentryIsIgnoredAndKeepsState` を更新 |

## テスト
`swift test --filter BC11BatchBFailureDisplayTests` → 15 tests, 0 failures。全体テストは未実行(統括が回す)。

## 残したもの(直していない)
- **BC11-16 の文字列比較**は `addMedia` から理由を返す形には作り替えず、「事前に statusText を空にする」軽い修正に留めた(表示だけの誤りのため)。副作用:収録追加の開始時に statusText が一度消える。
- **新規候補(親の判断待ち)**: `ProjectModel+Motion.swift:39` の `_ = self.edit(...)`(直後の成功文言は `lostAt != nil` のときのみ。BC11-36 とは別件で、46 件に含まれない)。
- `ProjectModel+PseudoCamera.swift:123` に同型の `_ = self.edit(...)`。別ライン担当のため未着手。
- SwiftUI の表示分岐は自動テストしておらず、実画面の目視確認は未実施。
- コミット分割は `git add -p` で行ったため、BC11-34 と BC11-38 のテストを別コミットに分けている(上表のとおり)。
