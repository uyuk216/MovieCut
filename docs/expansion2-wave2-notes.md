# 第2波 実装メモ(2026-12-01)

ブランチ feat/expansion2-wave2-20261201。6件すべて実装済み(1件ずつコミット)。

| 項目 | 内容 |
|---|---|
| 1 | リフレーム・被写体追跡は、開始時のクリップ(追跡は元の映像と追従するクリップの両方)と適用時を `==` で比べ、違えば結果を捨てて理由を出す。フィラーは `scanFillers` で探した時点のクリップを `fillerScannedClip` に持ち、`cutFillers` 時に違えば切らず状態欄に理由を出す(スキャンを経ない直接呼びは従来どおり) |
| 2 | `AutomationExport.run` に `pluginEffectProviders` / `vst3Provider` を任意引数で追加。MovieCutIntents・ScriptCommands から `AppServices` の提供元を渡す |
| 3 | 試聴は `AudioAudition.trackMix` で本番ミックスでのトラックゲイン(複合内は掛け算済み)を求め、`AudioMixer.mixdownDetailed(trackMixOverride:)` に渡す。入れ子のゲインは単一トラックの音量・パンでは表せないため、トラックへ写さず上書きにした |
| 4 | `Img2WebPComposer.arguments` には相対名を渡し、img2webp のカレントを `frames/` にした。コマ数の上限は決めていない(必要なら別途。約 7,000 コマ超でも引数長の問題は無くなったが、長尺のコマ展開によるディスク使用量は未対策) |
| 5 | 終了ハンドラで `ErrorTail.drain`(ハンドラを外してから読み切り)。GIF・APNG は `export` の先頭で `validFPS` を検証し、範囲外は `ExportError.invalidSize` で弾く(新しいエラー種別は足していない) |
| 6 | `sequentials` の鍵を `"<素材>|exact:<値>"` に。`WaveformCache.waveform(url:)` は作成中タスクを鍵で共有 |

## 全体テスト(swift test、Core＋App)
- 4054 件実行、10 件スキップ、失敗 4 アサーション(3 テスト)。
- 失敗はすべて既知の AquesTalk 実機系: `AquesTalkPluginTests.testRealPlayerMatchesElectronReference`、`AquesTalkSpeedTests.testRealPlayerSpeedNilMatchesElectronReference`(2 アサーション)、`RealEngineTests.testAquesTalkReimuMatchesElectronReference`。
- それ以外の失敗は無し。

## 補足
- 項目6の `sequentials` 鍵は、専用テストは足していない(`RenderAssets` の書き出しモード内部で、観測できる差が fallback 経路に限るため)。ビルドと既存の書き出しテストで確認。

## 第2波修正(2026-12-01、チェック結果を受けて)
- 項目1: `Img2WebPArgumentLengthTests` を `FFmpegRunnerTests` の外のトップレベルに出し、余分な `}` を削除。`swift test --filter Img2WebPArgumentLength` で 1 件実行を確認(以前は 0 件)。
- 項目2: `fillerScannedClip` を `cutFillers` 成功後と、`showFillerSheet` が false になったとき(`didSet`)に nil へ戻す。テスト `testScannedClipIsClearedAfterCutAndWhenSheetCloses` を追加。
- 項目3: テストは追加しなかった。鍵の exact の違いで観測できる差は、デコーダ失敗時の fallback(`generatorFrame` の exact)に限られ、テストから fallback を安定して起こせないため。
- 全体テスト(Core＋App): 4054 件実行、10 件スキップ、失敗 4 アサーション(3 テスト)。失敗は既知の AquesTalk 実機系のみ(`AquesTalkPluginTests.testRealPlayerMatchesElectronReference`、`AquesTalkSpeedTests.testRealPlayerSpeedNilMatchesElectronReference`(2)、`RealEngineTests.testAquesTalkReimuMatchesElectronReference`)。
- 件数について: 項目4のテスト実行開始(+1)と項目2のテスト(+1)が入っているが、全体の合計は第2波本体の記録と同じ 4054 だった。第2波本体の記録時点からの内訳差は未確認。
