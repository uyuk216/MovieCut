# BC11 バッチA 精査修正の手直し(reviewfix2)結果

## 直した内容
- `Sources/MovieCut/ProjectModel+FindReplace.swift` の `replaceAllText`:クリップ変更があるときの `edit` 内に `p.scriptText = newScript` を戻した。
- コメントを訂正:`project` 側の台本も `edit` で一緒に書き、Undo 1回で project(クリップ＋台本)が戻る。モデルの `scriptText`(表示・保存の本体)は Undo で戻らない。
- 維持:台本だけ一致のときは `edit` を呼ばず `scriptText` のみ書く/`edit` が false のときは台本も書かず 0 を返す。

## 変更ファイル
- Sources/MovieCut/ProjectModel+FindReplace.swift

## 追加テスト
- なし(既存の `testReplaceSubtitleAndScriptThroughModelIsOneUndoWithoutRegeneratingVoice` が回帰を検出するため)。

## テスト結果
- コマンド:`swift test --filter "FindReplaceAppTests|EditSupportAppTests|BC11"`
- 結果:MovieCutTests 34 件実行、失敗 0。壊れていたテストも通過。全体テストは統括が実施。

## 親の判断待ち
- 台本(モデルの `scriptText`)を Undo 対象に含めるかどうかは設計判断のため未対応。
