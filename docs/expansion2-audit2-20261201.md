# 棚卸しレポート2(候補B＋C＋D:バグ・形式・取り込み系)

- 作成日: 2026-12-01 / 対象: ブランチ `audit/expansion2-20261201`(起点 10bafc5)
- 調査方法: 現行コードの読み取りと grep・git 履歴の確認のみ。**コードは変更していない。ビルド・テストも実行していない**(「テストがある」は存在するだけで、通るかは未確認)。
- 判定語: **残っている**(現行コードで再現しうる)/ **直っている** / **到達しない**(無効・実害なし)/ **判断待ち**(仕様の意味を変える判断が要る)。
- 表記: `ファイル:行` は `Sources/` 配下(MovieCutCore = 中身、MovieCut = アプリ UI)。行番号は 10bafc5 時点。
- 規模感: 小(〜数十行・1ファイル)/ 中(複数ファイルかテスト込みで半日程度)/ 大(新機能並み)。

## 先に伝えておくこと(調査の限界)

1. **元資料がこの Mac に無い**。`~/workspace/moviecut-overnight-2026-11-19/PROGRESS-2.md`(VM 側)も `(ローカルの作業フォルダ)/moviecut-bughunt-briefs/out2/A08-uisheets2-claude.md` も存在しない(`find` でも見つからず)。そのため B-1 の A08 は**原文の指摘と 1 件ずつは突き合わせられていない**(下記 B-1 参照)。B-2〜B-4 は指示書の項目名だけを手がかりに、現行コードで再判定した。
2. 指示書は「A08 は修正未着手」と書いているが、**git 履歴では A08 の修正が 3 バッチで入って統合済み**(B-1)。指示書の前提と食い違うので、原文を持っている側で確認してほしい。
3. 「約95件の未対応」のうち、指示書に抜粋として挙がった項目だけを見た。抜粋外の項目は見ていない。
4. 実 .prproj ファイルでの検証は未実施が前提(候補D)。実機(実 VST3 プラグイン・実 VOICEVOX・実 SoundFont)での挙動も未確認で、コードの読みだけの判定。

---

## 候補B

### B-1. A08(UI シート第2弾レビュー・約19件)

**判定: 約19件すべて修正済み(HEAD の祖先に統合済み)。原文との 1 対 1 の照合は不可。**

- `66fba64 統合: A08修正 (fix/a08-20261124)` は HEAD(10bafc5)の祖先(`git merge-base --is-ancestor` で確認)。
- 修正コミットは 3 バッチ + 是正 1 件。件数はコミットメッセージの項目を数えると 4 + 4 + 11 = 19 件で、指示書の「約19件」と一致する。
  - `2ca734f` バッチ1 画面収録(4件): 映像 PTS でセッション終了を揃える(`MovieCut/ScreenRecorder.swift` の `lastVideoPTS`)/ 準備中の取り消しでキャプチャが残らない(`startCancelled`、同:67,137,166,176,180)/ 収録中はシートを閉じさせない / `streamError` で正常ファイルを失敗扱いしない(`stop()`)。
  - `c3f65db` バッチ2 台本・候補・字幕・Remix(4件): セリフ変更で VOICEVOX アクセントを破棄(`MovieCutCore/ScriptTable.swift:89`)/ 候補プレビューに世代番号(`MovieCut/ProjectModel+Candidates.swift:14,48-49`)/ 字幕の延長を次の字幕で頭打ち(`MovieCutCore/SubtitleQuickAdd.swift:68-71`)/ Remix 仮想列の上限と 3600 秒制限(`MovieCut/RemixSheet.swift:28-29`)。
  - `4dbe41e` バッチ3 シート後半(11件): マルチカムのキー上限(`AngleKeyModifier`)と手入力保護(`LoudnessSheet` の `edited`)/ イーズ数値欄の丸め確定防止(`MovieCut/EaseCurveEditor.swift:180-186` の `shouldCommit`)/ 話者分離の方式切替で再実行 / ラウドネス・テイク比較の結果鮮度(`TakeCompareSheet.swift:14,48` の `metricsKey`)/ 自動化の出力先の無害化と専用フォルダ化(`MovieCutCore/AutomationExport.swift:155,169` の `sanitizedBaseName`)/ シートの失敗理由表示(`RollSlipSheet.swift:11,56` の `failureReason` ほか)/ 非有限値ガード / AppleScript 結果返却の MainActor 化。
  - `1ab110c` A08 IN-1 是正: ショートカット受け取りフォルダを `DataLocations.shortcutsInbox` 経由に。
- 上のうち上記の `file:行` は現行 HEAD で grep により存在を確認した(コミット差分の写しではない)。
- 回帰テストは `Tests/MovieCutTests/A08UISheets2Tests.swift`(3件)と `UISheets2A08Tests.swift`(2件)だけで、19件の全部はテストで固定されていない。
- **注意**: 原文が手元に無いので「原文の19件 = 上の19件」は件数の一致からの推定。原文に上のどれにも当たらない指摘が残っていないかは、原文を持っている側で確認が必要。

