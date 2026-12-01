# X3 書き出し形式・拡張子の指定(音MAD向け)

静止画の形式を HEIC / TIFF まで広げ、H.264 / HEVC の動画は入れ物(コンテナ)を MP4 / MOV から選べるようにした。

## 静止画で選べる形式と拡張子

`StillFormat`(`ExportRange.swift`)が唯一の定義。形式とファイル名の拡張子・中身の形式は 1 対 1。

| 形式 | 拡張子 | UTType | 品質 |
|---|---|---|---|
| PNG | `.png` | public.png | 可逆 |
| JPEG | `.jpg`(読み込みは `.jpg` / `.jpeg`) | public.jpeg | 0.92 |
| HEIC | `.heic` | public.heic | 0.92(JPEG と同じ値 `StillExporter.heicQuality`) |
| TIFF | `.tiff`(読み込みは `.tiff` / `.tif`) | public.tiff | 可逆 |

- **WebP は追加していない**: この Mac の ImageIO は WebP を「読む」だけで「書く」ことができない(`CGImageDestinationCopyTypeIdentifiers` に WebP が無い)。ffmpeg 依存にはしない方針なので見送り。静止画の WebP 書き出しが必要なら、既存の ffmpeg 経路(動画 WebP)を使う。
- 拡張子から形式を決める作法は従来どおり。未知の拡張子は PNG に倒す。

## 届く経路と届かない経路

`StillFormat` を受け取る経路には、追加形式がそのまま届く。

| 経路 | 形式の決まり方 | HEIC / TIFF |
|---|---|---|
| 出力 ▸ 現在のフレームを画像で書き出す | 保存パネルで付けた拡張子 | 届く(パネルに 4 形式を許可) |
| 出力 ▸ サムネイル画像を書き出す(1280×720) | 同上 | 届く |
| 出力 ▸ 連番画像を書き出す | パネルの「形式」ポップアップ(`allCases`) | 届く |
| 画像の切り抜き(X1) | シートの形式ピッカー(`allCases`) | 届く |
| サムネイル候補(`ThumbnailCandidates.write`) | 引数 `format` | 届く(呼び出し元が渡せば) |
| CLI `sequence --format` | `heic` / `tiff` を追加 | 届く |
| CLI `frame --out` | 拡張子 | 届く |

**届かない経路**
- GIF / APNG / 連番 PNG+WAV: 形式が PNG・GIF 固定で `StillFormat` を使っていない(今回も触っていない)。
- 動画のサムネイル(プロジェクトファイルの埋め込みプレビューなど)は PNG 固定。

保存パネルは NSSavePanel の許可タイプに 4 形式を並べ、**ファイル名の拡張子が形式を決める**(既存の作法のまま)。連番は形式ポップアップで選び、各ファイル名の拡張子は `StillFormat.fileExtension` に追随する。

## 動画のコンテナ選択

H.264 / HEVC で **MP4 / MOV** を選べる(`OutputContainer`、`OutputSettings.swift`)。MKV は AVFoundation(AVAssetWriter)で書けないので対象外。ffmpeg 経路(WebM / AV1 / WebP / DNxHR)は触っていない。

- 保存値: `Project.container`("mp4" / "mov")。既定の mp4 のときはファイルにキーを書かないので、従来のファイルと完全一致。読み込みで未知の値は mp4。
- 計画: `OutputPlan.container`。ProRes は指定にかかわらず `.mov` 固定。H.264 → HEVC の自動切り替えでもコンテナは保たれる。
- 書き出し: `Exporter` は `plan.container` で AVAssetWriter のファイルタイプ(`.mov` / `.mp4`)を決める。
- 選べる場所:
  - 動画設定シートの「書き出し形式」の下(ProRes 以外のとき)。Undo は動画設定の 1 回にまとまる。
  - 書き出しパネル(保存パネルのアクセサリ)の「コンテナ」。初期値はプロジェクトの設定。**このパネルでの選択はその書き出しだけの一時指定**(プロジェクトは変えない)。保存パネルの提案名と保存先の種類も追随する。
  - 書き出しキュー: プロジェクトの設定に従う(提案名・保存先の種類も追随)。
  - CLI: `export --container mp4|mov`。省略時は出力先の拡張子(.mp4 / .mov)に合わせる(中身と名前を食い違わせない)。`--container` を明示すると拡張子と食い違っても指定どおりに書き、注意を stderr に出す。自動化(Shortcuts / AppleScript)も、出力先を明示したときは拡張子に合わせる。

### プリセットとの優先関係

**プリセットが優先**。組み込み・保存したプリセットはどちらも MP4 固定(`ExportSpec.apply` が `container = .mp4` にする)ので、プロジェクトが MOV でもプリセットで書き出すと MP4 になり、提案名も `.mp4` になる。コンテナの指定が効くのは「現在の設定」で書き出すときだけ。音声のみプリセットはプロジェクトの映像設定を変えない。

### MOV を選んだときの割り切り
- 字幕トラック(mov_text)の埋め込みは MP4 のときだけ。MOV では無効にする(パネルのチェックも無効化)。
- ネットワーク向け最適化(faststart)は、MP4 と同じく MOV でも付ける。
- 5.1 サラウンドは従来どおり H.264 / HEVC なら有効(AAC 6ch。MOV でも同じ)。実機での 5.1 MOV の再生確認はしていない。

## 作り直さなかったもの
- 静止画のレンダリング(`Renderer`)、連番の計画・命名、サムネイルの合成。
- プリセット 11 種と保存プリセットのファイル形式(コンテナを持たせていない)。
- ffmpeg 経路、ProRes の .mov 固定、音声のみ(m4a)、GIF / APNG。

## テスト
- `ExportRangeTests`: 全形式で ImageIO が読み戻して形式を判定、拡張子の往復、連番・サムネイルへの到達。
- `OutputContainerTests`: 設定の保存・読み込みの往復、既定でキーを書かない、計画への伝わり方、プリセット優先、実書き出し(MOV は ftyp が `qt  `)。

## Project のサイズ上限(スタック溢れの再発防止)

`Project.container` を足したとき、`MemoryLayout<Project>.size` が増えた拍子に KitchenSinkTests の描画テストがスタック溢れ(SIGBUS)で落ちた。宣言位置を `rangeOut` の直後へ動かし、サイズが増えない並びにして解消した(a22d220)。これは「サイズを元に戻した」だけで、**描画の再帰処理がスタック限界ぎりぎり**という構造は残っている。

- ガード: `ProjectSizeGuardTests` が `MemoryLayout<Project>.size <= 384` を確かめる(第7波でバス・色管理・HDR をポインタ 1 つ分にまとめ 376 → 384。KitchenSinkTests の SIGBUS が出ないことを全体テストで確認)。`Project` にフィールドを足して落ちたら、上限を上げる前に次を順に見る。
  1. 宣言位置を見直す(小さいフィールドをパディングの隙間に入れる。`rangeOut` の直後に `container` を置いたのが実例)。
  2. KitchenSinkTests を実行して SIGBUS(`signal 10`)が出ないか確かめる。出るなら描画側のスタック使用(`Project` を値渡しする再帰、大きなローカル変数)を疑う。
- 描画側の構造変更は未着手(今回の範囲外)。上限を上げるのは、描画側を直したあとの判断にする。
- 中間ファイル・出力先の関連: FFmpeg 経路の中間 `intermediate.mp4` は常に MP4(`FFmpegVideoExporter.intermediateProject`)。CLI の `export` と自動化は、出力先を明示したとき拡張子でコンテナを決める(`--container` 明示時はそちらが優先)。
