# 精査結果：修正ラインB BC4-04／BC4-05

対象: `Sources/MovieCutCore/Stabilizer.swift`、`Tests/MovieCutCoreTests/StabilizerTests.swift`（コードは変更していない）。
確認: `swift test --filter StabilizerCacheKeyRampTests` 3件合格。

## 総括
| 項目 | 判定 |
|---|---|
| BC4-04 | 問題なし（軽微な要確認1点：性能） |
| BC4-05 | 問題なし |
| 回帰テスト | 問題なし（BC4-05 テストにタイミング依存の要確認1点） |

確定バグ（修正に問題あり）：なし。

---

## BC4-04 キャッシュ鍵に素材の版

### 問題なし
- **形式は顔検出側と同一**。`Stabilizer.swift:368-369` は `"\(Int(m.timeIntervalSince1970 * 1000)):\(size)"`。`Renderer.swift:1121-1126` の `sourceStamp` も同じ式で、更新日時ミリ秒:サイズ。
- **取得方法の違いは実質無害**。`MediaFingerprintCache.fileStamp`（`MediaFingerprintCache.swift:58-62`）は `attributesOfItem` を使い、`.size` が無いと nil を返す。`sourceStamp` は `.modificationDate` が無いと空文字を返し、`.size` が無ければ -1 にする。
  - 修正側は nil か `modified == nil` のとき空文字（`Stabilizer.swift:368`）。
  - 違いが出るのは「更新日時はあるのにサイズが取れない」場合だけ。実ファイルではほぼ起きない。
- **読めない場合の鍵**。ファイルが無い、権限が無い、サイズが取れない場合は stamp が空で、鍵は `…|stamp:` で終わる。
  - 従来の鍵に固定の接尾辞が付くだけで、衝突は増えない。
  - 読めない素材はそもそも解析できず nil になる。
  - 読めるようになった時点で stamp が付き、鍵が変わって再解析される。これは望ましい動き。
- **呼び出し側との整合**。呼び出しは `Renderer.swift:1103` の1箇所だけ。`stabilized(_:src:frame:t:)` が `src` を渡す。
  - 書き出し経路（`value`）とプレビュー経路（`lazyValue`）は同じ鍵を使うので、鍵のずれはない。
  - 解析中に素材が差し替わると鍵が変わる。旧鍵の解析結果は旧鍵に格納されるだけで、混ざらない。

### 要確認（軽微・性能）
- `stabilizeCacheKey` は `stabilized` が呼ばれるたびに、つまりコマ描画のたびに `stat` を1回呼ぶ（`Renderer.swift:1103`）。顔検出側の `sourceStamp` も描画ごとに同じ呼び出しをしているので、設計としては揃っている。
- 補正ありクリップが多いと再生中に `stat` が増える。実測で問題が出ていなければ許容範囲。気になるなら Renderer 側で素材ごとに短時間キャッシュする案がある。

## BC4-05 失敗の恒久化

### 問題なし
- **lock の内側**。`failedAt` の読み書きは全部 lock 内。
  - 読みと削除は `lazyValue` の `Stabilizer.swift:290-293`（先頭の `lock.lock()` 以降、`:294-296` の unlock 前）。
  - 書き込みは `:305`（`lock.lock()` 後の `:301`〜`unlock` 前）。
  - `clear()`（`:314`）も lock 内。
- **`clear()`**。`failedAt.removeAll()` に置き換わっていて、失敗記録も消える。
- **境界**。`Date().timeIntervalSince(t) < failureRetryInterval` なら nil を返す。ちょうど間隔に達したときは再試行側に倒れる。壁時計の巻き戻し（負の値）でも `<` が真になり、間隔内として扱われる。実害はない。
- **再試行の同時多発**。間隔を過ぎたとき、`failedAt[key] = nil` に続けて同じ lock 区間内で `inFlight.contains` の確認と `insert` を行う（`:294-295`）。
  - 同じ鍵で2つのスレッドが同時に再試行を始めることはない。
  - 2つ目は `inFlight` に引っかかって nil を返す。
  - 再試行中に失敗した場合も、完了時に `failedAt` を再記録するので、また間隔が空く。
- **onReady のループ**。失敗時も `onReady` が呼ばれる（`:308`）。再描画から再び `lazyValue` が呼ばれても、間隔内なので即 nil。再描画ループにはならない。
- **`value(key:build:)` との関係**。書き出し経路は元から失敗を記録せず、毎回 `build` を呼ぶ（`:277-285`）。「片方だけ再試行する」不整合はない。
  - 書き出しは常に再試行する。
  - プレビューは間隔を空けて再試行する。
  - 書き出しが成功すれば `store` に入り、プレビューの `lazyValue` はその値を直接拾う。

### 備考（修正不要）
- `failureRetryInterval` は lock で守られていない `var`（`:268`）。テストからの設定専用で、実運用では既定値のまま。問題なし。

## 回帰テスト

### testStabilizeCacheKeyChangesWithSourceStamp（`StabilizerTests.swift:415-431`）
- 問題なし。同じ素材で鍵が安定すること、差し替えで鍵が変わることを検証している。
- 差し替え時はサイズ（100→200）と更新日時の両方を変えている。
  - そのため、どちらか片方の判定が壊れても検出できない可能性がある。
  - 検出能力の面では、片方ずつ変えるケースを足すとより強い（任意）。
- 修正前の鍵には stamp がなく、このテストは確実に失敗する。BC4-04 の回帰検出として有効。
- ファイルが読めないケース（stamp が空）のテストは無い。任意。

### testLazyValueRetriesAfterFailureInterval（`StabilizerTests.swift:435-457`）
- 検証内容は妥当。次の3点を押さえている。
  - 間隔内は再解析しない（builds == 1）。
  - 間隔後は再試行する（builds == 2）。
  - 成功値が返る。
- 修正前（`failed: Set`）なら間隔後の再試行が起きず、`wait(for: [done2])` がタイムアウトして失敗する。検出能力あり。
- **要確認（フレーク性）**。間隔 0.05 秒に対し、`wait(for: [done1])` が戻ってから次の `lazyValue` 呼び出しまでの遅延が 50ms を超えると、「間隔内」のはずの2回目が再試行になる。
  - その場合、`builds == 1` の検証が落ちる。
  - 高負荷の CI や並列テスト中に起こり得る。
  - 対策案：間隔を 0.05 秒より大きく（0.5 秒程度）する。あわせて sleep を 1.2 倍程度にする。または間隔内の検証を先に済ませてから間隔を短くする（`failureRetryInterval` を後から変更できる）。
- **要確認（軽微）**。`builds` はテスト側の NSLock で書いているが、`XCTAssertEqual(builds, …)` での読み出しは lock の外。
  - 2回目の呼び出しで background の `build` が走る可能性は上記の場合だけ。
  - 通常は競合しない。気になるなら読み出しも lock で包む。
- 上記の `wait` / `done2` 後の `lazyValue` の戻り値は、`store` に入った後なので同期的に値が返る。この部分は安定している。
