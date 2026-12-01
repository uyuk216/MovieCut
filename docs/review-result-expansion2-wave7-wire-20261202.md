# 第7波 配線ラウンド結果 — 2026-12-02(途中経過・随時更新)

ブランチ `feat/expansion2-wave7-20261202`。作業はサブエージェント不使用(本体が直接)。

## 配線済み(コミット済み・テスト通過)
1. **ミックス段(項目1)**: `AudioMixer.mixdownDetailed` に `MixRouting` を追加。バス・センド(ポスト/プリ)・トラックFX・オートメーション(置き換え)を配線。
   - ルーティングが無いレイヤーは従来の道そのまま(ビット同一)。試聴(`trackMixOverride`)では使わない。
   - 出力先なし/空/未知 id はマスター直行、センドは未知バスを落とす。最上位のレイヤー音量・パンはレイヤーごとの後段で1回だけ掛ける(二重掛けなし)。
   - 再生キャッシュ鍵(`AudioCacheKey`)に `ROUTING` 材料を、ルーティングがあるときだけ追加。
   - **未対応(明記)**: サラウンド5.1 書き出し(`mixdownSurround51`)へは未配線／トラックFXのノーマライズ・音程変更・VST3 遅れ補償は未対応。
   - テスト: `MixRoutingWiringTests` 9件。
2. **スコープ常駐パネル(項目2)**: `ScopePanelStrip`(画面下)＋メニュー「表示 ▸ スコープパネル」(チェック式・アプリ設定)。`ScopeRefreshGate` で間引き、停止中のシーク・プロジェクト変更で `invalidate()`。
3. **描画(項目3)**:
   - 色管理: クリップ指定→プロジェクト既定→Rec.709 の優先順位で `Renderer.resolvedEffects` へ(作業空間は Rec.709 固定のまま)。
   - ショットマッチ: 隣のクリップの統計へ `ColorTransfer` で寄せる(`ResolvedClipEffect.shotMatch`)。
   - ローリングシャッター(前コマとの Vision 動き推定)・レンズ歪み補正: `FrameGeometry`(CPU 写像)を `drawClipContent` の手ぶれ補正の直後へ。
   - HDR: HEVC のみ、`HdrFrameConverter` で BT.2020 PQ/HLG 10bit(ARGB2101010)へ変換して書き出し。H.264/ProRes は SDR で書き、理由を標準エラーへ。
   - テスト: `Wave7RenderWiringTests` 4件、`HdrExportWiringTests` 4件(実書き出しして色タグを確認)。

## 未実施(この時点)
- 項目4(Vision 計測: 平面・3D トラッキング)／項目5(OCR 実走)／項目6(AU 描画ホスト)／項目7(各 UI)／項目8(AAF 精査)／全体テスト。
