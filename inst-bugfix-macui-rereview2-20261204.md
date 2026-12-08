# 最終再精査依頼：BC2-01 / BC2-02 修正（R-1 対応確認）

あなたは精査専任です。実装はしません（確定バグの指摘まで）。
作業クローン：このディレクトリ（moviecut-bugfix-macui-1204-work）。
対象：再精査（docs/review-result-bugfix-macui-rereview-20261204.md）の確定バグ R-1 への対応コミット **132e9f7**（`git diff f920c11..HEAD`、4ファイル）。

## 対応内容（132e9f7）
- R-1：「停止プレビュー経路」の判定を `exportMode` の否定から明示フラグへ変更。
  - `RenderAssets.videoFrame(..., fallbackToLastGood:)` 引数を追加（既定 false）。再試行・直前コマはこのフラグが true のときだけ（generatorFrame への伝搬は従来どおり）。
  - `Renderer` に init 引数 `previewFrameFallback`（既定 false）を追加し、自身の videoFrame 呼び出しと子 Renderer（複合・シーン）へ伝搬。
  - true にするのはアプリ側で主プレビューの描画（PreviewView の PreviewCoordinator）だけ。静止画書き出し・サムネイル・ストーリーボード・CLI・スコープ等の経路はすべて false のまま。
- 要確認1（成功時の stat 退行）：`videoNaturalSize` は成功キャッシュを先に参照し、当たれば fileSignature（stat）を呼ばないよう順序を変更。
- テストは6件：R-1 用に「穴のある mp4」（0〜1 秒と 2〜3 秒だけ映像、1〜2 秒はサンプルなし。BC2-01 素材と同構造）を追加し、穴の時刻で「書く経路は nil／プレビュー経路は直前コマ」を決定的に検証（testFileWritingPathDoesNotSubstituteFrame、スキップされずに合格することを確認済み）。

## 精査観点
- R-1 が実際に閉じているか：fallbackToLastGood / previewFrameFallback を立てる経路が主プレビュー以外に無いか（grep で全呼び出し元を裏取り）。伝搬漏れ（子 Renderer・フレームブレンド経路）で主プレビューの救済が効かなくなる箇所が無いか。
- 要確認1の順序変更で、失敗キャッシュの意味が壊れていないか。
- 新たなデッドロック・再入・退行が入っていないか。
- テスト6件が主張どおりのものを守っているか。

## 出力
結果を `docs/review-result-bugfix-macui-rereview2-20261204.md` に書くこと：
- 確定バグの一覧（根拠つき）。無ければ「確定バグなし」と明記。
- 要確認は分けて書く。
- サブエージェントへ丸投げしないこと。コミット・コード修正はしないこと。
