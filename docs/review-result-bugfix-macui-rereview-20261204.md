# 再精査結果：BC2-01 / BC2-02 修正ラウンド（f920c11）

対象：`git diff 83a96ed..HEAD`（Sources/MovieCutCore/RenderAssets.swift、GeneratorFrameBugfixTests.swift）。
方法：diff と周辺コード（RenderAssets.swift 全体の関係箇所、`generatorFrame` / `videoFrame` の呼び出し元）を直接読んだ。テストは実行していない（コードの裏取りのみ）。コミット・コード修正なし。

## 確定バグ

### R-1（C-1/C-3 が書き出し系の一部で閉じていない）
`fallbackToLastGood: true` は `videoFrameUncounted` の「`exportMode` でない経路」すべてで立つ（RenderAssets.swift:519）。ところが `exportMode` に入る（`beginExportMode`）のは Exporter / GIF / APNG / PngWav / ExportRange の連番（198 行）だけ。次の「ファイルに書く」経路は `beginExportMode` を呼ばず、停止プレビューと同じ経路を通る：

- `StillFormat` の静止画書き出し `StillExporter.write`（ExportRange.swift:152）
- サムネイル書き出し `Thumbnail.write`（Thumbnail.swift:37）
- `Storyboard`（Storyboard.swift:88）、`ThumbnailMaker` / `ThumbnailCandidates`
- CLI の `renderImage`（moviecut-cli/main.swift:140）

これらは、取得に失敗すると広許容幅リトライ（無制限許容幅＝時刻がずれた最寄りコマ）か直前コマ（別時刻のコマ）を黙って返し、そのまま画像ファイルに書かれる。依頼文の「書き出し経路は通常取得のみで失敗は nil」は、動画書き出し系だけで成り立ち、静止画・サムネイル・ストーリーボードには当てはまらない。前回の C-1「書き出しが別時刻のコマを書く」の一部が残っている。
裏取り：`grep beginExportMode` の呼び出し元に上記ファイルが無いこと、`videoFrameUncounted` の末尾が無条件で `fallbackToLastGood: true` であることをコードで確認。実行での再現はしていない。
修正の方向（指摘のみ）：「停止プレビュー経路」を `exportMode` の否定ではなく呼び出し側の明示フラグ（プレビュー描画だけが立てる）で判定する。

## 要確認（確定ではない）

1. **`videoNaturalSize` が成功時にもメインスレッドで stat する（退行）**。`fileSignature(path)`（`FileManager.attributesOfItem`）を、キャッシュ参照の前（RenderAssets.swift:472）で毎回呼ぶようになった。以前は成功キャッシュに当たれば I/O ゼロだった。`Renderer.objectSize` からレイアウトのたびに呼ばれるので、ネットワークボリュームでは stat だけでメインが待たされうる（要確認4で避けたかったことと同種）。成功キャッシュの参照を先にして、指紋はキャッシュに無いときだけ取れば避けられる。
2. **失敗キャッシュが「指紋は同じなのに読めるようになった」ケースを救えない**。指紋は更新日時＋大きさだけなので、一時的な失敗（アクセス権限の付与待ち・コーデック／iCloud・ネットワーク素材が後から使える、同期の `tracks` が一時的に空）では、ファイルが変わらない限りアプリ再起動まで nil のまま。依頼の観点「正当に読めるようになった素材を恒久的に nil にしないか」は、ファイルが書き換わる場合は OK（指紋が変わり再試行）、変わらない場合は NG。`missingVideos` と同じ設計なので許容するなら、その旨を残す程度でよい。
3. **指紋方式の穴**。
   - 同じ大きさ・同じ更新日時に戻された差し替え（`cp -p` / rsync / バックアップ復元など）は指紋が一致し、古いコマが返る。実害は小さい（保持時と同じ指紋のファイルから取ったコマなので、同じ素材の別時刻コマを返すだけ）。
   - 指紋が空文字同士で一致するケース：削除済みファイルでも、開いたままの generator は読み続けて成功することがある（テストのコメントにある通り）。そのときの成功コマは `rememberLastGood` に指紋 `""` で保存され、後で失敗すると `""==""` で直前コマが返る。「ファイルが無い状態で保持される」ことはある。ただしその前から generator が成功し続けている状況なので、害は小さい。
   - `naturalSizes`（成功側）は指紋で検証されず、`isMissingVideoLocked` が働いたときしか消えない。要確認4の後半（同パス上書きで古い大きさが残る）は未対応のまま。