### B-2. 第1部の未対応(仕様判断系・6件)

| 項目 | 判定 | 根拠(現状) | 判断なしで実装 | 規模 |
|---|---|---|---|---|
| 5.1書き出しでモノラル素材のパンが効かない | **残っている** | 1ch 素材は `surround51Placements` が C(センター)だけに置く(`MovieCutCore/MultichannelAudio.swift:274`。`.firstPair` 指定時のみ L/R)。5.1 ミキサーのパンは L/R の出力にだけ掛かる(`MovieCutCore/AudioMixer.swift` の 5.1 経路、`if it.panEnv != nil, o == ch51L \|\| o == ch51R` と `coef` の分岐、約 985-1020 行)ので、C だけに出るモノラルにはパンもパンのキーフレームも効かない。ステレオ書き出し側(`AudioMixer.swift:685-695`)はモノラルを L/R 複製してから掛けるので効く。 | 判断待ち | 小 |
| ノーマライズの測定範囲 | **残っている** | `normalizeGain` は `it.startFrame..it.endFrame`(`AudioMixer.swift:740`)を測る。この範囲は書き出し範囲でクリップされている(`AudioMixer.swift:605-611` で `sf = start - shift`、`ef = min(total, …)`、負の頭は切る)。範囲書き出しでは範囲内だけを測るので、全体書き出しと目標音量への補正量が変わる。 | 判断待ち | 小〜中 |
| 連番画像の桁数グループ分け | **残っている** | グループの鍵に `digits` が入っている(`MovieCutCore/ImageSequence.swift:106-112` の `GroupKey`)。`frame_1`〜`frame_12` は桁数 1 と 2 の 2 グループに割れる。 | 判断待ち | 小 |
| 読み辞書・台本の往復エスケープ無し | **残っている** | 読み辞書は `serialized` が `"\(word),\(reading)"`(`MovieCutCore/ReadingDictionary.swift` 末尾)で、`parse`(同 105-120)は最初の `,` `\t` `=` で区切る。表記に `,` `=` タブを含む語、`#`/`※` で始まる語は往復で壊れる。台本テキストは `VoiceScriptExport.make`(`VoiceScriptExport.swift:27-29`)が `名前: 本文 \| 字幕` と書く。本文に ` \| `、名前に `:` を含むと読み直しで別の分割になり、改行を含む本文は行が割れる。**台本 CSV(`ScriptCSVRoundTrip.swift`)は RFC 4180 の引用符つきで対象外**。 | 判断待ち(ファイル形式が変わる) | 中 |
| img2webp 予備経路の引数リスト肥大 | **残っている** | `Img2WebPComposer.arguments`(`MovieCutCore/FFmpegExport.swift:261-270`)は全コマの**絶対パス**を引数に並べ、`-d` も差し込む。`convertToAnimatedWebPViaImg2WebP`(同 352-368)がそのまま 1 回の起動に渡す。コマ数の上限もない。 | **できる**(カレントを `frames/` にして相対名 `frame000001.png` を渡す。1コマ約 16 バイトに減る。それでも足りない超長尺は、コマ数の上限を設ける判断が別途要る) | 小 |
| Project.save に大きさ検査が無い | **残っている** | `Project.save` は `encoded().write(to:)` だけ(`ProjectIO.swift:24-26`)。読む側は 64MiB 超を拒否する(`InputLimits.swift:6`、`ProjectIO.swift:6`)。アプリの保存経路も `ProjectModel.encodeForSave` → `FileWrapper`(`MovieCut/ProjectDocument.swift:45-69`)で検査なし。自動保存の写しだけは同じ上限で書かない(`AutosaveRecovery.swift:57-59`)。 | **できる**(書く前に上限超過ならエラーにして保存しない/警告。上限の数字は読み側と同じ) | 小 |

**選択肢と推奨(判断待ち 4 件)**

- 5.1 のモノラルのパン: (a) 現状維持(モノラルは C。5.1 の慣習どおり)/ (b) パンが設定されたモノラルだけ L/R に振り分け、設定が無ければ従来どおり C。**推奨 (b)**(パンを設定した意図が音に出る。設定なしの既存プロジェクトの音は変わらない)。
- ノーマライズ: (a) 現状維持(書き出す範囲で測る)/ (b) 常にクリップ全体(速度・フェード後の全長)で測る。**推奨 (b)**(範囲書き出しと全体書き出しで同じクリップの音量が変わらない)。ただしラウドネス測定(`LoudnessAnalysis`)との整合も要確認。
- 連番の桁数: (a) 現状維持/ (b) 桁数が違っても同じ前後文字列なら 1 グループにし、桁数は最大に合わせる(0 埋めなし・ありの混在は欠番扱い)。**推奨 (b)**。ただし「別の連番が同じ名前になる」誤結合の危険があるので、混在時は注意表示を出す。
- 読み辞書・台本: (a) 現状維持 / (b) 書式にエスケープ(例: `\,` `\\` `\n`)を足す。読み辞書は引用符つき CSV 化が現実的。**推奨 (b)**。古いファイルも読めること(エスケープ無しの行は従来どおり)を条件にする。

