# 精査結果：修正ラインB BC4-09／BC4-11／BC4-12

対象: bugfix-mac-core-1204 の未コミット差分（MixerBus / ExportRange / PngWavExporter / EdlExport とそのテスト）。コードは変更していない。
絞ったテスト（`swift test --filter "EdlExportTests|MixerBusTests|ExportRangeTests/testSequenceFailure"`）を実行して確認した。

## 総括

| 項目 | 実装の判定 | テストの判定 |
|---|---|---|
| BC4-09 | 問題なし | 問題なし |
| BC4-11 | 問題なし（軽微な要確認1件） | 問題なし |
| BC4-12 | 問題なし | **確定バグ（テストが一度も実行されない）** |

## 確定バグ

### [BC4-12 テスト] 回帰テストが testReelNames の途中に入り込み、実行されていない
- `Tests/MovieCutCoreTests/EdlExportTests.swift:103-114`
  - `testReelNames()` の本体の途中（l.102 の `"AX2"` のアサーションの直後）に、`testReelNamesStayUniqueBeyond100Collisions` が挿入された。
  - 直前の関数の閉じ括弧が無いため、Swift ではローカル関数として解釈され、コンパイルは通る。ただし呼び出されないので、テストとして登録されない。
  - `testReelNames` に続くはずの `var fresh…`（l.115〜）は元のテストに残ったままで、そのまま動いている。
- 実行で確認した。`EdlExportTests` は 12 件実行されたが、`testReelNamesStayUniqueBeyond100Collisions` は一覧に出ない。実行ログに出るのは `testReelNames` だけ。
- 統括側の「いずれも合格」は、このテストが走っていない状態での合格。BC4-12 の回帰テストは実質ゼロ。
- 修正案: l.102 の直後に `    }` を足し、新テストを独立した関数にする。l.115〜117 の `var fresh`〜`for (_, reel) in used` は元のテストの末尾なので、元の関数側に戻す。具体的には、新テストを `testReelNames` の閉じ括弧の後ろ（l.118 の後）へ移す。

## 要確認

### [BC4-11] cleanup が、書き込みに失敗したコマ名の既存ファイルも消す
- `Sources/MovieCutCore/ExportRange.swift:209-217`
  - `written.append(name)` が書き込み前になったので、`cleanup()`（l.205）は失敗したコマ名のファイルを無条件で削除する。
  - 出力先に同名の既存ファイル（前回の書き出し結果など）があり、上書きに失敗した場合、その既存ファイルも消える。
  - ただし、成功済みのコマは元々、同名の既存ファイルを上書きしてから cleanup で消していた。失敗コマだけが特別に悪化するわけではない。
  - 「前回の結果を守る」方針（`PngWavExporter.swift` l.172 付近のコメント）と厳密には整合しない。許容するかの判断をお願いしたい。

## 問題なし

### BC4-09（MixerBus.id／BusSend.busId）
1. **二重書きは起きない。**
   - encode は `extra` を反復したあと、`extra["id"] == nil` のときだけプロパティ値を書く（`MixerBus.swift:73-75`、`BusSend` は l.127）。
   - id / name / busId は `knownKeys` に入っているので、`Lenient.extra()`（`JSONValue.swift:65-70`）には入らない。`extra` に id が入るのは、init の退避ループ（l.60-62）経由のときだけ。したがって `extra` の反復と個別 encode で同じキーが重複することはない。
   - gain / pan は従来どおり `!= nil` のとき `extra` 側をスキップする。
2. **キー自体が無い JSON で退避が誤発動しない。**
   - `l.value(key)` は `decodeIfPresent` が nil を返すので、`if let raw` に入らず `extra` は空のまま（`JSONValue.swift:49-52`）。
   - この場合は従来どおり、初期値の newId() を書く。
   - 値が null のときも `decodeIfPresent` は nil を返すので同様。この扱いは従来と同じ。
3. **文字列の id は従来どおり往復する**（idOK が true なので `extra` には入らない）。
4. **残る注意点（バグではない）。**
   - 数値 id のバスを `extra["id"]` を持ったまま、コードから `id` を書き換えると、その変更は保存されない。現状 `MixerBus.id` を後から代入する経路は見当たらなかった。
5. **テスト。** `MixerBusTests.swift:55-75` の `testTypeMismatchedBusIdIsPreservedVerbatim` は、数値 id と busId が数値のまま往復すること、文字列 id が従来どおり往復することを見ており、実際に走って合格した。検出力あり。
   - 欠点: 「id キー欠落で誤発動しない」と「name の型違い」は未検証。必須ではない。

### BC4-11（連番画像書き出しの途中ファイル掃除）
1. **Result の中身・順序・進捗・キャンセルは変わらない。**
   - `written` に名前が入る位置が書き込みの前になっただけ。成功時は全コマ分が同じ順で入る。
   - キャンセル確認（`ExportRange.swift:207`）は append の前にあるので、キャンセルされたコマは入らない。
   - `progress` の呼び出しは従来どおり、書き込み成功後。
2. **PngWav 側の掃除範囲と矛盾しない。**
   - `PngWavExporter.swift:127-135` も同様に append を前へ移した。
   - cleanup は `written`・`wavPartURL`・`wavCreated` を別々に扱う（l.113-117）。WAV 関連は append の位置と独立なので影響しない。
3. **テスト。** `ExportRangeTests.swift:204-221` は 2 コマ目の保存先にフォルダを置いて失敗させ、書き出し先が空になることを見る。実際に走って合格した。旧実装なら同名フォルダが残るので検出力あり。
   - PngWav 側の失敗コマ掃除には専用テストが無い（ImageSequence のみ）。
4. **範囲外の差分が混ざっている。**
   - 同じ差分に、指示書の「修正の内容」に無い `missingMedia` の事前チェック（B-1）が入っている（`ExportRange.swift:192-194`、`PngWavExporter.swift:100-102`）。
   - `Exporter.swift:159` と同じ形で、既存の `missingFileNames` を呼ぶだけ。BC4-11 のコミットに混ぜず、B-1 側へ分けた方がよい。

### BC4-12（EdlExport のリール名）
1. **2...99 の候補列は従来と同一。**
   - 旧: `prefix(8 - suffix.count) + suffix`、n=2...99。
   - 新: n=2 から同じ式で候補を作り、使用済みの間だけ n を進める（`EdlExport.swift:124-133`）。
   - suffix は 1〜2 桁なので prefix の長さも同じ。最初に未使用だった候補を採用する点も同じ。
2. **100 以降は連番が続き、一意になる。**
   - 3 桁以降は prefix を詰める。例: `ABCDE100`。
   - 衝突しなければループに入らず、base のまま。
3. **極端なケース。**
   - suffix が 8 桁になる n=10,000,000 で prefix は空になる。`max(0, …)` があるので、負の値でクラッシュしない。
   - 9 桁以上は 8 文字を超えるが、そこに達する前提（約 1,000 万件の衝突）は非現実的。
4. **ループは必ず終わる。** `used` は有限で、n が増えるたびに新しい候補になる。
5. 実装は問題なし。ただし、テストが走らない点は上の「確定バグ」を参照。
