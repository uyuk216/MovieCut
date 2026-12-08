# 再精査結果：修正ラインB B-1／M-4（確定指摘への対応の確認）

読み取り専用で精査した。コードは変更していない。テストは回していない（統括側の「全て合格済み」を前提にし、コードとテストを読んで判定した）。

## 総括
| 項目 | 前回指摘 | 解消 | 今回の判定 |
|---|---|---|---|
| B1-1 compound／scene 再帰 | 確定 | 概ね解消 | **確定バグ（新規）**：子の走査範囲を親クリップの長さで切っていない |
| B1-2 GIF／APNG | 確定 | 解消 | 問題なし |
| B1-3 開示文の重複・無制限 | 確定・軽微 | 解消 | 問題なし（軽微な注意が 1 点） |
| B1-4 audio／voice | 要確認 | 解消 | 問題なし |
| M4-1 開示文の数え方 | 確定・軽微 | 部分的 | **確定バグ（新規）**：短くした件だけのとき日本語が壊れる |
| M4-2 標準エラーのみ | 要確認 | 台帳対応 | 問題なし（コード変更なしの方針どおり） |
| テスト不足 | — | 部分的 | 要確認：上の 2 件を捕まえるテストが無い |

## 確定バグ（修正に問題あり）

### 1. 子の走査範囲を親クリップの範囲で切っていない（誤検出で書き出しが失敗する）
- 場所：`Sources/MovieCutCore/MissingMediaPlaceholder.swift:90-95`（compound）、`:96-103`（scene）
- 時刻の式は Renderer と一致している。Renderer は `child.renderImage(t: t - c.start + c.offset)`（`Renderer.swift:1021-1024`、`:1053-1056`）で、速度や逆再生は掛けない。走査側の `start - c.start + c.offset` と同じ。
- 問題は範囲の端。走査は `[start - c.start + c.offset, end - c.start + c.offset)` をそのまま子に渡している。親クリップの区間 `[c.start, c.start + c.duration)` との共通部分に絞っていない。
- Renderer は親クリップが有効な時刻（`Renderer.swift:210` の `t < c.start + c.duration`）でしか子を描かない。親の尺や scene の窓（offset 〜 offset+duration）の外にある子クリップは描かれない。
- 再現例：compound が `start=0, duration=5, offset=0`、子トラックに欠落素材のクリップ `start=8, duration=2`、書き出し範囲が `0〜20`。子の走査範囲は `0〜20` なので子クリップが検出される。実際はこのクリップは描かれず、書き出しは黒にならない。それなのに `missingMedia` で失敗する。
- scene でも同じ。scene の中身が窓より長いと窓の外の欠落素材で失敗する。`offset > 0` で窓の頭より前にある子は、変換後の `start` が `offset` を下回らないので問題ない。
- 直し方：再帰の前に `lo = max(start, c.start)`、`hi = min(end, c.start + c.duration)` で切る。`lo >= hi` なら何もしない。その上で子の範囲は `lo - c.start + c.offset` 〜 `hi - c.start + c.offset` にする。
- 前回の B1-1（見落とし）は解消した。ただし、この修正で逆向きの誤検出が入った。

### 2. M4-1 の新文面：短くした件だけのとき日本語が壊れる
- 場所：`Sources/MovieCutCore/Exporter.swift:255-262`
- `parts` に `"N 件を短く"` を入れ、最後に `"ました"` を付けている。`shortened > 0 && dropped == 0` だと「字幕の重なりを解消するため、2 件を短くました」になる（「し」が抜けている）。
- 「省き」＋「ました」は「省きました」で正しい。両方あるときの「短く、1 件を省きました」も文として成立する。壊れるのは「短く」で終わる場合だけ。
- 実際に最も起きやすいのは、重なりの典型例（短くなるだけ）の経路。
- 直し方：`"N 件を短くし"` と `"N 件を省き"` にして末尾に `"ました"` を付ける（「短くし、省きました」は不自然なので、末尾の語だけ別扱いにする）。または 2 パターンを文ごと書く。
- 数え方の整合は取れている。`shortened` と `dropped` を別々に出し、0 の側を出さない。これは `testCuesWithReportCountsDroppedCues` の前提（`shortened=0, dropped=1`）とも合う。前回の M4-1（数え方と文面の不一致）はこの点では解消した。