### B-3. 未確認の指摘(推測段階)

| 項目 | 判定 | 根拠 | 判断なしで実装 | 規模 |
|---|---|---|---|---|
| **B01** `sanitize` の丸め対象外(keyframes の t・v、speedRamp、effects の params) | **到達しない(実害なし。後続の記録と同じ)** | `sanitizeLoaded`/`sanitize`(`InputLimits.swift:~118-160`)は keyframes・speedRamp・effects を丸めない。ただし使う側で止めている: `Animation.normalized` が非有限を除く(`Animation.swift:246`)、キーフレーム生成時に非有限を 0 に(同 197-198)、`SpeedRamp` も非有限を除く(`SpeedRamp.swift:20-21,44`)、`Effect` の params は読み込み時に非有限を捨て(`Effect.swift:267`)、値の取得も非有限なら既定値(同 17)。JSON は NaN/Inf を表せず、有限の巨大値は補間で上限に収まる。 | — | — |
| **B02** `missingVideos` の恒久化 | **直っている** | 記録は「ファイルの更新日時+サイズ」の署名つきで、変わったら記録と古い generator を捨てる(`MovieCutCore/RenderAssets.swift:487-500` の `isMissingVideoLocked`、記録は 540)。 | — | — |
| **B02** `sequentials` のキャッシュ鍵に `exact` が無い | **残っている** | `sequentials[src]`(`RenderAssets.swift:473-477`)は素材パスだけが鍵で、最初に作った `SequentialVideoFrames` が `exact` をクロージャに捕まえる。同じ素材を「一定速度のクリップ」と「速度変更/逆再生/フリーズのクリップ」の両方で使う書き出しでは、後から来た側が先の `exact` の fallback を使う(フォールバック経路に限る)。 | **できる**(鍵に `exact` を足す) | 小 |
| **B02** AutomationExport にプラグイン・VST3 提供元が渡されない | **残っている** | `AutomationExport.run` は `ExportJob.run(...)` を提供元なしで呼ぶ(`MovieCutCore/AutomationExport.swift:121-124`)。アプリ本体の書き出しは `pluginEffectProviders: AppServices.pluginEffectProviders, vst3Provider: AppServices.vst3EffectProvider` を渡す(`MovieCut/ProjectModel.swift:855`、`ExportQueueController.swift:58`)。CLI も `vst3Provider` を渡す(`moviecut-cli/main.swift:50`)。ショートカット/AppleScript 経由の書き出し(`MovieCut/MovieCutIntents.swift:71`、`ScriptCommands.swift:58`)だけ、プラグイン効果・VST3 が効かない。 | **できる**(`run` に任意引数で提供元を足し、2 つの呼び出し側から渡す。`AppServices` は MovieCut 側にあるので Core には直接置けない) | 小 |
| **B03** FFmpeg 起動前キャンセルの terminate | **直っている** | `ProcessBox.launch` が起動の判定とキャンセルを同じ鍵の中で行い、キャンセル済みなら起動しない。`cancel()` は起動済みのときだけ terminate(`FFmpegExport.swift:~446-475`、`runFFmpeg`/`runImg2WebP` の `guard try box.launch`)。 | — | — |
| **B03** stderr 末尾チャンクの取りこぼし | **残っている** | 終了ハンドラで `readabilityHandler = nil` にするだけで、パイプに残った分を読み切らない(`FFmpegExport.swift:~390,~430`)。終了直前の stderr(エラー本文の最後の行)が欠けうる。 | **できる**(終了ハンドラで `readDataToEndOfFile` してから `tail` を作る) | 小 |
| **B03** 上書き時の「消してから移動」(4経路) | **残っている** | `try? removeItem(at: url)` の直後に `moveItem`: FFmpeg `FFmpegExport.swift:345-346`、GIF `GIFExporter.swift:122-123`、APNG `APNGExporter.swift:98-99`、連番画像 `ImageSequence.swift:231-232`。移動に失敗すると、既存の書き出し結果が先に消えている(追加で `PngWavExporter.swift:165-166` の WAV も同型。通常の動画書き出し `Exporter.swift:211` は、既存を先に消してから直接書く別の形で、同じく失敗時に既存が残らない)。 | **できる**(`FileManager.replaceItemAt`、または失敗時に退避から戻す。出力先が既存ファイルのときだけの話で、仕様の判断は不要) | 小(経路ごとに) |
| **B03** ClipListing の数式インジェクション | **直っている** | `formulaSafe`(`ClipListingExport.swift:14,19-20`)が `= + - @` で始まる文字列を無害化する。細かい点: 先頭がタブ・CR のセルは対象外(表計算側の扱い次第)。 | — | — |
| **B03** GIF・APNG の fps 未検証 | **残っている(UI/CLI は検証済み、ライブラリ層は無検証)** | `validFPS` はある(`GIFExporter.swift:32-34`、`APNGExporter.swift:34`)が、`GIFOptions.init`/`APNGOptions.init` は fps をそのまま保持し(`GIFExporter.swift:26-28`)、`export` の中でも検証していない。CLI は `validFPS` を使う(`moviecut-cli/main.swift:437`)。直接 API を叩く経路(0 や NaN)では計画の `1 / fps` が非有限になる。 | **できる**(`init` で範囲に丸めるか、`export` の先頭で弾く) | 小 |
| **B04** Ducking の自己ダッキング | **到達しない(構造上起きない)** | ダッキングを受けるのは `supportsDuck`(`type == .audio && !isFreeze && !isTreatedAsVoice`、`Ducking.swift:64`)で、声の区間は `isVoiceSource`(ボイス + 声指定の音声)から作る(`Ducking.swift:78-85`)。声指定にしたクリップはダッキング対象から外れるので、同じクリップが自分の声で自分を下げることはない。ミキサー側も `Clip.supportsDuck(c)` で二重に守る(`AudioMixer.swift:629,897`)。仕様判断として見送られた記録とは矛盾しない。 | — | — |
| **B04** AudioWaveform の二重生成 | **残っている** | `AudioWaveformCache.waveform(url:)`(`AudioWaveform.swift:212-218`)は「キャッシュに無ければ作る」だけで、作成中の重複排除が無い。同じ素材の波形を同時に 2 か所が要求すると 2 回デコードする。 | **できる**(実行中タスクを鍵で共有) | 小 |
| **B05** SoundFontRenderer の NaN 位置クラッシュ | **到達しない(ガード済み)** | ノート側で `sd.isFinite`・`note.duration.isFinite`・`pd.isFinite` を確認(`SoundFontRenderer.swift:24,34,39`)。`step` は `pow(2, cents/1200)` で、cents は Int の gen 値の有限な和なので非有限にならない(同 98-100)。`pos >= endPos` で打ち切ってから `Int(pos)` を取る(同 169-178)。 | — | — |
| **B05** delay 中も再生位置が進み頭欠け | **残っている(仕様どおりの可能性あり → 判断待ち)** | `render` は `level` が 0 の間(delay 中)も `pos += step` する(`SoundFontRenderer.swift:172`)。つまり遅延中にサンプルの頭が捨てられる。SF2 仕様の `delayVolEnv` は「キーオンからアタック開始までの遅延」で、サンプル再生自体はキーオンから進む、と私は理解している(要確認)。その場合は現状が仕様どおりで、「頭欠け」は SF2 では正常。 | 判断待ち | 小 |
| **B05** 符号なし項目を Int16 で読む | **到達しない(実害なし)** | ジェネレータ値は全て `Int16(bitPattern:)` で読む(`SoundFont.swift:220`)。符号なしなのは keyRange/velRange(別処理 `:216-217`)で、sampleModes(`&3` を取るだけ)・exclusiveClass などは仕様上 32767 を超えない。shdr の `pitchCorrection` は `Int8`、`originalPitch` は `UInt8` で別に正しく読んでいる(`:195-196`)。 | — | — |

