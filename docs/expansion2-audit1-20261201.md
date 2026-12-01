# 棚卸しレポート1(候補A＋E:機能系)

- 作成日: 2026-12-01 / 対象: ブランチ `audit/expansion2-20261201`(起点 10bafc5)
- 調査方法: 現行コードの読み取りと grep のみ。**コードは変更していない。ビルド・テストも実行していない**(「テストがある」は「該当テストファイルが存在する」の意味で、通るかは未確認)。
- 判定の物差し: ①UI配線 ②描画・書き出し接続 ③テスト。判定は 使える / 半端 / 無い / 対象外。
- 表記: `ファイル:行` は Sources/ 配下。MovieCut = アプリ(UI)、MovieCutCore = 中身。

## 先に伝えておくこと(調査の限界)

1. **元資料 `~/workspace/moviecut-specs/ymm4-audit-2026-11-19.md` はこのMacに存在しない**(`~/workspace` 自体が無い。`~/開発` 配下・リポジトリ内も探したが無し)。そのため候補Eの「当時の部分実装/未実装」の旧判定は参照できていない。指示書に挙がった項目名と、リポジトリ内の `docs/音声エフェクト対応表.md` などを手がかりに、**現行コードだけで再判定**した。
2. 候補Eのうち「描画・書き出し接続」を実際に追ったのは、結果に影響が大きい項目だけ。追えていない点は各行に「未確認」と書いた。
3. 文字まわり(TextStyle/文字描画)は指示どおり深掘りしていない。

---

## 候補A(2026-11-30 提示の不足分)

### A-1. BPM指定でテンポを合わせる入口 — **無い**
- 速度の入口は倍率だけ: プリセット+数値欄+スライダ(`MovieCut/InspectorView.swift:705-730`、範囲 0.25〜4 = `MovieCutCore/Speed.swift:59-60`)。BPM から倍率を出す入口は無い。
- BPM自体は「検出」だけある(`BeatDetector`・`ProjectModel+Beats.swift:24`、`ProjectModel+Remix.swift:8,38`、`RemixSheet.swift:47`)。MIDI の BPM 読み取りもある(`MidiFile.swift:59`)。つまり「素材BPM ÷ 目標BPM」を倍率にして `setSpeed` へ渡す口が足りないだけ。
- 不足: 素材BPM(検出 or 手入力)と目標BPMから倍率を決めて速度に反映する入力欄。倍率が 0.25〜4 を超える場合の扱い。
- 規模感: **小〜中**(計算は小。UI をインスペクタに足すので中寄り)。
- 判断待ち: 下の「判断待ち」参照。

### A-2. ディレイの BPM 同期 — **無い**
- ディレイは秒指定のみ(`MovieCutCore/AudioFx.swift:268-300`、time 0.01〜2 秒、feedback 0〜0.9、mix)。拡張の「エコー」も time/feedback/mix の秒指定(`AudioFxExtended.swift:475-477`)。BPM・音符(1/4、1/8 など)指定は無い。
- UI は `MovieCut/AudioFxInspector.swift`(スライダ)。テスト: `AudioFxTests.swift` ほか(秒指定の挙動)。
- 不足: プロジェクト/素材の BPM と音符を秒に直す換算+UI。保存形式に「音符指定」を足すか、UI側だけで秒に換算するかの設計。
- 規模感: **小〜中**。UI換算だけなら小(保存形式は変えない)。

