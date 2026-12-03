# 精査結果：BC2-01 / BC2-02 修正（83a96ed, bugfix-mac-ui-1204）

- 対象：`git diff 68d9608..HEAD`（RenderAssets.swift / Renderer.swift / GeneratorFrameBugfixTests.swift）
- 方法：diff と関係コード（RenderAssets 全体、SequentialVideoFrames、ReverseVideoFrames、Renderer.videoFrame/objectSize/欠落札の分岐、PreviewView、呼び出し元）を自分で読んだ。サブエージェントは使っていない。
- 実測：新テスト4件を HEAD で実行（4件 pass）。さらに旧コミット 68d9608 の使い捨て worktree（/tmp、確認後削除済み）に同じテストを置いて実行し、「テストが修正を守っているか」を確かめた。
- コード修正・コミットはしていない。

## 結論

- デッドロック／再入／ロック順序逆転：なし（下記「問題なしと確認した点」）。
- BC2-02 の本筋（共有 generator の直列化、objectSize のデコード排除）：効いている。旧コードで該当テストが実際に落ちる（60 秒タイムアウト）ことを確認。
- ただし確定バグが 3 件ある（C-1〜C-3）。うち C-1 は「書き出しは従来どおり nil」という修正の前提が崩れている。

## 確定バグ

### C-1（中〜高）広許容幅リトライが書き出し経路にも効き、別時刻のコマが黙って出る
- 場所：`RenderAssets.swift` `generatorFrame`（約 539–552 行）、`generatorFrameWideRetry`（約 574–587 行）。呼び出し元：`videoFrameUncounted` の `SequentialVideoFrames`／`ReverseVideoFrames` の fallback クロージャ（約 490・502 行）。
- 内容：`fallbackToLastGood` は書き出し経路で false だが、広許容幅リトライは `fallbackToLastGood` に関係なく常に走る。書き出し（exportMode）の順次読みは「回転情報あり（needsTransform。iPhone 縦撮りなど）・時刻が戻った・reader 失敗」のたびに `generatorFrame` へ落ちる。そこで通常取得が失敗すると、許容幅 `.positiveInfinity` の新規 generator が「最も効率のよいコマ」（実質は最寄りの同期サンプル）を返す。
- 影響：指示書・コメント・コミットメッセージの「書き出し経路は従来どおり nil」は成り立たない。`exact: true`（速度変更・逆再生・フリーズ。書き出しと同じコマを保証するための指定）も無視され、最大で GOP 長ぶんずれたコマが、失敗扱いにならずに書き出される。以前は nil で「失敗」として見えていた不具合が、見えない時刻ずれに変わる。
- 再現条件：長 GOP の mp4 で、狭い許容幅だと失敗する時刻（セグメント連結 mp4 など、リトライを足した動機そのもの）を書き出しで通す。
- テストの穴：`testFailedStoppedFrameFallsBackToLastGoodFrame` の最後の `XCTAssertNil(generatorFrame(...))` は、ファイルを壊してあるのでリトライも失敗して nil になっているだけ。「書き出しでは別時刻を返さない」は守られていない。リトライが成功するケースを検証するテストは 1 件もない。
- 最小修正案：リトライを `fallbackToLastGood`（＝停止プレビュー経路）のときだけに限る。または引数を別に切る（例 `allowWideRetry`）。書き出しで救いたいなら、返したコマの `actualTime` が要求時刻から許容幅内かを確かめてから採用する。

### C-2（中）素材が消えたクリップで「素材なし」の札が出ず、古いコマが出続ける
- 場所：`RenderAssets.swift` `generatorFrame` の `fallbackToLastGood` 分岐、`isMissingVideoLocked`（lastGood の掃除）。札の判定は `Renderer.swift` 約 699–703 行（`img` が nil のときだけ `MissingMediaPlaceholder.isMissing` で札を描く）。
- 内容：一度コマを出した動画ファイルが、後でリネーム・削除・ボリューム取り外しで読めなくなると、停止中プレビューは lastGood を返す。`img` が nil にならないので札の分岐に入らず、最後に出たコマが「正常な映像」として出続ける。lastGood は `isMissingVideoLocked` が「指紋が変わった」ときしか消さない。削除された場合の指紋は記録時も現在も空文字で一致するため、消えない。
- 影響：リンク切れに気づけない。しかも lastGood は 1 パスにつき 1 枚なので、同じ素材の別の位置にシークしても同じ古いコマが出る（C-3 とも関係）。
- 最小修正案：lastGood を返す前に、素材の存在を確かめる（`FileManager.default.fileExists`）か、`missingVideos[path] != nil` のときは lastGood を返さない。後者が軽い。

