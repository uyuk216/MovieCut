# 指示書：MovieCut 修正ラインB B-1／M-4 再精査（確定指摘への対応の確認）

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 前回の精査結果（docs/review-result-bugfix-lineB-b1m4.md）の確定・要確認事項
- B1-1（確定）：compound／scene の中身の子クリップが検出されず、プレビュー（子 Renderer に札の旗が引き継がれる）と不整合。「札の条件と同じ」という説明も実態と違う。
- B1-2（確定・範囲外指摘）：GIF／APNG 書き出し経路が未適用。
- B1-3（確定・軽微）：失敗の開示文に重複・無制限のファイル名が出る。
- B1-4（要確認）：audio／voice の欠落も失敗にしてしまう（ミュートされた音声でも失敗する疑い。音声だけの書き出し経路とは不整合）。
- M4-1（確定・軽微）：開示文「N 件を短くしました（うち M 件は…）」が数え方（shortened と dropped は別々）と合わない。
- M4-2（要確認）：開示が標準エラーのみで GUI では届かない可能性 → 統括側は「CLI 向けとして残し、GUI 表示は別課題として台帳に記録」で対応（コード変更なし）。
- テスト不足の指摘：compound 検出、区間の境界、連番／PNG+WAV の統合、M-4 の dropped>0 経路。

## 統括側の対応
- B1-1：missingFileNames を再帰化。compound は Clip.tracks、scene は Project.scenes（sceneId で解決）を、子の時間軸（親時刻 − start + offset）へ変換して走査。循環・深さは Renderer と同じく CompoundEditing.maxDepth／SceneEditing.maxDepth とスタックで制限。コメントも実態に合わせて修正。
- B1-2：GIFExporter／APNGExporter の export にも同じ検出を追加（範囲は他経路と同じ決め方）。
- B1-3：missingFileNames は素材パス単位で重複を除く。ExportError.missingMedia の文面は先頭5件＋「ほか N 件」に制限。
- B1-4：audio／voice を検出対象から外した（映像が黒くなる問題ではないこと、聞こえるかはミックス側の可聴判定で決まることを、missingFileNames のコメントに明記）。音声欠落が無音になる問題自体は別件として台帳に記録する。
- M4-1：文面を「字幕の重なりを解消するため、N 件を短く、M 件を省きました」の形に変更（0件の側は出さない）。
- テスト追加：compound／scene の再帰検出、境界（範囲の端で接するクリップは対象外）、audio／voice 除外、重複除去、ImageSequenceExporter の統合（missingMedia で失敗）、SubtitleEmbed の dropped=1 経路。全て合格済み。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の差分のうち：
- `Sources/MovieCutCore/MissingMediaPlaceholder.swift`、`Exporter.swift`（missingMedia の文面と字幕開示文）、`GIFExporter.swift`、`APNGExporter.swift`
- テスト：`MissingMediaPlaceholderTests.swift`、`ExportRangeTests.swift`（testSequenceExportFailsWhenMediaIsMissing）、`SubtitleEmbedTests.swift`（testCuesWithReportCountsDroppedCues）

## 精査してほしい点
1. 再帰走査の正確さ：子の時間軸変換（offset の符号・範囲の変換）が Renderer の sceneFrame／compoundFrame の時刻計算と一致するか。速度変更・逆再生の複合クリップで検出範囲がずれ、誤検出（描かれない子で失敗）や見落としが起きないか。循環・深さ制限が Renderer と同じ振る舞いか。
2. B1-3 の文面制限と重複除去の実装（順序保持・同名別パスの扱い）。
3. GIF／APNG への追加位置（plan の前後・範囲の決め方）が他経路と揃っているか。
4. M4-1 の新文面が shortened／dropped の意味と合っているか（片方だけ 0 の場合の文面含む）。
5. 追加テストの妥当性と検出能力。

## テストについて
精査でテストを回す場合は対象を絞ること（例：`swift test --filter MissingMediaPlaceholderTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-b1m4-rereview.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、B-1／M-4 ごとに判定し、前回の各指摘が解消したかどうかを明記してください。各項目に根拠（ファイル名・行番号）を付けること。