## 要確認
- **テストの検出能力**。上の 2 件はどのテストでも捕まらない。
  - `testMissingFileNamesRecursesIntoCompound`（`MissingMediaPlaceholderTests.swift`）は、compound が `start=2, duration=5, offset=0` で子が `1〜3` という 1 ケースだけ。親の範囲外の子（親の長さより後ろの子）や `offset != 0`、親より広い書き出し範囲のケースが無い。範囲を切らない実装でも通る。
  - 速度変更・逆再生の複合クリップのテストは無い。Renderer は速度を掛けないので、現行の式のままで正しい（テストが無いだけ）。
  - 循環と深さ制限のテストも無い（`stack.contains`／`stack.count < maxDepth` の分岐が未検証）。
  - M-4 の開示文は stderr に出すだけで、文面を検証するテストが無い。「短くました」が見つからなかった理由。文面を組み立てる処理を関数に切り出せばテストできる。
- **ImageSequenceExporter の統合テスト**（`ExportRangeTests.swift` の `testSequenceExportFailsWhenMediaIsMissing`）は妥当。`missingMedia` で失敗することと名前（`["gone.mp4"]`）を確認している。GIF／APNG／PngWav／本体 Exporter への統合テストは無い（コードは同じ 2 行なので優先度は低い）。
- **同名別パス**（`/a/x.png` と `/b/x.png`）は、パス単位で重複を除くため、表示は `x.png, x.png` と並ぶ。実害は軽微だが、どちらの欠落か判別できない。そのままでもよい。

## 問題なし
- **B1-2 GIF／APNG**（`GIFExporter.swift:91-93`、`APNGExporter.swift:67-69`）：`plan` と `guard` の後、出力ファイルや一時ファイルを作る前に置かれている。範囲の決め方（`range?.start ?? 0` 〜 `range?.end ?? project.endTime`）は PngWav／ImageSequence と同じ。`Exporter` 本体だけは `t0 + N / fpsValue`（`Exporter.swift:164`）で、フレーム数から決めている。フレーム数が切り上げ（ceil）なので末尾が最大 1 コマ分だけ長くなる。動画の経路では描かれる最後のコマに合わせているので、これでよい。
- **B1-3 文面と重複除去**（`MissingMediaPlaceholder.swift:70-76`、`Exporter.swift:37-41`）：`seen` の挿入結果で判定していて、出現順が保たれる。文面は先頭 5 件＋「ほか N 件」で、境界（ちょうど 5 件は「ほか」なし、6 件で「ほか 1 件」）も正しい。
- **B1-4 audio／voice 除外**（`MissingMediaPlaceholder.swift:83-84`）：`continue` で外してある。テスト `testMissingFileNamesSkipsAudioAndVoice` もある。`default` に落ちる他の種類（image／video／text など）は、`isMissing` が `src` の空を除外するので問題ない。音声欠落が無音になる件は台帳管理で了承。
- **循環・深さ制限**（`MissingMediaPlaceholder.swift:88-97`）：`stack.contains(c.id)`／`stack.count < CompoundEditing.maxDepth`、scene は `"scene:<id>"` キーと `SceneEditing.maxDepth` で、`Renderer.swift:1028`、`:1062-1063` と同じ条件。キーの形式も同じなので、複合とシーンが混ざった循環も同様に止まる。
- **隠しトラック・無効クリップ・境界**：`Renderer.swift:209-210` と同じ条件。境界は `c.start < end && c.start + c.duration > start` で、端で接するものは対象外（テストあり）。
- **M4-2**：標準エラーのみで GUI には届かない件は、方針どおり CLI 向けとして残し、GUI 表示を台帳に記録する対応で妥当。

## 優先度
1. 確定バグ 1（範囲の切り詰め）：書き出しが不当に失敗するので、修正と、親の範囲外の子・`offset != 0` を含むテストを追加する。
2. 確定バグ 2（「短くました」）：1 行の修正。文面の組み立てを関数にして、3 パターン（短くのみ／省きのみ／両方）をテストで固定する。