**判断待ち(B05 delay)**: 選択肢は (a) 現状維持(SF2 仕様どおり)/ (b) delay 中は再生位置を止めて頭を保つ。**推奨 (a)**。

### B-4. 第2部の未対応(抜粋)

| 項目 | 判定 | 根拠 | 判断なしで実装 | 規模 |
|---|---|---|---|---|
| VOICEVOX アクセント核だけの変更が合成音声に反映されない | **残っている** | 合成は編集後の `accent_phrases` をそのまま `/synthesis` に渡す(`MovieCutCore/VoicevoxClient.swift:107,134`)。エンジンは各モーラの `pitch` 値で声を作り、`accent`(核位置)は pitch の再計算に使われるだけなので、核だけを変えて pitch を更新しないと音が変わらない。`/mora_pitch`(または `/mora_data`)を呼ぶ処理は無い(`mora_pitch` を grep しても 0 件)。 | **できる**(合成前に `/mora_data` でモーラ高さを再計算。実エンジンでの確認が要る) | 中 |
| VST3 実経路の遅延補償 | **残っている** | プロセッサは `latencyFrames` を持つ(`MovieCutCore/Plugins/VST3HostProcessor.swift:30,101,169`)が、**それを使う側が無い**(`headTrimFrames`/`.latencyFrames` の参照は契約の型定義だけ。ミキサー・`AudioFxChain` は読まない)。遅延のあるプラグイン(リニアフェイズ EQ・リミッター等)は、そのぶん音が遅れる。 | **できる**(頭を捨てて後ろにテイルを足す)。ただし実プラグインでの検証が要る | 中 |
| 複数音声クラスを持つ VST3 バンドルの対象クラス選択 | **残っている(判断待ち)** | 常に「最初の音声モジュールクラス」を使う(`Plugins/PluginAudioEffect.swift:206`)。ブリッジ側は CID 指定に対応(`Bridges/MovieCutVST3Host/MovieCutVST3Bridge.cpp:470-473`)だが、`VST3Slot` に CID の項目が無い(`AudioFxVST3.swift:35-49`)ので選べない。 | 判断待ち(保存形式に項目が増える) | 中 |
| プレビューのカメラ座標変換(C13/A04/A06 同型) | **残っている** | `CameraMath.map/unmap` は定義されているが(`Camera.swift:235,242`)、プレビューの当たり判定・ハンドル・スナップ(`PreviewView.swift`、`PreviewPicking.swift`、`PreviewSnap.swift`)は一切呼んでいない(カメラ参照は 0 件)。カメラが効いた状態で、画面上の見た目とクリックしたクリップ・ハンドル位置がずれる。 | **できる**(当たり判定とハンドル描画に `map`/`unmap` を通す。回転カメラ時のハンドルの形は見た目の判断が少し要る) | 中 |
| MIDI のトラック間プログラム変更 | **残っている** | チャンネル状態の辞書をトラックをまたいで共有するが、トラックを順に読むので時刻順にならない(`MidiFile.swift:160-165` のコメントが近似と明記、`:223-224`)。別トラックに置かれたプログラムチェンジが、先に読んだトラックのノートに効かない。 | **できる**(全トラックのイベントを tick で併合して処理) | 中 |
| 試聴へのトラック音量・パン反映 | **残っている** | 試聴用プロジェクトは新しい素のトラックにクリップを入れる(`AudioAudition.swift:60-68`)ので、元のレイヤーの音量・パン・(複合の中の)トラックゲインが効かない。ミキサー本体は `audibleClipsWithTrackMix` で反映している(`AudioMixer.swift:602`)。ドキュメントの「ミックスの中でどう鳴るか」と食い違う。 | **できる**(トラックの設定を試聴用トラックへ写す) | 小 |
| スペクトル消音の左右逆相 | **残っている** | ノイズプロファイルを `(l + r) * 0.5` のモノラルから作る(`SpectralDenoise.swift:127-132`)。左右が逆相の素材ではほぼ無音になり、プロファイルが誤る。 | **できる**(左右それぞれのパワーから作る) | 小 |
| 他形式取り込みでの映像・音声の二重再生 | **残っている(Premiere 取り込みで構造上起きうる)** | prproj の映像トラックのクリップは `.video`、音声トラックのクリップは `.audio` で別々に作る(`PrprojImport.swift:~575-585`)。MovieCut の `.video` クリップは自分の音声も鳴らす(`AudioMixer.swift:602` の対象型に `.video` がある)ので、Premiere で「リンクされた映像+音声」だった素材は取り込み後に**同じ音が二重に鳴る**。FCP XML 取り込みも同様に、リンク音声を判別する処理は見当たらない(`FcpXml.swift` に dedupe 無し)。書き出し側は「動画の音は映像に付随」と注記している(`FcpXml.swift:296-298`)。 | 判断待ち | 中 |
| fps 不一致系 | **未確認** | prproj はシーケンスの fps を採る(`PrprojImport.swift:327`)、FCP XML は rate から(`FcpXml.swift:786-806`)。素材 fps とのずれを個別に扱う処理は見当たらないが、具体的な不具合の再現までは追っていない。 | — | — |
| 解析結果の適用時のスナップショット照合(A04 同型群) | **残っている** | 裏で解析 → `await` 後に適用する経路が、クリップの存在だけ見て内容は見ていない: 自動リフレーム(`MovieCut/ProjectModel+Reframe.swift:27-34`。`canAutoReframe` は開始前の判定のまま)、フィラーカット(`ProjectModel+Filler.swift:19,30`。結果は開始時のクリップ基準の秒)、被写体追跡(`ProjectModel+ObjectTracking.swift:91-111`、`onDone` へ素通し)。解析中にトリム・分割・移動すると、ずれた位置に適用される。切り抜きは対象外(修正済み)。プロジェクト全体の版(`projectRevision`)は `TimelineView`/自動保存でしか使われていない。 | **できる**(開始時のクリップと適用時のクリップが同じか比べ、違えば捨てて理由を出す) | 小〜中 |
| テンプレートへの立ち絵・シーン定義の同梱 | **現状は常に同梱される(選択はできない)→ 判断待ち** | `ProjectTemplate.make(from:parts:)`(`ProjectTemplate.swift:46-95`)は元のプロジェクトのコピーから始め、`tracks`/`characters`/`markers`/設定を `Parts` で削るが、`tachies` と `scenes` は削らない。`Parts` に立ち絵・シーン定義の項目が無いので、含める/含めないを選べない。 | 判断待ち | 小 |
| ProjectDocument の保存前倒し記録と復旧フラグの未解除 | **残っている(2点)** | (1) 前倒し記録: `fileWrapper` が書き込みの完了前に、最近使った項目と世代バックアップの記録を主スレッドへ投げる(`MovieCut/ProjectDocument.swift:62-69`)。書き込みが失敗しても記録が残る。(2) 復旧フラグ: `restoredFromRecovery` を立てるだけで下げる場所が無い(`ProjectModel+Recovery.swift:62,78`、`ProjectModel.swift:211`)。復元した書類を保存しても `edited` が真のままで、保存後も復元用の写しが閉じるまで消えない。保存後にクラッシュすると保存済みの内容を「未保存の編集」として復元に出す。 | **できる**(2) は保存成功時にフラグを下げる、(1) は書き込み成功後に記録 | (1) 中 / (2) 小 |

