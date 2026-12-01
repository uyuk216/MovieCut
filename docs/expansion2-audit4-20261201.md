# 棚卸し4(候補G):スマホ版の現状とモバイル対比

- 調査日: 2026-12-01 / クローン: `audit/expansion2-20261201`(起点 10bafc5) / コード変更: なし(読み取りのみ。ビルドも実行していない)
- 調べた範囲: 本家 `/Users/uyu/開発/アプリケーション/MovieCut`(全ブランチ名・リモート・Package.swift・Sources・Tests・docs・README/AGENTS/ROADMAP)、`/Users/uyu/開発/` 配下(深さ4まで、名前に MovieCut / ios / android / mobile を含むもの)、`/Users/uyu/開発/アプリ/作業中/`、`/Users/uyu/開発/作業履歴.yaml`
- 確定度の書き分け: 【確認】= ファイルやコードで見た / 【未確認】= 推測・見ていない

---

## 第1部:現状(存在・所在・動作範囲・互換)

### 結論(1行)
**MovieCut のスマホ版(iPhone/iPad/Android)は、存在しない。土台(ソース・プロジェクトファイル・仕様書上の記述)も無い。** 「スマホ版の現状を確定させる」の答えは「ゼロ。ただし参考になる近縁物が2つある」。

### 1-1. 存在と所在

| 探した場所 | 結果 | 根拠 |
|---|---|---|
| 本家 `Package.swift` | `platforms: [.macOS(.v14)]` のみ。製品は MovieCutCore(library)/MovieCut/moviecut-cli。iOS ターゲットなし | `Package.swift` 全文【確認】 |
| 本家のディレクトリ | `Sources/{MovieCut(210ファイル), MovieCutCore(301), moviecut-cli}`、`Bridges/MovieCutVST3Host`、Tests 2つ。`*.xcodeproj`(Sparkle の checkout 内以外)、`build.gradle*`、`*.kt` は無し | `ls` / `find`【確認】 |
| 本家ソース内の iOS/Android 分岐 | `iOS`/`iPhone`/`Android`/`UIKit` で Sources を検索 → ヒット無し(コマンドは glob エラーで一度失敗したが、`ls Sources`・`find` と README/AGENTS/ROADMAP/docs の grep では該当なし。UIKit 分岐の網羅 grep は**未確認**) | 【一部未確認】 |
| 本家の文書 | README/AGENTS/DESIGN/ROADMAP/docs のモバイル言及は「SubtitleForAndroid の実装解説を参照した」(`docs/放送・配信用字幕形式.md:63`)だけ。スマホ版の計画・方針の記述なし | grep【確認】 |
| git ブランチ | ローカル/リモート(forgejo・core・fonts・bugfix)に ios/android/mobile/phone を含む名前なし。コミットメッセージ検索で iOS/Android/スマホ/mobile にヒットしたのは `5c63de6`(文字起こし関連のバグ修正)1件のみで無関係と思われる(中身は**未確認**) | `git branch -a`, `git log --grep`【確認】 |
| `/Users/uyu/開発/` 配下の MovieCut 系 | `アプリケーション/MovieCut-{genmedia,media-metadata,paper-edit,prores,prproj}-work`、`作業用/MovieCut/` 配下の各作業クローン(約40)、`アプリ/作業中/MovieCutWindows`。名前に ios/android/mobile を含む MovieCut 系は **無し** | `find -maxdepth 4`【確認】 |
| ゼロから別名で作られている可能性 | `アプリ/作業中/` のうち `Ready2GoAndroid`・`Android-no-shutter` は Android アプリだが別目的(名前から MovieCut とは無関係。中身は**未確認**) | `ls`【確認:存在のみ】 |

### 1-2. 近縁物(スマホ版ではないが、土台の設計材料になる)

1. **MovieCutWindows**(`/Users/uyu/開発/アプリ/作業中/MovieCutWindows`)【確認】
   - Node.js ローカルサーバー+ブラウザ UI(`server.js`・`src/project.js`・`src/exporter.js`・`ui/`)。`.mcpjc` を読み書きし、素材・文字・複数レイヤー・トリム・分割・複製・移動・MP4(H.264/AAC)書き出し。
   - 未知フィールドを保存時に保持。Mac 版の高度な効果・未対応クリップを含むと**書き出し時にエラーで知らせる**。
   - 意味: 「Swift Core を共有せず、`.mcpjc` を別実装で読み書きする」方式の**実例が既にある**。スマホ版も同じ型(Swift/Kotlin で再実装+プロジェクト形式を共有)が最小の道筋。往復で落ちる情報の扱い(未知フィールド保持)の先行設計として使える。
