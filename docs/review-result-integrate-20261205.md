# 統合差分レビュー結果 (510d8c5..40b0cbf / integrate/20261205-mac-b006)

レビュー日: 2026-12-05 / 読み取り専用(コード変更なし)。diff と関係コードを直接読んで判定。
実行したテスト: `swift test --filter "ForeignProjectImportTests|EdlImportTests|ExoImportTests"` → 27件すべて成功。
**未実行**: MovieCutTests(アプリ側: DocumentTypeTests / ForeignFormatDocumentTests / メニュー網羅テスト)。アプリターゲットのビルドが重いため。実行は末尾「再開手順」参照。

## 判定サマリ

| # | 観点 | 判定 |
|---|------|------|
| 1 | 競合解消(AppMenu / AppCommands / Interchange) | 問題なし |
| 2a | 3経路の一貫性(開く/ドロップ/読み込みコマンド) | 要確認(2件) |
| 2b | 保存が .mcpjc のみ・他社形式へ書き戻さない | 問題なし(UI挙動は要確認1件) |
| 3 | 既存4形式と .mcpjc/.ymproj への副作用 | 要確認(2件) |
| 4 | テストの妥当性・検出能力 | 要確認(穴あり) |

確定バグは無し。

## 1. 競合解消 — 問題なし
- `MenuCommand` に `importYmmp, importEdl, importExo` が1回ずつ(AppMenu.swift:10)。重複・欠けなし。
- `AppMenuSpec.ymmpImport/edlImport/exoImport` が定義(AppMenu.swift:131-141 付近)され、閉じ括弧も正しい(ビルド済みテスト対象に含まれコンパイル通過)。
- `all()` に `otioImport(s), ymmpImport(s), edlImport(s), exoImport(s)` が1回ずつ(AppMenu.swift:1847)。fcp/prproj の import は `file(s)` 側(775行)に既存。
- ハンドラ `.importYmmp/.importEdl/.importExo` が各1回(AppMenu.swift:1909-1911)、実体 `chooseAndImportYmmp/Edl/Exo` が各1回(ProjectModel+Interchange.swift:165,193,220)。
- AppCommands.swift:64-70 に4項目(otio/ymmp/edl/exo)が並ぶ。重複なし。
- ProjectModel+Interchange.swift: fcp/prproj/otio/ymmp の4パネルは `importForeignProject(at:)` へ集約、edl/exo は直接 Importer を呼ぶ。両側の関数が残っており重複定義なし。

## 2a. 3経路の一貫性 — 要確認
- 「開く」: `readableContentTypes` に `.xml/.prproj/.otio/.ymmp/.edl/.exo`(ProjectDocument.swift:43)、`ForeignProjectFormat(contentType:)` が6種を網羅(同:28-36)。EDL/.exo も通る。
- ドロップ: ContentView.swift:141-186 は `detect(fileExtension:)` を使うため EDL/.exo も同じ扱い。
- 読み込みコマンド: edl/exo は専用パネル。
- **[要確認-A] 「開く」経路は baseDirectory が nil**: `importData(...)` は `OtioImporter.parse(data:baseDirectory: nil)`(ForeignProjectImport.swift:551)。パネル/ドロップ(`importFile` → `OtioImporter.read`)は url の親フォルダを渡す(OtioInterchange.swift:376-379, 627)。このため **相対パスのメディアを含む .otio を「開く」で開くと素材が解決されず、パネル経由と結果が変わる**。ReadConfiguration に URL が無いのが原因。→ 開いた後に `model.fileURL` が入ってから再解決するか、仕様として許容するか判断が必要。
- **[要確認-B] 「ドロップ」で .xml を無条件に取り込み扱い**: ContentView.swift:144 で拡張子 .xml のドロップは常に FCP XML 取り込み(現プロジェクトを置換、Undo可)。FCP XML 以外の .xml を素材のつもりで落とすと置換→エラーダイアログ。また他社形式と素材を同時に落とすと、置換後に素材が追加される(同:150-156、置換と addMedia が別Taskで順序依存)。タイムライン上のドロップ(TimelineView.swift:2033)は `isDroppableMedia` で弾くので他社形式は無視され、経路間で挙動が非対称(エラーではないが一貫しない)。
- EDL のテキストデコード: `importData` と `EdlImporter.read` は同じ utf8→isoLatin1 フォールバックで一致(ForeignProjectImport.swift:557 / EdlImport.swift:104-106)。問題なし。