---

## 候補C(プロジェクト形式の懸念 N-1〜N-9)

照合元: `docs/project-format-audit-r6.md` §5。**台帳(本リポジトリ外)は見ていない**ので、「台帳との食い違い」は、この監査文書(2026-11-20 時点)と現行コードの差として書く。

| ID | 現行コードでの状態 | 根拠 |
|---|---|---|
| **N-1** 型違いの既知キーの扱いが不揃い | **一部だけ解消。不揃いは残る** | 退避(`extra` へ戻す)の対象が増えた: `targetTrackId`・`multicams`・`tachies`・`camera`・`mediaMetadata`・`smartCollections`・`readingDictionary`・`scenes`・`reviewComments`・`transcriptScripts`・`scriptText`(`MovieCutCore/Project.swift:136-147`)。退避が無い: キャラクター全項目、レイヤーの `hidden`/`muted`、クリップの基本項目、`rangeIn`/`rangeOut`/`subtitleY`、`markers`、`bg` など。統一方針は仕様判断のまま。 |
| **N-2** `mediaFingerprints` 等が 1 要素の型違いで全体消失 | **残っている(退避が足りない)** | `mediaFingerprints`・`mediaHints`・`proxyLinks`・`proxyAssets`・`mediaPool` は `l.value(...) ?? [:]/[]`(`Project.swift:110-115`)で、型違いなら空で読まれ、**`extra` へも戻されない**(`Project.swift:136-147` の退避リストに無い)。要素型(`MediaFingerprint`・`MediaHint`)は合成 Codable で厳格(`MediaFingerprint.swift:10-13`、`Project.swift:9-13`)なので、1 件の `size` 欠落などで全件が消え、次の保存で失われる。影響するキー: **`mediaFingerprints`・`mediaHints`・`proxyLinks`・`proxyAssets`・`mediaPool`(再リンク・プロキシの手がかり)、`markers`、`rangeIn`/`rangeOut`、`subtitleY`**。他のキーと同じ退避パターンを足すだけなので判断は要らない(実装推奨に入れる)。 |
| **N-3** パッケージ化で複合・シーン内素材と mediaPool が対象外 | **複合・シーン・マルチカムの未使用アングルは対応済み。`mediaPool` の未使用素材は未対応** | `MediaPackage.plan` が `walk` で複合クリップの内側・シーン定義・マルチカムの全アングルも集める(`MediaPackage.swift:~86-107`)。`mediaFingerprints`/`mediaPool` のキーはパッケージ後のパスへ付け替える(同 ~113-117)。ただし素材プールにだけある(クリップに使われていない)素材は `mapping` に無いので **コピーされず絶対パスのまま**(`p.mediaPool.map { mapping[$0] ?? $0 }`)。`mediaHints` のキーは元の絶対パスのまま(`hints[src]`、同 ~64)。GAP-17 としての扱い(仕様判断)は台帳側の記録のまま。 |
| **N-4** `referencedSources` が入れ子を見ない | **直っている** | 複合の内側とシーン定義の中の参照も数える(`MediaFingerprint.swift:62-80` の `walk`)。 |
| **N-5** 空の `characters`/`tracks` が既定に復活 | **残っている(意図的仕様のまま)** | `if let v …, !v.isEmpty { characters = v }`(`Project.swift:99-101` 付近、コメントに「Electron 版: 空配列・欠落のときは既定に戻す」)。再確認のみ、変更なし。 |
| **N-6** `type` が文字列でないと `"unknown"` に置換 | **残っている** | `ClipType` の読みが `(try? decode(String.self)) ?? "unknown"`(`Project.swift:445`)。元の値は失われる。 |
| **N-7** `extra` の数値は Double | **残っている** | `JSONValue.number(Double)`(`JSONValue.swift:7`)。2^53 超の整数の未知キーは精度が落ちる。正規化(クランプ)をかけて書き戻す型も同じ(`Crop`、`Marker` 色など)。 |
| **N-8** 拡張子の取り残し | **コード内のリテラルは対応済み。他は残る** | `MediaPackage.write` は `ProjectFileExtension.current` を使い(`MediaPackage.swift:~120`)、`ProjectTemplate.fileExtension` も `ProjectFileExtension.current`(`ProjectTemplate.swift:8`)。残り: `ProjectFileExtension.swift:9` の定数本体、`ProjectDocument` の UTType 宣言と `Scripts/make-app.sh` の Info.plist、**`moviecut-cli/main.swift:542,746,786,823` の `"mcpjc"` リテラル**と、`MovieCut/ScriptCommands.swift:11-12` のコメント。 |
| **N-9** パッケージ書き出しが途中失敗でアトミックでない | **残っている** | `MediaPackage.write`: 素材を 1 つずつ「消してからコピー」し、そのあとに本体を書く(`MediaPackage.swift:~108-122`)。途中失敗で素材だけ残る(コメントにも明記)。 |

