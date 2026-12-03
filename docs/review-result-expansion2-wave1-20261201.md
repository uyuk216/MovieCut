# 機能拡張 第2波・第1波 レビュー結果(2026-12-01)

- 対象: `git diff 45ce399..b839b84`(ec33057 / 7c4df8d / d73bd3a / 08c47af / ec9682b / b839b84)
- 方法: 差分と関係するコード(呼び出し元・読み込み側・保存経路・テスト)を直接読んで確認。コードは変更していない。
- テスト実行: `swift test --filter 'ObjectMaskTests|AtomicReplaceTests|ProjectTests|ProjectGoldenRoundTripTests|StabilityTests'` → Core 57件すべて成功(App 側の StabilityTests はこのフィルタでは走らなかったため、実装メモの全体テスト結果に頼っている)。

## 確定バグ

### 1. 復旧フラグが「保存成功」ではなく「保存データを作った時点」で下がる(項目5)
- 該当: `Sources/MovieCut/ProjectDocument.swift:68-73`(`fileWrapper(snapshot:configuration:)` の中の `DispatchQueue.main.async { model.documentDidSave() ... }`)
- 起きること: `fileWrapper` は FileWrapper を返す**前**に呼ばれ、ディスクへの書き込みはその後で NSDocument が行う。`documentDidSave()` は書き込み結果に関係なく必ず予約されるので、書き込みが失敗しても(ディスク満杯・書き込み権限なし・保存先のボリュームが外れたなど)フラグが下がる。
  - 復元した書類で、まだ編集していないもの(`isDocumentEdited == false`)は、`edited` が `restoredFromRecovery` だけで決まる(`ProjectModel+Recovery.swift:83-85`)。フラグが下がると、次の周期で `AutosaveRecovery.shouldRemove` によって写しが消える。保存に失敗した書類は無題のまま中身がメモリにしかなく、その後クラッシュすると**復元した内容を失う**。
  - 指示書の観点5(「保存失敗で誤って下げないか」)の条件に当てはまる。起きるのは書き込み失敗時だけだが、コードの流れとしては確実に起きる。
- 直し方の案: 成功が分かる場所で下げる。たとえば
  - (a) 書類側(NSDocument の `save(to:ofType:for:completionHandler:)` の完了で error == nil のとき、または `updateChangeCount(.changeCleared)` / `fileModificationDate` の変化を見て下げる)、
  - (b) 少なくとも `main.async` の中で `model.fileURL` が保存先を指し、そのファイルの更新日時が今回の保存より新しいことを確かめてから下げる。
  - 同じブロックの `RecentProjectsController.record`・`ProjectVersionRecorder.record` も同じく「成功前」に走っている(これは以前からの動作)。
- テスト: 追加の `testSaveLowersRestoredFlagSoRecoveryFileIsRemoved` は `documentDidSave()` を直接呼ぶだけで、`fileWrapper` からの呼び出しや保存失敗の経路は確かめていない。

## 要確認

1. **別名保存以外の「書類を書く」操作でもフラグが下がる可能性**(項目5)
   `fileWrapper` は「複製」(ファイル ▸ 複製)や「書き出し(Save To)」のように、元の書類を保存しない操作でも呼ばれうる。そのとき、元の書類(復元した無題の書類)のフラグが下がり、写しが消える。SwiftUI の DocumentGroup で実際にこの経路を通るかは実機で確認が要る。
2. **`replaceItemAt` で出力ファイルの属性が「古いファイルのもの」になる**(項目4)
   `FileManager.replaceItemAt(_:withItemAt:)` は既定のオプションでは、元のファイルの作成日・アクセス権・Finder のラベル/タグ・Spotlight コメントなどを新しいファイルへ引き継ぐ。以前(消してから移動)は新しいファイルの属性だった。上書き書き出しで作成日が古いまま、元が読み取り専用ならアクセス権も引き継ぐなど、見た目の違いが出る。データ消失ではないので、意図どおりか判断が要る(新しい属性にするなら `.usingNewMetadataOnly`)。
3. **音声だけの書き出し(.m4a)が「消してから書く」のまま**(項目4の同型の残り)
   `Sources/MovieCutCore/ExportPreset.swift:234`(`AudioExporter`)は、`Exporter` の修正前と同じく、既存の出力先を先に消してから AVAssetWriter で直接書く。失敗・キャンセル時(`:295,:299,:305`)にも出力先を消すので、上書きの失敗で既存の .m4a を失う。棚卸し(audit2 B03)の対象には挙がっていないので、今回の範囲外かどうかの判断が要る。ほかに `AudioMixer.swift:634/902`、`AIImage.swift:78`、`MediaPackage.swift:111` も先に消す形(用途が一時ファイルかどうかは未確認)。
