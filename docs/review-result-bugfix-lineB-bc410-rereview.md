# BC4-10 再精査結果(R1 対応の差分)

対象: 未コミット変更(`Sources/MovieCutCore/StemExport.swift`、`Tests/MovieCutCoreTests/Wave6StemExportTests.swift`)。読み取りのみ。テストは未実行(統括側の結果を前提)。

## 確定バグ
なし。

## 要確認
なし。

## 問題なし

### 1. 差し替え口の追加で本体の挙動・公開範囲は変わっていない
- `convertAndPlace` は `static`(アクセス修飾なし=internal)で、公開 API は増えていない(`StemExport.swift:64`)。テストは `@testable` 前提で呼べる。
- `exportStems` 側の変更は 1 行(`:53`)で、`convertToWav16` の直接呼び出しを `convertAndPlace(input:output:)` に替えただけ。`convert` の既定値は `{ try WavFileWriter.convertToWav16(input: $0, output: $1) }`(`:65`)で、従来の呼び出しと同じ。唯一の呼び出し元(`:53`)は既定値を使う。
- 成功時の流れは `.part` へ変換 → `AtomicReplace.place`(`AtomicReplace.swift:8-14`)。既存ありなら `replaceItemAt`、無ければ `moveItem`。成功すれば `.part` は消える。
- 失敗時は `catch` で `.part` を消して再 throw(`:70-73`)。変換の失敗でも `place` の失敗でも、最終パスの既存ステムには触れない。`place` は失敗時に `part` を消さない仕様(`AtomicReplace.swift:7`)だが、ここで後始末している。
- `.part` は出力先と同じフォルダに置く(`:66-67`)ので、同一ボリュームでの原子的置換が成り立つ。ファイル名は UUID 付きで衝突しない。拡張子が `.wav.part` でも、`convertToWav16` は出力先を `FileHandle` で直接開くだけなので影響しない(`PngWavExporter.swift:238-240`)。

### 2. 新テスト `testMidWriteFailureKeepsExistingStem` は BC4-10 の失敗経路を再現している。R1 は解消
- 旧実装の問題は、`convertToWav16` が入力検査の後に `removeItem(at: output)` で出力先を消し(`PngWavExporter.swift:233-240`)、その後の書き込みで失敗すると既存ステムが失われること。
- 新テストの差し替え変換器は、渡された出力先(.part)に 4 バイトを書いてから `audioReadFailed` を投げる(テスト 109-112 行付近)。旧実装(最終パスへ直接変換)なら、この動きで既存ステムが 4 バイトの途中ファイルに置き換わる。統括側の変異チェック結果とも整合する。
- 検証内容は妥当。既存ステムのバイト列が `sentinel` と一致すること、`.part` を含むファイルが残らないことを見ている。`.part` は先頭ドット付きの隠しファイルだが、`contentsOfDirectory` は既定で隠しファイルも返すので、残骸があれば検出できる。
- 既存のモノラルテストは入力検査で落ちる経路(削除の前)であることをコメントで明記済み(「役割の明記」は適切)。単体では旧実装でも通るが、補助的な位置づけとして問題ない。
- 正常系の `testReExportReplacesStemWithoutPartLeftovers`(既存ありの再書き出しで置換され、.part が残らない)も、`replaceItemAt` 経路を実際に通す点で有用。

### 3. その他の気づき(軽微・対応任意)
- `StemExport.swift:58` の `convertAndPlace` 直前に空行が 2 つ連続している(`}` の後と doc コメントの前)。見た目だけの話。
- 差し替え変換器のクロージャ型が `(URL, URL) throws -> Void` で引数ラベルが無いため、input/output の順序取り違えはコンパイラで検出できない。テスト専用の口なので許容範囲。
- `place` 失敗(`replaceItemAt` 自体の失敗)を再現するテストは無い。ただし該当経路は `catch` の後始末が共通で、リスクは低い。
