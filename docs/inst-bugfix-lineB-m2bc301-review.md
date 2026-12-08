# 指示書：MovieCut バグチェック期間 修正ラインB M-2／BC3-01 修正の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の変更のうち、次だけを見てください：
- `git diff -- Sources/MovieCutCore/Exporter.swift Sources/MovieCutCore/BroadcastSubtitles.swift`
- テスト：`Tests/MovieCutCoreTests/ExporterTests.swift`（testExportLeavesNoTempFilesBehind）、`Tests/MovieCutCoreTests/BroadcastSubtitleTests.swift`（testSTLCommentBlockDoesNotMergeSubtitles）

## 背景と修正の内容
### M-2（中、ライン8）書き出しのたびに隠し一時ファイルが残る
書き出し先に「.moviecut-<UUID>.part.<ext>.sb-<ランダム>」（完成品とほぼ同サイズ）が残り削除されなかった（16回で14個以上）。原因は実測で確定：shouldOptimizeForNetworkUse=true の AVAssetWriter が書き終えた出力の隣に残すファイルで、Exporter は自分の .part しか消していなかった。修正：Exporter の defer で .part に加え、一時ファイル名（UUID つき）を接頭辞に持つ「<一時名>.sb-」ファイルも同じフォルダから消す（成功・失敗の両経路。成功時は AtomicReplace.place の後に defer が走る）。kill された場合は従来の .part と同様に残り得る。

### BC3-01（中、ライン3の Mac 側）EBU-STL 読み取りでコメントブロックがあると字幕が結合する
BroadcastSubtitles.swift の EBUSTLExporter.parse は、コメントブロック（CF=1）を continue で読み飛ばし、グルーピングは EBN（tti[3]、0xFF で flush）だけで字幕番号 SN（tti[1...2]）を見なかった。そのため字幕A（EBN=0）＋コメント（CF=1、EBN=0xFF）＋字幕B（EBN=0xFF）が1件「AAAABBBB」に結合した（Windows 実コードで再現済み・Mac も同一構造）。修正：SN が変わったら未完了分を flush する（pendingSN を追加し、flush でリセット）。コメントの EBN で flush する案は、同一字幕の継続ブロックがコメント後に来る場合に誤分割するため不採用とした。SN が常に同じ値のファイルでは従来どおりの動きになる。

## 統括側の確認済み事項
- M-2 回帰テスト合格。変異チェック済み：掃除を無効化すると「.moviecut-<UUID>.part.mp4.sb-…」が残ってテストが落ちる（ライン8の実測ファイル名と一致）。
- BC3-01 回帰テスト合格：字幕A＋コメント＋字幕B で2件「AAAA」「BBBB」に分かれ、同じ SN の継続ブロック（EBN 0→0xFF）は従来どおり結合する。
- 全体テスト合格（Core 4,422件・既知 AquesTalk 3件のみ／App 1,144件・失敗0／Pitch 5件）。

## 精査してほしい点
1. M-2：defer の掃除が成功経路（AtomicReplace.place 後）・失敗経路・キャンセル経路の全てで走るか。接頭辞の一致条件が他の書き出しや無関係なファイルを巻き込まないか（UUID を含む一時名であること）。フォルダ一覧の取得失敗時に書き出し自体へ影響しないか。
2. BC3-01：SN の読み方（tti[1] | tti[2]<<8）が EBU-STL の実ファイルの並びと合うか（少なくとも「変化の検出」として妥当か）。コメントブロックの SN を無視する判断（pendingSN は字幕ブロックでのみ更新）で誤分割・結合漏れが起きるケースがないか。字幕が空テキストで flush される場合の pendingSN リセット漏れがないか。
3. 回帰テストの妥当性と検出能力。

## テストについて
精査でテストを回す場合は対象を絞ること（例：`swift test --filter BroadcastSubtitleTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-m2bc301.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、M-2／BC3-01 ごとに判定し、各項目に根拠（ファイル名・行番号）を付けること。
