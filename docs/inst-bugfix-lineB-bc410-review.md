# 指示書：MovieCut バグチェック期間 修正ラインB BC4-10 修正の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204、基点 68d9608）の未コミット変更：
- `Sources/MovieCutCore/StemExport.swift`（ステム書き出しの変換を一時ファイル経由＋原子置換えに変更）
- `Tests/MovieCutCoreTests/Wave6StemExportTests.swift`（回帰テスト2件を追加）

`git diff` と `git status` で変更範囲を確認してから読んでください。

## 背景（確定バグ BC4-10）
StemExport.exportStems が最終ファイル名の .wav へ直接 `PngWavExporter.convertToWav16` を呼んでいた。その実装は書き始めに既存の output を削除するため、変換が途中で失敗すると前回書き出した正常なステムが消え、途中ファイルが残る（データ損失系）。他の書き出し経路（PngWav 本体の WAV 経路＝F-5 対策済み）は「同じフォルダの一時ファイル（.part）へ変換し、成功したら AtomicReplace.place で原子的に置き換える。失敗時は .part を消す」が流儀。

## 修正の内容（統括＝Muse が実施）
- StemExport.swift に内部ヘルパ `convertAndPlace(input:output:)` を追加：出力と同じフォルダに `.moviecut-<UUID>.wav.part` を作って変換し、成功したら `AtomicReplace.place` で置き換える。失敗時は .part を消してから throw する。
- exportStems の変換呼び出しをこのヘルパ経由に変えた。
- 回帰テスト：`testFailedConversionKeepsExistingStem`（モノラル入力で変換を失敗させ、既存ステムのバイト列が無傷なことと .part が残らないことを確認）、`testReExportReplacesStemWithoutPartLeftovers`（再書き出しで内容が置き換わり .part が残らないことを確認）。

## 精査してほしい点
1. 修正が BC4-10 を実際に塞いでいるか。変換失敗のあらゆる経路（convertToWav16 が throw する位置、AtomicReplace.place が throw する位置）で、既存ファイルが無傷で、.part が残らないか。
2. PngWav 本体の F-5 実装（PngWavExporter.swift の WAV 経路）と流儀が揃っているか。異なる点があれば、それが問題になるか。
3. 正常系の挙動が従来と変わっていないか（出力ファイル名・内容・戻り値・進捗やエラー型の変化）。
4. 回帰テストが本当にバグを検出できるか（修正前の実装では失敗するはずか、テストの前提＝モノラル入力で変換が失敗すること、が正しいか）。
5. 変更範囲外への影響（convertToWav16 の他の呼び出し元、StemExport の他の関数）。

## テストについて
全体テストは統括側で実行済み（結果は台帳に記録）。精査でテストを回す場合は対象を絞ること（例：`swift test --filter Wave6StemExportTests`）。ビルド成果物は `.build`（外付け HDD への symlink）を使うこと。

## 出力
結果を `docs/review-result-bugfix-lineB-bc410.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、各項目に根拠（ファイル名・行番号・該当コードの要点）を付けること。問題なしの場合は、その旨と確認した範囲をはっきり書いてください。