### A-3. EQ の周波数と Q の自由変更 — **半端**
- 3バンドEQ は周波数・Q 固定: 低域シェルフ 100 Hz、中域ピーク 1 kHz(Q=1)、高域シェルフ 8 kHz。値は各 ±12 dB のみ(`AudioFx.swift:127-163`、`AudioDSP.swift:77-79,87-89`)。
- 拡張エフェクトのパラメトリックEQ(5バンド 60/250/1k/4k/12k Hz、Q=1 固定、各 ±12 dB)も周波数・Q は固定(`AudioFxExtended.swift:92-96`、`docs/音声エフェクト対応表.md` 行20)。
- 周波数+Q が自由に変えられるのは、拡張の**フィルター4種**(ローパス/ハイパス/バンドパス/ノッチ、`AudioFxExtended.swift:16-53` の `freq`/`q`)だけ。シェルフ・ピークの自由調整は無い。
- UI は `AudioFxExtendedInspector.swift`。テストあり(`AudioFxTests.swift` 系)。
- 不足: ピーク/シェルフの中心周波数と Q を指定できる帯域(保存形式の追加キーが要る)。
- 規模感: **中**(Codable 拡張+DSP は既存の Biquad 流用+UI)。

### A-4. リバーブの残響時間などの個別指定 — **無い**
- リバーブは mix(0〜1)と size の4段階(小/中/大/ホール)だけ(`AudioFx.swift:220-266`)。size から内部パラメータ(feedback/damp/scale)が決まる(`AudioDSP.swift:165-175`、Freeverb 系)。残響時間・プリディレイ・ダンピング・ローカット等は外に出ていない。
- 不足: 残響時間(≒feedback)・ダンプ・プリディレイなどの個別つまみ。
- 規模感: **小〜中**(`ReverbProcessor` のパラメータは既にあるので、保存キー+スライダの追加が中心)。

### A-5. 速度ランプ中も音程を保つ — **無い(ランプ時は音程が速度に従って変わる)**
- ランプ時の音声は `AudioRemap.resampleRamp`(直線補間の単純リサンプル)で処理され、コメントにも「音程は速度に従って変わる」とある(`MovieCutCore/AudioRemap.swift:85-91,102`)。
- 音程保持(`keepPitch`、AVAudioUnitTimePitch)が効くのは**一定速度のとき**だけ(`AudioRemap.swift:92-96,148-170`)。ランプ分岐が先に評価されるため、`keepPitch` を入れてもランプでは無視される。
- UI の「音程を保つ」トグルは `InspectorView.swift:735`(ランプ中でも表示されるかは未確認)。
- 回避策としてランプ後に `AudioFx.pitch`(半音、`AudioFx.swift`)で手動補正はできるが、時間変化する補正にはならない。
- 不足: 時間変化する速度を音程保持で処理する経路(区間分割して TimePitch をかける、または WSOLA 等)。
- 規模感: **中〜大**(新しい時間伸縮処理が要る。出力長を `round(duration×48000)` に正確に合わせる制約あり)。
- 判断待ち: 下の「判断待ち」参照。

### A-6. マルチカムの全アングル同時プレビュー — **無い(基礎機能は使える)**
- 作成・番号切替・カット書き込み・音声アングル選択は揃っている: 作成シート `MulticamSheets.swift:26-110`、切替シート `:123-148`(番号ボタン+ショートカット `AngleKeyModifier` `:155`)、クリップのインスペクタ `:172-188`、メニュー `AppMenu.swift:1210-1211`、コア `Multicam.swift`(最大9アングル `:45`、`cut` `:141`)。
- 同時プレビューは無い。`AngleGrid`(`MulticamSheets.swift:195-214`)は番号と名前のテキストボタンのグリッドで、映像サムネイルは出ていない。`PreviewView.swift` に multicam 参照は無い。
- 不足: 全アングルのライブ映像(タイル表示)、同期オフセット込みでの同時デコード。
- テスト: マルチカム本体のテストはあるが、同時プレビュー用は当然無い(`Tests` で `AngleGrid`/同時表示は未検出)。
- 規模感: **大**(複数素材の同時デコードと再生同期。メモリ予算・プロキシとの関係も要検討)。静止サムネイル(現在位置の各アングル1コマ)だけなら**中**。

