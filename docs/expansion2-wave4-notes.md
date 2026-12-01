# 機能拡張 第2波・第4波(Premiere 取り込みの小物)— 精査・組み込み・検証メモ

- ブランチ: `feat/expansion2-wave4-20261201`(b0b15df = 第3波統合後から作成)
- 仮コード4件(d774b60 / 209bfcd / 5b9c587 / 60f0161)を cherry-pick(競合なし)
- 精査での修正: 818043c(項目1・4)、bd8572a(項目2)

## 判定

### (a) InPoint と速度の解釈 → 既存どおり「素材時刻」で正しいと判定(変更なし)
- フィクスチャ A の ×2 クリップは InPoint 3610 秒・OutPoint 3614 秒(差 4 秒)で、タイムライン上の長さは 2 秒。
  「In/Out = 素材時刻、長さ = (Out−In)/速度」でぴったり合う。タイムライン基準なら Out−In は 2 秒になるはず。
- InPoint は Media の Start(開始タイムコード)と同じ tick 系で、素材の開始タイムコードを引いて offset にしている。
  これは素材の時間軸でしか意味を持たない(タイムライン基準なら開始タイムコードを引く理由が無い)。
- MasterClip のマーカー(素材の時間軸)と InPoint を直接比べる項目1の変換も、この解釈で一貫する。
- fileformats.org の記述(速度があるとき In/Out はタイムライン基準)は、上の内部整合と食い違う。
  **ただし実 Premiere ファイルでの確認は未実施**。速度付きの実ファイルが手に入ったら Out−In と TrackItem の長さを比べること。

### (b) マットの色 → フォールバックは安全に働く。実ファイル未検証
- Color が無い/数字でない → 黒+「色を特定できなかった」ノート(既存テスト+新テストで確認)。
- 追加修正: 不透明(アルファ 0xFF)の値は符号付き 64bit だと負の数になる。もし Premiere が符号付きで書く場合、
  仮コードでは全部黒に落ちていたため、符号付き・符号なしの両方を受けるようにした(テスト追加)。
- **Color 要素の位置(Media / VideoStream)と 0xAA00RR00GG00BB00 の並びは仮説のまま。実ファイルでの検証は未実施。**

### (c) レポートの重複 → 矛盾あり、修正
- 入れ子として取り込んだシーケンスは「主シーケンス以外は読み込んでいません」に数えないようにした
  (主シーケンス変換の後で、実際に取り込んだ入れ子先の UID を除いて報告)。参照されない別シーケンスは従来どおり報告。

### (d) 入れ子の InPoint 近似 → 実害あり、近似そのものをやめて修正
- 仮コードは中身のクリップを InPoint 分ずらし、はみ出た頭を切っていたが、
  キーフレーム(クリップ頭基準)・transitionIn・逆再生・速度ランプの offset を直していなかった。
- MovieCut の複合クリップはもともと `offset` を「中身の窓の頭」として扱う(Compound.window)。
  InPoint をそのまま `clip.offset` に入れれば中身を一切いじらずに済むため、こちらに変更。
- 追加で見つけた点: 複合クリップは速度・逆再生を持たない(描画・音声とも等速の窓、`speed` は無視される)。
  仮コードは speed/reverse を書いていた(上限 8 倍も素材クリップの 0.25〜4 と不一致)。
  → 速度は付けず、「入れ子クリップの速度は等速として読み込みました」を unsupported に残す。

### (e) ブレンド対応表 → 一致を確認(変更なし)
- Premiere の Blend Mode メニュー順(Normal, Dissolve | Darken, Multiply, Color Burn, Linear Burn, Darker Color |
  Lighten, Screen, Color Dodge, Linear Dodge, Lighter Color | Overlay, Soft Light, Hard Light, Vivid Light,
  Linear Light, Pin Light, Hard Mix | Difference, Exclusion, Subtract, Divide | Hue, Saturation, Color, Luminosity)
  で区切りは 2・8・14・22・27、全 27 項目のメニュー位置→スクリプト値が名前と一致。
- スクリプト値は名前のアルファベット順(Color=0 … Vivid Light=24)+後から足された Subtract=25・Divide=26 で、表と整合。
- ParameterID 2(スクリプト値)優先 → 3(メニュー位置)→ 同名の先頭、の順も妥当。Normal(18)は報告しない。
- MovieCut に無い Dissolve / Darker Color / Linear Burn / Lighter Color / Vivid Light / Linear Light / Pin Light /
  Hard Mix / Divide は英語名つきで報告。Linear Dodge (Add) → plusLighter。

### (f) マーカーの重複・範囲 → 修正
- 範囲を [InPoint, OutPoint) に(OutPoint は終わりの次のコマ。隣のクリップの頭と二重に出ないように)。
  入れ子では「頭より前」「OutPoint ちょうど」が落ちることをテストで固定。
- 重複: 映像と音声の両トラックが同じ MasterClip を指すと同じマーカーが二度入っていた。
  同じ時刻・同じ名前は 1 つにまとめる。
- 入れ子の中身のクリップのマーカーが、入れ子の時間軸のまま本編のマーカーへ混ざっていた(確定バグ)。
  いったん分けて、入れ子先のマーカーと一緒に外側クリップの使用範囲で写すように修正。
- 素材クリップは、範囲(0.25〜4)に収めた後の速度で写す(タイムライン上の長さと一致させる)。

## 検証
- `swift test --filter PrprojImportTests`: 11 件すべて合格(新規 2 件: 入れ子の InPoint/速度/マーカー/レポート、マットの符号付き色)。
- 全体 `swift test`: 4082 件実行、スキップ 10、失敗 4 = 既知の AquesTalk 実機系のみ
  (AquesTalkSpeedTests.testRealPlayerSpeedNilMatchesElectronReference の 2 アサーションほか、
  `--filter AquesTalk` で失敗 4 件がすべてここに収まることを確認)。

## 未確認事項
- 速度付きクリップの In/Out の基準(a)、マットの Color の場所と並び(b)は実 Premiere ファイルで未検証。
- クリップマーカーの時刻が InPoint と同じ tick 系(開始タイムコード込み)である点も仮定のまま。
- 入れ子先の開始タイムコード(ZeroPoint)は考慮していない。
