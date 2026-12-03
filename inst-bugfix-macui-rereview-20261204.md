# 再精査依頼：BC2-01 / BC2-02 修正ラウンド（ブランチ bugfix-mac-ui-1204）

あなたは精査専任です。実装はしません（確定バグの指摘まで）。
作業クローン：このディレクトリ（moviecut-bugfix-macui-1204-work）。
対象：前回精査（docs/review-result-bugfix-macui-20261204.md）の確定バグ C-1〜C-3 と要確認4への対応コミット **f920c11**（`git diff 83a96ed..HEAD`）。土台の修正 83a96ed の内容は前回結果を参照。

## 対応内容（f920c11）
- C-1：広許容幅リトライを `fallbackToLastGood == true`（停止プレビュー経路）のときだけに限定。書き出し経路（SequentialVideoFrames / ReverseVideoFrames の fallback を含む）は通常取得のみで、失敗は nil のまま。
- C-3：直前コマの保持（rememberLastGood）も `fallbackToLastGood == true` のときだけに限定（書き出し中は保持しない）。
- C-2：直前コマを返す条件を二重化：(a) missingVideos に記録が無いこと、(b) 保持時に記録したファイル指紋（更新日時＋大きさ）が現在の指紋と一致すること。素材の差し替え・破損差し替え・削除では返さない。
  - 経緯：当初 (a) だけでは、キャッシュ済み generator のトラック情報が残っていると missingVideos に記録されず古いコマが返り続けたため (b) を追加した。
- 要確認4：videoNaturalSize の失敗をファイル指紋でキャッシュ（同じ指紋の間は再ロードしない）。指紋が変われば再試行する。isMissingVideoLocked の掃除でも消す。
- テスト：GeneratorFrameBugfixTests は5件。旧 testFailedStoppedFrameFallsBackToLastGoodFrame を、素材破損差し替え時は nil（素材なし扱い）を見る testMissingMaterialDoesNotReuseLastGoodFrame（ノイズ画 640x360・6 秒の大きめファイルで再現）に置き換え。一部コマ破損でも真っ黒にならないテスト testStoppedFrameSurvivesCorruptedSamples を追加。
  - 補足（実測）：この macOS の AVAssetImageGenerator は許容幅 0 でも最寄りコマを返す（0.55 秒要求→0.5 秒のコマ）ため、「狭い許容幅でのみ失敗する時刻」は再現できなかった。リトライの発動そのものを直接見るテストは無い点は、判断材料として明記しておく。

## 精査観点
- C-1〜C-3 が実際に閉じているか（コードで裏取り）。
- 指紋方式の穴：同じ大きさ・同じ更新日時に戻された差し替え、指紋が空文字同士で一致するケース（ファイルが無い状態で保持されることがあるか）等で、古いコマが誤って返らないか。
- videoNaturalSize 失敗キャッシュが、正当に読めるようになった素材を恒久的に nil にしないか。
- 新たなデッドロック・再入・退行が入っていないか。
- テスト5件が主張どおりのものを守っているか。

## 出力
結果を `docs/review-result-bugfix-macui-rereview-20261204.md` に書くこと：
- 確定バグの一覧（根拠つき）。無ければ「確定バグなし」と明記。
- 要確認は分けて書く。
- サブエージェントへ丸投げしないこと。コミット・コード修正はしないこと。
