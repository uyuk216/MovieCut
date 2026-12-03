# 精査結果：修正ラインB BC4-01／BC4-02／BC4-03

対象：bugfix-mac-core-1204 の未コミット変更（指示書 `docs/inst-bugfix-lineB-bc40103-review.md`）。コードは変更していない。
新規テスト8件は精査側でも実行し、全て合格（`swift test --filter "BugfixLineBTrackingFollowTests|PlanarTrackingRejectedFrameTests"`）。

## 総括

| 項目 | 判定 |
|---|---|
| BC4-01 | **確定バグ（配線漏れ1件）**。メソッド本体は問題なし |
| BC4-02 | 問題なし（配線漏れは BC4-01 と同じ1件） |
| BC4-03 | 問題なし（テストの網羅に補足あり） |

---

## BC4-01 平面トラッキング

### 確定バグ（修正に問題あり）
**B1. メニュー「再生位置より前を切り落とす」の経路（`trimBefore`）が未配線**
- `Sources/MovieCutCore/ClipEditing+Menu.swift:65-67` は objectMask／tracking／pseudoCamera の3つだけ `shiftedByHead(cut)` する。planarTrack／screenText は未処理のまま。
- 頭トリム相当の処理（頭が進み offset も進む）なのに、planarTrack のサンプル時刻と screenText の行の時刻が頭基準のまま残る。
- 再現：planarTrack を持つクリップで再生位置を途中に置き、`trimBefore` を実行する。切り落とした長さ分だけ四角形の追従が先送りになり、文字の行の時刻も同じだけずれる。頭より前のサンプルも落ちない。
- 呼び出し元：`Sources/MovieCut/ProjectModel+Clips.swift:29`（メニュー `.trimBefore`）。
- 今回の修正は `ClipEditing.swift:181-185`（trimLeft）と `:253-262`（split）だけを直しており、同じ規則を持つこの第3の経路が漏れている。
- 修正案：`ClipEditing+Menu.swift:67` の直後に次の2行を足し、`trimBefore` 経由のテストを1件足す。
  ```swift
  if let pt = c.planarTrack { c.planarTrack = pt.shiftedByHead(cut) }
  if let st = c.screenText { c.screenText = st.shiftedByHead(cut) }
  ```
- なお `trimAfter`（`:73-85`）は頭を動かさないので時刻ずらしは不要（元から正しい）。

### 問題なし
- `PlanarTrack.split`（`PlanarTrack.swift:101-111`）は `ObjectTrack.split`（`ObjectTracking.swift:75-86`）と文面レベルで一致。
  - 見失いが cut より前なら右は nil。
  - 見失いが cut より後なら左の lostAt は nil、右は `lost - cut`。
  - 見失いが cut ちょうどなら、左に lostAt を残し、右は 0 になる。
  - 境界サンプルは両側に残り、空になった側は nil。
- `PlanarTrack.shiftedByHead`（`:116-124`）も `ObjectTrack.shiftedByHead`（`ObjectTracking.swift:90-98`）と一致（`max(0, lost-d)`、見失い後のサンプル除去）。
- `ClipEditing.swift:181-185`（trimLeft）と `:253-262`（split）の配線は正しい。他に時刻ずらしが必要な箇所は、grep の範囲では B1 の `trimBefore` だけ（`shiftedByHead` の呼び出しは ClipEditing 2箇所と Menu 1箇所のみ）。

## BC4-02 画面内文字検出

### 問題なし
- `ScreenTextResult.split`（`ScreenTextDetection.swift:58-64`）：language／extra は `var l = self` のコピーで両側に残る。
  - 利用側は `CameraInspector.swift:96`（`hasLines` で表示）、`ProjectModel+PlanarOCR.swift:134`（`hasLines` でコピー）。
  - どちらも行の有無だけを見るので、行が無い側を nil にしても、language／extra を残しても矛盾しない。
  - extra は未知キーの退避用なので、両側に残すのが書き戻しとして安全。
- 行が無い側を nil にする判断は PlanarTrack と同じで妥当。
- `shiftedByHead`（`:67-71`）で全行が落ちると、空の `ScreenTextResult`（`hasLines == false`）が残る。tracking 側の `shiftedByHead` も、サンプルが空でも nil にせず空のまま返すので扱いは同じ。
  - 利用側は `hasLines` で弾くのでコピー・検索には影響しない。
  - ただし `CameraInspector.swift:60` は `clip.screenText != nil` で枠を出す。空の結果が残ると「結果あり・行なし」の枠が出うる（`:96` は `hasLines` で守られている）。実害は小さいので **要確認（低）**。tracking と揃えた仕様ならそのままでよい。

## BC4-03 棄却コマを基準にしない

### 問題なし
- `PlanarTracking.swift:81-91`：prevImage は「採用したコマ」と「最初のコマ」でのみ進む。
- frame が nil を返す経路（`:68-72`）は元から prevImage を進めない。棄却時も進めなくなったので、両者は同じ「最後に使えたコマを保持」で整合する。
- 長時間の棄却で大きな移動量が一度に適用される心配は、`TrackingLossGate`（`MotionTrack.swift:46,76`）が連続失敗3回で見失いを確定して打ち切るため、基準が遡るのは最大でも直近の採用コマから3コマ程度。誤採用の余地は小さい。
- `cornerMotion` の窓は current の隅（最後に採用した位置）を中心に prev（最後に採用したコマ）から切る（`:42-48`）。位置と基準画像が同じ時点で揃うので、以前の「基準コマと current がずれる」状態より整合性は上がっている。
- `isPlausible(q, previous: current)`（`:24-30`）は current（最後に採用した四角形）と比べる。複数コマ分の動きが入った q は面積比や中心位置が少し大きく振れうるが、判定幅（面積比 0.2〜5、中心 -0.1〜1.1）に対して3コマ分の動きは小さいので、誤棄却は実用上起きにくい。
- 棄却が続いて見失いになった場合の `lostAt` と `quads.prefix(li)`（`:95-99`）は prevImage に依存しないので影響なし。

## テストの妥当性と検出能力

- `BugfixLineBTrackingFollowTests`（7件）：split の境界・片側 nil・lostAt の振り分け、shiftedByHead、`ClipEditing.split`／`trimLeft` の統合を押さえている。ObjectTrack の規則との一致を実値で確認できる。
  - 不足1：`ClipEditing.trimBefore` 経路のテストが無い（B1 を見逃した原因）。
  - 不足2：split で lostAt が cut ちょうどの境界ケースと、shiftedByHead で lostAt が新しい頭より前になり samples が空になるケースが無い（ObjectTrack 側のテストに依存）。
- `PlanarTrackingRejectedFrameTests`（1件）：期待値 0.49／0.53 が旧実装の 0.47／0.51 と区別でき、検出能力は十分（統括側で旧形に戻して失敗を確認済み）。
  - 補足（要追加ではない）：棄却の原因は「計測失敗」だけで、`isPlausible` による棄却と frame が nil のコマを挟むケースは直接のテストが無い。同じ分岐（prevImage を進めない）を通るので優先度は低い。

## 要対応まとめ
1. （確定）`ClipEditing+Menu.swift:65-67` の `trimBefore` に planarTrack／screenText の `shiftedByHead(cut)` を追加し、回帰テストを足す。
2. （任意・低）shiftedByHead で行が全て落ちた screenText を nil にするか、インスペクタ側（`CameraInspector.swift:60`）を `hasLines` 判定に揃えるか決める。
