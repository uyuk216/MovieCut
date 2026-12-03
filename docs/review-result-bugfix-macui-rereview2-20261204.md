# 最終再精査結果：BC2-01 / BC2-02 修正（コミット 132e9f7、R-1 対応確認）

対象：`git show 132e9f7`（4ファイル）。精査は自分で diff と関係コードを直接読んで実施（サブエージェント不使用）。
追加で `swift test --filter GeneratorFrameBugfixTests` を実行（6件、失敗0、スキップ0）。コミット・コード修正はしていない。

## 結論：確定バグなし

R-1 は閉じている。新たなデッドロック・再入・退行も見つからなかった。

## 確認した内容（根拠）

### 1. R-1：フラグを立てる経路は主プレビューだけ
- `grep previewFrameFallback / fallbackToLastGood`（Sources 全体）:
  - `true` を渡す箇所は `Sources/MovieCut/PreviewView.swift:142`（PreviewCoordinator.loop の Renderer）の1か所だけ。
  - `RenderAssets.videoFrame` の呼び出し元は `Renderer.swift:622/624/632` の3か所のみで、すべて `previewFrameFallback` を渡す。他に `assets.videoFrame(` を呼ぶ箇所は Sources に無い。
  - `generatorFrame(...fallbackToLastGood: true)` を呼ぶのは `videoFrameUncounted`（RenderAssets.swift:525）だけ。書き出しの順次読み(`SequentialVideoFrames`)・逆再生(`ReverseVideoFrames`)のクロージャ(505/517行)は従来どおりフラグなし。
- `Renderer(project:` の生成 38 か所のうち、`previewFrameFallback` を渡すのは PreviewView:142 と Renderer 内の子 Renderer 2 か所（複合 1041行・シーン 1075行）だけ。
  残り（Thumbnail / ThumbnailMaker / ThumbnailCandidates / Storyboard / 各 Exporter / ExportRange / GIF・APNG・PngWav / CLI / スコープ / PreviewPicking / DragNeighborFrames / 各 ProjectModel+…）はすべて既定 false。静止画・サムネイル等の書き出し経路へ漏れる箇所は無い。
- `exportMode`（再生・書き出し）では `videoFrameUncounted` が順次読みへ先に分岐するため、フラグは効かない（従来と同じ。再生中は救済しない）。

### 2. 伝搬漏れ
- Renderer 内で子 Renderer を作るのは 1041行（複合）と 1075行（シーン）の2か所で、どちらも伝搬済み。構造体コピー（`var r = self` 系）はプロパティごと引き継がれる。
- フレームブレンド経路（Renderer.swift:622/624）の a・b 両方にフラグが渡っている。
- `Renderer.objectSize`（PreviewView:46/59/802）はコマを取らない（BC2-02）ので影響なし。

### 3. 要確認1：videoNaturalSize の順序変更
- 成功キャッシュ（`naturalSizes`）は先に参照し、当たれば stat しない。失敗キャッシュは従来どおり指紋(`fileSignature`)一致のときだけ nil を返し、指紋が変われば再試行する。失敗キャッシュの意味は保たれている。
- 素材が差し替わったときの消去は `isMissingVideoLocked`（RenderAssets.swift:542-543）が `naturalSizes` / `naturalSizeFailures` を両方消す。ここは未変更。
- 成功キャッシュが指紋で無効化されない点は変更前と同じ（変更前も成功は先に返していた）。退行ではない。
- ロックは「取得→解放→stat→取得」で、stat をロック外に出している。デッドロックの要因は増えていない。

### 4. デッドロック・再入
- ロック順は `generatorLock` → `lock` のまま。`generatorFrame` の `fileSignature`（stat）が `lock` 保持中なのも既存どおりで、今回の差分で順序は変わらない。
- `testConcurrentVideoFrameCallsDoNotHang` は合格。

### 5. テスト6件
実行結果：`Executed 6 tests, with 0 failures`、スキップ表示なし。
- `testFileWritingPathDoesNotSubstituteFrame`：穴のある mp4 で「フラグなし=nil／フラグあり=非nil」を検証。XCTSkip されず合格したので前提（穴の時刻で通常取得が失敗する）は成立している。主張どおりのものを守っている。
- `testMissingMaterialDoesNotReuseLastGoodFrame` / `testStoppedFrameSurvivesCorruptedSamples`：フラグ付きに更新済みで、救済の有無と素材なし時の nil を引き続き守っている。

## 要確認（バグ確定ではない／判断を仰ぎたい点）

1. **Renderer 経由の伝搬を直接守るテストが無い**。伝搬漏れ（複合・シーン・フレームブレンド）は今回 grep と目視で確認したが、将来 Renderer 内に子 Renderer 生成が増えたとき、救済が黙って効かなくなる。`previewFrameFallback: true` の Renderer で穴の時刻を複合クリップ内から描かせるテストがあると安全（任意）。
2. **主プレビュー以外の「表示だけ」の経路は救済が無くなった**。変更前は `exportMode` の否定で救済されていた、DragNeighborFrames（ドラッグ中の前後コマ帯）、スコープ（ScopeSheet / ScopePanelStrip）、MatchGuide などは、サンプル破損時に nil（黒/空）になる。R-1 の意図（ファイルに書かない経路を守る）に沿った変更だが、表示専用でも救済したいかは仕様判断。現状は仕様どおりなら問題なし。
3. **テストの穴の判定が `exact: true` の取得でスキップ判定している**（検証本体は exact なし・許容幅 1/120 秒）。穴の中央(1.5秒)では両者とも失敗するので実害は無いが、判定と検証本体の条件は揃えたほうが厳密。
4. **`testFileWritingPathDoesNotSubstituteFrame` の「フラグあり=非nil」は、広許容幅の再試行で成功しても直前コマで成功しても通る**。どちらの救済が効いたかは区別していない。守りたいのが「真っ黒にしない」だけなら十分。
5. **コメントの位置**：テストファイルで R-1 の説明コメント（「再精査 R-1: …指紋を保つ…」）が `writeGapVideo` の doc コメントと連続していて、文脈が混ざっている（「更新日時を戻して指紋を保つ」はこのテストでは行っていない）。動作には影響しない。

## 再開手順
作業は完了済み。再開は不要。
