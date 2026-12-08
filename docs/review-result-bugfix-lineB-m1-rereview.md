# M-1 再精査結果(R1／R2 への対応の確認)

対象: ブランチ bugfix-mac-core-1204。コードは変更していない(読み取りのみ)。
テスト: `swift test --filter FrameColorSpaceTests` → 3件すべて合格(testBT601TaggedSourceKeepsItsColors / testNon601FrameIsReturnedUntouched / testTagDecision)。

## 前回指摘の解消状況
- **R1: 解消**。判定を CGImage の色空間名から素材の色タグへ変えたので、名前が nil の P3／BT.2020 も付け替え対象から外れる(FrameColorSpace.swift:20-24、:28)。残る小さな前提は下の「要確認」に書いた。
- **R2: 解消(一部の前提は残る)**。bitsPerComponent==8 のガードが入り(FrameColorSpace.swift:47)、アルファ無し形式は noneSkipFirst になった(:49-50)。残りは「要確認 Q4」。

## 確定バグ(修正に問題あり)
なし。

## 要確認
### Q1. 601 判定が文字列の完全一致のみ(取りこぼしの余地・軽微)
- `matrix == "ITU_R_601_4"` だけが true(FrameColorSpace.swift:21)。行列タグがあれば原色タグは見ない作りなので、「行列は 601 だが原色タグが別」の素材でも判定は 601 になる(逆に「行列が 709 で原色が SMPTE_C」は false)。
- AVFoundation／CoreVideo の定義値は kCVImageBufferYCbCrMatrix_ITU_R_601_4 = "ITU_R_601_4" で、通常の nclc/colr 由来の素材はこの表記に正規化される。ベンダ独自値は CoreVideo が正規化できる範囲では出にくい。取りこぼしても「付け替えない(従来どおりの色ずれ)」側に倒れるだけで、色を壊す方向には働かない。
- 行列 601 + 原色 709 のような組み合わせ素材は付け替え対象になる。sRGB と 709 の原色はほぼ同じなので害は小さいが、転送関数は見ていない。実害が出るとすれば特殊な素材だけ。
- CVBufferGetAttachment の使い方(FrameColorSpace.swift:63-64): 戻り値は `Unmanaged<CFTypeRef>?`、`takeUnretainedValue() as? String` は CFString → String のブリッジで正しく動く。キー定数は CFString で、そのまま渡せる。
- 形式記述の読み方(RenderAssets.swift:509-511): `CMFormatDescriptionGetExtensions` は `CFDictionary?` で、`as? [String: Any]` に変換できる。`kCVImageBufferYCbCrMatrixKey as String` で引ける。`fd as! CMFormatDescription` は formatDescriptions の要素型が Any なので必要で、映像トラックなら必ず通る。
- 601 テスト(testBT601TaggedSourceKeepsItsColors)が両経路で合格していることが、実データでタグを読めている根拠になる(読めなければ緑が (63,251,0) にずれて落ちる)。

### Q2. generatorFrame のタグ読みは毎フレーム(性能・軽微)
- RenderAssets.swift:551 で毎回 `assetTaggedBT601(g.asset)` が呼ばれ、`tracks(withMediaType:)` と `formatDescriptions` を読む。ただし同じ関数の :541 でも毎回 `tracks(withMediaType:)` を呼んでいるので、増えるコストは形式記述の辞書変換ぶんだけ。経路は exact／プレビュー用の低速経路(AVAssetImageGenerator 自体が桁違いに重い)なので実害は小さい。気になるなら generator を作る時(:525-535 付近)に 1 回判定して保持する形にできる。
- プロキシ素材: generatorFrame の `path` は呼び出し側で解決済みの `src`(RenderAssets.swift:478、:485 の呼び出し)で、`g.asset` はその実際に読むファイルなので、タグ判定も実際にデコードするファイルのものになる。プロキシに差し替わっても判定は読み込み元に追従する。
- 複数トラック: `.first` の映像トラックの形式記述だけを見る(:507-508)。AVAssetImageGenerator も先頭の映像トラックを使うので一致する。形式記述が複数ある(途中で変わる)素材は先頭だけを見る点は残る。まれ。
- SequentialVideoFrames／ReverseVideoFrames はピクセルバッファごとに添付を読むので、素材側の取りこぼしは起きない。ただし AVAssetReaderTrackOutput の出力が BGRA に変換される場合に添付が残るかは、601 テスト合格(順次読み経路)で実データ上は確認できている。