4. **Exporter の一時ファイルが残りうる経路**(項目4)
   `Exporter.run` で AVAssetWriter を作った後、`canAdd` の失敗・音声読み込みの失敗・`startWriting()` の失敗(`Exporter.swift:217 以降の throw`)では一時ファイル(`.moviecut-<UUID>.part.<ext>`)を消していない。`startWriting` 前ならまだファイルはできていないはずだが、`startWriting` が途中で失敗したときに隠しファイルが出力先のフォルダに残る可能性がある。既存ファイルは残るので害は小さい(以前はこの経路で既存ファイルが先に消えていた)。
5. **退避した値が古いまま書き戻される**(項目2)
   たとえば型違いの `rangeIn` が extra へ退避された書類で、ユーザーが範囲を設定してから解除すると(`rangeIn == nil`)、extra の古い不正値がまた書かれる。`markers`・`mediaPool` なども「空にした」ときに古い不正値が戻る。読み込み時はまた退避されるだけなので害は無く、既存の退避キー(`targetTrackId`・`multicams` など)と同じ動作。型付きの値がある場合は、`encode` で extra の後に同じキーを書くので型付きの値が勝つ(既存と同じ前提)。仕様として受け入れるかだけ確認。
6. **大きすぎるときの保存エラーの出方**(項目3)
   `ProjectDocument.snapshot` で投げるので、自動保存(その場で保存)のたびに同じエラーが出る可能性がある。表示の頻度・文言(「プロジェクトファイル」が大きすぎる、で利用者が原因を分かるか)は実機で確認したい。`SystemReport.swift:108` は検査なしで書く(診断用の写しなので問題ないと思われる)。

## 観点ごとの確認結果

### 1. 保存形式の互換(N-2) — 問題なし(要確認5のみ)
- 正常な値: 型付きで読めた値は今まで通り。退避はすべて `型付きの値が空/nil` のときだけで、正常な値の読み書きは変わらない(`ok` のケースをテストで確認)。
- 空の値: `{}`・`[]` は条件で除外されるので、空のキーが増えて書かれることは無い(従来とバイト一致)。`null` は `decodeIfPresent` が nil を返すので退避されない(`raw != .null` は念のための条件で、動作は同じ)。
- 往復の恒等性: extra は `encode` の最初に書かれるので、そのまま次の読み込みで再び退避される。p1→p2→p3 の extra 一致をテストで確認。
- 退避リスト: 指示書の9キーがすべて入っている。重複退避なし(各キー1回)。既知キー(`knownKeys`)のうち型付きで退避の無いものは width/height/fps/bg/codec/container/voicevoxUrl/aquestalkCommand/characters/tracks/formatVersion で、これらは既定値に戻る設計(今回の範囲外)。

### 2. A-7 の向き — 問題なし
- `boundingRectUpright` は反転せずにビットマップへ描き、1行目 = 画像の上端として読む。CGBitmapContext の標準の動作どおりで正しい。
- 旧 `boundingRect(ofMask:)` の呼び出しは Sources・Tests ともに残っていない(grep で確認。残っているのは docs の記述だけ。`docs/オブジェクトマスク.md:88-89` の「既知の問題」の記述は古くなったので、ついでに直すとよい)。
- テスト画像: `grayImage` はバッファへ左上原点で直接書き、そのまま `makeImage` → 表示どおりの画像。`sampler` も反転なし → 1行目 = 上端。以前は両方が反転していて互いに打ち消していた。
- 向きに敏感な `testSeedMaskVerticalOrientation`(上半分が白い種マスク → キャンバスの上が残る)は、正しい向きの画像と反転しない読み取りで通っているので、描画側も正しい向きであることを裏付ける。新しい下寄り/上寄りのテストは旧関数なら失敗する内容で、不具合を捉えている。
- 残り: `VisionForegroundInstanceDetector` 自体のテストは無い(実機の Vision が要る)。差し替えは1行で、同じ関数を人物側(`ForegroundCutout.swift:147`)も使っているので、リスクは小さい。

