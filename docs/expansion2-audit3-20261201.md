# 棚卸し3(候補H):他ソフト対比(YMM4 以外)

調査日 2026-12-01 / ブランチ audit/expansion2-20261201(起点 10bafc5)/ **コードは変更していない(読み取りのみ)**。

## 0. 調査の範囲と限界(先に読む)

- 読んだ資料:`docs/機能調査/Movie Cutとの突き合わせ.md`(2026-10-31 版)、`docs/ROADMAP.md`、`docs/機能調査/動画編集機能 全一覧.md` の見出し(1000 件の全文は読んでいない。指示書の重点カテゴリに沿って絞った)、各機能ドキュメント(ペンマスク・マルチカムクリップ・トラックミキサー・エッセンシャルサウンド・カラーマネジメント・反響除去・カメラとモーショントラッキング・オブジェクトマスク・素材メタデータ・MOGRT 風テンプレート・プロキシ・スライド編集と J/L カット ほか)。
- **VM 側資料 `~/workspace/moviecut-research/premiere-pro-report.md` は Mac から読めなかった**(`~/workspace/moviecut-research` が存在しない)。タイトルだけ記録。docs 内の各文書が引いている `premiere-inventory.md` も同様に未読。
- 「過去の突き合わせ」(10/31)は**大きく古い**。当時「未実装」だった次の項目は、いまは実装済み(根拠は各節):マルチカム、ロール/スリップ/スライド/リップルトリム、プロキシ、ネスト(複合クリップ)、カラーホイール/カーブ/HSL、LUT、クロマキー、スコープ、ノイズゲート/リミッター、ダッキング、ノイズ除去、手ぶれ補正、光学フロー補間、速度ランプ、書き出しキュー、範囲書き出し、SRT/VTT、自動字幕、メディア管理、J/L カットなど。以後、現行コードの判定を優先した。
- 判定はコードの存在・配線(メニュー/インスペクタ→モデル→Renderer/AudioMixer/Exporter)・テストの有無で行った。**アプリは起動していない**ので、実機の見た目・操作感・実素材での精度は全項目「未確認」(docs 側も多くが「実機未確認」と自己申告している)。
- 文字まわり(TextStyle/文字描画経路)は指示どおり「対象外(文字まわり)」とだけ記録(モーションタイトル、文字アニメ、縦書き、3D 押し出し文字、カラオケ字幕の見た目、MOGRT 内の文字など)。
- 判定:**使える**=UI・描画/書き出し・テストが揃う/**半端**=一部欠ける/**無い**=該当コードなし(grep と配線確認の範囲)。

## 1. 機能別の判定

規模感:小=数日 / 中=1〜2週 / 大=それ以上(実装前の目安)。

### 1.1 編集

| 機能(出どころ) | 判定 | 根拠 | 不足点 | 規模 |
|---|---|---|---|---|
| マルチカム編集(Premiere/Resolve) | 使える | `Multicam.swift`・`MulticamClip.swift`・`MulticamSheets.swift`・`ProjectModel+Multicam.swift`、メニュー「マルチカメラを作る…/切替…/再生位置からアングル N」。音の相互相関で同期(`AudioSyncEditing` 再利用)。テスト `MulticamTests`・`MulticamClipTests`・`MulticamHiddenAngleTests` | **全アングル同時プレビュー(マルチビュー)が無い**(`docs/マルチカムクリップ.md:36` が未対応と明記)。実カメラでの同期精度・再生しながらキー切替は未確認 | 大 |
| プロキシ編集(Premiere/Resolve) | 使える | `ProxyStore/ProxyAssets/ProxyWorkflow`、メニュー「プロキシを作成/管理…/プロキシで編集/取り込み時に自動作成」、テスト 8 本。書き出しは常に原本(設計) | 540p 固定?(解像度選択は未確認)。Metal 描画は未対応(ROADMAP C-4) | 小 |
| ネスト/サブシーケンス(Premiere/Resolve) | 使える | 複合クリップ(`Compound.swift`・`CompoundScope.swift`、メニュー 5 項目、中の編集・パンくず)+「シーン」(`SceneNesting`・`SceneListSheet`、シーンで分割/選択からシーン作成) | 複合クリップ自体の速度・逆再生・トリム(ROADMAP 2026-11-07) | 中 |
| ロール/スリップ/スライド/リップルトリム | 使える | `ClipRollSlip.swift`(roll/slip/slide)、`ClipRippleTrim.swift`、`TimelineView`(⌥/⌥⇧/⌘ ドラッグ)、メニュー、テスト各 1〜2 本 | ロール/スリップ中の吸着なし。実機のマウス操作は未確認 | 小 |
| マーカー(全般) | 使える | `Markers.swift`、色 8 色、次/前へ、チャプター出力、テスト 21 本 | クリップに付くマーカーは未確認(旧突き合わせでは無し) | 小 |
| サブクリップ(Premiere/FCP) | 使える | `SubclipBatch.swift`・`SubclipBatchSheet.swift`・メニュー「範囲を指定してサブクリップを一括作成…」「動画の区間を切り出して素材にする…」 | ビン内での名前付きサブクリップ管理は未確認 | 小 |
| 波形(音声)同期(Premiere/Resolve) | 使える | `AudioSync.swift`・`AudioSyncEditing.swift`、メニュー「音声で映像と音声を自動同期」、テスト 2 本 | 実素材での精度は未確認 | — |
| J/L カット(Premiere/FCP) | **半端** | `ClipSplitEdit.swift`、メニュー「J/Lカット…」。ただし**音だけのクリップ(音声・ボイス)と映像クリップの境界をずらす形**(`docs/スライド編集とJLカットとPremiereプリセット.md`) | **映像クリップに内包された音そのものを映像からずらせない**(ファイル形式変更が要るため見送りと明記)。映像と音声の「リンク/解除」の概念が無い(`linkedAudio` 系の grep 0 件) | 大(形式変更) |
| 挿入/上書き/置換編集・3点編集・ソースモニター・マッチフレーム | **無い** | 該当シンボルなし(`insertEdit|overwriteEdit|replaceEdit|sourceMonitor|matchFrame` すべて 0 件)。素材ブラウザは「再生ヘッドに追加」「つなげて並べる」「元素材の使用範囲を表示」のみ | Premiere/FCP/Resolve の基本操作(後ろを送る挿入、上書き、ソース側の In/Out を打って送る)が丸ごと無い。「後ろを詰めて動かす」リップルも追加系には無い | 中〜大 |
| 同期ロック/ トラックのスマートな操作(Premiere) | 無い | `syncLock` 0 件。レイヤーのロック/ソロ/ターゲットはある(`LayerEditing`・`TrackTarget`) | リップル時の他トラック同期ロック | 中 |
| キーボードショートカット変更/プリセット(Premiere) | 使える | `ShortcutStore.swift`・`ShortcutSheet.swift`・`KeyRouter`、テスト 3 本。Premiere 互換プリセットあり | — | — |
| 編集履歴/ヒストリー パネル(Premiere) | 半端 | `UndoManager` で 1 操作 1 Undo(DESIGN.md)。履歴の一覧表示は未確認 | — | 小 |

### 1.2 色

| 機能 | 判定 | 根拠 | 不足点 | 規模 |
|---|---|---|---|---|
| カラーホイール(Lumetri/Resolve) | 使える(UI は簡素) | `ColorWheels.swift`、`EffectPipeline.swift:308`、`Effect.swift:160`、`ColorGradeTests`。インスペクタ行は `EffectKind.params` からの**自動生成スライダー**(DESIGN.md:440) | **丸いホイール型のグラフィカル UI は無い**(角度+強さのスライダー)。ライト/シャドウ/中間の 3 方式のみで、マスターホイール・ログ式ホイールは無い | 中 |
| カーブ(RGB/輝度/色相-彩度) | 使える | `ColorCurves.swift`・`ColorCurvesInspector.swift`・`InspectorView`・`ColorCurvesTests` | 色相 vs 彩度/輝度などの多種カーブの網羅は未確認 | 小 |
| HSL セカンダリ/キー(Resolve) | 使える | `HSLSecondary/HSLSelection/HSLMask`、`ProjectModel+HSLMask`、`HSLMaskInspector`、`Renderer`、`HSLMaskTests` | — | — |
| ノード式グレーディング(Resolve) | 使える(UI 未確認) | `GradeNode.swift`、`GradeNodesInspector.swift`、`ProjectModel+GradeNodes`、`Renderer`、テスト 2 本。旧突き合わせの「対象外」は古い | シリアル以外(並列/レイヤーミキサー)の網羅は未確認 | — |
| スコープ(波形・ベクトル・パレード・ヒストグラム) | **半端〜使える** | `VideoScope.swift`・`VectorScope.swift`・`RGBParade.swift`・`ScopeSheet.swift`(メニュー「スコープ…」)、各テスト 1 本 | **シート表示**で、再生に追従するドッキングパネルかは未確認。波形/ヒストグラムの有無は `VideoScope` 側で名称未精査 | 小〜中 |
| LUT(.cube) | 使える | `CubeLUT.swift`・`ChromaLUT.swift`・メニュー「LUT を読み込む…」・`ProjectModel+Effects`、テスト | 3D LUT の書き出し(自作 LUT の保存)は未確認 | 小 |
| 色管理・入力色空間 | 半端 | `ColorManagement.swift`:Rec.709/S-Log3/V-Log/HLG/Rec.2020 の 5 種のみ→作業空間 Rec.709 へ変換。テスト 1 本 | ACES・Canon Log・LogC 等なし。**プロジェクト全体の色空間設定なし**(クリップ単位のみ) | 中 |
| **HDR(グレーディング/書き出し)**(Resolve/Premiere) | **無い(入力変換のみ)** | 作業空間は Rec.709 固定。書き出しの色原色は `Exporter.swift:244` で `AVVideoColorPrimaries_ITU_R_709_2` 固定。10bit/HEVC Main10/HDR メタデータの記述なし | HDR 出力(HLG/PQ)、トーンマッピング、HDR プレビューが無い | 大 |
| 色調の自動補正 | 半端 | `AutoWhiteBalance.swift`(メニュー「自動ホワイトバランス」・テスト 2 本)のみ。自動露出/コントラスト/バイブランス(`autoLevels|autoContrast|vibrance` 0 件) | Lumetri の「自動」(露出・コントラスト)が無い。バイブランスも無い | 小 |
| ショットマッチ(Resolve/Premiere) | 半端 | `ColorTransfer.swift`(参照画像の平均・標準偏差へ寄せる、メニュー「色調転写の参照画像…」、テスト 3 本) | 隣接ショット同士の自動マッチ、カラーチャート補正(`colorChecker` 0 件)は無い | 中 |
| フィルムグレイン/ビネット | 使える | `FilmGrain.swift`、Effect 一覧 | — | — |

### 1.3 音

| 機能 | 判定 | 根拠 | 不足点 | 規模 |
|---|---|---|---|---|
| トラックミキサー(Premiere/Resolve) | 半端〜使える | `TrackMixer.swift`・`TrackMixerSheet.swift`(メニュー「トラックミキサー…」)、テスト 1 本。レイヤー単位のフェーダー・パン・ミュート・ソロ | **バス/サブミックス/センド無し**(`busSend|submix` 0 件)、トラック単位のエフェクト・オートメーションは無い(`docs/オーディオトラックミキサー.md`)、ミキサーはシート | 大 |
| エッセンシャルサウンド(Premiere) | 使える | `EssentialSound.swift`・`EssentialSoundPanel.swift`・`ProjectModel+EssentialSound`・`AudioFxInspector`、テスト 2 本。会話/ミュージック/SFX/アンビエンスで既存 `AudioFx` を組み合わせる | 新規 DSP は無く「既存設定の組み合わせ」。自動ラウドネス合わせ(種別ごとの目標 LUFS)は未確認 | — |
| ノイズ除去 | 半端〜使える | 簡易(HPF+エクスパンダ)+「強(スペクトル)」`SpectralDenoise.swift`、テスト 3 本 | 学習型/AI 音声強調(Adobe Enhance Speech、Resolve Voice Isolation 相当)は無い。聴感は未確認 | 大 |
| リバーブ除去 | 使える | `Dereverb.swift`(スペクトル減算)・`AudioMixer`・`AudioFx`・`AudioFxInspector`、テスト 1 本、`docs/反響除去.md` | 古典 DSP のため強い残響は限界(docs「限界」節) | — |
| ラウドネス測定・正規化 | 使える | `Loudness.swift`・`LoudnessNormalization.swift`・`LoudnessSheet.swift`(メニュー「ラウドネスを測る…」、CLI `loudness`)。統合/ショートターム/真のピーク。書き出しプリセットに連動 | トラック/全体の自動整合は未確認。リアルタイムメーターは `SoundLevelMeterView`(`TimelineView` に配線済)だがテスト無し | 小 |
| ダッキング | 使える | `Ducking.swift`・`AudioMixer`・メニュー「自動ダッキングを切り替え」、テスト 5 本 | サイドチェイン詳細設定(攻め/戻り)は無い | 小 |
| 文字起こし連動編集(Premiere のテキストベース編集) | 使える | `TranscriptEdit.swift`・`TranscriptWordEdit.swift`・`PaperEdit.swift`・`TranscriptEditSheet.swift`(メニュー「文字起こしで編集…」)。単語単位まで | 認識精度・長尺での挙動は未確認 | — |
| ゲート/リミッター/EQ/コンプ/リバーブ/ディレイ | 使える | `AudioFx.swift:26-28`(gate/limiter)、`AudioFxExtended.swift`(5 バンド EQ ほか)、`AudioFxExtendedInspector` | **ディエッサー無し**(0 件)、サイドチェイン無し | 中 |
| ピッチ変更 | 使える | `PitchShift.swift`(WSOLA)±24 半音、テスト 1 本 | フォルマント保持なし | 中 |
| VST3 プラグイン | 使える(AU は無い) | `Plugins/VST3*`(ブリッジ別プロセス `MovieCutVST3Host`)、テスト 7 本、`VST3Panel` | **Audio Unit のホストは無い**(`AUAudioUnit` 該当なし) | 中 |
| 音のスペクトログラム表示 | 使える | `Spectrogram.swift`・`ScopeSheet` | — | — |
| 5.1 サラウンド/マルチチャンネル | 使える | `Surround51Export.swift`・`MultichannelAudio.swift`、テスト 3 本 | Ambisonic/空間オーディオ無し | 大 |
| **ボイスオーバー(アフレコ)録音**(全社) | **無い** | `AVAudioRecorder`/マイク入力の記述なし。画面収録もマイクを使わない(`docs/画面収録と自動化.md:8`、`ScreenRecording.swift:100`)。Web カメラ収録も無い(`AVCaptureSession` 0 件) | **日常の編集で最も困る欠落の 1 つ**。ナレーション録音、Web カメラ収録 | 中 |
| ステム/ロール別書き出し | 無い | `stemExport|roleExport` 0 件(`MultichannelAudio` は別物) | レイヤー別/役割別の個別ファイル出力 | 中 |

### 1.4 効果・合成

| 機能 | 判定 | 根拠 | 不足点 | 規模 |
|---|---|---|---|---|
| キーフレーム補間(ベジェ) | 使える | `EaseCurve.swift`(`bezier:x1,y1,x2,y2`、プリセット)、`EaseCurveEditor.swift`、効果パラメータも `fx.<n>.<引数>` でキー可(DESIGN.md:440) | 速度グラフ(値と速度の 2 面エディタ)は未確認 | — |
| モーショングラフィックス/テンプレート(Premiere MOGRT) | 半端(独自形式) | `TemplateSlots.swift`・`ItemTemplate.swift`・`ProjectModel+ItemTemplates`(差し替え項目つきアイテムテンプレート)、`docs/モーショングラフィックステンプレート.md` | **.mogrt の読み込み・書き出しは無い**(1 ファイル配布は未対応と明記)。複数クリップにまたがるスロット無し。文字系は対象外(文字まわり) | 中(.mogrt は壁、§2) |
| 点・物体トラッキング | 使える(限界あり) | `MotionTrack.swift`・`ObjectTracking.swift`(Vision `VNTrackObjectRequest`)、メニュー「動きに追従させる」、テスト 3+2 本。`docs/カメラとモーショントラッキング.md` | **開始矩形のドラッグ指定 UI 無し**(中央固定)、**回転・傾きに追従しない**、速い動き/遮蔽で喪失(R4-4 実測) | 中 |
| 平面(パースペクティブ)トラッキング | **無い** | `planar|perspective` 該当なし。ドキュメントに「疑似パース(台形変形)は無い」 | Mocha/Resolve 平面トラッカー相当 | 大 |
| カメラトラッキング(3D カメラ解析) | **無い** | `Camera.swift` は 2D 相似変換のカメラ(位置・注目点・回り込み・視野角) | 映像から 3D カメラを解析する機能は無い | 大 |
| マスク(ベジェ・追従) | 使える | `ClipMask.swift`(矩形/楕円/ペン)、`PenMaskTests`、`ObjectMask.swift`(Vision 追跡マスク、消去モード)、`HSLMask` | ペンマスクを動きに合わせて追従させる動作は未確認(`docs/ペンマスク.md:81`)。YMM4/exo 書き出しでは落とす | 中 |
| ブレンドモード | 使える | `BlendMode.swift`・`Renderer`・`InspectorView`、テスト 2 本 | 全モードの網羅は未確認 | — |
| 不透明度 | 使える | 全クリップ、キーフレーム可 | — | — |
| 手ぶれ補正(ワープ/Resolve 安定化) | 半端〜使える | `Stabilizer.swift`(Vision 位置合わせ+回転/ズーム)、`ProjectModel+Stabilize`、テスト 1 本 | **実際の手ぶれ映像での確認なし**。ワープ型(ローリングシャッター考慮)は無い | 大 |
| ローリングシャッター補正 | 無い | `rollingShutter` 0 件 | — | 大 |
| レンズ補正(プロファイル) | 無い(表現用の歪みのみ) | `Effect.swift` の `lensDistortion`「レンズ歪み」は表現用のフィルタ。レンズプロファイル・色収差補正は無し | — | 中 |
| 速度:ランプ/光学フロー | 使える | `SpeedRamp.swift`(イージング付き)、`OpticalFlowInterpolator.swift`(Vision、インスペクタ「コマの補間」)、`MorphCut.swift`、テスト 5+2 本 | 実機の補間の見え方は未確認 | — |
| 背景除去/クロマキー | 使える | `ChromaLUT.swift`(クロマキー)、`ForegroundCutout.swift`(静止画の背景抜き)、`ObjectMask`(動画のオブジェクト追従) | 動画の背景除去の簡便ワンクリック(Premiere/Resolve の Magic Mask 相当)は `ObjectMask` で近いが操作感は未確認 | — |
| オブジェクト消去 | 半端 | `Inpainting.swift`(`ObjectMask` の消去モード)、テスト 2 本 | `docs/オブジェクトマスク.md:112-114` の限界(消去は ObjectMask のみ、品質の限界)。生成型の補完ではない | 大 |
| パーティクル/3D/Fusion 式ノード合成(Resolve) | **無い** | `particle` 0 件。3D は文字の押し出しのみ(対象外:文字まわり)。映像の 3D 合成なし | Fusion 相当は丸ごと無い | 大 |
| モーションブラー(クリップ全体/シャッター角) | 半端 | 効果としてのモーションぼかしはあるが、動きに追従するシャッター角式は無し(`shutterAngle` 0 件) | — | 中 |
| メッシュ/パペット変形 | 使える | `MeshPuppet.swift`・`Project`・`ProjectModel+MeshPuppet`、テスト 2 本(CPU サンプリング) | 大画面では遅い(docs が明記) | — |

### 1.5 字幕・キャプション(文字描画そのものは対象外)

| 機能 | 判定 | 根拠 | 不足点 | 規模 |
|---|---|---|---|---|
| 自動字幕(音声認識) | 使える(精度未確認) | `SpeechTranscriber.swift`(Apple・オンデバイス)、`WhisperTranscriber.swift`(外部 whisper.cpp)、`ProjectModel+Transcribe`、メニュー 2 本、CLI `transcribe`。話者分離(簡易)`SpeakerDiarization.swift` | 実環境の認識結果・許可フローは未確認(ROADMAP D-1)。**Whisper は別途バイナリ+モデル配置が要る** | — |
| 字幕の翻訳 | 半端 | メニュー「字幕を翻訳して書き出す…」(AI プロバイダ経由、確認→編集→SRT 保存、`AITranslatePrompt.swift`) | 翻訳結果を**タイムライン上の多言語字幕トラックにする機能なし**(SRT 書き出しのみ)。AI 設定が要る | 中 |
| 字幕形式の入出力(SRT/VTT 他) | 使える | `SubtitleFile.swift`・メニュー「字幕を書き出す/読み込む」、`BroadcastSubtitles.swift`(放送形式)、`SubtitleEmbed.swift`(MP4 字幕埋め込み)、`SubtitleValidation.swift`、`SubtitleQuickAdd` | — | — |
| 字幕の自動生成(台本から) | 使える | メニュー「字幕を自動生成」、ROADMAP B-3 | — | — |
| OCR/画面内文字検出(Live Text 等) | 無い | `VNRecognizeText` 0 件。文字の検出ぼかしも未対応(ROADMAP B-4) | — | 中 |

### 1.6 書き出し

| 機能 | 判定 | 根拠 | 不足点 | 規模 |
|---|---|---|---|---|
| プリセット群(YouTube 他) | 使える | `ExportPreset.swift`:YouTube 1080/1080p60/4K・ショート縦・Shorts・TikTok・リール・X 720/1080・軽量・音声のみ(11 種)+ユーザー保存(`CustomExportPreset.swift`、メニュー「現在の設定をプリセットに保存…」) | Vimeo・ブロードキャスト向け等のプリセット無し | 小 |
| キュー/バッチ書き出し | 使える | `ExportQueue.swift`・`ExportQueueController.swift`・メニュー 2 本 | **同一素材の複数形式同時出力**・監視フォルダ(Media Encoder 式)は無い。キューは MP4 中心(`docs` 「今の設定の MP4 を写しで積む」) | 中 |
| ハードウェアエンコード | 使える(H.264/HEVC) | `Exporter.swift`(AVAssetWriter、VideoToolbox)、`DNxExport`・ProRes 422/4444 | **10bit/HDR/Main10 無し**。AV1 等は ffmpeg 経由(外部) | 中 |
| 書き出し範囲 | 使える | `ExportRange.swift`・メニュー「書き出し開始/終了を現在位置に」 | — | — |
| SNS 縦横比・自動リフレーム | 使える | `AutoReframe.swift`・`MotionTrack`・`ReframeSheet`・メニュー「縦動画に自動リフレーム」、テスト 4 本。書き出しプリセットの縦 | 被写体のサイズ変化に応じたズームの質は未確認 | — |
| 静止画/連番/GIF/APNG/WebM 等 | 使える | `PngWavExporter`・`GIFExporter`・`APNGExporter`・`ImageSequence`・`FFmpegExport`(WebM/AV1/WebP/DNxHR は**外部 ffmpeg 依存**) | ffmpeg 未導入時の挙動は `DependencyBanner` で案内(詳細未確認) | — |
| 交換形式(Premiere/FCP/Resolve との行き来) | 半端 | FCPXML・EDL・OTIO の書き出し/読み込み、prproj 読み込み(`PrprojImport`)、ymmp、exo | **AAF・Premiere/Resolve プロジェクトの書き出しは無い**(`AAF` 0 件)。prproj は読み込みのみ | 大 |
| 配信先への直接投稿 | 無い | 該当なし | → §2(方針/アカウント連携) | — |

### 1.7 ワークフロー

| 機能 | 判定 | 根拠 | 不足点 | 規模 |
|---|---|---|---|---|
| メディア管理(ラベル/評価/キーワード/スマートコレクション) | 使える | `MediaMetadata.swift`(`SmartCollection`)、`ProjectModel+MediaMetadata`、`MediaSearch`、素材ブラウザ、`docs/素材メタデータとスマートコレクション.md` | **仮想ビン(プロジェクト内フォルダ)**は未確認(素材ブラウザはディスクのフォルダ参照)。複数素材の一括メタデータ編集、日付条件の作成画面は未実装(docs が明記) | 中 |
| 素材の再リンク/欠落検出 | 使える | `MissingMedia`・`MediaResolver`・`RelinkResultSheet`・メニュー「素材の場所を再指定…」 | — | — |
| 自動保存・世代バックアップ・バージョン | 使える | `AutosaveRecovery.swift`・`ProjectVersions.swift`・メニュー「過去の版から復元…」、テスト 3+4 本 | 実機の異常終了復元は未確認 | — |
| 共同編集 | 半端(ファイル往復のみ) | `ReviewComments.swift`・`ReviewCommentsSheet`(コメントの書き出し/読み込み/一覧) | 同時編集・ロック・差分統合は無い | → §2 |
| プラグイン/拡張 | 使える(独自) | `Plugins/PluginHost.swift`・`PluginManifest`・`PluginDiscovery`・`PluginEffect`・`PluginExport`・`VoiceRouting`、テスト 8 本 | OFX/Premiere/AE 互換プラグインは読めない(§2) | — |
| スクリプト自動化 | 半端 | App Intents(`MovieCutIntents`)、AppleScript `Resources/MovieCut.sdef`(コマンドは `export project`/`project info` の 2 つのみ)、CLI `moviecut-cli` | **編集操作(分割・移動など)をスクリプトから実行する手段なし**。開いている書類へのスクリプティング未対応 | 中 |
| タイムコード/ドロップフレーム | 半端 | `FrameRate.swift`(NTSC 対応)、FCPXML/EDL 側にタイムコード | 表示のタイムコード(ドロップフレーム)の整備は未確認 | 小 |

### 1.8 AI 系

| 機能 | 判定 | 根拠 | 不足点 | 規模 |
|---|---|---|---|---|
| 自動カット(無音/フィラー/シーン/ビート) | 使える | `SilenceDetector`・`FillerCut`・`SceneDetector.swift`(`OutputSheets`・`ProjectModel+Scene`)・`BeatCut`、メニュー「無音をカット…/フィラー語をカット…/シーンで分割…/拍でカット」 | 実素材での精度は未確認 | — |
| 自動リフレーム | 使える | 上記 | — | — |
| 音声強調 | 半端 | DSP(`SpectralDenoise`・`Dereverb`・EQ/ゲート) | **学習型の音声強調は無い** | 大 |
| ノイズ・背景除去 | 使える | 上記 | — | — |
| オブジェクト選択・消去 | 半端 | `ObjectMask.swift`・`Inpainting.swift` | 上記の限界 | 大 |
| 自動字幕・テキストベース編集 | 使える | 上記 | — | — |
| 顔ぼかし(顔追従) | 使える | `FaceBlur.swift`・`FaceTrack.swift`・`FaceBlurBulk`、テスト | 文字の検出ぼかしは未対応 | 中 |
| AI 生成(画像/動画/音/音楽/台本) | 半端(API フック) | `GenerativeMedia.swift`・`GenerativeMediaProviders`・`AIImage`・メニュー「AIで…を生成(API)…」 | ユーザー設定の外部 API 経由。**実サービス疎通は未実施**(ROADMAP) | — |
| 音楽の尺合わせ(Remix) | 使える | `Remix.swift`・`RemixSheet`・メニュー「Remixツール…」 | — | — |

## 2. 本当にできない/しない理由があるもの

(「資料外の一般知識」を含む。ネット調査はしていない。黙って落とさず理由を記録)

| 項目 | 理由 |
|---|---|
| .mogrt / .aep / Premiere・OFX・AE プラグイン互換 | Adobe/ベンダー独自の非公開・ライセンス形式。MovieCut は独自のテンプレート/プラグイン形式(§1.4・§1.7)で代替。互換読み込みは現実的でない |
| リアルタイム共同編集・編集ロック・フレーム単位のクラウドレビュー(Frame.io、Resolve Cloud) | サーバ/クラウド基盤が前提で、ROADMAP の「Mac 専用・外部ライブラリ不使用・アカウント連携は方針外」に反する(旧突き合わせでも「対象外」)。ファイル往復のレビューコメントで代替済み |
| SNS 予約/直接投稿、投稿分析 | アカウント連携(方針外)。プリセットまで |
| 生成型の映像補完・声のクローン・多言語吹き替え | クラウド AI/権利面(方針外)。API フック(§1.8)で利用者の自己責任に寄せる |
| 各社 RAW(BRAW/R3D/ProRes RAW 等)のネイティブ現像 | メーカー SDK のライセンスが必要(資料外の一般知識。全一覧に RAW 12 件ヒット。個別判定は未実施) |
| Dolby Vision/Atmos の制作 | 認定ツール/ライセンスが必要(資料外の一般知識。AAF・Dolby 各 1 件ヒット) |
| Windows/モバイルのみの機能(テレプロンプター、モバイル撮影補正等) | Mac 専用方針(旧突き合わせで「モバイル限定」) |

**壁ではないが、いまは無いもの**(これは §3 に入れる):HDR 出力、AU ホスト、AAF、平面/カメラトラッキング、Fusion 式合成、挿入/上書き編集 など。

## 3. 実装推奨リスト(日常で困る度の高い順・波分け案)

### 第 1 波(困る度が高く、規模が小〜中)
1. **挿入/上書き/置換編集+ソース側の In/Out(3 点編集)+マッチフレーム**(中〜大)― 他ソフトの編集の基本で、素材ブラウザからの追加が「置く」だけ。まず「再生ヘッドへ挿入(後ろを送る)」と「上書き」。
2. **ボイスオーバー(マイク)録音+Web カメラ収録**(中)― 実況・解説の主用途。画面収録(ScreenCaptureKit)が既にあるので同じ枠に足せる。許可の流れの案内は要る。
3. **映像と音声のリンク/解除、内包音のずらし(J/L の完成形)**(大・形式変更あり)― 現状の J/L は音だけクリップ間のみ。**判断待ち**(§4)。
4. **ディエッサー・ミキサーのバス/サブミックス**(中)― 音声処理の欠けの中では日常に近い。
5. **タイムライン編集の「同期ロック」**(中)。
6. **自動色補正(露出・コントラスト)とバイブランス**(小)― 自動 WB が既にあるので追加しやすい。
7. **スクリプトからの編集操作(AppleScript/Intents に分割・移動・追加など)**(中)。

### 第 2 波(規模は大きいが、他ソフトとの差が大きい)
8. **HDR 出力(10bit HEVC・HLG/PQ・トーンマップ)+プロジェクト色空間**(大)― 作業空間 Rec.709 固定の見直しを伴う。**判断待ち**。
9. **マルチカムの全アングル同時プレビュー**(大)― `docs/マルチカムクリップ.md:36`。
10. **平面トラッキング/回転追従/開始矩形の指定 UI**(大)。
11. **ミキサーのトラック単位エフェクト・オートメーション・AU ホスト**(大)。
12. **AAF/Resolve 向け交換形式の書き出し**(大)。
13. **多言語字幕トラック(翻訳結果をタイムラインに置く)**(中)。

### 第 3 波(専門寄り/長期)
14. 学習型の音声強調(Core ML 等)、ローリングシャッター/レンズ補正、手ぶれ補正のワープ版、カメラトラッキング、パーティクル/3D 合成(Fusion 相当)、ACES・各社 Log の色空間追加、ステム書き出し、複数形式同時書き出し、監視フォルダ、ドッキングできるスコープ・グラフィカルなカラーホイール UI。

### 判断待ち(仕様の意味を変える)
- **映像クリップの内包音の分離(リンク/解除)**:ファイル形式変更が要り、旧ファイルの互換(`.mcpjc`/`.ymproj` を壊さない方針)に関わる。
- **作業空間を Rec.709 固定から変える(HDR)**:既存プロジェクトの画素一致(「従来と完全一致」を各 docs が強く守っている)に影響する。
- **「方針外」とされた領域(クラウド共同編集・アカウント連携・生成 AI)を見直すか**:ROADMAP の方針そのものの変更。
- **文字まわりの他ソフト機能**:対象外(文字まわり)。

## 4. 確認の穴(次の担当へ)

- 実機・実素材でのどの機能も未確認(docs 側の「未確認」の積み残しも同じ)。
- `ScopeSheet` の波形/ヒストグラムの有無、スコープのリアルタイム追従、トラックミキサーの再生中操作、`SoundLevelMeterView` の動作は未確認(テスト無し/シートのみ)。
- ビン(プロジェクト内仮想フォルダ)、クリップマーカー、プリセット解像度の選択可否は未確認。
- `全一覧.md` の 1000 件のうち、重点カテゴリ以外(放送・VR・立体映像・Fusion 詳細・Resolve ページ別機能など)は個別に突き合わせていない。
- VM 側 `premiere-pro-report.md`・`premiere-inventory.md` は読めていない。
