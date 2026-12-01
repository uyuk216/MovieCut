# 機能拡張 第3波「音パラメータ」実装メモ(2026-12-01)

ブランチ `feat/expansion2-wave3-20261201`(起点 d86f97c)。根拠は `docs/expansion2-audit1-20261201.md` の A-1〜A-4 と `docs/expansion2-audit3-20261201.md`(ディエッサー)。文字まわり(TextStyle／文字描画)には触れていない。

## 項目ごとの内容

| 項目 | 内容 | 保存形式の変更(すべて任意キー・無ければ従来の音) |
|---|---|---|
| 1 A-3 | EQ の周波数・Q。3バンド(`AudioFx.EQ`)と5バンド(`ParametricEQ`)の各バンドに中心(肩)周波数とQ。範囲はフィルター4種と同じ(20〜20000Hz、Q 0.3〜20)。インスペクタに「周波数とQ」(周波数は対数スライダー)と初期値へ戻すボタン | `eq.lowFreq/lowQ/midFreq/midQ/highFreq/highQ`、`extended.equalizer.f60…f12000 / q60…q12000` |
| 2 A-4 | リバーブの残響の長さ(feedback 0.5〜0.97)・ダンピング(0〜0.9)・プリディレイ(0〜200ms)。プリディレイは入力側の遅延バッファ(0 のときは経路ごと通らない)。「詳細」から操作 | `reverb.decay/damp/preDelay` |
| 3 A-2 | ディレイ・エコーの時間を BPM+音符(全/2分/4分/8分/16分 × 通常/付点/3連)から換算。秒 = 60 ÷ BPM × 拍数。BPM は手入力、開いたときビート検出の結果を初期値に入れる | **なし**(保存は従来どおり秒の `time` のみ) |
| 4 A-1 | 速度まわりに「BPM でテンポを合わせる」。素材BPM(ビート検出を自動入力・手で直せる)と目標BPMから倍率 = 目標 ÷ 素材 を既存の `setSpeed` へ。0.25〜4 の外は丸め、適用前の表示と状態欄で知らせる | **なし** |
| 5 | ディエッサー。5〜10kHz のバンドパスで歯擦音の包絡を測り、しきい値超過分だけその帯域を下げる(分割帯域)。しきい値(−60〜0dB)と低減量(0〜24dB、上限) | `extended.deEsser{threshold,reduction,enabled}` |

## 互換性(新しいキーが無い JSON)

- EQ: 無指定のシェルフは従来のスロープ形式の式をそのまま通す(Qを渡したときだけ Q 形式)。旧 JSON の周波数応答が従来の固定係数とビット単位で一致することをテスト(`testOldEQJSONKeepsFixedFrequencies`、`testParametricEQOldJSONAndCustomBands`)。再生用の鍵(`cacheToken`)も、周波数・Qを動かしていないときは従来と同じ文字列。
- リバーブ: プリセット値をそのまま個別指定した出力が、個別指定なしの出力とビット一致(`testReverbOldJSONHasNoDetailAndPresetValuesMatchExplicit`)。
- ディエッサー: 旧 `extended` JSON は `deEsser` を持たず、書き戻しにも出ない。読めない値は `extra` に退避して書き戻す。
- 項目3・4 は形式を変えない(保存が秒/`speed` だけであることをテスト)。

## 判断した点・判断待ち

- **判断待ち**: シェルフ(3バンドEQの低域/高域)の Q。既存はスロープ固定(Q≈0.71)のため、UI の既定表示は 0.71。Qを動かすと RBJ の Q 形式に切り替わる(境界の連続性は 0.71 ぴったりなら一致)。シェルフにQを持たせる仕様でよいか確認したい。
- **判断待ち**: 広さ(小/中/大/ホール)のプリセットを選び直したとき、残響の長さ・ダンピングの個別指定は外し(プリセットの値へ戻る)、プリディレイだけ残す仕様にした。「個別指定が残る」方が良ければ `setReverbSize` を変えるだけ。
- ディエッサーの帯域(5〜10kHz)は固定(中心 約7.07kHz)。帯域の調整は今回のスコープ外。拡張チェーン内の順番はパラメトリックEQの直後・ディストーションの前。
- 項目3のビート検出の自動入力は、BPM の行を開いたときだけ走らせる(折りたたみ中に重い解析をしない)。
- 項目4は素材の音で測った BPM を使うので、すでに速度を変えたクリップでも「素材の速度 ×1 基準」の倍率として正しく合う。速度ランプのあるクリップ(ビート検出の対象外)では行ごと無効。
- 画面確認(スクリーンショット)は未実施。UI はビルドと既存のレイアウト様式に合わせた実装のみ。

## テスト結果

- 追加: `Tests/MovieCutCoreTests/Wave3AudioParamTests.swift`(19件: EQ 5 / リバーブ 3 / BPM換算 3 / 速度倍率 1 / ディエッサー 7)、`Tests/MovieCutTests/Wave3AppTests.swift`(3件)。
- 全体(`swift test`、Core＋App): **4073 件、スキップ 10、失敗 4 アサーション(3 テスト)、想定外 0**。
  - 失敗はすべて既知の AquesTalk 実機系: `AquesTalkPluginTests.testRealPlayerMatchesElectronReference`、`AquesTalkSpeedTests.testRealPlayerSpeedNilMatchesElectronReference`(2 アサーション)、`RealEngineTests.testAquesTalkReimuMatchesElectronReference`。

## 第3波修正(2026-12-01)

- 項目1: シェルフ(低域・高域)の Q を 0.3〜1/√2(表示 0.71)に絞った(`AudioFx.EQ.shelfQRange`)。`setEQQ`・UI スライダー・読み込み側(`lowQCustom`/`highQCustom`)とも同じ上限。シェルフ Q を上限(0.71)で確定したら `lowQ`/`highQ` を書かず nil(従来式のまま。Q-1/W3-1 の解消)。中域は従来どおり 0.3〜20。
  - 5バンド(`ParametricEQ`)は全バンドがピーキング(シェルフ型なし)なので変更なし。
- 項目2: ディレイ/エコーの BPM 自動入力は「検出 BPM × クリップ速度の絶対値」(`BpmSync.playbackBpm`)。説明文に速度反映を表示。項目4(テンポ合わせ)の素材 BPM は素材基準のまま。
- 項目3: ディエッサーのステレオリンク(片側だけ歯擦音)のテストを追加。
- 項目4: `fxSlider` のドキュメントコメントを正しい位置へ。
- 触らない(確定): Q-2(リバーブ詳細・ディエッサーを未使用時に触るとオン。既存 `setReverbSize` と同じ作法)、Q-3/W3-2(広さ選び直しで decay/damp 個別指定が外れる。仕様として確定)、W3-3(スカラ型違い値は退避しない。既存パターン踏襲)。
- 全体テスト(`swift test`、Core＋App): **4076 件、スキップ 10、失敗 4 アサーション、想定外 0**。失敗は既知の AquesTalk 実機系3件のみ。