2. **SEAD-native**(`/Users/uyu/開発/SEAD-native/{ios,android}`)【確認】
   - SEAD(ファイル転送 Web)の WebView ラッパー(iOS=Swift/WKWebView、Android=Kotlin/WebView)。2026-12-01 01:17 時点でビルド〜起動確認まで済み(`PROGRESS.md`)。動画編集とは無関係。
   - 意味: **この Mac で iOS/Android の CLI ビルド環境が通っている**証拠(Xcode 27.2・iPhoneSimulator 27.2 SDK、JDK 21、Android SDK = `/opt/homebrew/share/android-commandlinetools`、android-35/36)。ただし同 PROGRESS.md の注記どおり ANDROID_HOME 未設定・cmdline-tools 配置に警告あり(実害は未確認)。MovieCut スマホ版の立ち上げ自体を邪魔する要因は見当たらない。

### 1-3. どこまで動くか
- ビルドできる形か: **該当物なし**(プロジェクトファイル・依存・手順書が無い)。ビルド手順の記録も無い。
- 実装済みの画面・機能: **ゼロ**。
- 本家 Core を iOS へ流用できるか(参考):`MovieCutCore`(301ファイル・約6万行)は `import AVFoundation`(30)、`CoreImage`(26)、`Vision`(6)、`Speech`(1)、`Metal`(1)、**`AppKit`(1)**、`Security`、`VideoToolbox` 等に依存【確認:import 集計】。AVFoundation/CoreImage/Vision/Metal は iOS にもあるが、`AppKit` 1箇所は iOS ビルドで要分離。Package.swift が macOS(.v14) 固定のため、**そのまま iOS で `import MovieCutCore` はできない**。全 import の iOS 可否と、ファイル単位でどこが Mac 専用か(例: VST3 ブリッジ、AquesTalk、プロセス起動系)は**未確認**。現実的には「プロジェクトモデル(`Project` ほか Codable 部分)だけを抜き出して共有する」か、「Core は共有せず形式だけ共有」のどちらかの判断が要る。

### 1-4. プロジェクト互換(土台)

| 項目 | 状況 | 根拠 |
|---|---|---|
| 形式の定義 | `.mcpjc`(読み込みは旧 `.ymproj` も可)は **JSON 単一ファイル**。`Project: Codable`(`Project.swift:27`)、`formatVersion` 現行 **2**(`ProjectFormat.swift`)。キーは sortedKeys・prettyPrinted。新しい版のファイルは `extra` に未知キーを保持して書き戻す | 【確認】 |
| パッケージ形態 | 「パッケージとして保存」= `<名前> パッケージ/` に `<name>.mcpjc` + `media/`(`MediaPackage.swift`)。素材は絶対パス参照が基本で、スマホへ運ぶ際は素材同梱が必須になる | project-format-audit-r6 X-01/X-02【確認】 |
| 読み込み時の安全策 | 64MiB 上限、JSON 入れ子 64、トラック2,000・クリップ100,000、数値クランプ(`InputLimits.swift`) | 同 X-07【確認】 |
| 仕様書 | 正本は `~/workspace/moviecut-specs/` とされるが、この Mac にそのパスは **存在しない**(`ls` 失敗)。実装側の突き合わせ監査(`docs/project-format-audit-r6.md`:A15・B33・C4・懸念9)だけが手元にある。**スマホ側が頼れる「文書化された形式仕様」は現状、実装読解に依存** | 【確認】 |
| スマホ側の読み書きコード | **無い**(スマホ版自体が無い) | 1-1 |
| ゴールデンテストデータ | 本家に `Tests/MovieCutCoreTests/GoldenDataset/`(`inputs/*.ymproj`・`*.json`、`expected/*.canonical.json`・`*.byte.json`、`manifest.json`、README)があり、`feat/golden-dataset` ブランチで整備中。Electron 製プロジェクト(`electron-made`)も入っており、**他実装との相互運用を狙った設計**。ただしスマホ側の消費者は無い。なお MovieCutWindows 側が golden を使うかは**未確認**(`test/` の中身は見ていない) | 【確認】 |
| 往復(Mac→スマホ→Mac)で落ちる情報 | スマホ版が無いので実測できない。**構造上の見込み**として、(a) 未知キーを `extra` で保持する仕組みは Swift 実装側にあり、スマホ側が同等に実装しないと落ちる、(b) 絶対パスの素材参照・プロキシ(`proxyLinks`)・VST3/AquesTalk 等の Mac 専用機能の参照は端末で解決できない、(c) 高度な効果(カラーノード・メッシュ変形・マスク等)をスマホが描画できない場合は「保持して触らない」実装が要る | 【推測】MovieCutWindows の「未対応クリップは書き出しでエラー」が参考設計 |