### A-7. AI切り抜きの既存バグ `ObjectMaskImage.boundingRect(ofMask:)` — **バグは現行コードに残っている**
- 該当: `MovieCutCore/ObjectMask.swift:294-318`。`ctx.translateBy(0,h); scaleBy(1,-1)` で描いてから 1 行目を「上端」として読む(`:301-304`)。バッファ1行目は描画で既に上端なので、反転すると**1行目=画像の下端**になり、**上下が逆の矩形**を返す。直後の `boundingRectUpright`(`:320-343`)のコメントが同じ事実を述べている。
- `boundingRectUpright` は追加済みだが、**使われているのは人物セグメンテーション側だけ**(`ForegroundCutout.swift:147`)。
- **実写の前景インスタンス検出は旧版のまま**: `VisionForegroundInstanceDetector.instances`(`ForegroundCutout.swift:108`)が `boundingRect(ofMask:)` を呼ぶ。
- 影響範囲(上下反転した `rect` が流れる先、`MovieCut/ProjectModel+ObjectMask.swift`):
  - クリックでインスタンス選択 `:83` / 矩形で選択 `:60`(`pickInstance` が反転した矩形で当たり判定 → 画面の別の位置のものを選ぶ)
  - 種マスクの切り出し `:119`(`cropped(picked.mask, toNormalized: picked.rect)` が縦位置のずれた領域を切る)
  - 追跡の開始矩形 `:123,133` と `ObjectTrack.startRect` `:144`(追従の起点が上下逆)
  - 追跡の再捕捉 `:160-162`
  - 対象が画面の縦中央にほぼ居るときは影響が小さく、上または下に寄るほどずれが大きくなる。
- テスト: `ObjectMaskTests.swift:177-196` は旧関数を、**旧関数の向きに合わせて作った合成画像**で通している(名前は `testBoundingRectUsesTopLeftOrigin` だが、`ObjectMask.swift:320-322` のコメントによれば既存テスト画像は上下逆の前提)。`boundingRectUpright` のテストと、`VisionForegroundInstanceDetector` のテストは見当たらない(`Tests` を grep、該当なし)。実機での再現は**未確認**(コード読みのみ)。
- 修正の方向(実装はしない): `:108` を `boundingRectUpright` に差し替え、旧関数のテスト画像を直すか旧関数を整理。
- 規模感: **小**(1ファイル+テスト調整)。

### A-8. 書き出し時のラウドネス正規化 — **半端(「クリップしたまま下げる」問題が現行コードに残る)**
- 正規化本体は `MovieCutCore/LoudnessNormalization.swift`: 計測 → 計画 `plan` → 全サンプルにゲインを掛けて `[-1,1]` に再クランプ(`:121-159`、クランプ `:150`)。UI は書き出しパネル(`ExportPanel.swift:67-104`)、メニュー `loudnessItem`。
- 問題の根: **ミックス段で先に ±1 へクランプされた中間ファイルを測っている**。`AudioMixer.swift:722-723`(`ch[0][k] = min(1, max(-1, mL[k]))`)で書き出し用ミックスを書いたあと、`Exporter.swift:204-205` がそのファイルを測定・正規化する。ミックスが 0 dBFS を超えていた場合、波形の頭は既に潰れている。その状態で `plan` が音量を下げても歪みは戻らず、「ラウドネス・ピークは規格内だが歪んだ音」になる。ミックスの Float CAF は ±1 を超えて持てるのに、書き込み時の clamp がそれを捨てている。
- 計画側は `ceiling − truePeak` を下限にしてピークを抑える設計(`:84-99`)で、**測定値が既にクランプ後**のため、本来のオーバー量を知らずにゲインを決める。
- 同じ件が `ExportPreset.swift:227`、`PngWavExporter.swift:156` の経路にもある(いずれも同じミックスファイルを渡している)。5.1 書き出しでは正規化自体を適用しない(`Exporter.swift:198-201`)。
- テスト: `LoudnessNormalizationTests.swift`(計画の純粋関数、上限・NaN・短尺など)、`LoudnessTests.swift`。**ミックス段のクランプ→正規化の通しテストは見当たらない**(未確認)。
- 不足: クランプ前(オーバーした)ミックスを測定する/ゲインを先にかけてからクランプする、またはリミッターを通す。
- 規模感: **小〜中**(`AudioMixer.mixdownDetailed` の書き込みを Float のまま ±1 超えを許すか、正規化段にゲインを畳む)。ただし他の経路(プレビュー・波形・試聴)への影響確認が要るので、扱いは判断待ちとも関わる。
- 候補E #72 と同一件。