### C-3（低〜中）直前コマの再利用が「どの時刻のコマか」を持たない
- 場所：`lastGoodFrames: [String: CGImage]`（パスだけがキー）と `rememberLastGood`。
- 内容：lastGood は、そのパスで最後に取れたコマを時刻に関係なく返す。書き出しの順次読みのリトライ（C-1 の経路）や別クリップ・別位置の取得でも上書きされる。停止中のシークで失敗すると、まったく別の位置のコマが出ることがある。
- 影響：BC2-01 の「真っ黒より増し」という設計意図の範囲内ではあるが、見た目が「正常に出ている」ように見える。上限が 4 パスで、等倍の全解像度 CGImage（4K なら 1 枚約 33MB、最大 約 130MB）を、書き出し中の fallback 経路でも保持する（`rememberLastGood` は書き出しからも呼ばれる）。
- 最小修正案：lastGood に時刻を持たせて、近い（例 ±数コマ）ときだけ返す。または `rememberLastGood` を `fallbackToLastGood == true` のときだけに限り、書き出しでメモリを持たない。

## 要確認（確定ではない）

1. `testStoppedSeekRendersActualFrame` は旧コードでも pass する（空転）。旧コミットでの実測で確認済み。BC2-01 の本体（失敗時の再試行・直前コマ）を守っているのは `testFailedStoppedFrameFallsBackToLastGoodFrame` だけで、これはファイル破損という 1 パターンだけ。「狭い許容幅だけが失敗する時刻」で再試行が成功するテストが無い（C-1 のテストの穴と同じ）。
2. 並行テストは 160x90・2 秒の合成動画で、旧コードでも 60 秒でタイムアウトすることを確認した（実素材でなくても再現する）。守れている。ただし 8 スレッド × 10 回で `videoFrame` を叩くだけで、`generatorFrame` から `lock` を取る経路の「前後の入れ替わり」までは見ていない。実害は無さそう。
3. `objectSize` の結果が変わりうるケース：
   - 初回は `videoNaturalSize`（トラックの `naturalSize` に `preferredTransform` を掛けた値）、コマを一度読んだ後は `knownVideoSize`（非プロキシ・非縮小ではデコードしたコマの寸法）に切り替わる。回転は両方とも向き補正後で一致する。ただし画素の縦横比が 1:1 でない素材（アナモルフィック、クリーンアパーチャ付き）では、generator が返すコマの寸法とトラックの `naturalSize` がずれる可能性がある。ずれると、最初の再生/シークの前後で取っ手の枠が 1 回ジャンプする。実機の素材で見たい。
   - プロキシ・縮小プレビューのときは、もともと `videoFrame` が元素材の `naturalSize` を `videoSizes` に入れていたので、変化なし。
4. `videoNaturalSize`：
   - 失敗（nil）をキャッシュしない。読めない素材（取り外したボリュームなど）が選択されていると、`updateNSView` のたびにメインスレッドで `AVURLAsset.tracks`（同期ロード）を呼ぶ。ローカルファイルなら軽いが、ネットワークボリュームでは固まりうる。
   - キャッシュは `isMissingVideoLocked` が働いたときだけ消える。同じパスで中身が差し替わった（再エンコードして上書きなど）場合は古い大きさが残る。`videoSizes`（既存）にも同じ性質がある。
