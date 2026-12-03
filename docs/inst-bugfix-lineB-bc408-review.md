# 指示書：MovieCut バグチェック期間 修正ラインB BC4-08 修正の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の未コミット変更：
- `Sources/MovieCutCore/YmmpImport.swift`（convert の出口に sanitizeLoaded を追加）
- `Tests/MovieCutCoreTests/YmmpImportTests.swift`（回帰テスト1件を追加）

`git diff` で変更範囲を確認してから読んでください（同ツリーの他の変更は精査済み・コミット済みです）。

## 背景（確定バグ BC4-08）
プロジェクト取り込みのうち YmmpImport だけが、読み込み直後の整え `Project.sanitizeLoaded()` を通っていなかった（FcpXml／PrprojImport／OtioInterchange／ProjectIO は全て実施）。そのため細工した .ymmp で、巨大な Length／PlaybackRate／ContentOffset や無制限のレイヤー数がそのまま Project に入った。

## 修正の内容（統括＝Muse が実施）
- `YmmpImporter.convert(data:)` の `return Output(...)` の直前に `try project.sanitizeLoaded()` を追加した（project は var 宣言済み）。
- 回帰テスト `testHugeLengthIsSanitizedOnImport`：Length=600億フレーム（60fps で10億秒）の VoiceItem を含む .ymmp を変換し、クリップの duration が InputLimits.maxSeconds（360,000秒）以下に丸められることを確認する。統括側では、修正を戻すと duration=1,000,000,000 で このテストが失敗することを確認済み。

## 精査してほしい点
1. 修正が BC4-08 を実際に塞いでいるか。convert の他の出口（load(fileAt:) 経由、エラー経路）も含め、sanitize を通らない経路が残っていないか。
2. sanitizeLoaded が throw するケース（レイヤー数・クリップ数の上限超過）で、他取り込みと挙動が揃うか。正常な .ymmp（実ファイル相当）の変換結果が従来と変わらないか（sanitizeLoaded は「正常な値は1ビットも変えない」が前提の設計のはず。その前提が YMM4 由来の値でも成り立つか、特に PlaybackRate や ContentOffset の扱い）。
3. レポート（Report）の内容と sanitize の順序に問題がないか（丸めた事実がレポートに載らない点は他取り込みと同等か）。
4. 回帰テストの妥当性。

## テストについて
全体テストは統括側で実行済み（結果は台帳に記録）。精査でテストを回す場合は対象を絞ること（例：`swift test --filter YmmpImportTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-bc408.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、各項目に根拠（ファイル名・行番号・該当コードの要点）を付けること。