---

## 候補E(YMM4 対比、項目別の現行判定)

凡例: **UI**=画面から到達できる / **出力**=描画・書き出しに効く / **試験**=固定するテストがある。

| # | 項目 | 判定 | 根拠(ファイル:行・シンボル) | 不足・メモ | 規模(実装するなら) |
|---|---|---|---|---|---|
| 4 | SVG読み込み | 使える(ラスタ前提) | UI: `AppMenu.swift:10` `importSVG`、`ProjectModel+InputFormats.swift:13-33`。コア `SVGImport.swift`。試験3ファイル | 指定解像度でPNGにして画像クリップとして置く(`SVGImport.swift` 冒頭)。ベクターのまま編集は不可 | — |
| 5 | MIDI読み込み | 使える | UI: `importMIDI`(`AppMenu.swift:10`)。`MidiImport.swift`(音声化+マーカー)、`SoundFontRenderer.swift`。試験3ファイル | SoundFont は自前パーサ。Mac実機での音色確認は未確認 | — |
| 6 | 連番PNG取り込み | 使える | UI: `AppMenu.swift:748`「連番画像を読み込む…」(APNGにまとめる)。`ImageSequence.swift`、`SequentialVideoFrames.swift`。試験7ファイル | — | — |
| 7 | シーン機能 | 使える | `SceneNesting.swift`(冒頭に複合クリップとの違いの記述)、`Renderer.swift` が参照。UI: `ProjectModel+Scene(s).swift`、`SceneListSheet.swift`。試験15ファイル | 複合は `Compound.swift`+`ProjectModel+Compound.swift:12,28`。シーンとの使い分け説明のUI文言は未確認 | — |
| 8 | テンプレート | 使える | プロジェクト: `ProjectModel+Templates.swift:34,54`(`newDocument(fromTemplate:)`、`saveAsTemplate`)。項目: `ItemTemplate.swift`、メニュー `itemTemplate*`。試験11ファイル | — | — |
| 14 | イージング | 使える | `EaseCurve.swift`、UI `InspectorView.swift:994`(プリセット)、`EaseCurveEditor.swift`。試験8ファイル | — | — |
| 18 | 速度ランプのイージング | 使える | `SpeedRamp.swift`(`SpeedKey.ease`)、`ProjectModel+SpeedRamp.swift:67` `setSpeedRampEase`。試験 `SpeedRampEaseTests.swift` | — | — |
| 15 | グループ制御 | 使える | `ClipGrouping.swift`、`ProjectModel+Grouping.swift`。試験25ファイル | UI操作の細部は未確認 | — |
| 20 | セリフ検索・置換 | 使える(未深掘り) | `TextSearch.swift`、`FindReplaceSheet.swift`、メニュー `findReplace`。試験5ファイル | 文字まわりに近いため深掘りせず | — |
| 21 | ショートカットキーカスタマイズ | 使える | `ShortcutStore.swift`(`setMenuOverride`、`setPlainOverride`、Premiere配列プリセット `:103`)、`KeyRouter.swift:54-58`、`ShortcutSheet.swift`。試験3ファイル | — | — |
| 22 | サウンドレベルメーター | 使える | `SoundLevelMeterView.swift`、`TimelineView.swift:83`、`PlaybackLevel.swift`。試験2ファイル | 書き出しには無関係な機能 | — |
| 23 | 範囲選択 | 使える | `RangeSelection.swift`、`ClipEditing+Range.swift`、`ProjectModel+Range.swift`、メニュー `rangeItems`。試験3ファイル | — | — |
| 37 | その他TTS(COEIROINK/SHAREVOX) | 使える(エンジン実機は未確認) | `Plugins/CoeiroinkPlugin.swift`、`Plugins/SharevoxPlugin.swift:6,15`(既定ポート)、登録 `ProjectModel.swift:22-45`、設定 `SettingsView.swift:281`。試験4ファイル | 実エンジンとの接続は外部依存で未確認 | — |
| 39 | 発音辞書 | 使える | `ReadingDictionary.swift`、`ReadingDictionarySheet.swift`、メニュー `dictionaryItem`。試験4ファイル | — | — |
| 40 | VOICEVOX抑揚編集 | 使える | `VoicevoxAccent.swift`、`VoicevoxAccentSheet.swift`(`InspectorView.swift:678` から開く)。試験9ファイル | — | — |
| 42 | 台本CSV | 使える | `ScriptCSV.swift`、`ScriptCSVRoundTrip.swift`、メニュー `scriptCSVItems`。試験5ファイル | — | — |
| 46 | 動く立ち絵 | 使える(範囲の細部は未確認) | `Tachie.swift`、`TachieTimeline.swift`、`CharacterAnim.swift`(`Bounce` `:82`)、`CharacterRig.swift`、UI `InspectorTachie.swift`、`InspectorRig.swift`。試験10ファイル | 「動く」の網羅度(YMM4並みか)は未確認 | — |
| 48 | あいうえお口パク | 使える | UI: `InspectorTachie.swift:19`(`mouthDrive`)、`TimelineView.swift:1023,1054`。描画: `RendererTachie.swift:20`。口形生成: `RenderAssets.swift:240-249`(`LipSync.timedFrames`/`LipSync.frames`)、`LipSync.swift`。試験4ファイル | — | — |
| 52 | ブレンドモード | 使える | UI: `InspectorView.swift:1346-1349`(`ClipBlendMode`)。描画: `Renderer.swift`、`BlendMode.swift`。試験2ファイル | 試験が薄い。モード数は未確認 | — |
| 53 | モーショントラッキング | 使える | メニュー `AppMenu.swift:1136,2041`(`trackMotionSelected`)、`MotionTrack.swift`、`ObjectTracking.swift`。試験3ファイル | 実写での追従精度は未確認 | — |
| 54 | カメラ系 | 使える | `Camera.swift`(x/y/注目点/orbit/fov)、`CameraInspector.swift`、`Renderer.swift:175`(最上位の最終段で1回)。試験3ファイル | — | — |
| 55 | メッシュ変形 | 使える | `MeshPuppet.swift`、`ProjectModel+MeshPuppet.swift`、UI `PreviewView.swift:40-41`、`InspectorView.swift`。描画 `Renderer.swift:958` `WarpRenderer.warp`。試験5ファイル | FCPXML/OTIOへは書かない(`FcpXml.swift:625` で警告つき除外) | — |
| 56 | パペット変形 | 使える | 同上(`PuppetWarp`、`PreviewView.swift:585`)。試験4ファイル | 同上 | — |
| 57 | 汎用加工エフェクト群 | 使える(種類数は未確認) | `EffectsExpansion.swift`(トライトーン、ソラリゼーション等)、`BevelEffects.swift`、`GlitchEffects.swift`、`MirrorEffect.swift`、`FilmGrain.swift`、`Bokeh.swift` ほか。UI: メニュー `effectKindItems`/`effectPresetItems`。描画 `EffectPipeline.swift`。試験あり | YMM4の項目との完全な突き合わせは元資料が無く未実施 | — |
| 58 | LUT・色調転写 | 使える | `CubeLUT.swift`、`ColorTransfer.swift`、メニュー `lutLoadItem`/`colorTransferItem`(`AppMenu.swift:1778`)、`EffectPipeline.swift:57,101`。試験4ファイル | — | — |
| 59 | 映像ノイズ除去 | 使える(試験が薄い) | エフェクト種 `.denoise`(`EffectPipeline.swift:79,373-374` `VideoDenoise.apply`)。UI はエフェクト一覧経由(個別UIの確認は未確認)。試験 `VideoDenoise` 参照1ファイル | 強さ1パラメータのみ。品質は未確認 | — |
| 60 | トランジション群 | 使える | `Transition.swift`、`TransitionEditing.swift`、UI `InspectorView.swift:1179`(カテゴリ別の種類選択)、`ProjectModel+Transitions.swift`。試験6ファイル(`TransitionPresetTests` ほか) | — | — |
| 61 | 登場/退場プリセット群 | **半端(UIが無い)** | コアは完成: `EntrancePreset.swift:43-` `EntrancePresets.all`(プリセット一覧)、`apply`、`applyAsKeyframes`。試験: `TransitionPresetTests.swift:247`(`EntrancePresetTests`)、`FlashTransitionTests.swift:238`。**画面からの呼び出しが無い**: `Sources/MovieCut` と `moviecut-cli` に `EntrancePresets` の参照が0件(grep)。トランジション画面は種類選択のみ(`InspectorView.swift:1179`) | プリセットをメニュー/インスペクタに出し、`apply`(または `applyAsKeyframes`)につなぐ配線。コアが出来ているのに画面から使えない状態 | 小〜中(UI配線のみ。Undo名・メニュー項目) |
| 64 | 音量オートメーション編集UI | 使える | `VolumeEnvelopeEditing.swift`、`TimelineView.swift:941,1395-1420`(エンベロープ描画・点のドラッグ)。出力: `AudioMixer.swift:575,588,693-703`(`volumeEnv`)。試験2ファイル | 音量以外(パン)のエンベロープ編集UIは未確認 | — |
| 65 | 音声エフェクト群 | 使える | `AudioFxExtended*.swift`(フィルター4種・5バンドEQ・歪み・チューブ・ワウ・コーラス・フランジャー・フェイザー・トレモロ・ビブラート・エコー・ロボット・低音質化)。`docs/音声エフェクト対応表.md`。UI `AudioFxExtendedInspector.swift`。試験あり | 制約: フィルタは種類ごと1スロット、エフェクトのキーフレーム無し(同表末尾)。EQの周波数/Qは A-3 | — |
| 66 | 音声ノイズ除去 | 使える | `SpectralDenoise.swift`、`AudioFx.swift` の `denoise`/`denoiseSpectral`、UI `AudioFxInspector.swift:100-106`、`Dereverb.swift`(反響除去)。出力 `AudioMixer.swift`。試験3ファイル | — | — |
| 67 | VST3 | 半端 | コア・UIは揃っている: `Plugins/VST3*.swift`、`AudioFxVST3.swift`、UI `VST3Panel.swift`。処理は `canProcessAudio` が真のときだけ有効、それ以外はバイパス(`AudioFxVST3.swift:17-19,66-67`)。C++ブリッジは `Bridges/MovieCutVST3Host/`(`docs/VST3プラグイン調査と到達範囲.md` 行21は「Linuxで実音検証済み、**Mac実機では未確認**」)。`Package.swift` には C++ ターゲットが見当たらない(ブリッジがアプリに組み込まれるかは**未確認**)。試験1ファイル | Mac実機での実処理の確認、アプリへの組み込み | 中(Mac実機での検証・ビルド経路) |
| 69 | 書き出し形式 | 半端(形式による) | GIF(`GIFExporter.swift`、メニュー `gifExport`)・APNG(`APNGExporter.swift`、`apngExport`)は使える。**AV1/VP9(WebM)/WebP は ffmpeg が無いと書けない**: `FFmpegExport.swift`(冒頭に調査結果)、メニュー `AppMenu.swift:934-935`「WebM / AV1 / WebP / DNxHR で書き出す…(ffmpegがあるときだけ)」、`ProjectModel+WebVideo.swift:73-116`。ProRes/DNx も別経路あり。試験 `FFmpegExportTests.swift` ほか | AV1/VP9/WebP は外部依存(ffmpeg/img2webp)。macOS標準だけでは不可と同ファイル冒頭に記載(実機で実測済みと記載) | — (ネイティブ化は現実的でない) |
| 70 | 連番PNG+WAV出力 | 使える | `PngWavExporter.swift`、メニュー `pngWavExport`。ラウドネス正規化も通る(`:156`)。試験3ファイル | — | — |
| 71 | exo出力 | 使える(試験が薄い) | `ExoExporter.swift`、`ProjectModel+SequenceExo.swift:77`、メニュー `AppMenu.swift:942`。試験1ファイル | 取り込み先(AviUtl)での互換は未確認 | — |
| 72 | ラウドネス正規化 | 半端 | **A-8 と同一件**(上記参照) | ミックス段で ±1 に潰れたあとを測っている | 小〜中 |
| 73 | Whisper | 使える(外部依存) | `WhisperTranscriber.swift`(外部 `whisper-cli`、モデルは非同梱)、UI `ProjectModel+Transcribe.swift:12`、`DiarizationSheet.swift:110`、`ProjectModel+TranscriptExport.swift:86`。試験2ファイル | 利用者が whisper-cli とモデルを入れる必要あり | — |
| 74 | AIテキスト生成 | 使える | `TextGeneration.swift`、`ProjectModel+TextGeneration.swift`、`TextGenerationDialogs.swift`。試験7ファイル | 文字まわりに近いため深掘りせず | — |
| 75 | 話者分離 | 半端(精度の限界) | `SpeakerDiarization.swift:1-12`(学習型の埋め込みモデルは同梱できないため、音響特徴のクラスタリングによる「簡易判定」と明記)、UI `DiarizationSheet.swift`、メニュー `speakerDiarizationItem`。試験2ファイル | 学習型モデルによる高精度化 | 大(モデル同梱の可否が前提) |
| 77 | GPUレンダリング | 半端(段階導入) | `RenderBackend.swift:1-25`(Metal デバイス明示の `CIContext` を共有する経路。`.legacy`/`.metal`/`.auto`)。`Renderer.swift:95,117`、`Exporter.swift:90,100`(既定 `.auto`)。**最終合成は従来どおり CGContext**(同ファイル冒頭)で、GPUに載るのは Core Image 段だけ。UIから切り替える口は無い(`Sources/MovieCut` に参照0件) | 最終合成の GPU 化、実機でのフレーム時間の計測は未確認 | 大(合成経路の作り直し) |

