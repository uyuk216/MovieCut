# 精査結果：修正ラインB B-1／M-4／フレーキー対策

対象: ブランチ bugfix-mac-core-1204 の未コミット差分(指示書記載のファイルのみ)。コードは変更していない。
実行したテスト(絞り込み): `MissingMediaPlaceholderTests`(6件)、`SubtitleEmbedTests/testCuesWithReportCountsShortenedCues`、`ExporterTests/testExportFailsWhenMediaIsMissing` → 計8件すべて合格。

## 総括

| 項目 | 判定 |
|---|---|
| B-1 | 確定バグ(修正の不足)あり／要確認あり |
| M-4 | 確定バグ(開示文の誤り・軽微)あり／要確認あり |
| フレーキー対策 | 問題なし(コメントに軽微な補足のみ) |

---

## B-1 素材欠落の書き出し前検出

### 確定バグ(修正に問題あり)

**B1-1. compound／scene の中身の子クリップが素材欠落でも検出されず、書き出しは従来どおり「成功」して黒くなる。しかも「レンダラーの札の条件と同じ割り切り」という説明が実態と違う。**
- 根拠: `Renderer.swift:1038`、`Renderer.swift:1072` は子 Renderer を作るときに `missingMediaPlaceholder: missingMediaPlaceholder` を引き継いでいる。つまりプレビューでは compound／scene の中の欠落素材にも札が出る。
- 一方 `MissingMediaPlaceholder.swift:63-74` の `missingFileNames` は `project.tracks` の直下しか見ず、compound の `Clip.tracks` や scene の `Project.scenes` の中を再帰しない。コメント(`:60-62`)と指示書の「札の条件と同じ」は、判定する対象が違う(`Renderer.swift:701` の `c.type != .compound` は、親の複合クリップ自身に札を出さないという意味で、子を見ないという意味ではない)。
- 失敗シナリオ: 素材が消えた画像を compound にまとめたプロジェクトを書き出す。プレビューには札が出るが、書き出しは開始前の検出をすり抜け、その区間が黒のまま「成功」する(B-1 の元の症状がそのまま残る)。
- 修正案: `CompoundEditing`／scene 展開(`Renderer` が子 Renderer に渡す sub-project)と同じ展開をして再帰的に検出する。`AudioMixer` が使う `CompoundEditing.audibleClipsWithRouting` のような平坦化の道具が使えるか確認する。時刻の重なり判定は親の時間軸への変換が要る(子クリップの start は複合クリップ内の相対時刻)。

**B1-2. GIF／APNG の書き出し経路が未適用で、同じ問題が残る。**
- 根拠: `GIFExporter.swift:99`、`APNGExporter.swift:76` は `Renderer(...)` を `missingMediaPlaceholder` なしで直接作って描く。`missingFileNames` の呼び出しは `Exporter.swift:159`、`ExportRange.swift:193`、`PngWavExporter.swift:101` の3か所だけ(grep で確認)。
- 失敗シナリオ: 素材が欠けたプロジェクトをアニメ GIF／APNG に書き出すと、欠落区間が黒（または透明）のまま成功する。
- 指示書の適用範囲外だが「今回の適用範囲外で同じ問題が残る箇所」として指摘する。`Storyboard.swift:83`(絵コンテ画像)も同様に欠落が黒く出るが、こちらは成果物の性質上、検出ではなく札付きで描く方が自然かもしれない(要判断)。

**B1-3. 失敗の開示文に重複・無制限のファイル名が出る(軽微)。**
- 根拠: `MissingMediaPlaceholder.swift:70-71` は重複を除かず、`Exporter.swift:37` は全件を `joined` する。同じ素材を何度も使うプロジェクトでは同じ名前が並び、欠落が多いと長大になる。
- 修正案: 出現順を保って重複を除き、5件程度で「ほか N 件」に切る。別フォルダの同名ファイルは `lastPathComponent` だけでは区別できない点も留意。

### 要確認

**B1-4. 音声系クリップ(audio／voice)の欠落も「書き出し失敗」にしてしまう。レンダラーの描画条件とは別の判定になっている。**
- 根拠: `missingFileNames` の除外は compound／scene のみ(`MissingMediaPlaceholder.swift:68`)。`ClipType` は audio／voice も `src` を持つ(`Project.swift:514-540`、`AudioMixer.swift:727` で `c.src` を読む)。映像の描画(`Renderer.swift:686-701`)は audio／voice の `src` を見ない。
- 影響(a): 欠落素材の BGM／ボイスは、これまでミックスから黙って落ちていた。今回の修正で映像書き出しが失敗するようになる。無音になるのを防ぐ意味では妥当かもしれないが、指示書の意図(黒くなる問題)より広い。意図した拡張なら明記し、テストを足す(音声欠落で失敗する／しない)。
- 影響(b): 欠落した audio クリップが、ミュートされたクリップ(`muted`、`Project.swift:724` の knownKeys)やミュートされたレイヤー上にある場合でも、聞こえないのに失敗にする疑いがある。`AudioMixer` 側のミュート判定(`audibleClipsWithRouting` など)と揃えるか、音声系は検出対象から外すかを決める必要がある。
- 影響(c): 音声だけの書き出し(`ExportJob.run` の `audioOnly` 分岐 → `AudioExporter.export`、`ExportPreset.swift:157-158`)は検出が無い。映像の素材欠落は無関係(黒い画は出さない)だが、音声素材の欠落は無音で成功する。(a) で音声欠落も失敗にする方針なら、ここも対象にしないと不整合になる。

