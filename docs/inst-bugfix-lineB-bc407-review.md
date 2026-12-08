# 指示書：MovieCut バグチェック期間 修正ラインB BC4-07 修正の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の未コミット変更：
- `Sources/MovieCutCore/AudioUnitHost.swift`（auValidationIssues の範囲チェック）
- `Tests/MovieCutCoreTests/AudioUnitHostTests.swift`（回帰テスト3件を追加）

`git diff` で変更範囲を確認してから読んでください（同ツリーの他の変更は精査済み・コミット済みです）。

## 背景（確定バグ BC4-07）
`auValidationIssues()`（AU パラメータ記述子の一覧検証）が、検証対象の異常値そのものでクラッシュしていた。minValue > maxValue の記述子で `p.minValue...p.maxValue` の ClosedRange 生成がトラップし、直後の「範囲が潰れている」の報告に到達できない。min／max が NaN の場合も同様にトラップし得る。

## 修正の内容（統括＝Muse が実施）
- 既定値の範囲チェックを `!p.defaultValue.isFinite || (p.minValue <= p.maxValue && !(p.minValue...p.maxValue).contains(p.defaultValue))` に変更（min>max・NaN では範囲を作らない）。
- 「範囲が潰れている」の判定を `p.minValue >= p.maxValue || !p.minValue.isFinite || !p.maxValue.isFinite` に拡張。
- min<=max（有限）の通常ケースでは従来と同一のメッセージ・同一の順序になるよう維持した。
- 回帰テスト：`testParameterDescriptorValidationHandlesInvertedRange`（min>max で落ちず「範囲が潰れている」1件）、`testParameterDescriptorValidationHandlesNonFiniteRange`（NaN でも同様）、`testParameterDescriptorValidationStillFindsOutOfRangeDefault`（正常範囲で既定値が外れていれば従来どおり報告）。

## 精査してほしい点
1. 修正が BC4-07 を実際に塞いでいるか。他にトラップし得る入力（defaultValue が NaN／無限大、min==max、stepCount の異常等）が残っていないか。
2. 従来の挙動との差分：min<=max の正常・異常ケースで、報告される文言と件数が従来と一致するか。特に既存テスト `testParameterDescriptorDegenerateRange`（min=max=5、default=5 で1件）の前提と矛盾しないか。
3. 回帰テストの検出能力（旧実装ではテストプロセスが落ちるはずか）。
4. 変更範囲外への影響（auValidationIssues の呼び出し元）。

## テストについて
全体テストは統括側で実行済み（結果は台帳に記録）。精査でテストを回す場合は対象を絞ること（例：`swift test --filter AudioUnitHostTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-bc407.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、各項目に根拠（ファイル名・行番号・該当コードの要点）を付けること。
