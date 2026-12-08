# 指示書：MovieCut バグチェック期間 修正ラインB BC4-04／BC4-05 修正の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の変更のうち、次だけを見てください（`git diff -- Sources/MovieCutCore/Stabilizer.swift Tests/MovieCutCoreTests/StabilizerTests.swift`）：
- `Sources/MovieCutCore/Stabilizer.swift`（stabilizeCacheKey と StabilizationCache）
- `Tests/MovieCutCoreTests/StabilizerTests.swift`（回帰テスト2件を追加）

## 背景と修正の内容
### BC4-04（中〜低）手ぶれ補正のキャッシュ鍵に素材の版が無い
Clip.stabilizeCacheKey(src:) は id・パス・位置・速度・強さ等だけで、同じパスの素材を差し替えると旧素材の補正量が再利用された。顔検出側は全体精査 A10-B3 で sourceStamp（更新日時ミリ秒:サイズ）を鍵に入れて直っている。修正：MediaFingerprintCache.fileStamp(atPath:) を使い、同じ形式のスタンプを `|stamp:` として鍵に追加した。ファイルが読めない場合は空文字（従来の鍵と同等）。

### BC4-05（低）StabilizationCache.lazyValue の解析失敗が恒久キャッシュされる
失敗した鍵は failed: Set に入り、プレビュー経路では clear() まで二度と解析しなかった（一時的な読み取り失敗が恒久化）。修正：failedAt: [String: Date] に変え、failureRetryInterval（既定30秒、internal var）経過後の lazyValue で失敗記録を消して1回再試行する。間隔内は従来どおり即 nil を返す（解析できない素材を描くたびに解析し直さない設計は維持）。value(key:build:)（書き出し経路）は元々失敗を記録しないため変更していない。

## 統括側の確認済み事項
- 回帰テスト2件が合格：testStabilizeCacheKeyChangesWithSourceStamp（素材のサイズと更新日時を変えると鍵が変わる・同じ素材では安定）、testLazyValueRetriesAfterFailureInterval（間隔内は再解析しない・間隔後は再試行して成功値が返る）。
- 全体テスト合格（Core 4,418件・既知の AquesTalk 実プレイヤー3件のみ失敗／App 1,144件・失敗0／Pitch 5件）。

## 精査してほしい点
1. BC4-04：スタンプの形式・取得方法が顔検出側（Renderer.swift の sourceStamp）と実質同じか。fileStamp が nil を返す条件（ファイルが無い等）で鍵が従来とどう変わるか、意図しないキャッシュ衝突が増えないか。stabilizeCacheKey の呼び出し側（Renderer.swift:1103 付近）との整合。
2. BC4-05：failedAt の読み書きが全て lock の内側か。再試行の条件（timeIntervalSince との比較）の境界。再試行が同時多発しないか（inFlight との関係）。clear() で failedAt も消えているか。value(key:build:) 経路との不整合（片方だけ再試行する等）が問題にならないか。
3. 回帰テストの妥当性と検出能力（特に BC4-05 テストのタイミング依存度）。

## テストについて
精査でテストを回す場合は対象を絞ること（例：`swift test --filter StabilizerTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-bc40405.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、BC4-04／05 ごとに判定し、各項目に根拠（ファイル名・行番号）を付けること。
