# BC4-07 修正の精査結果

対象: `Sources/MovieCutCore/AudioUnitHost.swift` の `auValidationIssues()`（213-223行付近）と `AudioUnitHostTests.swift` の回帰テスト3件。
コードは変更していない。ただし旧実装での挙動を確かめるため、`git stash` でソースだけ一時的に戻してテストを実行し、その後すぐ `git stash pop` で復元した。復元後も未コミット変更2ファイルは元のまま。

## 確定バグ（修正に問題あり）
なし。

## 要確認（軽微・判断は統括）
1. **有限でない範囲端の報告が新たに増える**（AudioUnitHost.swift 221行）。
   - 「範囲が潰れている」の条件に `!isFinite` を足したため、min/max が ±∞ の記述子は、min<max でも新たに1件報告される。
   - 例: min=-∞, max=1, default=0 は旧実装では 0 件、今回は 1 件。
   - 範囲が有限なら従来と完全に同一。ただ、指示書の「通常ケースは従来同一」は有限範囲の話。
   - AU が ±∞ を範囲に返す実例は稀だが、報告が増える点は把握しておくとよい。
   - NaN 端は旧実装ではトラップしていたので、ここで報告するのは妥当。
2. **min>max や NaN 範囲では「既定値が範囲外」を出さない**（仕様どおり）。
   - 報告は「範囲が潰れている」1件のみ。
   - ただし default が非有限なら、その場合も「既定値が範囲外」が先に出て計2件になる。
   - テストはこの組み合わせを固定していない。挙動は妥当で、テスト追加は任意。

## 問題なし
### 1. BC4-07 を塞いでいるか
- 範囲 `a...b` を作る前に `p.minValue <= p.maxValue` を `&&` で先に評価している（217行）。
  - min>max の場合は false で短絡し、ClosedRange を作らない。
  - NaN との比較も false になるので、NaN でも作らない。
  - min<=max なら ClosedRange の前提 `lower <= upper` を満たすので、生成はトラップしない。
- 他のトラップ候補を確認した。
  - `defaultValue` が NaN / ±∞: `!isFinite` が先に true になり、範囲は評価されない。
  - min==max（有限）: 5...5 は合法。トラップしない。
  - ±∞ を含む範囲（-∞...1 等）: `lower <= upper` を満たせば合法。トラップしない。
  - `stepCount` や `title` は `auValidationIssues()` 内で使っていない。stepCount の異常は検証対象外で、ここではトラップしない。
  - `p.id` は UInt32 の Set 操作のみで安全。
- このループ内で他にトラップする式はない。

### 2. 従来との差分（min<=max で有限の場合）
- 文言・件数・順序（重複ID → 名称空 → 既定値範囲外 → 範囲潰れ）は従来と同一。
- 既存 `testParameterDescriptorDegenerateRange`（min=max=5、default=5）:
  - `5 <= 5` で true、`5...5` は 5 を含む。
  - 「既定値が範囲外」は出ない。
  - `5 >= 5` で「範囲が潰れている」の1件のみ。
  - 前提と矛盾しない。
- 追加テスト3件を含め `swift test --filter AudioUnitHostTests` は 26件すべて成功（失敗 0）。

### 3. 回帰テストの検出能力
- ソースだけ旧実装に戻して `--filter AudioUnitHostTests` を実行した。
- `testParameterDescriptorValidationHandlesInvertedRange` の開始直後に `Fatal error: Range requires lowerBound <= upperBound` でプロセスが落ちた。
- 旧実装でテストプロセスが落ちることを確認できた。
- `HandlesNonFiniteRange`（min=NaN）も旧実装では同じ ClosedRange 生成に到達する。こちらは先の逆転テストで落ちたため、単独では実行していない。
- `StillFindsOutOfRangeDefault` は正常範囲で default=2 が範囲外のとき、従来どおり1件報告される。過剰に抑止していないことの確認になっている。

### 4. 変更範囲外への影響
- `auValidationIssues()` の呼び出し元は、ソースでは定義のみ。
- テストでは AudioUnitHostTests.swift の76, 93, 101, 109, 117, 118, 275行で使っている。
  - 275行は「取得した一覧に問題が無いこと」で、正常な AU 一覧が空になる前提。正常な範囲なら出力が変わらないので影響なし。
- 公開 API のシグネチャは変更なし。