### Q3. 防御条件(名前あり sRGB／709 は触らない)
- FrameColorSpace.swift:30-31。601 タグなのに 709 名前空間、という矛盾が起きると付け替え漏れ(従来の色ずれのまま)になるが、実測(統括の報告)では 601 素材の CGImage の色空間は NTSC／PAL 系 ICC で名前は nil、sRGB／709 の名前付きにはならない。起き得るのは極めてまれで、起きても結果は「何もしない」なので安全側。
- 付け替え済みのフレームが再度渡された場合(二重適用)は、sRGB 名前ありで返るので二重付け替えにならず、この防御は冪等性の役にも立っている。

### Q4. R2 のあとに残る前提の甘さ
- フォールバック(FrameColorSpace.swift:47-58)は、元の形式で作り直せなかったとき、バイト順 32Little + アルファ先頭(BGRA)と決め打ちで作る。元の bitmapInfo が RGBA 順(byteOrder 既定 + alphaLast 系)だった場合も `origAlpha` が last 系なら premultipliedFirst に落ちる(:50)ので、チャンネル順が入れ替わる可能性がある。ただしこのフォールバックに到達するのはピクセルバッファ由来(BGRA)の場合、という実測前提に立っており、実データでは問題が出ていない。バイト順とアルファ位置を見て、BGRA 以外ならフォールバックしない(`return img`)ほうが安全。
- 非プリマルチプライのアルファ(.first)も premultipliedFirst になる。動画フレームは不透明なので実害なし。
- `decode: nil`(:57)は元の `img.decode` を捨てる。動画由来では decode は nil なので同じ。
- 元の形式での作り直し(:36-42)が成功する場合は 10bit 等もそのまま付け替えられる(sRGB 色空間でも成分数が合えば作れる)。10bit の場合に 601 を sRGB へ付け替えてよいかは未検証。601 の 10bit 素材は一般的でない。

### Q5. 追加テストの妥当性
- testTagDecision(判定の単体)は表が妥当。足りない点: matrix=601 + primaries=709 のような矛盾組み合わせ、表記違い(小文字など)、PAL の EBU_3213 + 行列 601 の組み合わせ。
- **testNon601FrameIsReturnedUntouched は「付け替えていない」ことの証明としては弱い。** `normalized(raw, sourceTaggedBT601: false) === raw` は関数の最初の guard(FrameColorSpace.swift:28)をそのまま確認しているだけで、トートロジーに近い。本当に守りたいのは「2020 素材を generatorFrame／SequentialVideoFrames に通したとき付け替えられない」ことなのに、テストは呼び出し側(タグ読み)を通っていない。たとえば assetTaggedBT601／bufferTaggedBT601 が 2020 素材で true を返す退行が入っても、このテストは合格する。改善案: 2020 素材を SequentialVideoFrames／generatorFrame に通して、返った CGImage の colorSpace が sRGB に付け替わっていない(名前が sRGB でない、あるいは入力の `copyCGImage` 結果と色空間が同じ)ことを確認する。`bufferTaggedBT601` は internal なので、2020 素材のピクセルバッファから false になることを直接 assert できる。
- R2 のフォールバック経路(元の形式で作り直せないケース)と、アルファ無し形式の分岐に対する直接テストは無い。
- 601 回帰テストは緑ベタ 1 色のみ。赤・青の確認はないが、色空間の付け替え自体は 1 回の操作なので許容範囲。

## 問題なし
- 判定の優先順(行列タグ優先、無ければ原色タグ、どちらも無ければ false)は、無タグ素材をデコード側の既定判定に任せる方針と整合している(FrameColorSpace.swift:20-24)。
- バイト列は触らず色空間だけ差し替える(`CGDataProvider(data:)` で同じデータを渡す)ので、色値は書き換えない(:32-34)。データのコピーが 1 フレームごとに発生する点は前回 R5 のまま(性能の備考)。
- 呼び出し 3 か所(SequentialVideoFrames.swift:76、ReverseVideoFrames.swift:149、RenderAssets.swift:551)はいずれも判定を渡している。SequentialVideoFrames では付け替え後にダウンスケールしており、順序も妥当。
- 前回 R3(UI サムネイル未適用)は本ライン範囲外として台帳申し送り済みのままで、今回の変更で状況は変わっていない。

## 結論
R1 は解消、R2 も実用上解消。確定バグなし。優先して直すなら Q5(testNon601FrameIsReturnedUntouched を呼び出し側まで通す形へ強化)、次点が Q4(フォールバックを BGRA 以外では行わない)。Q2 の毎フレーム判定のキャッシュは任意。
