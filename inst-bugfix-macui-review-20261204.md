# 精査依頼：BC2-01 / BC2-02 修正（ブランチ bugfix-mac-ui-1204）

あなたは精査専任です。実装はしません（確定バグの指摘と、最小修正案の提示まで）。
作業クローン：このディレクトリ（moviecut-bugfix-macui-1204-work）。対象 diff：`git diff 68d9608..HEAD`（コミット 83a96ed、3ファイル）。

## 背景（確定バグ）
- BC2-02（致命的）：通常素材 phone.mp4 を追加するとアプリ全体がハング。macOS `sample` でメインスレッドが PreviewView.updateNSView → overlayTarget → Renderer.objectSize → Renderer.videoFrame → RenderAssets.generatorFrame → AVAssetImageGenerator.copyCGImageAtTime の FigSemaphoreWait で停止と特定。
- 実測で確定した根本原因：単独スレッドでは両素材とも即成功するが、**同じ AVAssetImageGenerator へ 8 スレッド同時 copyCGImage すると 30 秒で終わらない（ハング再現）**。RenderAssets は generator をパスごとに共有キャッシュし、呼び出し中ロックを持たないため、プレビュー描画・メインスレッドの objectSize・順次読み fallback 等の同時呼び出しが重なると固まる。
- BC2-01（重大）：停止中のシークでプレビューが真っ黒になり再生まで復帰しない。停止中は generator 経路（再生中は beginExportMode の順次読みで正常）。失敗が握りつぶされ背景（黒）だけが表示され、再試行も直前コマへのフォールバックも無かった。

## 修正内容（この diff）
1. RenderAssets：generator の生成・コピー・再試行を専用ロック `generatorLock` で直列化。
2. Renderer.objectSize：動画の大きさをコマデコードで測るのをやめ、`knownVideoSize` → `videoNaturalSize`（トラックメタデータ、キャッシュ付き）のみにした。メインスレッドのレイアウト計算からデコードを排除。
3. generatorFrame：通常取得に失敗したら許容幅無制限の新規 generator で 1 回再試行。
4. 停止コマ経路（videoFrameUncounted の非書き出し経路）だけ `fallbackToLastGood: true`：失敗時に直前の正常コマ（パスごと最大4件）を返す。書き出し経路は従来どおり nil。
5. 回帰テスト4件（Tests/MovieCutCoreTests/GeneratorFrameBugfixTests.swift）：同時呼び出しで固まらない／停止シークで実際のコマが出る／objectSize がデコードしない／失敗時に直前コマで受け、書き出し向けは nil のまま。

## 精査観点
- ロックの取り方にデッドロック・再入・順序逆転が無いか（generatorLock と既存 lock、firstFrameTime / isMissingVideoLocked の呼び出し関係を含む）。
- 直列化で書き出し・順次読み（SequentialVideoFrames / ReverseVideoFrames の fallback）の挙動が変わっていないか。再生経路に影響が無いか。
- videoNaturalSize への置き換えで objectSize の結果が変わるケース（回転・プロキシ・縮小プレビュー等）が無いか。
- 直前コマフォールバックが書き出しへ漏れていないか。lastGood の保持条件（縮小時）・上限管理が正しいか。
- 広許容幅リトライが、失敗時の意味（特に「素材なし」記録 missingVideos）を壊していないか。
- テストが実際に各修正を守っているか（空転しているテストが無いか）。

## 出力
結果を `docs/review-result-bugfix-macui-20261204.md` に書くこと：
- 確定バグ（根拠つき。ファイル・行・再現条件）の一覧。無ければ「確定バグなし」と明記。
- 要確認（確定ではないが気になる点）は分けて書く。
- サブエージェントへ丸投げしないこと。自分で diff と関係コードを読むこと。
