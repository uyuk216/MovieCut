# 指示書：MovieCut バグチェック期間 修正ラインB B-1／M-4／フレーキー対策の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の変更のうち、次だけを見てください：
- `git diff -- Sources/MovieCutCore/MissingMediaPlaceholder.swift Sources/MovieCutCore/Exporter.swift Sources/MovieCutCore/ExportRange.swift Sources/MovieCutCore/PngWavExporter.swift Sources/MovieCutCore/SubtitleEmbed.swift Tests/MovieCutCoreTests/CutoutFixTests.swift`
- テスト追加分：`Tests/MovieCutCoreTests/MissingMediaPlaceholderTests.swift`、`ExporterTests.swift`（testExportFailsWhenMediaIsMissing）、`SubtitleEmbedTests.swift`（testCuesWithReportCountsShortenedCues）

## 背景と修正の内容
### B-1（中、ライン8）素材が見つからないプロジェクトでも書き出しが「成功」し欠落区間が真っ黒になる
プレビューは Renderer の missingMediaPlaceholder=true で札を出すが、書き出しは旗が立たず欠落区間が無言で黒くなった。修正：書き出し前に MissingMediaPlaceholder.missingFileNames(in:from:to:) で「隠しトラック以外・無効化されていない・compound／scene 以外・範囲にかかる・src のファイルが無い」クリップを検出し、1件でもあれば ExportError.missingMedia([ファイル名]) で失敗させる。適用は Exporter.run（範囲は書き出し範囲）、ImageSequenceExporter.export、PngWavExporter.export（範囲は指定範囲または全体）。compound の中身の子クリップは対象外（レンダラーの札の条件と同じ割り切り）。

### M-4（低〜中、ライン8）字幕埋め込みで重なったキューが黙って切り詰められる
SubtitleEmbed.cues の重なり解消（前の件の終わりを次の開始に詰める／短すぎる件は落とす）が無言だった。修正：cuesWithReport(from:range:) を追加して短くなった件数（shortened）と落ちた件数（dropped）を返し、cues(from:range:) はそれへの委譲にした（結果は従来と同一）。範囲の端での切り詰めは数えない。Exporter は埋め込み時に shortened／dropped があれば標準エラーへ1行開示する（既存の書き出し通知と同じ流儀）。

### フレーキー対策（テストのみ、ライン6の監査依頼）
CutoutFixTests.testLargeImageWithBigHoleFinishesInBoundedTime の時間上限を 5秒→20秒に拡大し、上限の意味（固まり・フル解像度で埋め戻す退行の検出が目的で性能仕様ではない。単独実行は約4秒、全体実行の並行負荷で実時間が伸びて落ちていた）をコメントに明記した。画素の検証は不変。TimelineMediaTests には触っていない。

## 統括側の確認済み事項
- B-1：単体テスト2件（範囲内検出・範囲外除外・実在すれば除外／隠しトラックと無効化クリップの除外）と統合テスト1件（Exporter が missingMedia で失敗し出力ファイルが作られない）が合格。
- M-4：回帰テスト合格（ライン8の実測例 0.5–2.0／1.0–3.0／2.25–3.5 → 詰めた結果は従来どおりで shortened=2・dropped=0、重なり無しでは 0 件）。

## 精査してほしい点
1. B-1：missingFileNames の対象条件がレンダラーの描画条件（Renderer.drawFrame の isHidden／isDisabled／時刻の重なり）と一致するか。音声だけの書き出し経路（ExportPreset の .m4a 等）や FFmpegExport など、今回の適用範囲外で同じ問題が残る箇所の指摘。存在しない src を持つのが正常なクリップ種別（生成系・プラグイン系など）が誤検出されないか。
2. M-4：cuesWithReport の数え方が重なり解消の全経路（詰める・落とす・後続を丸ごと飛ばす）を漏れなく数えているか。委譲化で cues(from:range:) の結果が従来と完全一致するか。開示文の出し先（標準エラー）がアプリ利用時に実質伝わる経路として十分かへの意見。
3. フレーキー対策：20秒という上限が「フル解像度で埋め戻す退行」の検出力を損なっていないか（作業量の見積もりとあわせて）。テストの意図のコメントが実態と合っているか。
4. 回帰テストの妥当性と検出能力。

## テストについて
精査でテストを回す場合は対象を絞ること（例：`swift test --filter MissingMediaPlaceholderTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-b1m4.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、B-1／M-4／フレーキー対策ごとに判定し、各項目に根拠（ファイル名・行番号）を付けること。
