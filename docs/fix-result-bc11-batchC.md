# BC11 バッチC 修正結果

ブランチ: bugfix-mac-bc11-1204(push なし)。全件を本体が直接実装。

| ID | コミット | 変更ファイル | 追加テスト |
|---|---|---|---|
| BC11-04 | 0b24dcd | ProjectModel+Media.swift(`buildPackage` 切り出し、saveAsPackage を背景実行+busy表示+エラー経路維持) | BC11PackageBackgroundTests(2) |
| BC11-05 | 「BC11-05」コミット | InspectorView.swift(`ReferenceFileStatusRow` + `.task(id: path)` で背景確定。未確定中は赤字・エラー文を出さない) | BC11ReferenceStatusTests(2) |
| BC11-06 | 「BC11-06」コミット | ProjectModel+ThumbnailCandidates.swift(`runThumbnailCandidateExport` を静的化し Task.detached で実行、busy表示、結果をメインで反映。同期版は残置) | BC11ThumbnailBackgroundTests(2) |
| BC11-07 | 「BC11-07」コミット | ProjectModel+ThumbnailMaker.swift / ThumbnailMakerSheet.swift(プレビューは `.task(id: 入力)`+120ms待ちで最後の入力だけ背景描画し @State 保持。書き出し側 exportMadeThumbnail も同型だったので背景化) | BC11ThumbnailMakerBackgroundTests(4) |
| BC11-09 | 「BC11-09」コミット | ProjectModel+Recovery.swift(削除を recoveryQueue.async 化。終了時は DispatchGroup で待つ)、MovieCutApp.swift、StabilityTests.swift(削除が非同期になったため2件の待ち合わせを追加) | BC11RecoveryRemovalTests(2) |

## 補足
- BC11-09: 同一直列キューなので「削除後に書き込みが後着して残る」競合はない。メインを待たせない代わりに、アプリ終了直後に削除が間に合わない恐れがあったので `applicationWillTerminate` で最大5秒待つようにした。
- BC11-06/07 は同期版(`exportThumbnailCandidates` / `exportMadeThumbnail` / `thumbnailMakerPreview`)を既存テスト用に残し、UI経路だけ背景版に切り替えた。
- PseudoCameraSheet.swift は触っていない。push していない。

## テスト実行(対象のみ)
- `swift test --filter BC11PackageBackgroundTests` → 2件合格
- `swift test --filter BC11ReferenceStatusTests` → 2件合格
- `swift test --filter "BC11ThumbnailBackgroundTests|ThumbnailCandidatesAppTests"` → 4件合格
- `swift test --filter "BC11Thumbnail|ThumbnailMakerAppTests"` → 10件合格
- `swift test --filter "BC11RecoveryRemovalTests|AutosaveBackgroundTests|AutosaveRecovery|AutosaveRecoveryAppTests"` → 14件合格(StabilityTests 修正後)
- 全体テストは未実施(統括が実施)。

## 残したもの
なし(5件すべて対応)。実機での目視確認(固まらないこと)は未実施。
