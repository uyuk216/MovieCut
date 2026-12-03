# 機能拡張 第2波・第1波 実装メモ(2026-12-01)

## 実装した5件(コミット順)
1. A-7 前景インスタンス矩形の上下逆: `ForegroundCutout` を `boundingRectUpright` へ差し替え。旧 `boundingRect(ofMask:)` は呼び出しが無くなったので削除。
   テスト側の `grayImage`・`sampler` が二重に上下反転していて旧関数の誤りを隠していたため、両方を正しい向きへ直し、下寄り・上寄りの回帰テストを追加。
   `VisionForegroundInstanceDetector` 自体は実機の Vision が要るため単体テスト未追加(矩形計算の向きは `boundingRectUpright` のテストで担保)。
2. N-2 型違いキーの退避: mediaFingerprints/mediaHints/proxyLinks/proxyAssets/mediaPool/markers/rangeIn/rangeOut/subtitleY を `extra` へ退避。
   往復テスト追加、旧挙動を固定していた特性化テスト2件を更新。
3. 保存時 64MiB 検査: `InputLimits.checkProjectSizeForSave`(読み側と同じ `maxProjectBytes`)。`Project.save` と `ProjectDocument.snapshot` で使用。
   自動保存の写し(復旧用・上限96MiB)には適用していない。
4. B03 上書き: `AtomicReplace.place`(既存があれば `replaceItemAt`)へ FFmpegExport/GIF/APNG/ImageSequence/PngWav を置換。
   `Exporter` は同じフォルダの一時ファイルへ書き、最後に入れ替える(失敗・キャンセルで消すのは一時ファイルだけ)。
5. B-4(2) 復旧フラグ: `fileWrapper` 成功時に `documentDidSave()` でフラグを下げる。前倒し記録(1)には触れていない。

## 全体テスト(Core+App, `swift test`)
4049件、失敗4アサーション。すべて既知の AquesTalk 実機系3件
(AquesTalkPluginTests.testRealPlayerMatchesElectronReference / AquesTalkSpeedTests.testRealPlayerSpeedNilMatchesElectronReference(2) / RealEngineTests.testAquesTalkReimuMatchesElectronReference)。それ以外の失敗なし。

## 備考
- 作業開始時、`.build` のリンク先ディレクトリが無く swift が失敗したため作成した(`.build` は未追跡のまま)。
- 仕様判断が要る項目は無かった。

## 第1波修正(2026-12-01、Opus チェックを受けて)
- 項目1 復旧フラグ: `fileWrapper` で「書く中身を作った」時点では下げず、保存先のファイルの中身が写しと一致したのを確かめてから `documentDidSave()` を呼ぶ(`confirmSavedToDisk`。書き込みの完了が遅れる場合に備え 0.5 秒おき最大6回見直す)。書き込み失敗では下がらない。テスト `testRestoredFlagLowersOnlyWhenDiskMatchesSnapshot` を追加。
- 項目2 Exporter: writer 作成後のどの失敗でも一時ファイルだけ消す(`defer`)。
- 項目3 AudioExporter(.m4a): 同じフォルダの一時ファイルへ書き、最後に `AtomicReplace` で置く。失敗・キャンセルでは一時ファイルだけ消す。
- 項目4 `docs/オブジェクトマスク.md` の旧 `boundingRect(ofMask:)` の記述を「修正済み」に訂正。
- 今回触らなかった(一時ファイル用途か未確認): `AudioMixer.swift:634/902`、`AIImage.swift:78`、`MediaPackage.swift:111`。
- 全体テスト(`swift test`、Core＋App): 4049件、失敗4アサーション。すべて AquesTalk 実機系3件(AquesTalkPluginTests.testRealPlayerMatchesElectronReference / AquesTalkSpeedTests.testRealPlayerSpeedNilMatchesElectronReference(2) / RealEngineTests.testAquesTalkReimuMatchesElectronReference)で既知。
- 注意: 上書き書き出しのキャンセルで既存が残る統合テストは、実エンコードが要るため追加していない。

## 第1波仕上げ(2026-12-01、再チェックの要確認2・4)
- `confirmSavedToDisk` の先頭に `guard restoredFromRecovery else { return }` を追加。復元した書類以外では保存のたびに保存先を読まない(動作は変わらない)。
- モデル経由のテストを2件追加(`fileURL` あり): 古い中身では見直しの上限でもフラグが下がらない / 一致する中身ならフラグが下がる。
- 全体テスト(`swift test`): Core 4049件(失敗4アサーション)＋App 1103件(失敗0)。失敗はすべて既知の AquesTalk 実機系3件(AquesTalkPluginTests.testRealPlayerMatchesElectronReference / AquesTalkSpeedTests.testRealPlayerSpeedNilMatchesElectronReference(2) / RealEngineTests.testAquesTalkReimuMatchesElectronReference)。