### 1-5. 方針との食い違い
- 既定方針(iPhone/iPad=Swift、Android=Kotlin、共有=仕様・プロジェクト形式・ゴールデンテストデータ)に**反する実装は存在しない**(そもそも実装が無い)。
- 食い違いに近いのは次の2点:
  1. 「共有するのは仕様」とあるが、**仕様書の正本パスがこの環境に無い**。共有資産として使える状態になっていない。
  2. ゴールデンテストデータは本家テスト内に埋まっている(Swift Package のテストリソース)。Kotlin 側から参照するには、リポジトリ外へ切り出す/コピー同期の仕組みが要る(現状その仕組みは無い)。
- 動画編集とは別件の SEAD-native は「WebView で Web 版を包む」方式。MovieCut スマホ版を同方式(Web UI をラップ)で作ると上の方針(Swift/Kotlin ネイティブ)から外れる。MovieCutWindows の Web 方式を流用したくなるが、**スマホではネイティブ前提**で、Windows 版の `src/project.js` は「形式の読み方の参考」止まりにするのが方針と整合する。

---

## 第2部:不足リスト(モバイル対比)

前提: スマホ版が無いので、すべての機能が「土台が無い」側。表の「MovieCut Mac 版の相当機能」は参考(デスクトップの資産がある=仕様・テストデータを作りやすい項目)で、スマホ側の実装状態は全項目「無し」。比較対象アプリの機能は一般に知られている範囲での整理で、各アプリの最新バージョンでの有無は**未確認**。

### A. 土台が無いことによる不足(全部)

| # | 領域 | CapCut / Rush / LumaFusion / VN / PowerDirector 等の代表機能 | スマホ版 | Mac 版の相当機能(仕様の源) |
|---|---|---|---|---|
| A1 | プロジェクト | 端末内保存・自動保存・複製・クラウド連携 | 無し | `.mcpjc` / 世代バックアップ / 自動保存復元(`AutosaveRecovery`) |
| A2 | 取り込み | フォトライブラリ/ファイル/カメラから取り込み | 無し | メディアプール |
| A3 | タイムライン | トリム・分割・ripple・スナップ・複数トラック・ピンチズーム | 無し | `ClipEditing*`, `ClipRippleTrim`, `ClipRollSlip` 等 |
| A4 | レイヤー/合成 | PiP・ブレンド・マスク・クロマキー | 無し | `BlendMode`, `ClipMask`, `ChromaLUT` 等 |
| A5 | キーフレーム | 位置/拡大/不透明度/音量 | 無し | `Animation`, `BeatKeyframes` |
| A6 | 自動編集 | テンプレート、ビート同期カット、自動字幕、自動カット(無音) | 無し | `BeatCut`, `BeatDetector`, `ClipEditing+Silence`, Whisper 文字起こし |
| A7 | トランジション/エフェクト | 豊富なプリセット、フィルター、LUT | 無し | `Transition*`, `ColorWheels/Curves`, `CubeLUT` |
| A8 | テキスト | テロップ・スタイル・アニメ・字幕 | 無し | 文字描画系(別監査の担当。ここではスマホ実装=無しのみ記録) |
| A9 | 音 | BGM/効果音ライブラリ、録音、ボイスオーバー、ノイズ除去、音量キーフレーム | 無し | `AudioLibrary`, `AudioMixer`, `AudioFx*`, `Dereverb` |
| A10 | 速度/逆再生 | 速度カーブ、逆再生、フリーズ | 無し | `AudioRemap`, ReverseVideoFrames 等 |
| A11 | 書き出し | 解像度/fps 選択、SNS プリセット、端末内完結、透かし無し等の条件 | 無し | `CustomExportPreset` 等 |
| A12 | 人物系 | 切り抜き、背景除去、トラッキング、顔モザイク | 無し | `CutoutCache`, トラッキング、`BlurRegionMosaic` |

### B. スマホ固有で、Mac 版の仕様源が薄い項目(土台を作る時に別途設計が要る)
- タッチ操作中心のタイムライン UI(ピンチ・ロングタップ・ドラッグ並べ替え)。Mac 版の UI は流用不可。
- 縦動画(9:16)前提の既定、セーフエリア、ノッチ/ダイナミックアイランド。
- 端末内メディアの権限(フォトライブラリ)とパス参照の不安定さ(`.mcpjc` の素材参照を端末側でどう解決するか)。
- バックグラウンド書き出し・発熱・メモリ制限。
- 端末内ストレージ容量とプロキシ。
- 以上は「Mac 版にあるから仕様がある」ではなく新規設計。

### C. 「土台から作る場合の最小構成」と規模感(目安、**見積もりは推測**)

