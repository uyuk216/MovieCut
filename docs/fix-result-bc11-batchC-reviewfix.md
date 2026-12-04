# BC11 バッチC reviewfix 結果（2026-12-04）

ブランチ `bugfix-mac-bc11-1204`。push はしていない。

## 対応
1. **BC11-05**: `ReferenceFileStatusRow` に `scenePhase` が active になったときの再確定を追加（`refreshTick` で `.task(id:)` を取り直す）。パス変化トリガーは維持。パス変化時のみ `status = nil` に戻し、前面復帰では表示を保つ（ちらつき防止）。`.task` は `Color.clear` から HStack 本体へ移し、余白の懸念を解消。回帰テスト `testSamePathContentChangeIsPickedUpOnRecheck`（同パスで cube を壊すと ok→invalid）。画面側の scenePhase 配線は自動テスト不可のため目視確認の対象（`InspectorView.swift` の `.onChange(of: scenePhase)`）。未目視。
2. **BC11-07**: `ThumbnailMakerPreviewInput` に `bg` を追加。テスト `testPreviewInputChangesWithBackground`。
3. **テストの質**:
   - 07: `renderThumbnailMakerPreview` にテスト用プローブ `renderThreadProbe` を追加し、実描画スレッドを検証（無関係な `Task.detached` 測定は削除）。
   - 04: 本番入口を `buildPackageInBackground` に切り出して `saveAsPackage` から使い、`buildPackage` 内のプローブ `packageThreadProbe` で実行スレッドを検証。

## テスト
`swift test --filter BC11`: 45 件 / 失敗 0。

## 残したもの
- BC11-09 の終了時待ち、BC11-04/06 の本体: 指示どおり変更なし。
- 04 の `saveAsPackage` 内の NSOpenPanel 経路自体は自動テストしていない（`buildPackageInBackground` までを検証）。
- プローブ用の `nonisolated(unsafe) static var` はテスト用で、本番では nil。