### 3. 64MiB 検査 — 問題なし(要確認6)
- 上限: 読み側 `Project.decode` は `data.count <= InputLimits.maxProjectBytes`、`load` も同じ定数。保存側も同じ定数・同じ比較(`<=`)・同じ単位(バイト)。ちょうど上限は通り、+1 で拒否するテストがある。
- 位置: エンコードの後・書き込みの前。`Project.save` は `.atomic` 書き込みの前に投げるので既存ファイルは壊れない(テストで確認)。`ProjectDocument.snapshot` で投げれば NSDocument は書き込みに進まない。
- 「保存できても開けないファイル」: 書類の読み込みは `decodeMigrating` 経由(移行で中身が増えるのは読んだ後)なので、保存した大きさ=読む大きさ。作られない。
- 自動保存の写し(96MiB)に適用しない判断: 妥当。写しは封筒(Entry)の大きさの上限で、中の `project` は復元時に `Project.decode` で 64MiB の上限がかかる(`ProjectModel+Recovery.swift:44`)。写しを書けなくすると、保存できない大きさの書類の編集がクラッシュで丸ごと失われるので、写しは残す方がよい。
- `Project.save` を使う他の経路(テンプレート保存・パッケージ書き出し・CLI)も同じ検査を通るようになった。いずれも「開けないファイルを作らない」方向の変化で、問題ない。

### 4. B03 の置き換え — 問題なし(要確認2・3・4)
- `place` は出力先があれば `replaceItemAt`、無ければ `moveItem`。`replaceItemAt` は失敗時に元のファイルを残す(テスト `testFailureKeepsExistingFile`)。
- 一時ファイルの場所: FFmpeg/GIF/APNG/連番/WAV は以前から出力先と同じフォルダ。Exporter も同じフォルダに `.moviecut-<UUID>.part.<ext>` を作るようになった(同じボリュームなので入れ替えができる)。AVAssetWriter には `fileType` を明示しているので、拡張子が `.part.mp4` でも問題ない。アプリはサンドボックスではない(entitlements なし)ので、同じフォルダへの書き込みは可能。
- 後始末: Exporter のキャンセル・失敗・`finishWriting` 失敗・置き換え失敗では一時ファイルだけを消す。最終の出力先には触らない。呼び出し側(`ExportPreset.swift:162`)も失敗時に出力先を消していない。FFmpeg の中間ファイル(Exporter で書く)も一時フォルダの中で同じように動く。
- PngWav: `wavCreated` の意味(置き換えが済んだら「この回の WAV」として cleanup で消す)は以前と同じ。
- 出力先の属性: 要確認2を参照(古いファイルの属性を引き継ぐ)。

### 5. 復旧フラグ — 確定バグ1(要確認1)
- 「保存成功後」になっていない(fileWrapper の時点で予約される)。
- 自動保存: SwiftUI の書類はその場で自動保存するので、名前のある書類の自動保存は本当の保存であり、下げてよい。無題の書類の自動保存(Autosave Information へ書く)でも下がるが、無題で編集済みの書類は `isDocumentEdited` が真のままなので、写しは消えない。
- 別名保存: 新しい場所への本当の保存なので、下げてよい。

### 6. 既存動作の不変性 — 問題なし(要確認2・5)
- 見た目: A-7 の矩形の向きが正しくなる(意図した変化)。それ以外の描画は変更なし。
- 保存ファイル: 正常なプロジェクトでは出力のバイト列は変わらない(golden 往復テスト通過)。変わるのは型違いのキーが残るようになった点(意図した変化)と、64MiB 超が保存できなくなった点(意図した変化)。
- 書き出し: 既存ファイルの属性の引き継ぎ(要確認2)だけが、目に見える違い。

### 7. テストの網羅 — おおむね良い
- A-7: 下寄り/上寄りのテストは旧関数なら失敗する。良い。
- N-2: 9キーの退避と往復、正常値が退避されないことを確認。良い。特性化テスト2件を新しい動作へ更新したのも妥当(1件は名前も変えた)。
- 64MiB: 境界(ちょうど/+1)と既存ファイルが残ることを確認。良い。`ProjectDocument.snapshot` 経由のテストは無い。
- B03: `AtomicReplace` 単体だけ。各書き出し経路で「置き換えに失敗したら既存が残る」「キャンセルで既存が残る」テストは無い(特に Exporter は経路が変わったので、上書き書き出しのキャンセルで既存が残るテストがあると良い)。
- 項目5: `documentDidSave()` を直接呼ぶだけで、`fileWrapper` との配線や保存失敗の経路を捉えていない(確定バグ1を見逃している)。
