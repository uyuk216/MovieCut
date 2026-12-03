# 装飾文字 第2弾 レビューの判断メモ

ブランチ `feat/textplugin-spans-20261201`。統括の仮コード(`06abc9a`)を Claude Code(Mac)がレビューし、直した結果。
仕様・描画順序・制限の本文は `docs/装飾文字スタイル.md`(第 2 弾の章)。ここは観点ごとの判断だけ。

## 判断(レビュー観点 8 件)

1. **ストレッチの基準(行ごと → ブロック全体)** — **変えた**。複数行の見出しで行ごとに効き方が違うのは仕様として不自然。
   `TextDeform.blockStretchFrame` で全文のブロック全体の枠から基準点・距離を決め、`localAnchor` で行の座標へ直す。
   通常経路・span 付き経路の両方。通常経路の行ビットマップのキャッシュ鍵に局所の基準点・距離を足した(同じ行でもブロックが違えば絵が違う)。
   テスト: `testBlockStretchFrameUsesWholeBlock` / `testRenderMultilineStretchUsesBlockFrame` / `testRenderStretchNormalPathCacheKeyFollowsBlock`。
2. **装飾経路のキャッシュ無し** — **制限として明記、実測つき**。3 行・span 2・ストレッチ有りの 1 コマが debug で約 15 ms。行ビットマップ化は今はしない。
   `testDecorPathRenderCostIsBounded`(上限 1 秒/コマの回帰ガード)。
3. **グラデーションと文字ごとの色** — **決めた**: 文字ごとの色 > グラデーション > 文字色。グラデーションは色の付いていない文字だけを塗る。
   仮コードは「グラデーションが文字ごとの色を無視」だったが、色を付けたのに出ないのは意図に反するため。`testRenderGradientAndSpanColorCoexist`。
4. **ルビ・カラオケとの関係** —
   - ルビ: 仮コードは装飾経路でルビを**黙って落とし、行間の確保もしていなかった**(span を足すとルビが消え、行がずれる)。
     ルビ描画を `drawRubyOverlay` に切り出して共用し、**出す**ようにした(位置は変形前の配置。親文字の変形には追従しない)。`testRenderRubyIsKeptOnDecorPath`。
   - カラオケ: 重ね描きが通常経路のままで、回転・拡大した文字と**位置がずれる**問題があった。重ね描きにも span の変形を渡し、色だけ外す(`decorColors: false`)。
     `testRenderKaraokeOverlayFollowsTransformedGlyphs`。
5. **回転の向き** — **正しいと確認**(画面で時計回りが正)。単体と画素(「L」を 90° 回してインクが左上へ)で確認。
   ただしレビューで `charTransform` の**傾けが中心基準でなかったバグ**を見つけて直した(最後に原点まわりへ掛かっていた)。
   傾け → 拡大 → 回転 → 中心へ戻す、の順に作り直し、順序と中心不動のテストを足した。
6. **はみ出しの見積もり** — **足した**。`contentBounds` の余白へ、ストレッチ(強さが正のとき 強さ × ブロック対角)と span の変形(`CharDecor.overflow`)を加算。
   取っ手・選択枠はレイアウトの枠のまま(制限として明記)。`testRenderStretchStaysInsideContentBounds` / `testRenderSpanOverflowInkInsideContentBoundsWithEffect`。
7. **UI** — **実装した**。「装飾」セクションに、ストレッチ(基準点 x・y と強さ)と文字ごとの装飾(対象文字列・色・回転・拡大・傾き)。
   対象文字列は「入力欄 + 追加」(既存 UI にルビの編集 UI は無く、倣う先が無いため、既存の外縁の「段を追加」の流儀)。
   見つからない・前の指定と重なる span は無効で、理由を表示する(`CharDecor.diagnose`)。追加は本文の並びどおりに差し込む。
   Undo は `setTextStyle` / `liveClipProperty` / `coalescedClipProperty` 経由で 1 操作 1 回。`CharDecorAppTests`。
8. **縦書き・文字アニメ・タグ付きの文** — 効かない制限として docs に明記(span の保存は残る)。

## その他のレビュー結果
- `CharDecor.resolve` の判定を `diagnose` に一本化(見つからない/重なり/装飾なしの区別を UI へ出すため)。挙動は仮コードと同じ。
- `hasEffect` は、読めない色だけの span を「装飾なし」とする(仮コードは `color != nil` だけで数えていた)。
- `stretchFrame`(行ごとの枠)は不要になったので削除。

## Opus レビュー(`review-result-mac-spans-20261201.md`)への修正の記録
- B1〜B4・C1〜C12 を修正(コミットメッセージに番号)。仕様・描画順序・制限の本文は `docs/装飾文字スタイル.md`。
- B3 は**コードで直した**(docs 側の「同じ行の中で」へ逃げなかった): 影の透明レイヤーをブロック全体で 1 枚にして、全行の縁取り → 全行の塗りの 2 パスにした。影の合成が行ごと → 1 枚になる差(ぼかしで重なる部分のみ)は docs の「制限」に書いた。通常経路の影は触っていない。
- C4 は**コードで直した**: `drawText` に `decorBody`(= `Clip.text`)を足し、span の位置決めを本文基準にした(カウンター・値表示の後ろの文字には当たらない)。
- C3: ルビの数え方は触っていない(装飾経路の通し番号だけ `\r\n` を改行 1 つとして数える)。
- C6: 押し出し + 多行 + ストレッチ + span は debug で約 1.6 秒/コマ。行ビットマップ化は要ると判断したが実装は範囲外。
- C12: `TextCache.bitmap` に 48 件の上限(全消し)がある。