`docs/project-format-audit-r6.md` との食い違い(更新が要る点): N-3 の①②(複合・シーン内、`mediaFingerprints` の鍵)は既に変わっている。N-4 は直っている。N-8 の `MediaPackage`/`ProjectTemplate` は直っている。文書側の記述が古い。

---

## 候補D(Premiere 取り込み)

対象: `Sources/MovieCutCore/PrprojImport.swift`(727 行)。実 .prproj での検証は未実施が前提。以下の「追加実装の規模」は、**形式の中身(キーフレームの文字列形式、TimeRemapping の構造、ブレンドモードの値表)を実ファイルで確認できていない**前提の見積もり。

| 項目 | 現行の変換器 | 追加実装の規模 | 備考 |
|---|---|---|---|
| トランジション | **カットとして取り込み、レポートに残す**(`convertTrack` の `TransitionItems` 走査、理由「トランジションは読み込まず、カットとして扱いました」) | 中 | MovieCut は入/出トランジションを持つ(`Project.swift:497-498`)。Premiere はクリップ間に跨る形式なので、名前対応表+前後クリップへの割り振り。FCP XML 取り込みに同種の処理(`FcpXml.swift:884-906`)があり参考にできる。 |
| 他エフェクト | **読み込まずレポート**(`applyComponents` の `default`) | 大(対応表次第で小さく切れる) | Motion/Opacity/Volume 以外は全て落ちる。対応エフェクトを 1 つずつ足す性質(ガウスぼかし・色補正など)。一覧化できていない。 |
| キーフレーム(静止値以外) | **静止値だけ読み、キーフレームがあったことを注記**(`paramStaticFields`、`animatedParams`) | 中〜大 | `<Keyframes>` は文字列。MovieCut 側のキーフレーム(`Animation.swift`)は十分あるが、補間種別・時刻の tick 変換が実ファイル未確認。 |
| 速度ランプ | **一定速度として扱い、レポート**(`TimeRemapping` を検出) | 中〜大 | MovieCut に `speedRamp`(`Project.swift:514`)はある。`TimeRemapping` のキー列の構造が未確認で、実ファイル無しでは危うい。 |
| ネスト(入れ子シーケンス) | **クリップごと落とす**(`SequenceSource` は `return nil`、レポート) | 中〜大 | タイムラインからクリップが消えるのでデータ欠落の大きい項目。MovieCut の複合クリップ(`Clip.tracks`)へ再帰変換する形が自然。循環・深さの上限も要る。 |
| 字幕トラック | **件数だけレポート、中身は読まない**(`CaptionDataClipTrack`) | 中 | 本文・時刻の取り出し(キャプションの内部形式が未確認)と、MovieCut の字幕クリップへの変換。 |
| 生成素材 | **落としてレポート**(FilePath が数字のみ → カラーマット等) | 小〜中 | ColorMatte だけなら単色の図形クリップで済む。その他の生成素材(タイトル・バーなど)は大。 |
| クリップマーカー | **読まず、注記だけ**(`MarkerOwner`、1 回だけ) | 小 | シーケンスのマーカーは読み込み済み(`convertMarkers`)。クリップ内の位置を時刻に直して `markers` に足す。 |
| アンカーポイント | **読まず、レポート**(0.5/0.5 以外のとき) | 大(判断待ち) | MovieCut の `Clip` にアンカーの項目が無い。回転・スケールの中心が変わるので、位置補正で近似するか、機能を足すかの判断が要る。 |
| 横だけのスケール | **読まず、レポート**(Uniform Scale が偽で幅≠高さのとき) | 大(判断待ち) | `Clip` に横縦別スケールが無い(画像・映像は `w`/`h` の扱いが種別で違う)。仕様判断。 |
| ブレンドモード | **読まず、レポート**(値 18 以外) | 小〜中 | MovieCut に `blendMode`(`Project.swift:558`)がある。Premiere の整数値表が必要(実ファイル/資料で確認)。FCP XML 側は書き出しで「対応が未検証」として落としている(`FcpXml.swift:623`)。 |

