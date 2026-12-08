# BC11 バッチD 修正結果

ブランチ bugfix-mac-bc11-1204(push はしていない)。全 8 件を修正済み。残したものなし。

| ID | 変更ファイル | 追加テスト |
|---|---|---|
| BC11-13 | PlaybackController.swift(準備を最大5回まで編集に追従してやり直す。収束しなければ armed を下ろし状態欄に表示) | PlaybackTests.testPlayStillBeginsWhenEditedWhilePreparingMix |
| BC11-14 | InspectorView.swift(NumField: 表示のまま=未入力なら確定しない `resolveCommit`、確定後に shown 更新で二重確定を防止) | BC11NumFieldCommitTests(4) |
| BC11-15 | InspectorView.swift(`SpeakerLoadKey` を task の id に) | BC11SpeakerLoadKeyTests(3) |
| BC11-19 | MatchGuideSheet.swift(`MatchGuidePercentField`: Return/フォーカス解除で確定、不正入力は元に戻す) | BC11MatchGuidePercentFieldTests(3) |
| BC11-20 | EditBasicsSheets.swift(開始位置つきで開いたら再選択でも保持。長さ超えは範囲内に収める) | BC11SourceEditInPointTests(3) |
| BC11-27 | ProjectModel+MatchGuide.swift / MatchGuideSheet.swift(背景レンダリング、edit 成否を戻り値に、シートにエラー表示) | BC11MatchGuideRegisterTests(3) |
| BC11-28 | ProjectModel+ScriptTable.swift / +TextGeneration.swift / ScriptTableSheet.swift(切替前に保存と同じ経路で書き戻し。失敗・空行ありなら切り替えない) | BC11ScriptTableSwitchTests(4) |
| BC11-33 | ScriptTableSheet.swift(空行を反映前に数え、「反映N行/取り込めなかったM行/キャンセルでは戻らない」と案内) | BC11ScriptTableSaveNoticeTests(1) |

各 ID は個別コミット(`BC11-XX: …`)。

## テスト実行(すべて合格)
- `swift test --filter PlaybackTests` → 22 tests, 0 failures
- `swift test --filter BC11NumFieldCommitTests` → 4 / 0 failures
- `swift test --filter BC11SpeakerLoadKeyTests` → 3 / 0
- `swift test --filter BC11MatchGuidePercentFieldTests` → 3 / 0
- `swift test --filter BC11SourceEditInPointTests` → 3 / 0
- `swift test --filter "BC11MatchGuideRegisterTests|MatchGuideAppTests"` → 7 / 0
- `swift test --filter "BC11ScriptTableSwitchTests|ScriptTemplateAppTests"` → 13 / 0
- `swift test --filter "BC11ScriptTable|ScriptTable"` → 0 failures
全体テストは統括が実施。

## 注意点
- BC11-13: 5回で収束しないときだけ諦める。UI の実機確認はしていない(ロジックはテスト済み)。
- BC11-14/19: 画面上のフォーカス挙動そのもの(SwiftUI)は自動テスト不可のため、判定ロジックをテストした。
- BC11-28: 空のセリフ行が残る場合も、行が捨てられないよう切り替えない(開いたまま案内)。
