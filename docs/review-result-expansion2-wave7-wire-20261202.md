# 第7波 配線ラウンド結果 — 2026-12-02(途中経過・随時更新)

ブランチ `feat/expansion2-wave7-20261202`。作業はサブエージェント不使用(本体が直接)。

## 全体テスト(`swift test`)
- **4327 件実行・スキップ10**(精査時の 4283 から +44。新規テストが実際に実行されていることを確認)。失敗は既知の AquesTalk 実機系 3 テストのほか、**DistributionGuardTests 1 件(私の変更が原因: `UserDefaults.standard` の直接使用)を検出 → `DataLocations.current.defaults` へ直して通過を確認**(その1件と関連テストのみ再実行。修正後の全体再実行はしていない)。
- 新規テスト: MixRoutingWiring 9／Wave7RenderWiring 5／HdrExportWiring 4／ScreenTextVision 2／PlanarTrackingVision 3／AUHostRender 6／AafExport 追加／Wave7WiringApp 4。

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

4. **平面トラッキング(項目4・平面)**: 隅ごとに周りの小窓を Vision の平行移動位置合わせ(`VisionMotionEstimator`)で測り、コマごとに連ねる(`PlanarTracking`)。
   描画は `FrameGeometry.cornerPin`(ホモグラフィの逆写像・CPU)で、四角形が使えない時刻・見失い以降は通常の描き方に戻る。UI は `TrackingSection`(平面に貼り付けて追従／消す)。座標は x右・y下・左上原点。
   - 方式の選定(実測): コマ全体のホモグラフィ位置合わせは合成の平行移動(16px)を約 4px と測り不正確、隅ごとの物体追跡(VNTrackObjectRequest)は隅を含む小領域で信頼度 0.2 前後となり追えなかったため不採用。
   - **近似・限界**: 隅の窓を 1 コマの間は平行移動とみなす。特徴の乏しい窓は見失い扱いで打ち切る。誤差はコマごとに積もる。**実写での精度は未確認**(合成の白い四角でのみ確認)。開始の四角形は画面中央の 40% 四方の固定(隅を指定する UI は未実装)。
   - 副産物の観察(既存コードは変更せず): `VisionRectTracker`(既存の物体追従)は最初のコマを Vision に見せないため、動きの測り始めが 1 コマ遅れる(実測: 3px/コマの動きで、最初の観測が開始矩形のまま)。今回の平面追従は別方式のため影響なし。
5. **OCR(項目5)**: `ScreenTextDetection.detect(in:t:languages:minConfidence:)` が `VNRecognizeTextRequest`(.accurate)を実走。矩形は左上原点の正規化へ反転、確信度の既定閾値 0.5、読む順は `sortedForReading(vertical:)`(縦書きは右の列から左へ)。
   UI: インスペクターの「画面内の文字を検出」(映像は 1 秒おき最大 30 コマ、画像は 1 コマ)・「文字をコピー／縦書きでコピー／結果を消す」。**実機で合成画像(英字)を実際に読めることをテストで確認**(初回はモデル読み込みで 25 秒ほどかかる)。日本語・縦書きの実読は未確認。
6. **AU の描画ホスト(項目6)**: `AUUnitInstance.prepareOffline/processStereo`(AudioUnitRender)＋`AUProcessor`＋`AUEffectProvider.processor(...)`。`AUHostAvailability.current` を `.renderAvailable` へ。ミックス段(クリップ・トラックFX・5.1)で `AudioMixer.chainProcessors` が VST3→AU の順で処理器を作る。開けない AU・形式非対応はバイパス(理由は標準エラーへ)。
   `AUUnitInstance` は破棄前に `AudioUnitUninitialize`(精査で修正済み)。再生キャッシュ鍵(`AudioCacheKey`・トラックの `ROUTING` 材料)へ `auCacheToken` を追加。
   **実在の Apple 純正 AUDelay で確認**: 開く・パラメータ一覧・設定値の読み書き・状態の保存→別インスタンスへ復元・壊れた状態を断る・ミックス経由で頭 0.25 秒が無音になる(=実処理)・未導入 AU はバイト一致のバイパス。
   **既存テストの意図的な更新**: `AudioUnitHostTests.testMixdownWithAUSlotIsByteIdentical`(配線前の「AU 指定でも音は変わらない」)を、開ける AU は処理される／開けない・無効はバイト一致、へ。`testProviderReturnsBypassForKnownPlugin` は `availability: .renderNotWired` を明示(配線前の仕様はそのまま残る)。動作の退行ではなく仕様変更。
   **未確認**: 耳での音確認、AU の UI(スロット追加・パラメータ編集の画面)は未実装(モデル・保存・処理のみ)。