---

## 実装推奨リスト(判断なしで実装できるもの)

データ損失・保存の信頼性 > 日常で困るもの、の順。

**A. データ損失・保存の信頼性**
1. **`Project.save`/保存経路に 64MiB 検査**(B-2)— 保存できても開けないファイルを作らない。小。
2. **型違いで消える保存キーの退避**(N-2)— `mediaFingerprints`・`mediaHints`・`proxyLinks`・`proxyAssets`・`mediaPool`・`markers`・`rangeIn/Out`・`subtitleY` を、既存の退避パターンに揃えて `extra` へ戻す。再リンクの手がかりを守る。小〜中。
3. **上書き時の「消してから移動」4+2 経路**(B03)— 失敗時に既存の書き出しを失わない。小(経路ごと)。
4. **解析結果の適用前にクリップを照合**(B-4 A04 同型群: リフレーム・フィラー・追跡)— ずれた位置に適用しない。小〜中。
5. **復旧フラグを保存成功で下げる**(B-4 ProjectDocument (2))— 保存済みの内容が復元に出ない。小。
6. **パッケージ書き出しの途中失敗**(N-9)と **`mediaPool` 未使用素材の同梱**(N-3 残り: 仕様判断済みの範囲なら)— 台帳の扱い(GAP-17)を確認のうえ。中。