**B1-5. 時刻の重なり判定の細部。**
- `c.start < end && c.start + c.duration > start`(`:67`)は区間 [start, end) の重なりで、レンダラーの `t >= c.start && t < c.start + c.duration`(`Renderer.swift:210`)をコマの標本時刻に当てた結果と一致する(`Exporter.swift:159` の `end = t0 + N/fps` も標本区間と一致)。ただし、重なりが1コマ未満のクリップは実際には一度も描かれないのに検出される(保守側の差。実害は小さい)。
- `ImageSequenceExporter`／`PngWavExporter` の `range?.end ?? project.endTime`(`ExportRange.swift:193`、`PngWavExporter.swift:101`)は、コマ数が `plan` で丸められた場合に末尾との差が出うるが、同様に保守側。
- `isDisabled`／`isHidden` は `Renderer.swift:209-210` と同じ条件(`Project.swift:443`、`:760`)で、一致している。

**B1-6. 存在しない `src` が正常なクリップ種別の誤検出。**
- 既知の種別のうち、`blur`／`adjustment`／`visualizer`／`shape`／`tachie`／`text` は素材を持たない(`Project.swift:520-538` のコメント)ので `isMissing` の `src` が nil／空で false になり、誤検出されない(`MissingMediaPlaceholder.swift:55-58`)。
- ただし `ClipType` は文字列の開いた型で、未知の種別(プラグイン定義など)に `src` を持たせる場合は対象外にできない。今のコードベースでプラグインクリップが `src` に非ファイルの参照を入れる箇所は見つけていない(`rg "\.src = \""` で製品コードにヒットなし)。誤検出の実例は確認できていないので、「要確認」に留める。
- また voice クリップの `src` は音声ファイル(`Renderer.swift:589-604`)で、B1-4 と同じ扱いになる。

### 問題なし
- B-1 の基本判定(隠しトラック除外・`isDisabled` 除外・時刻重なり・`src` の実在確認)は `Renderer.drawFrame` の描画条件と一致(`MissingMediaPlaceholder.swift:66-69` ↔ `Renderer.swift:209-210`)。
- `FFmpegExport`(`FFmpegExport.swift:327`)と `ExportJob.run` の映像経路(`ExportPreset.swift:162`)は内部で `Exporter` を通るため、`Exporter.swift:159` の検出に乗る。適用漏れではない。
- 失敗は書き出し開始前(writer・一時ファイルの作成前)に起きるので、出力ファイルは作られず、一時ファイルも残らない(`Exporter.swift:153-160`)。
- `ExportError.missingMedia` の追加は `errorDescription` の switch に反映済み(`Exporter.swift:37`)。
- 回帰テスト: `testMissingFileNamesFindsOverlappingMissingClip`(範囲内検出・範囲外除外・実在で除外)、`testMissingFileNamesSkipsHiddenTracksAndDisabledClips`、`testExportFailsWhenMediaIsMissing`(Exporter が失敗し出力が無い)は、ガードを外せば確実に落ちる(検出能力あり)。

---

## M-4 字幕の重なり解消の開示

### 確定バグ(修正に問題あり・軽微)

**M4-1. 標準エラーの文面が、数え方と合っていない。**
- 根拠: `Exporter.swift` の開示文は「\(shortened) 件を短くしました(うち \(dropped) 件は短すぎて表示できません)」。しかし `SubtitleEmbed.swift:79-81` では、短くなって**残った**件だけが `shortened` に入り、落ちた件は `dropped` にだけ入る(同じ件が両方に入ることはない)。「うち」は包含関係を示すので誤り。
- 失敗シナリオ: shortened=0・dropped=1 のとき「0 件を短くしました(うち 1 件は短すぎて表示できません)」と出て、意味が通らない。
- 修正案: 「字幕の重なりを解消するため、N 件を短くし、M 件を省きました」のように独立した件数として書く。

### 要確認

**M4-2. 開示の出し先が標準エラーだけで、アプリ利用では実質届かない可能性が高い。**
- 根拠: 既存の通知も `FileHandle.standardError.write` を使う(`AudioMixer.swift:951`)ので流儀としては揃っている。ただ、GUI アプリ(Sources/MovieCut)は標準出力・標準エラーを利用者に見せない(`rg standardError Sources/MovieCut` は `HangWatch.swift:97` の nullDevice への捨て先のみ)。CLI／自動化には届くが、アプリの書き出しでは利用者が気づける経路がない。
- 提案: `Exporter` の結果(または `ExportError` とは別の警告)に件数を載せて UI が書き出し完了時に表示する。変更が大きいなら、まず CLI 向けとして残し、GUI 側の表示は別課題として記録する。