### 候補Eの文字系(対象外)
指示書どおり深掘りしていない。ルビ・装飾タグ・縦書き・字幕系は**対象外(文字まわり)**。

---

## 実装推奨リスト(日常の編集で困る度が高い順)

データ損失(保存した内容が失われる/壊れる)として確認できたものは**無かった**。ただし**書き出し結果の品質劣化**(A-8)と**AI切り抜きの誤動作**(A-7)は、あとから気づきにくい不具合なので上位にした。

| 順 | 項目 | 理由 | 規模 |
|---|---|---|---|
| 1 | A-7 前景インスタンス矩形の上下逆(`ForegroundCutout.swift:108`) | 実写でオブジェクト選択・追従がずれる。直す範囲が1行+テスト | 小 |
| 2 | A-8 / E#72 ラウドネス正規化の前にクランプ(`AudioMixer.swift:722-723`) | 書き出し音に歪みが焼き込まれる(あとから直せない)。※判断待ち寄りの要素あり(下記) | 小〜中 |
| 3 | E#61 登場/退場プリセットのUI配線 | コアとテストは出来ているのに画面から使えない。配線だけで機能が一つ増える | 小〜中 |
| 4 | A-3 EQの周波数・Q | 音声編集で頻出。既存の Biquad を流用できる | 中 |
| 5 | A-4 リバーブの個別パラメータ | 既にある内部パラメータを出すだけ | 小〜中 |
| 6 | A-2 ディレイのBPM同期 | 音MAD系で需要。UI側の換算だけなら保存形式を変えずに済む | 小〜中 |
| 7 | A-1 BPM指定の入口 | 同上。素材BPMの扱いが仕様判断 | 小〜中(判断待ち) |
| 8 | A-6 マルチカム同時プレビュー | 作業効率に効くが、重い。まず静止サムネイル版から | 中〜大 |
| 9 | E#67 VST3のMac実機確認 | 検証作業中心 | 中 |