**B. 日常で困るもの**
7. **AutomationExport にプラグイン・VST3 提供元を渡す**(B02)— ショートカット/AppleScript 経由の書き出しでエフェクトが消える。小。
8. **試聴へのトラック音量・パン反映**(B-4)。小。
9. **プレビューのカメラ座標変換**(B-4 C13/A04/A06)— カメラ使用時にクリック・ハンドルがずれる。中。
10. **img2webp の引数を相対名に**(B-2)。小。
11. **stderr の読み残し対策**(B03)/ **GIF・APNG の fps をライブラリ層で検証**(B03)。小。
12. **`sequentials` の鍵に `exact`**(B02)/ **波形の二重生成の排除**(B04)。小。
13. **MIDI のトラック間プログラム変更を tick 併合で**(B-4)。中。
14. **スペクトル消音の逆相対策**(B-4)。小。
15. **VOICEVOX アクセント核の変更を反映**(`/mora_data` で再計算。実エンジン確認が要る)。中。
16. **VST3 の遅延補償**(実プラグインでの確認が要る)。中。
17. Premiere 取り込み(候補D)のうち、判断が要らず規模の小さいもの: **クリップマーカー**(小)、**ColorMatte の生成素材**(小〜中)、**ブレンドモード**(値表の確認後・小〜中)、**ネスト**(データ欠落が大きいので優先度は高い・中〜大)。

## 判断待ちリスト(選択肢と推奨)

| 項目 | 選択肢 | 推奨 |
|---|---|---|
| 5.1 モノラルのパン | (a) 現状維持(C のみ)/(b) パン設定ありのモノラルだけ L/R へ | **(b)** |
| ノーマライズの測定範囲 | (a) 書き出し範囲で測る(現状)/(b) クリップ全体で測る | **(b)**(ラウドネス測定との整合は要確認) |
| 連番の桁数グループ | (a) 現状維持/(b) 前後が同じなら桁違いも 1 グループ(混在時は注意表示) | **(b)** |
| 読み辞書・台本の往復エスケープ | (a) 現状維持/(b) エスケープ(または引用符つき CSV)を足し、古い行は従来どおり読む | **(b)** |
| SoundFont の delay 中の再生位置 | (a) 現状維持(SF2 仕様どおりと理解)/(b) delay 中は位置を止める | **(a)**(要確認) |
| 複数音声クラスの VST3 バンドル | (a) 現状維持(先頭クラス)/(b) `VST3Slot` に CID を足して選べる | **(b)**(省略時は従来どおりで互換) |
| 他形式取り込みの二重再生 | (a) 現状維持/(b) 同じ素材・同じ時間帯のリンク音声があるとき映像側の音を消す/(c) 取り込み時に音声側を落とす | **(b)**(データを捨てず、切り替えで戻せる) |
| テンプレートの立ち絵・シーン定義 | (a) 現状維持(常に同梱)/(b) `Parts` に項目を足し選べる | **(b)** |
| アンカーポイント・横だけスケール(Premiere) | (a) 取り込まない(現状・レポート)/(b) 位置補正で近似/(c) `Clip` に項目を足す | **(a)**(機能として必要になるまで) |
| N-1 型違いの退避方針の統一 | (a) 現状のまま項目ごと/(b) 全キーを退避 | **(b)**(N-2 の実装推奨とセットで進めるのが自然) |
| N-5 空の `characters`/`tracks` の復活 | (a) 現状維持(Electron 互換)/(b) 往復を恒等にする | **(a)**(仕様として文書化だけ) |
| N-3 パッケージ化の範囲(GAP-17) | (a) 現状(クリップ使用分のみ)/(b) `mediaPool` の未使用素材も同梱 | **(a)**(容量が増えるので選択式にするなら別途) |
