# BC11 バッチE reviewfix 結果

## 対応
- **BC11-45**: `moviecut-cli` の `--crop`(main.swift の1箇所のみ)を、有限かつ 0...1 の範囲に限定。範囲外は `fail` で exit 1。
- **BC11-35**: `SharedPresetSection.keepingSelection(_:in:)` を追加。取り込み後、現在の選択が一覧に残っていれば維持、無ければ先頭、一覧が空なら現状維持。
- **BC11-30**:
  - (a) `SettingsWindowController.show()` が既存ウィンドウを再表示する際に `didReshowNotification` を post。`SettingsView` が `.onReceive` で `refreshTools()` を呼ぶ(初回は従来の `.task`。二重実行しても無害)。
  - (b) `refreshTools()` に `LibraryReloadGate` による世代管理(最新世代以外の結果は捨てる)。
  - (c) `tools == nil` の間、Whisper の実行ファイル／モデル／VAD 行は「確認しています…」を表示し、large-v3 ダウンロードボタンも出さない。
  - 再表示の配線(View/ウィンドウ)は単体テスト困難のため上記コード上の配線のみ。実機の画面確認はしていない。

## テスト
- `swift test --filter BC11BatchETests`: 24件、失敗0(追加2件: 選択維持、探索世代管理)。
- BC11-45 実地(パーツPNGを置いた一時リグ、`--sheet a`): `1e300` → exit 1 / `nan` → exit 1 / `-0.5` → exit 1 / `0.1,0.1,0.5,0.5` → exit 0(書き出し成功)。

## 残したもの
- **BC11-17**: 直さない判断。懸念は操作感のみ(同梱素材の初回展開中の進行表示なし、走査中に古い一覧の行を選ぶと選択が宙に浮く)。以前の「固まる」より悪化しておらず、世代管理で古い結果の上書きは解消済み。進行表示は将来課題。
- その他(21/22/23/29/31/36/37/39〜44)は問題なしのため触っていない。push はしていない。
