# 指示書：MovieCut バグチェック期間 修正ラインB BC4-09／BC4-11／BC4-12 修正の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204）の変更のうち、次だけを見てください：
- `git diff -- Sources/MovieCutCore/MixerBus.swift Sources/MovieCutCore/ExportRange.swift Sources/MovieCutCore/PngWavExporter.swift Sources/MovieCutCore/EdlExport.swift`
- テスト：`Tests/MovieCutCoreTests/MixerBusTests.swift`、`ExportRangeTests.swift`、`EdlExportTests.swift` の追加分

## 背景と修正の内容
### BC4-09（中〜低）MixerBus.id／BusSend.busId が型違い JSON で退避されず往復でバス参照が壊れる
MixerBus の decode は gain／pan／level／preFader の型違いだけを extra へ退避して書き戻す作法だったが、id／name／busId は対象外で、数値等の id は初期値 newId() に化けて保存のたびにバス ID が変わった。修正：id／name／busId も退避対象に加え、encode では extra に生値があるキーはプロパティ値を重ねて書かない（gain／pan の条件分岐と同じ形）。Track 側 outputBusId には同型の退避が既にある。

### BC4-11（低）連番画像書き出しで書き込み失敗したコマの途中ファイルが掃除されない
ImageSequenceExporter と PngWavExporter は、失敗時の掃除が「成功したファイル一覧（written）」だけを対象にしていたが、StillExporter.writeImage は最終名へ直接書くため、書き込みに失敗したコマの途中ファイルが written 未登録で残った。修正：両経路とも written.append(name) を書き込みの前へ移動（成功時の Result の中身・順序は不変）。

### BC4-12（低）EdlExport のリール名衝突回避が99件で打ち切られる
reelName(for:used:) は末尾連番 2...99 が全て使用済みだと衝突した元の名前をそのまま返した。修正：候補が使われている間は連番を増やし続けるループに書き換え（suffix の桁数に応じて prefix を詰める規則は維持。2...99 の候補列は従来と同一になる）。

## 統括側の確認済み事項
- 回帰テスト：MixerBusTests.testTypeMismatchedBusIdIsPreservedVerbatim（数値 id=123／busId=42 が往復で数値のまま・文字列 id は従来往復）、ExportRangeTests.testSequenceFailureCleansUpFailedFrameToo（2コマ目の保存先にフォルダを置いて失敗させ、書き出し先が空になる）、EdlExportTests.testReelNamesStayUniqueBeyond100Collisions（先頭8文字が同一の素材150本で全て一意・8文字以内）。いずれも合格。
- 全体テスト合格（Core 4,422件・既知 AquesTalk 3件のみ／App 1,144件・失敗0／Pitch 5件）。

## 精査してほしい点
1. BC4-09：退避した生値とプロパティ値の二重書きが encode の全経路で起きないか（extra の反復と個別 encode の順序・重複キーの扱い）。id が欠けている JSON（キー自体が無い場合）に退避が誤発動しないか（l.value が nil のとき）。
2. BC4-11：written を前に移したことで、成功時の Result.files や進捗・キャンセル経路（isCancelled での cleanup）に変化が無いか。PngWav 側の WAV 書き出し失敗時の掃除範囲と矛盾しないか。
3. BC4-12：ループ書き換えで 2...99 の候補列・採用結果が従来と完全一致するか。suffix が8桁を超える極端なケースの扱い（prefix が空になる等）が壊れないか。
4. 回帰テストの妥当性と検出能力。

## テストについて
精査でテストを回す場合は対象を絞ること（例：`swift test --filter MixerBusTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-bc4091112.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、BC4-09／11／12 ごとに判定し、各項目に根拠（ファイル名・行番号）を付けること。
