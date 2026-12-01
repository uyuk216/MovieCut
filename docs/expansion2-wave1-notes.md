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