### 問題なし
- **数え方の網羅**: 重なり解消の経路は3つ。(1)前の件を詰めて残す → `shortened += 1`(`:79`)、(2)詰めると短すぎて前の件を落とす → `dropped += 1`(`:81`、ループは続くので、さらに前の件との重なりも同様に数える)、(3)`while` を抜けても `last.end > s` が残る場合に当該の新しい件を飛ばす → `dropped += 1`(`:83`)。(3)は `while` の抜け方(`out` が空／`last.end <= s`／`break` で `prev.end = s`)から、実際には到達しない死んだコードに見える(従来から存在)。数え漏れは見つからなかった。開始時刻が前の件の開始より前になる並びでも、`prev.end - prev.start < minDuration` で落ちる側に数えられる。
- **委譲による結果の同一性**: `cues(from:range:)` は `cuesWithReport(...).cues`(`:52-54`)。元の本体と見比べ、guard の早期 return(`[]` ↔ `([], 0, 0)`)・オフセット・範囲の切り詰め・`minDuration`・ループ本体は、カウンタ加算以外が同一。結果は従来と完全一致する。
- **範囲端の切り詰めを数えない**: `s = max(0, s); e = min(limit, e)`(`:73`)は数えず、コメント(`:57`)どおり。
- **回帰テスト**(`SubtitleEmbedTests.swift` の `testCuesWithReportCountsShortenedCues`): 実測例の詰め結果・shortened=2・dropped=0・重なり無しで0件を検証しており、`shortened` の加算を消せば落ちる。弱点は `dropped` が正の経路((2)(3))のテストが無いこと。`dropped` の加算を消しても全テストが通る(検出能力の穴)。たとえば「0.0–1.0 / 0.0005–2.0」のように詰めた結果が `minDuration`(0.001)未満になる並びで dropped=1 を確かめるテストを足すとよい。開示文の出力そのもの(M4-1)もテストされていない。

---

## フレーキー対策(CutoutFixTests の時間上限 5秒→20秒)

### 問題なし
- **検出力**: `Inpainting.workingSize` は長辺を `workingMaxSide`=640 に縮める(`Inpainting.swift:23-25`、`CutoutFixTests.swift` の `testWorkingSizeIsCappedForLargeImages` が 640 を固定)。1920×1080 をフル解像度で埋めると、面積は約9倍、反復回数も長辺比で増える(`relaxIterations`、`testRelaxIterationsFollowWorkingSize`)ので、作業量はおよそ 9×3≈27 倍。単独実行 約4秒(指示書の実測)から見積もると約100秒規模になり、20秒でも5倍の余裕を持って検出できる(あくまで見積もり。本精査では時間は計測していない)。
- 上限が 1280 程度への緩みなら約8倍(約30秒)で検出可能。960 程度の小さな退行(約3.4倍≒14秒)は時間では見逃すが、その種の退行は `testWorkingSizeIsCappedForLargeImages` が決定的に捕まえる。時間テストは「固まり・大幅な退行」の番人という位置づけで足りる。
- **コメントの実態との整合**: 「単独実行では約4秒」「並行負荷で伸びる」「性能の仕様ではない」「作業量は桁違い(長辺比で反復増+面積比)」は、上記の見積もりと一致している。画素の検証(`:73` の許容差6)は不変。
- 補足(軽微): 失敗メッセージ「フル解像度で埋めない(作業量は入力の大きさに比例しない)」は、20秒に変えても文面は変わらないが、意味は引き続き正しい。

---

## 回帰テスト全体の妥当性(指示書の観点4)
- 十分: B-1 の基本条件と統合(Exporter)、M-4 の主経路。
- 不足(追加推奨):
  1. compound／scene の子の欠落(B1-1)の検出テスト(現状は検出されないことを確認するテストも無い)。
  2. 区間の境界(`end` ちょうどから始まるクリップは除外・`start` ちょうどで終わるクリップは除外)。
  3. `ImageSequenceExporter`／`PngWavExporter` が `missingMedia` を投げること(2経路は統合テスト無し)。
  4. M-4 の `dropped > 0` 経路(上記)。
  5. audio／voice 欠落の扱い(B1-4 の方針決定後)。

## 範囲外で気づいたこと(対象差分に混ざっていたもの。判定対象外)
- `ExportRange.swift`／`PngWavExporter.swift` の `written.append(name)` を書き込み前へ移す変更(BC4-11)と、`Exporter.swift` の `.sb-` 隠しファイル掃除(M-2)は、今回の精査対象の B-1／M-4 とは別件。精査対象外としたが、同じ未コミット差分に混ざっているため、コミットを分けると履歴が追いやすい。
