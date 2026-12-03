# 精査結果：BC4-08（YmmpImport に sanitizeLoaded を追加）

対象：`Sources/MovieCutCore/YmmpImport.swift`、`Tests/MovieCutCoreTests/YmmpImportTests.swift`（未コミット差分）
方法：`git diff` と該当コードの直接読み。`swift test --filter YmmpImportTests` は 11件すべて成功（回帰テスト含む）。

## 確定バグ（修正に問題あり）
なし。

## 要確認（軽微・今回の修正の範囲外でも可）

1. **FPS が極端に小さいとき、巨大な長さが「0」に丸まる可能性**
   - `YmmpImport.swift:~210` で `clip.duration = Double(length) / fps`。fps が 0 に極めて近い正の値（例 1e-320）だと結果が inf になり得る。
   - `InputLimits.clamp`（`InputLimits.swift:76`）は非有限値を `fallback = 0` に落とす。`sanitize`（同 ~140行）の `c.duration` は `T` 範囲外なら clamp するので duration=0 になる。上限（360,000秒）にはならない。
   - 影響：落ちはしない。Length>0 のクリップが長さ0になるだけ。回帰テストの `XCTAssertGreaterThan(duration, 0)` は fps=60 でしか確認していない。他取り込みでも clamp の仕様は同じなので、今回の修正固有の問題ではない。
   - 補足：`project.fps` は 1〜240 に丸める（`YmmpImport.swift:~133`）が、クリップの秒換算は丸める前の生 fps を使う。既存の不整合で、BC4-08 とは別件。

2. **`InputLimits.Failure.tooMany` が `YmmpImporter.Failure` ではなく別の型で投げられる**
   - レイヤー数 > 2,000 / クリップ数 > 100,000 のとき `convert` は `InputLimits.Failure.tooMany` を投げる。`YmmpImporter.Failure` の case ではない。
   - FcpXml（`FcpXml.swift:839`）、Prproj（`PrprojImport.swift:300`）、OTIO（`OtioInterchange.swift:523`）も同じ `try p.sanitizeLoaded()` をそのまま伝播させるので、挙動は揃っている。
   - このツリーの Sources 内には `YmmpImporter` の呼び出し元（UI）は無かった。UI 側（別ターゲット）で `YmmpImporter.Failure` だけを catch していないか、念のため確認を勧める。

## 問題なし

1. **BC4-08 を塞いでいる**
   - `convert(data:)` の `return` は 1か所のみ（`YmmpImport.swift:157-158`）。その直前に `try project.sanitizeLoaded()` がある。
   - 途中の `throw`（notJSON / notProject / noTimeline / invalidFPS / malformedItems）は Project を返さないので、sanitize を通らない成功経路はない。
   - `load(fileAt:)`（同 ~161）は `convert(data:)` を呼ぶだけなので、そこも通る。
   - Sources 内に `convert` を迂回して Project を作る経路は無い（YmmpExport はエクスポート側で、importer を使うのはテストのみ）。

2. **throw 時の挙動は他取り込みと揃っている**
   - 上限超過は `InputLimits.Failure.tooMany("レイヤー" / "クリップ")` を throw し、部分的な Project は返さない。FCPXML／Prproj／OTIO と同じ。
   - 正常値は変わらない。`sanitize` は範囲外（`!(isFinite && contains)`）のときだけ書き換え、`if c != t.clips[i]` で無変更なら代入もしない。YMM4 由来の値の範囲は次のとおりで、いずれも範囲内に収まる。
     - `speed = rate/100`（`rate>0`）：許容 ±1000。YMM4 の再生速度は通常 数%〜数百% なので影響なし。極端に大きい値だけ 1000 に丸まる。
     - `offset`（ContentOffset の TimeSpan）：許容 ±360,000秒。負の値は許容範囲内でそのまま保持される。
     - `scale = zoom/100`：許容 ±1e5。`opacity = /100`：許容 ±1000。`fontSize`：許容 ±4000。通常値は変わらない。
     - `x` / `y` は変換側で 0〜1 に収めてあり、`fadeIn` / `fadeOut` は秒でそのまま。
   - `project.width/height` は変換側で 16〜16384 に収めているので、`sanitizeLoaded` の幅・高さの丸め（1〜16384）と矛盾しない。

3. **レポートと sanitize の順序**
   - `report.notes` への追記（`YmmpImport.swift:~154`）は sanitize の前。sanitize が丸めた事実はレポートに載らない。
   - FcpXml／OTIO も同様に、sanitize の戻りをレポートへ反映していない（`sanitizeLoaded` は丸めた件数を返さない設計）。他取り込みと同等。

4. **回帰テスト `testHugeLengthIsSanitizedOnImport` は妥当**
   - Length=600億 / 60fps → 1e9 秒 → `maxSeconds`（360,000）へ丸められるかを `XCTAssertLessThanOrEqual` で確認し、`> 0` も確認している。修正を外すと失敗する（統括側確認済み）。
   - `Int` の範囲内（600億 < 9.2e18）なので変換が途中で skip されず、クリップが残る。
   - 不足を挙げるなら、PlaybackRate / ContentOffset の巨大値やレイヤー数上限超過（`tooMany`）のテストが無い。BC4-08 の再現に必須ではないが、追加すると回帰に強くなる。
