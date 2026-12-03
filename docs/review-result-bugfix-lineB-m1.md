# 精査結果：修正ラインB M-1（601 素材の色ずれ修正）

対象：`FrameColorSpace.swift`（新規）／`SequentialVideoFrames.swift`・`ReverseVideoFrames.swift`・`RenderAssets.swift` の差分／`FrameColorSpaceTests.swift`
実施：コードは変更せず読み取りのみ。`swift test --filter FrameColorSpaceTests` は 1 件合格（0.53s）。

## 確定バグ（修正に問題あり）
なし。

## 要確認

### R1. 判定条件が「名前なし＝601 系」と決め打ち（観点1）
`FrameColorSpace.swift:16` の `colorSpace == nil || colorSpace?.name == nil` は、「名前を持たない色空間」を全部 NTSC 系 601 とみなして sRGB に付け替える。
- 名前なしの正当な ICC（sRGB／Display P3／Adobe RGB の ICC 表現など）が付いたフレームも付け替え対象になる。sRGB の ICC ならほぼ無害。P3／広色域の ICC だと、バイト列を sRGB として解釈し直すので彩度が落ちる（誤変換）。
- 動画経路（VT／generator）で P3・BT.2020 タグ素材にどの色空間が付くかは、この精査では実測していない。名前ありなら対象外で問題ない。名前なしで来るなら誤って付け替わる。
- 逆方向の取りこぼし（601 系なのに名前ありの色空間が付く経路）は、コードからは判断できない。統括の実測（601 は名前なし、709 は名前あり）が根拠。SMPTE-C 以外のタグ（例：EBU／PAL 系の 601 primaries）は未検証。
- 提案：P3／2020 タグ付き素材と、601 の PAL 系タグ素材で `colorSpace?.name` と書き出し色を各1回実測する。結果が懸念どおりなら、「名前なし」に加えて ICC の中身（ICC プロファイル名、または primaries）で絞る。

### R2. フォールバック（BGRA 標準形）の前提が弱い（観点2）
`FrameColorSpace.swift:31-39`
- 元の bitmapInfo での作り直しに失敗したときだけ通る。ガードは `bitsPerPixel == 32` のみで、`bitsPerComponent == 8` やバイト順は見ていない。10bit の ARGB2101010 など 32bpp 別形式だと、BGRA として誤解釈する可能性がある。実際には VT が返す BGRA／8bit 想定なので発生確率は低い。
- アルファを `premultipliedFirst` と決め打ちにしている。元が `noneSkipFirst`（アルファ無視）だった場合、アルファバイトが 255 以外だと透けて見える。32BGRA の動画ではアルファ 255 が普通なので、実害は小さい。
- 提案：ガードに `bitsPerComponent == 8` を足す。元の alphaInfo が none 系なら `noneSkipFirst` を使う。

### R3. サムネイル系の経路は未適用（観点3）
`AVAssetImageGenerator.image(at:)` を使う UI 側の3か所は `normalized` を通っていない。
- `Sources/MovieCut/TimelineMediaCache.swift:99`
- `Sources/MovieCut/MediaThumbnail.swift:23`
- `Sources/MovieCut/EditBasicsSheets.swift:181`

601 素材のサムネイル（タイムライン・素材一覧）は、プレビュー修正前と同じ色ずれが残る可能性が高い。これは表示専用なので書き出し結果には影響しない。ただ、プレビューと一覧で色が違って見える。`MovieCut` ターゲット側の修正になるため、ライン範囲外としてよい。台帳への申し送りは推奨。

### R4. SceneDetector を範囲外にした判断（観点3）
`SceneDetector.swift:125` は同型の `copyCGImage`。シーン検出は隣接フレーム間の相対差を見るだけで、601 の一定の色ずれは差分に影響しない。範囲外は妥当。ただし、同じ型の経路を放置する理由が台帳に残っていれば十分。

### R5. 毎フレームのメモリコピー（観点2・性能）
`normalized` は 601 フレームごとに `provider.data` を取り、`CGDataProvider(data:)` で包む（`FrameColorSpace.swift:17-18`）。VT 由来の CGImage は、`data` を引いた時点で全画素のコピーが起きる可能性がある（1080p BGRA で約 8MB）。601 素材の書き出し・逆再生で、1フレームあたり余計なコピーが1回増える。正しさには影響しない。長尺 4K 書き出しで遅くなるなら、CGContext で sRGB に直接描く方式や、ピクセルバッファ側に色空間アタッチメントを付ける方式を検討する。

## 問題なし

- **画素が欠けない条件（観点2）**：`FrameColorSpace.swift:21-26` は元の `bytesPerRow`・`width`・`height` をそのまま引き継ぎ、provider は全バッファの CFData（行パディング込み）を指す。bytesPerRow×height 分の画素は揃っているので欠けない。`CGImage(...)` が失敗すれば元の `img` を返す（`:27`・`:39`）ので、最悪でも修正前と同じ。
- **bitmapInfo 引き継ぎ（観点2）**：元の alphaInfo・バイト順を保つため、通常はアルファの扱いが元と食い違わない。
- **非対象フレーム**：名前あり色空間（709 ほか）は `guard` で素通しのまま返す（`:16-18`）。709 経路は無変更。
- **downscaled との順序（観点3）**：`SequentialVideoFrames.swift:74-77` は `normalized` の後に `downscaled` を呼ぶ。`downscaled` は `img.colorSpace`（付け替え後の sRGB）で新しい context を作る（`:90`）ため、縮小後も色は保たれる。順序は正しい。
- **主要経路の適用**：動画フレームの取得点は、`SequentialVideoFrames.readNext`（`:74`）、`ReverseVideoFrames`（`:148`）、`RenderAssets.generatorFrame`（`:541`）の3つで、全部 `normalized` を通る。Sources 全体を `VTCreateCGImageFromCVPixelBuffer`・`copyCGImage` で grep しても、漏れはこの3つ以外では SceneDetector のみ。静止画（`assets.image(at:)`）は ImageIO 経由で別系統。
- **テストの妥当性と検出能力（観点4）**：生成した純緑動画（601＋SMPTE-C、709＋709 primaries）を、順次読み（書き出し）と generator（プレビュー）の両経路で検証している。判定は R≤24／G≥240／B≤24。修正前の R=67 を確実に弾き、修正後の誤差（0〜数）とは十分離れている。709 が対照として入っているので「709 を壊していない」確認にもなる。実行は合格。
  - 弱い点（任意）：①ReverseVideoFrames 経路のテストがない。②緑だけで、赤・青は未検証（実測では緑が最も目立つので検出力は十分）。③無タグ素材・名前なし色空間の誤変換（R1）を確認するテストがない。④`normalized` の単体テスト（名前なし ICC／名前あり／フォールバック）がない。R1・R2 の確認とセットで足すとよい。

## 総括
修正の方向と実装は妥当で、確定バグはない。残る論点は、(a) 判定条件を「名前なし＝601」と決め打ちしている点（R1。P3／2020 素材の実測が先）、(b) UI サムネイル3か所に修正が及んでいない点（R3）、(c) フォールバックの前提の甘さ（R2）。
