# 指示書：MovieCut 修正ラインB M-1 追加修正の確認（無タグ素材の解像度フォールバック）

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 経緯
最終の全体テストで `OpticalFlowTests.testExportedFramesMatchThePreviewPath` が失敗しました（書き出しとプレビューの画素差 11.4、制限 4.0）。切り分けの実測：
- テスト素材は無タグ・320×180 の H.264。形式記述の拡張には色タグが無い → `RenderAssets.assetTaggedBT601` は false → プレビュー経路（generatorFrame）は付け替えない。
- 一方、デコード済みピクセルバッファには VideoToolbox が既定で matrix=ITU_R_601_4／primaries=SMPTE_C を付ける → `FrameColorSpace.bufferTaggedBT601` は true → 順次読み経路（書き出し）は付け替える。
- 結果、同じ素材でも経路で色が食い違った。M-1 の合意方針は「素材の色タグに従い、無タグは解像度で既定（HD は 709、SD は 601）」で、形式記述側にその既定が入っていなかったのが原因。

## 対応
`RenderAssets.assetTaggedBT601`：行列・原色タグが両方とも無い場合だけ、映像トラックの naturalSize の短辺が 720 未満なら 601 と判定する（SD=601）。タグがどちらかでもあれば従来どおりタグで判定。修正後、OpticalFlowTests と FrameColorSpaceTests は全件合格し、失敗していたテストが回帰テストとして機能しています。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の `Sources/MovieCutCore/RenderAssets.swift` の assetTaggedBT601。

## 確認してほしい点
1. 短辺 720 未満という境界の妥当性（720×1280 の縦向き HD、854×480、1440×1080 などの扱い）。デコーダ側の既定（バッファへ付くタグ）と食い違い得る解像度帯があるか。
2. naturalSize が 0 や異常値のときの振る舞い（判定が誤って true にならないか）。
3. タグが片方だけある素材で従来判定のままなのが正しいか。

## テストについて
必要なら対象を絞って回してください。

## 出力
結果を `docs/review-result-bugfix-lineB-m1-fallback.md` に書いてください。区分は「確定バグ／要確認／問題なし」で、根拠（ファイル名・行番号）を付けること。
