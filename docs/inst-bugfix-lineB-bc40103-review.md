# 指示書：MovieCut バグチェック期間 修正ラインB BC4-01／BC4-02／BC4-03 修正の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の未コミット変更：
- `Sources/MovieCutCore/PlanarTrack.swift`（PlanarTrack.split／shiftedByHead を追加）
- `Sources/MovieCutCore/ScreenTextDetection.swift`（ScreenTextResult.split／shiftedByHead を追加）
- `Sources/MovieCutCore/ClipEditing.swift`（頭トリムと分割に planarTrack／screenText を配線）
- `Sources/MovieCutCore/PlanarTracking.swift`（collectRun の計測基準の進め方を変更）
- `Tests/MovieCutCoreTests/BugfixLineBTrackingFollowTests.swift`（新規）
- `Tests/MovieCutCoreTests/PlanarTrackingRejectedFrameTests.swift`（新規）

`git diff` と新規ファイルを読んでください（同ツリーの他の変更は精査済み・コミット済みです）。

## 背景と修正の内容
### BC4-01（中）平面トラッキングが分割・頭トリムに追従しない
ClipEditing の頭トリム・分割は objectMask／tracking／pseudoCamera の3種だけを処理し、planarTrack は未処理だった（サンプル時刻はクリップ頭基準）。ObjectTrack.split／shiftedByHead と全く同じ規則で PlanarTrack に両メソッドを実装し、ClipEditing の両経路に配線した。

### BC4-02（低〜中）画面内文字検出が分割・頭トリムに追従しない
行の時刻（ScreenTextLine.t）がクリップ頭基準なのに、分割・トリムの振り分けが無かった。ScreenTextResult に split（境目の行は両側、行が無い側は nil、language／extra は両側に保持）／shiftedByHead（時刻を -d、頭より前は落とす）を実装し、同様に配線した。

### BC4-03（中）PlanarTracking で棄却したコマが次の計測基準になる
collectRun で、計測失敗・異常値で棄却されたコマでも `prevImage = img` が無条件に進み、四角形 `current` は進まないため、棄却区間の動きが永久に欠落し遅れが残った。修正：prevImage は「採用したコマ」と「最初のコマ」でのみ進める。棄却したコマは基準にせず、次の計測は最後に採用したコマから測って棄却区間の動きもまとめて取り込む。

## 統括側の確認済み事項
- 新規テスト8件（TrackingFollow 7件＋RejectedFrame 1件）が全て合格。
- BC4-03 は修正を旧形に戻すと新テストが失敗することを確認済み（四角形中心が 0.47／0.51 になり、期待 0.49／0.53 に対して遅れが残る）。
- 全体テストは統括側で実行済み（結果は台帳に記録）。

## 精査してほしい点
1. BC4-01：PlanarTrack.split／shiftedByHead が ObjectTrack の規則と本当に一致するか（見失い時刻の振り分け、境界サンプルの両側残し、空になった側の nil 化）。ClipEditing の配線漏れ（頭トリム・分割以外の経路で planarTrack の時刻ずらしが必要な箇所）がないか。
2. BC4-02：ScreenTextResult.split で language／extra を両側に保持する判断、行が無い側を nil にする判断が、利用側（表示・コピー・検索）の前提と矛盾しないか。shiftedByHead で全行が落ちた場合に空の結果が残る点（tracking 側の shiftedByHead と同じ扱いか）。
3. BC4-03：prevImage を進めない変更で、長時間棄却が続いた後に大きな移動量が一度に適用され、isPlausible／TrackingLossGate との相互作用で新たな問題（誤採用・早期の見失い等）が生じないか。frame が nil を返す経路の基準保持と整合するか。
4. 回帰テストの妥当性と検出能力。

## テストについて
精査でテストを回す場合は対象を絞ること（例：`swift test --filter BugfixLineBTrackingFollowTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-bc40103.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、BC4-01／02／03 ごとに判定し、各項目に根拠（ファイル名・行番号）を付けること。