4. **失敗が続く素材での負荷**。差し替え後に generator が壊れる（`tracks` が空にならず `missingVideos` に記録されない）と、停止描画のたびに通常取得の失敗→広許容幅リトライ（`AVURLAsset` を毎回新規に開く）→指紋比較で nil、を繰り返す。キャッシュ済み generator も捨てられない。素材なしの札は出るが、描画ごとのコストは高い。
5. **縮小プレビュー中の直前コマ**。`rememberLastGood` は縮小コマを保存しない一方、`fallbackToLastGood` はプレビュー再生中（`previewSession` かつ `sessionVideoScale < 1`、ただし停止経路の関数に来た場合）でも保存済みの等倍コマを返しうる。大きさが違うコマが返る。通常は再生中が順次読みなので到達しにくい。
6. **デッドロック・再入**：新たな問題は見つからなかった。`generatorFrame` の返却部は `lock` を持って `fileSignature` を呼ぶだけ（ロック順 `generatorLock`→`lock` のまま、`lock` を持って `generatorLock` は取らない）。`videoNaturalSize` は `lock` を手放してからロードしている。`rememberLastGood` 内の `lock` と外側の関係も前回と同じ。ただし `lock` を持ったまま stat する箇所が増えたので、ネットワークボリュームでは `lock` の保持時間が延びる（上の 1 と同根）。

## C-1〜C-3 と要確認4の裏取り結果

- **C-1（再試行）**：`guard fallbackToLastGood else { return nil }`（RenderAssets.swift:559）で、`SequentialVideoFrames` / `ReverseVideoFrames` の fallback（どちらも既定 false）は再試行に入らない。動画書き出し系では閉じている。→ 静止画・サムネイル系は R-1。
- **C-3（直前コマの保持）**：`rememberLastGood` を呼ぶのは 556 行（`fallbackToLastGood` のとき）と 561 行（再試行成功時。ここは 559 行のガードの内側なので `true` のときだけ）の 2 か所。動画書き出し系では保持されない。→ 同じく R-1 の経路は保持される。
- **C-2（素材差し替えで古いコマを返さない）**：返す条件は (a) `missingVideos[path] == nil`、(b) 指紋一致。削除・差し替え・破損差し替えは (b) で止まる。同一指紋の戻しと空文字のケースは上の要確認 3。
- **要確認4（失敗キャッシュ）**：同じ指紋の間は再ロードしない／指紋が変われば再試行／`isMissingVideoLocked` の掃除で消す、は意図どおり。ただし要確認 1・2 の副作用あり。

## テストの評価（5 件）

- `testMissingMaterialDoesNotReuseLastGoodFrame`：破損差し替えで `videoFrame` が nil になることは守る。ただし (a)（`missingVideos`）と (b)（指紋）のどちらで止まったかは区別できない。(b) だけを残しても、(a) だけを残しても通る可能性がある。書き出し経路の nil（`generatorFrame` 既定）は、通常取得の失敗がそのまま nil になることを見るだけで、広許容幅リトライが発動しないことの直接の確認ではない（依頼文の補足どおり）。
- `testStoppedFrameSurvivesCorruptedSamples`：mdat の中ほどを 0 で潰しても、デコーダが壊れたコマを許容して普通に成功するだけなら、再試行も直前コマも使わずに通る。修正を守っているかは弁別できない（実測で、潰す前のコードに戻して落ちることの確認が無い）。
- `videoNaturalSize` の失敗キャッシュ（指紋が同じ間は再ロードしない／変われば再試行）を見るテストは無い。
- 静止画・サムネイル系（R-1）が別時刻のコマを書かないことを見るテストも無い。

## 結論

確定バグは R-1（C-1/C-3 が静止画・サムネイル・ストーリーボード・CLI 系の書き出しで未解消）の 1 件。C-2 は削除・差し替え・破損差し替えでは閉じている。要確認の優先は 1（成功時の stat 退行）→ 2（失敗キャッシュの恒久化）。

## 再開手順

作業は完了しているので再開は不要。続きをやるなら、R-1 を「停止プレビューだけが立てる明示フラグ」で判定する修正と、静止画書き出しで別時刻のコマが出ないことのテスト、要確認 1（成功キャッシュを先に参照）を入れる。