| 段 | 内容 | 規模感(人日の目安、Claude エージェント作業を想定) |
|---|---|---|
| 0. 仕様の整備 | `~/workspace/moviecut-specs/` の所在確認・復旧、`.mcpjc` 形式の最小サブセット仕様(`formatVersion`・tracks・clips・素材参照・`extra` 保持規則)をスマホ共通文書に切り出す。ゴールデンデータを本家テストから独立ディレクトリへ | 2〜4 |
| 1. プロジェクト往復 | iOS=Swift の Codable モデル(必要サブセット)と、Android=Kotlin のデータクラス+JSON。未知キー保持、`formatVersion` 検査、上限の適用、ゴールデンで読み→書き→一致(canonical)。素材はパッケージ形式(`media/`)前提 | 各OS 4〜7 |
| 2. 最小編集 | 素材取り込み(フォトライブラリ)、1映像+1音声+文字トラック、トリム・分割・移動・音量、タッチのタイムライン、単純プレビュー | 各OS 10〜20 |
| 3. 書き出し | H.264/AAC の端末内書き出し(iOS=AVFoundation/AVAssetExportSession または AVAssetWriter、Android=MediaCodec/Media3 Transformer)、解像度・fps・縦横プリセット | 各OS 6〜12 |
| 計 | 往復+最小編集+書き出し | **各OS おおよそ 25〜45 人日**+仕様整備 2〜4(**未確認の見積もり。実機での AVFoundation/Media3 の制約調査が前提**) |

最小構成でも、Mac 版の効果・マスク・カラーノード・VST3 等を含む `.mcpjc` は**描画できない**(MovieCutWindows と同じく「保持して触らない、書き出しはエラーか代替で知らせる」にする)。それを前提にすれば往復の破壊的欠落は防げる。

---

## 第3部:波に含める場合の実装順序案

順序: **土台 → 基本編集 → 書き出し → 表現系**。

1. **土台(波の最初に必ず)**
   - スマホ共有仕様の切り出し(`.mcpjc` サブセット仕様+未知キー保持規則)、ゴールデンデータの独立配置、必要なら `moviecut-specs` の所在復旧(**ユーザー確認が必要**: 現在この Mac に無い)。
   - iOS(Swift)・Android(Kotlin)それぞれでプロジェクト往復が「ゴールデン全件で読み書き一致」になるまで。
   - 判断点1: iOS で `MovieCutCore` の Codable 部分だけを共有パッケージ化するか、Swift も Kotlin も同じ「仕様から再実装」にするか。後者の方が仕様の正しさをテストで担保しやすく、現行方針(仕様・形式・ゴールデンのみ共有)とも整合する。**推奨は後者**。
2. **基本編集**
   - 取り込み、タイムライン(トリム・分割・移動)、レイヤー(映像+文字+画像)、音量、プレビュー。
   - Mac 版の `ClipEditing*` 系テストの考え方を、スマホ用の最小テストに移植。
3. **書き出し**
   - 端末内完結の H.264/AAC、解像度・縦横プリセット、SNS 向け既定(縦動画)。
   - 未対応クリップを含むプロジェクトは、書き出し前に明示エラーまたは警告(MovieCutWindows と同じ思想)。
4. **表現系**(基本が安定してから、需要順)
   - 自動字幕(端末内の音声認識)、ビート同期カット、トランジション、フィルター/LUT、キーフレーム、速度変更・逆再生、BGM/効果音/録音。
   - ここで初めて Mac 版の `BeatCut`・`Animation` 等の仕様をスマホ用に抜き出す。

### 波に入れるかの判断材料
- 工数は**ゼロからで OS 1つあたり最小構成だけで数週間規模**。2OS 同時だと波の主要部分を占める。デスクトップの「他ソフトにあって無いもの」とは別系統の作業になるため、**波の並列トラックとして分離する**のが現実的。
- 先に1OS(iOS 推奨: この Mac で Xcode ビルド環境が通っており、AVFoundation の知見が本家にある)で往復+最小編集+書き出しまで通し、Kotlin 側は仕様とゴールデンが固まってから着手、が手戻りの少ない順。
- 範囲外として触れていない: ストア公開・開発者登録。

### 未確認事項(まとめ)
- 本家 Core の iOS 互換性の詳細(AppKit 1箇所以外のファイル単位の可否)。
- `Ready2GoAndroid` / `Android-no-shutter` の中身(MovieCut と無関係と見なした根拠は名前のみ)。
- `~/workspace/moviecut-specs/` が別マシン・別パスにあるか。
- MovieCutWindows の `test/` が golden を使っているか。
- 各比較アプリの最新機能の厳密な有無(一般的な機能分類での整理)。
- 工数の見積もり全般(推測値)。