5. メインスレッドからの `renderImage`：`MatchGuideSheet.swift` 245 行（`refreshTargetStill`）、`ProjectModel+MatchGuide.swift` 37 行などは、メインから `generatorFrame` に入りうる。以前は共有 generator の同時使用でハングしたが、今回の直列化でハングは避けられる。代わりに、プレビュー描画スレッドが `generatorLock` を持っている間（1 回の `copyCGImage` ＋リトライ分）メインが待つ。`copyCGImage` 自体が返らない別原因（iCloud 未ダウンロード、ネットワーク）だと、メインが再び固まる。実際にメインから呼ばれているかの確認が要る。
6. 直列化による性能：書き出しと同じ `RenderAssets` を使うプレビュー描画が重なると、`generatorLock` の取り合いになる。プレビュー再生（順次読み）は generator を使わないので影響は小さい。回転素材（needsTransform）の再生は毎コマ fallback なので、同じ `RenderAssets` を使う別スレッドの停止描画と交互に待つ。通常の使い方では目立たないと思う。
7. `generatorFrameWideRetry` は失敗のたびに新しい `AVURLAsset`＋generator を作る。壊れたコマが続く区間でのスクラブや書き出しでは、毎回アセットを開き直すコストがかかる（キャッシュしていない）。

## 問題なしと確認した点

- ロック順序：常に `generatorLock` → `lock` の一方向。`lock` を持ったまま `generatorLock` を取る箇所は無い（`videoFrameUncounted` は `lock` を解放してから `generatorFrame` を呼ぶ）。`SequentialVideoFrames.frame`／`ReverseVideoFrames` は自分のロックを持ったまま fallback（＝`generatorFrame`）に入るが、`generatorLock` の内側から seq/rev のロックを取る経路は無い。`endExportMode` の `close()` は `lock` を手放してから呼ぶ。逆順になる経路は見つからなかった。
- 再入：`generatorFrame` の内側で `generatorFrame` を呼ぶ経路は無い。`firstFrameTime`・`isMissingVideoLocked`・`rememberLastGood` は `lock` だけを使う。`NSLock` の二重取得は無い。
- `missingVideos`（素材なし）の意味：リトライは `isMissingVideoLocked` を先に見て、記録済みなら nil を返す。リトライ側は `missingVideos` を書かない。記録されるのは従来どおり「映像トラックが無い」ときだけ（`generatorFrameLocked` 側）。リトライが記録を壊してはいない。
- lastGood の保持条件：縮小プレビュー（`previewSession` かつ `sessionVideoScale < 1`）のコマは覚えない。停止中は `previewSession` が false なので等倍で保存される。パスごと 1 枚、4 パスまで古い順に捨てる動作は正しい（`removeFirst` が今のパスを消すことはない）。件数管理に問題なし。ただし LRU ではなく挿入順なので、使用中のパスが先に追い出されることはある（挙動として許容範囲）。
- 書き出しへの直前コマ漏れ（lastGood そのもの）：`fallbackToLastGood: true` は `videoFrameUncounted` の停止中経路 1 か所だけ。書き出しの順次読み・逆再生の fallback は既定の false なので、lastGood は漏れていない（漏れているのは C-1 の広許容幅リトライ）。
- テスト結果（旧コミット 68d9608 で同じテストを実行）：
  - 並行呼び出し：旧コードで失敗（60 秒でタイムアウト、62/80 しか終わらない）→ 新コードで pass。修正を守っている。
  - objectSize がデコードしない：旧コードで失敗 → 新コードで pass。守っている。
  - 失敗時に直前コマ：旧コードで失敗 → 新コードで pass。守っている（ただしパターンは破損ファイルのみ）。
  - 停止シークで実コマが出る：旧コードでも pass。空転（要確認 1）。

## 再開手順

作業は完了しているので再開は不要。続きをやるなら、C-1 → C-2 の順に最小修正（リトライを停止プレビュー経路に限る／`missingVideos` のとき lastGood を返さない）を入れて、「狭い許容幅だけ失敗して広い許容幅なら取れる」素材（セグメント連結 mp4 など）でのテストと、書き出し経路（`SequentialVideoFrames` の fallback）で別時刻のコマが出ないことのテストを足す。