### 波分け案(1波 = 3〜5件)
- **第1波(小さく安全・不具合修正寄り)**: A-7、A-8(判断後)、E#61(UI配線)、A-4
- **第2波(音声パラメータ拡張)**: A-3、A-2(UIでBPM→秒換算)、A-1(判断後)
- **第3波(重い)**: A-6(まず静止サムネイル版)、E#67 のMac実機検証、A-5(判断後)
- 見送り候補: E#77(最終合成のGPU化)、E#75(学習モデルの同梱が前提)、E#69 のネイティブ AV1/VP9/WebP(OS標準では書けない)

---

## 判断待ち(仕様の意味が変わるため、実装推奨には入れない)

### 1. A-5 速度ランプ中の音程保持
- 現状の仕様: ランプ中は速度に応じて音程が変わる(レコード盤風。`AudioRemap.swift:85-91` のコメントで明記された設計)。
- 選択肢:
  - (a) 現状維持(「音程を保つ」は一定速度のときだけ)。UIにその旨を表示する。
  - (b) ランプでも `keepPitch` が既定のとき音程を保つ。既存プロジェクトのランプ付きクリップの音が変わる(再生・書き出しとも)。
  - (c) ランプ専用に「音程を保つ」トグルを別に持たせ、既定は現状どおり(既存の音は変わらない)。
