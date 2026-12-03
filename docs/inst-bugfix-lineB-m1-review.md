# 指示書：MovieCut バグチェック期間 修正ラインB M-1 修正の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の変更のうち、次だけを見てください：
- `Sources/MovieCutCore/FrameColorSpace.swift`（新規）
- `git diff -- Sources/MovieCutCore/SequentialVideoFrames.swift Sources/MovieCutCore/ReverseVideoFrames.swift Sources/MovieCutCore/RenderAssets.swift`
- テスト：`Tests/MovieCutCoreTests/FrameColorSpaceTests.swift`（新規）

## 背景と修正の内容
### M-1（中〜高、ライン8）色変換が BT.709 固定で 601 素材の色がずれる
ライン8の実測：601 タグ付き素材→Mac 書き出しで赤 (253,0,0)→(246,34,0)、緑 (0,254,0)→(62,249,0) 等。709 タグ付きは正確。レンダラーの frame 出力でも同じずれ（プレビュー・書き出し両方）。

統括側の切り分け結果（実測）：
- AVAssetReader が返す BGRA ピクセルバッファのバイト列そのものは正しい（バッファのバイト列を sRGB 明示で CGImage 化すると純色が得られる）。
- ずれの正体は色空間の付け方：601 素材の CGImage には NTSC 系の ICC 色空間（CGColorSpace の name が nil）が付き、そのまま描くと描画側がその色空間から sRGB へ変換してしまう。709 素材は CoreMedia 709 の色空間（name あり）が付き、変換が正しく働く。AVAssetImageGenerator（プレビュー）と AVAssetReader＋VTCreateCGImageFromCVPixelBuffer（書き出し）の両経路で同じ。
- 修正：新規 FrameColorSpace.normalized で「色空間が無い、または name を持たない」フレームだけ、バイト列はそのままに色空間を sRGB に付け替えた CGImage を作り直す（元の bitmapInfo で作り直し、失敗したら 32bit BGRA の標準形で作る）。適用は3経路：SequentialVideoFrames.readNext、ReverseVideoFrames の VTCreate 箇所、RenderAssets.generatorFrame の copyCGImage 戻り値。
- 無タグ素材はデコード側（AVFoundation）の既定判定に従い、ここでは上書きしない（両 OS 合意方針「無タグは解像度で既定 HD=709／SD=601」はデコード側の既定と実質一致）。

## 統括側の確認済み事項
- 回帰テスト合格：601／709 タグ付きの純緑動画をテスト内で AVAssetWriter 生成し、順次読み・generator の両経路で緑の純度（R≤24・G≥240・B≤24）を検証。修正前は両経路とも R=67 で落ちることを確認済み。
- ライン8の実素材でも確認：src601.mp4 が両経路で純色（(0,255,1) 等）に直り、src709.mp4 は従来どおり正確。
- SceneDetector の copyCGImage 経路は同型だが、シーン検出は色の絶対値を使わないため範囲外とした（台帳に申し送り済み）。

## 精査してほしい点
1. 判定条件（colorSpace == nil || colorSpace?.name == nil）が広すぎないか・狭すぎないか。名前を持たない正当な色空間（例：sRGB の ICC 表現、Display P3 の ICC 表現など）が付いたフレームを誤って付け替える可能性と、その場合の影響。逆に 601 系でも name を持つ色空間が付く経路が残っていないか。
2. 作り直しの安全性：dataProvider.data のコピーで画素が欠けない条件（bytesPerRow・高さ）、bitmapInfo を引き継ぐ経路と BGRA 標準形フォールバックの使い分け、アルファの扱い（premultiplied の前提）が元の画像と食い違わないか。
3. 適用漏れ：プレビュー・書き出しの主経路以外で、同じ CGImage が色空間付きのまま描かれる経路（例：SequentialVideoFrames.downscaled は normalized の後に呼ばれるか、サムネイル系）がないか。範囲外とした判断（SceneDetector）への意見。
4. 回帰テストの妥当性と検出能力。

## テストについて
精査でテストを回す場合は対象を絞ること（例：`swift test --filter FrameColorSpaceTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-m1.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、各項目に根拠（ファイル名・行番号）を付けること。