7. **UI(項目7)**: 置換編集・3点編集(素材シートに「置換」「3点編集」ボタン。3点編集はプロジェクトのイン・アウトの範囲へ上書き)／ミキサーのバス・センド・出力先・色管理の既定・HDR(`TrackMixerSheet`)／クリップの補正(ショットマッチ・ローリングシャッター・レンズ)／平面追従／OCR／スコープパネル(メニュー)。
10. **AAF(項目10)**: 精査して OTIO と同じ物差しへ揃えた。
   - フレームレート: `project.frameRate.value`(OTIO と同じ。29.97 などの正規レート・範囲外は端へ丸める。30fps への独自の寄せは廃止し、丸めたときは注記)。
   - 落ちた要素の報告: `OtioExporter.droppedFeatureLabels(for:)` を共用(速度ランプ・逆再生・フリーズ／エフェクト／キーフレーム／トランジション／音声フェード／音声エフェクト／マスク／変形／グレーディング／手ぶれ／ダッキング／第7波の6属性ほか)。OTIO と AAF で同じクリップに同じ件数。漏れ・重複なし(テストで OTIO と突き合わせ)。
   - 速度つきの素材超過: 読む素材の長さ = タイムライン上の長さ × 速度で判定・切り詰め(従来は速度を無視していた確定バグ)。
   - 逆再生は OTIO と同じく 1 倍で書いて報告(`AafTimelineClip.reversed` は将来のバイナリ書き出し用に型だけ残す)。無効化・消音は AAF に印が無いので報告。
   - **バイナリの AAF 書き出し本体は「未実施」**(plan の JSON 出しまで)。Premiere／Resolve で開く確認も未実施。

## 未実施・未確認(明記。黙って落とさない)
- **項目4 の 3D トラッキングの Vision 計測(特徴点の検出・追跡 → カメラ姿勢・点群)は未実施。** 三角測量・姿勢の型までは第7波の仮コードにあるが、Vision には特徴点の対応づけ・基本行列・PnP がなく、自前の SfM が要る。品質を確認できない実装を入れるより、描画・UI とも未配線のままにした(`cameraTrack3D` は保存・往復のみ)。
- **トラックFX・オートメーションの編集 UI は未実装**(ミックス段への配線とテストは済み。値はプロジェクトファイルから読まれる)。AU スロットの編集 UI も未実装。スコープの種類の選択は常駐パネルの右上メニュー。
- サラウンド5.1(`mixdownSurround51`)へのバス・センド・トラックFXは未配線。トラックFXのノーマライズ・音程変更・VST3 遅れ補償は未対応。
- HDR は書き出しのみ(HEVC のみ。H.264/ProRes は SDR で書き、理由を標準エラーへ)。描画・合成の HDR 化はしていない(指示どおり)。書き出したファイルのトランスファー関数・原色のタグは確認済み(PQ/HLG/BT.2020)。**実際の見た目・HDR ディスプレイでの確認は未確認**。
- **新画面の目視確認は未実施**(ビルドが通ることとモデル操作のテストまで)。OCR の日本語・縦書き実読、実写での平面追従、実プラグインでの AU の耳確認、HDR の実機表示も未確認。
- **Windows 往復(copyUnknown)**: このリポジトリに Windows 側コードが無いため未確認。新キー一覧(統括の確認用): `mixerBuses`／`Track.outputBus`(Swift 側の名前は outputBusId、JSON キーは `outputBus`)／`busSends`／`trackFx`／`trackAutomation`／`colorSettings`／`hdrOutput`／`shotMatch`／`rollingShutter`／`lensCorrection`／`planarTrack`／`cameraTrack3D`／`screenText`。
- 「未設定なら書かない」の確認: UI のモデル操作(バス音量 1・パン 0・色空間 Rec.709・HDR SDR・補正の効かない値)は未設定へ戻す。`Wave7WiringAppTests` で、触らなければ `colorSettings`／`hdrOutput`／`mixerBuses` が JSON に現れないこと、Rec.709/SDR へ戻せば書かない状態へ戻ることを確認。