- **推奨: (c)**。既存プロジェクトの音を変えずに、必要なときだけ使える。実装は大きめなので第3波。

### 2. A-1 BPM指定でテンポを合わせる
- 選択肢:
  - (a) 「素材BPM」と「目標BPM」を手入力すると速度倍率を計算して反映する(速度欄に足す)。
  - (b) 素材BPMは既存のビート検出から自動入力し、目標BPMだけ入力する。
  - (c) プロジェクトBPMを持ち、全クリップを合わせる機能にする(プロジェクト形式に項目が増える)。
- **推奨: (b)**(検出結果を使えて、プロジェクト形式を変えない)。ただし倍率が 0.25〜4 の外になる場合に丸めるか警告するかは要確認。

### 3. A-8 ラウドネス正規化の直し方
- 現状の仕様: 書き出し用ミックスは ±1 に切ってから測る。
- 選択肢:
  - (a) ミックスは ±1 を超えて Float のまま書き、正規化段で「測る → ゲイン → クランプ」にする(正規化オフのときは今と同じ ±1 で書く)。
  - (b) 正規化オン時だけ、ミックス後にリミッターを入れてから測る(音が変わる。ダイナミクスの扱いが仕様判断)。
- **推奨: (a)**。正規化オフ時の出力が従来とビット同一に保てる。ただし正規化オフでもオーバーしたミックスは今も歪む(これは別件で、クリップ=仕様かどうかの判断が要る)。

---

## 付記(調査中に気づいたこと)
- `ObjectMaskTests.swift:177` の `testBoundingRectUsesTopLeftOrigin` は、名前と中身の向きが食い違っている可能性がある(`ObjectMask.swift:320-322` のコメントが前提を述べている)。A-7 の修正時に一緒に整理するとよい。
- 元資料(ymm4-audit)の置き場所が `~/workspace/moviecut-specs/` と指示書にあるが、現在のMacには無い。第4章対応表と突き合わせたい場合は、ファイルの場所を教えてもらえれば追記できる。