## 2b. 保存の制限 — 問題なし(1件要確認)
- `writableContentTypes == [.mcpjc]`(ProjectDocument.swift:44)。`snapshot(contentType:)` が他社形式 UTType なら例外で拒否(同:82-85)。.ymproj も従来どおり書き戻し対象外。
- Info.plist の書類タイプは全て `Viewer`/`Alternate`(make-app.sh)。
- **[要確認-C] 他社形式から開いた書類で ⌘S した時の UI 挙動**: NSDocument の fileType が xml 等のまま保存要求→ `snapshot` が例外→エラーダイアログのみで「別名で保存」に誘導されるか未確認。ファイルを壊さない点は担保されているが、SwiftUI DocumentGroup が非書き込み型の書類をどう扱うか実機確認が必要。また autosave-in-place が走る場合に毎回エラーが出ないかも併せて確認。

## 3. 既存動作への副作用 — 要確認(2件)
- .mcpjc/.ymproj: `ForeignProjectFormat(contentType:)` は `.ymproj` に nil を返す(等値比較のみ、ProjectDocument.swift:28-36)ため従来の `decodeMigrating` 経路のまま(同:68以降)。問題なし。
- 従来4形式の import パネルは `importForeignProject` へ置換。`guard !isLocked`、`applyRoot`、レポート表示は従来と同等。表示名・アクション名は `importReportTitle/importActionName` で従来文字列と一致(ProjectModel+Interchange.swift 末尾)。
- **[要確認-D] LS 登録の副作用**: make-app.sh で `public.xml` に Viewer/Alternate を宣言。Finder で全 XML の「このアプリで開く」候補になる(Alternate なので既定にはならない)。許容なら問題なし。
- **[要確認-E] 他社形式で開いた書類は未編集扱い**: 変換結果を持つのに dirty でないため、編集せず閉じると保存確認が出ず変換結果が失われる。仕様判断。
- 新規 `onMain { model.pendingImportReport }`→ ContentView.swift:160 の `presentPendingImportReportIfNeeded()` で1回だけ表示。.mcpjc では nil で何も起きない。問題なし。

## 4. テスト — 要確認(検出能力の穴)
- 妥当な点: `detect` の大文字小文字/不明拡張子、6形式の `importData`、異常系(非xmeml・YMM3形式・未対応拡張子)、`Report.hasLoss/summaryLines`、`DocumentTypeTests` で readable 順序・writable 不在、`snapshot` が6形式を拒否。統合前のコードは `.edl/.exo` 等の型が無くコンパイル不能 → 新規テストは統合前で必ず落ちる(検出能力あり)。
- 穴1: `importFile` の EDL/.exo/fcpXML/otio 経路が未テスト(ymmp/prproj のみ、ForeignProjectImportTests.swift `testImportFileYmmpAndPrproj`)。`importFile` の `switch` の配線ミスは検出できない。
- 穴2: `ProjectDocument(contentType:data:)` の実開封テストは .prproj のみ(ForeignFormatDocumentTests.swift)。EDL/.exo/.otio/.ymmp/.xml の `ForeignProjectFormat(contentType:)` マッピング自体のテストが無い(UTType 取り違えを検出できない)。
- 穴3: AppMenu 側(`all()` に新3項目が入っているか、ショートカット重複なし)を直接見るテストは差分に無い。既存の網羅テストがあれば通る可能性はあるが未実行のため確認できていない。
- 穴4: 「開く」の otio 相対パス(要確認-A)を検出するテストなし。

## 再開手順
1. アプリ側テストを絞って実行: `swift test --filter "DocumentTypeTests|ForeignFormatDocumentTests"`(時間がかかる場合は `MenuTests` 系を別途)。
2. 実機: 他社形式(.xml/.edl/.exo)を「開く」→⌘S の挙動(要確認-C)、相対パス .otio を「開く」(要確認-A)。
3. 修正するなら優先は A(baseDirectory)、テストの穴1・2。
