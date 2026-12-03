# 精査結果：修正ラインB BC4-10（ステム書き出しの原子置換え）

対象：未コミット変更 `StemExport.swift` / `Wave6StemExportTests.swift`（基点 68d9608）。コードは変更していない。
実行：`swift test --filter Wave6StemExportTests` → 5件すべて成功。

## 結論
- 本体の修正：**問題なし**（BC4-10 を塞いでいる）。
- 回帰テスト `testFailedConversionKeepsExistingStem`：**要確認**（修正前の実装でもこの失敗経路では既存ファイルが消えないため、バグを検出できない）。

## 確定バグ（修正に問題あり）
なし。

## 要確認

### R1. `testFailedConversionKeepsExistingStem` は旧実装の BC4-10 を再現していない
- テストは「モノラル入力」で失敗させている（Wave6StemExportTests.swift 付近、`channels: 1`）。
- `convertToWav16`（PngWavExporter.swift:228〜）の失敗順序は次のとおり。
  1. `AVAudioFile(forReading:)`
  2. `guard channelCount == 2, Float32`（モノラルはここで throw）
  3. `checkWavFrameCount`
  4. その後ではじめて `try? removeItem(at: output)`（既存削除）→ `createFile` → 書き込み
- モノラル入力は 2 で throw し、既存削除（4）に届かない。旧実装（最終パスへ直接変換）でも既存ステムは無傷。
- つまりこのテストは旧実装でも通る。しかも `convertAndPlace` は新規ヘルパなので、旧コードではそもそもコンパイルできず、「修正前に失敗する」ことを確かめられない。
- 実際に BC4-10 が起きるのは、削除の後で失敗する場合（`fh.write` のディスク満杯、`inFile.read` の読み取りエラー、書き込み中のキャンセルや終了など）。
- 提案：`convertToWav16` を差し込めるようにするか、書き込み途中で失敗する入力・環境を作って、`.part` 経路で既存が残ることを確かめる。難しければ、テストのコメントに「`.part` 後始末と既存保持の確認であり、旧実装の再現ではない」と書くだけでもよい。
- ただしテストは、次の点を保証している：入力検査で落ちる経路でも `.part` が残らず既存が残る、という挙動（修正後の仕様確認としては有効）。

### R2. 複数レイヤーの途中失敗での新旧混在（修正範囲外・情報）
- `exportStems`（StemExport.swift の for ループ）はステムを 1 本ずつ置き換える。レイヤー 2 本目で失敗すると、1 本目は新、2 本目以降は旧のまま混在する。
- 各ファイルは壊れない（BC4-10 の本題は解決済み）。フォルダ単位のトランザクションは今回の目的外。必要なら別件で。

## 問題なし（確認した範囲と根拠）

### 1. BC4-10 を塞いでいるか
- `convertAndPlace`（StemExport.swift:61〜72）：`.part` へ変換 → `AtomicReplace.place` → 失敗時は `try? removeItem(part)` して再 throw。
- `convertToWav16` が throw する位置（読み込み失敗、チャンネル不一致、フレーム数超過、`FileHandle` 作成失敗、`write`／`read` 失敗）はすべて `part` に対する処理。最終 `output` には一切触れない。`defer` で fh は閉じられ、catch で `part` を削除する。
- `AtomicReplace.place`（AtomicReplace.swift）：
  - 既存あり → `replaceItemAt`。失敗時は既存がそのまま残る（Foundation の保証）。`part` は呼び出し側 catch で削除。
  - 既存なし → `moveItem`。失敗しても出力先に何も無いだけで、`part` は catch で削除。
  - 成功時は `part` が消えるため、catch は走らない。
- `.part` は出力と同じフォルダ（同一ボリューム）なので、置換えは原子的。
- プロセス強制終了（kill 等）の場合は `.part` が残り得る。これは PngWav 側も同じで、同等の限界。

### 2. PngWav の F-5 実装との流儀
- PngWavExporter.swift:155〜164 と同じ形：同フォルダ `.moviecut-<UUID>.wav.part` → `convertToWav16` → `AtomicReplace.place` → 失敗時 `try? removeItem` して再 throw。名前の付け方も同一。
- 違い：PngWav 側は `wavPartURL` / `wavCreated` の状態変数とキャンセル確認を持つ。ステム側は一括の同期処理でキャンセル機構が無いため不要。問題にならない。

### 3. 正常系の挙動
- 出力ファイル名（`<name>.wav`）、内容（同じ `convertToWav16` が書く）、戻り値 `Stem`（`file: wav`、`duration`）は従来と同一。
- エラー型：変換失敗は従来どおり `ExportError.audioReadFailed` 等が素通しで伝わる（再 throw）。`AtomicReplace.place` の失敗は Foundation のエラーがそのまま出る（旧実装では置換え自体が無かったので、新たに起こり得る失敗経路。他の書き出し経路と同じ扱い）。
- 進捗コールバックは `exportStems` に無く、変化なし。
- 既存あり再書き出しは、旧は削除→作成、新は `replaceItemAt`。内容は新しいものに置き換わる（`testReExportReplacesStemWithoutPartLeftovers` で確認）。ファイル属性（作成日等）の扱いは `replaceItemAt` に依存するが、実用上の差はない。

### 4. 回帰テスト（もう一方）
- `testReExportReplacesStemWithoutPartLeftovers`：正常な再書き出しで内容置換え（ピーク < 0.2）と `.part` 残りなしを確認。正常系の確認として妥当。旧実装でも通るが、置換え経路の回帰防止としては有効。
- テスト前提「モノラル入力で変換が失敗する」自体は正しい（`channelCount == 2` の guard）。ただし R1 のとおり、削除前の失敗である点が問題。

### 5. 変更範囲外への影響
- `convertToWav16` の呼び出し元は `PngWavExporter.swift:157`（F-5 対策済み）と `StemExport.swift:67`（今回）のみ。`grep` で確認。
- `convertAndPlace` は `static`（internal）で、呼ぶのは `exportStems` とテストのみ。公開 API の変更なし。
- StemExport の他の関数（`fileBaseName` 等）は無変更。差分は上記ヘルパの追加と呼び出し 1 行のみ。
