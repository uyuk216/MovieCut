# 指示書：MovieCut 修正ラインB M-1 再精査（R1／R2 への対応の確認）

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 前回の精査結果（docs/review-result-bugfix-lineB-m1.md）の要約
- 確定バグなし。
- R1（要確認）：判定条件「色空間の名前が nil ＝ 601 系」は決め打ち。P3／BT.2020 の ICC 色空間も名前が nil になり得て、誤って付け替える危険がある。実測を提案。
- R2（要確認）：フォールバック（BGRA 標準形）のガードが bitsPerPixel==32 のみで甘い。bitsPerComponent==8 の追加と、アルファ無し形式への配慮を提案。
- R3：UI サムネイル3か所は未適用（ライン範囲外として台帳へ申し送り済み）。
- R5：毎フレームのメモリコピー（性能の備考）。

## 統括側の対応
### R1 への対応（実測＋方式変更）
実測したところ、P3 タグ・BT.2020 タグの素材から取り出した CGImage の色空間も、ICC 形式で **名前が nil** でした（P3 は "Apple P3"、2020 は "QuickTime 'nclc' Video (9,1,9)" という ICC プロファイルだが name は nil）。つまり名前の有無では 601 系と区別できず、前回の方式は P3／2020 を誤って付け替える状態でした。方式を変更しました：
- 付け替えの判定を **素材の色タグ（YCbCr 行列・原色）** で行う。`FrameColorSpace.isBT601(matrix:primaries:)`：行列タグがあればそれで決め（"ITU_R_601_4" のみ true）、無い場合は原色タグが "SMPTE_C"／"EBU_3213" のときだけ true。
- 呼び出し側：SequentialVideoFrames／ReverseVideoFrames はピクセルバッファの添付（CVBufferGetAttachment）から、RenderAssets.generatorFrame は素材の形式記述の拡張から、それぞれ `sourceTaggedBT601` を渡す。`normalized(_:sourceTaggedBT601:)` は false なら同じ画像をそのまま返す。
- 念のため、sRGB／709 の名前あり色空間が付いた画像はタグが 601 でも触らない防御を残した。
- ICC の原色で判定する案は不採用：ICC の XYZ タグは PCS（D50）へ適応済みで公称値とずれ、sRGB と EBU 601 の差が 0.01 程度しかなく判別が不安定なため（実測値あり）。

### R2 への対応
フォールバックのガードに bitsPerComponent == 8 を追加。アルファは元の bitmapInfo の alphaInfo を見て、none 系なら noneSkipFirst、それ以外は premultipliedFirst を使うよう変更。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）：
- `Sources/MovieCutCore/FrameColorSpace.swift`（全面差し替え）
- `Sources/MovieCutCore/SequentialVideoFrames.swift`／`ReverseVideoFrames.swift`／`RenderAssets.swift` の M-1 適用箇所
- `Tests/MovieCutCoreTests/FrameColorSpaceTests.swift`（testTagDecision／testNon601FrameIsReturnedUntouched を追加。全3件合格済み。従来の実書き出し検証 testBT601TaggedSourceKeepsItsColors も合格）

## 精査してほしい点
1. タグ判定の正確さ：CVBufferGetAttachment の戻り値の型・比較方法、形式記述の拡張キーの読み方が実データと合うか。行列タグが "ITU_R_601_4" 以外の表記揺れ（ベンダ独自値など）で取りこぼす可能性。
2. generatorFrame 側の判定が、プロキシ素材（sourcePathLocked で差し替わる）や複数トラック素材で誤らないか。assetTaggedBT601 の呼び出し頻度（毎フレーム形式記述を読むコスト）。
3. 防御条件（名前あり sRGB／709 は触らない）が、601 タグなのに 709 名前空間のような矛盾ケースで付け替え漏れにならないか（起き得るか）。
4. R2 対応の妥当性と、残る前提の甘さ。
5. 追加テストの妥当性（特に testNon601FrameIsReturnedUntouched が「付け替えていない」ことの証明として十分か）。

## テストについて
精査でテストを回す場合は対象を絞ること（例：`swift test --filter FrameColorSpaceTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-m1-rereview.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、各項目に根拠（ファイル名・行番号）を付けること。前回の R1／R2 が解消したかどうかも明記してください。
