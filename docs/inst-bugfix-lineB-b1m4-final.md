# 指示書：MovieCut 修正ラインB B-1／M-4 最終確認（再精査の確定指摘2件への対応確認のみ）

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 前回の再精査（docs/review-result-bugfix-lineB-b1m4-rereview.md）の確定バグ2件
1. 子の走査範囲を親クリップの区間で切っていない（親の尺の外の子で誤検出→書き出しが不当に失敗する）。直し方として `lo = max(start, c.start)`、`hi = min(end, c.start + c.duration)` で切ることが提示された。
2. M4-1 の新文面で、短くした件だけのとき「N 件を短くました」と日本語が壊れる。文面の組み立てを関数に切り出してテストで固定することが推奨された。

## 統括側の対応
- 指摘1：MissingMediaPlaceholder.scan の compound／scene 両分岐に、提示されたとおり lo／hi で範囲を切り、`lo < hi` のときだけ子の時間軸へ変換して再帰するよう変更。
- 指摘2：SubtitleEmbed.trimDisclosure(shortened:dropped:) を新設（「N 件を短くし」「M 件を省き」を並べ、両方0なら nil）。Exporter はこれを使う。テスト testTrimDisclosureWording で3パターン＋nil を固定。
- 追加テスト：testMissingFileNamesClipsChildRangeToParentClip（親の尺の外の子は対象外、offset=6 で窓に入る子は検出）。対象テスト群は合格済み。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）：
- `Sources/MovieCutCore/MissingMediaPlaceholder.swift` の scan、`Sources/MovieCutCore/SubtitleEmbed.swift` の trimDisclosure、`Sources/MovieCutCore/Exporter.swift` の開示箇所
- テスト：`MissingMediaPlaceholderTests.swift`、`SubtitleEmbedTests.swift` の追加分

## 確認してほしい点
上の2件が解消したか、それだけを判定してください。新たな問題があれば「確定バグ／要確認」で根拠（ファイル名・行番号）付きで書いてください。

## テストについて
必要なら対象を絞って回してください（例：`swift test --filter MissingMediaPlaceholderTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-b1m4-final.md` に書いてください。
