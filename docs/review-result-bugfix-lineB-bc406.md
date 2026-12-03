# 精査結果：修正ラインB BC4-06（トラックFX の VST3 が効かない／鍵に入らない）

対象: `MixerBus.swift`（needsRouting / cacheToken）と `MixerBusTests.swift`（回帰2件）。基点 68d9608 の未コミット差分。
実施: コードは変更せず、差分と周辺を直接読んで判定。`swift test --filter MixerBusTests` を実行（10件すべて成功、新規2件を含む）。

## 総評
**確定バグ（修正に問題あり）: なし。** BC4-06 は塞がっている。要確認が2件あるが、どちらも AU の前例と同等で、今回の修正が悪化させたものではない。

## 確定バグ（修正に問題あり）
なし。

## 要確認
### 1. プロバイダ無し（vst3Provider = nil）で VST3 のみのレイヤーは「ルーティング対象だが処理器ゼロ」になる
- MixerBus.swift:180 で needsRouting が true になる。AudioMixer.swift:722-744 でそのレイヤーのクリップは routed 扱いになり、最上位の音量・パンは受け皿側（`MixRouting.finish`、AudioMixer.swift:584-613）でかかる。
- 一方 AudioMixer.swift:561 は `vst3Provider != nil` が条件。nil だと chain は nil のままで、音は VST3 を通らずバイパスされる。AU スロットなしの VST3 のみなら chain も nil。
- 音の中身は従来どおり（VST3 は元々かからない）。ただ、クリップ単位で `trackL/trackR` を掛ける従来経路から、受け皿で `stereoGains` を掛ける経路に変わる。float の丸め順が変わるため、プロバイダ無しでの出力が従来と**ビット同一とは限らない**（可聴差ではない）。
- これは AU スロットのみのレイヤーと同じ挙動（前例どおり）で、今回の修正が新しく持ち込んだ性質ではない。「ビット同一」を要件にするなら、needsRouting にプロバイダの有無を渡す設計が要るが、needsRouting は Project だけを見る純関数で、cacheToken も同じ引数なので、現状の方針は妥当。判断は統括側。

### 2. プロバイダ無しでも鍵に vst3= が入る
- cacheToken は `vst3CacheToken` が空でなければ追記する（MixerBus.swift:193）。プロバイダの有無は見ない。VST3 を使うプロジェクトでは、プロバイダ有無で音が違っても鍵は同じになりうる。
- ただしこの鍵はプロジェクト内容から作るもので、プロバイダの有無は鍵の外。クリップ側 AudioCacheKey.swift:26 も同じ扱いで、整合している。実害の確証はないので「要確認」止まり。

## 問題なし
### 観点1: 修正は BC4-06 を実際に塞いでいる
- MixerBus.swift:180 の追加行は、AU の行（:179）と同型。`enabledVST3Slots`（AudioFxVST3.swift:110、有効スロットだけ）を見る。
- 到達経路: AudioMixer.swift:722 で routedTrackSet に入る → :724/:744 でクリップに `routeTrack` が付く → :780 で `MixRouting.init` が当該トラックの受け皿を作る → :561 で `vst3Provider != nil && !fx.enabledVST3Slots.isEmpty` なら true → :562 `chainProcessors`（:659-665、VST3 → AU の順）→ :563 で `AudioFxChain(fx, sr:, vst3Processors:)` 作成 → :588 `ln.chain?.process` で VST3 が実際にかかる。
- :563 は `fx.hasChain || !procs.isEmpty` なので、VST3 のみ（hasChain が false）でも処理器があれば chain が作られる。
- 旧実装では :722 で弾かれて受け皿が作られず、:561 に届かなかった、という背景記述どおり。

### 観点2: プロバイダ無しで音は変わらない
- `chainProcessors` は provider が nil なら VST3 を空配列にする（:660）。AU スロットが無ければ procs が空 → chain は nil（:563）→ 受け皿は音を素通し。音は従来と同じ（VST3 は元々バイパス）。
- AU の前例（ルーティング対象になるが、開けなければバイパス）と同等。細部は上の「要確認1」を参照。

### 観点3: VST3 未使用のプロジェクトで鍵は従来と変わらない
- `vst3CacheToken` は有効スロットだけから作る（AudioFxVST3.swift:114-128）。スロット無し・全スロット無効なら空文字になり、追記されない（MixerBus.swift:193）。
- 追加のルーティング対象も VST3 有効スロットがあるレイヤーだけ（:180）。VST3 を持たない（あるいは全て無効の）プロジェクトでは needsRouting の結果も cacheToken も従来と同一。AudioCacheKey.swift:89-90 は token が空なら ROUTING 行を足さないので、既存キャッシュ鍵は変わらない。
- 回帰テストの「素のプロジェクトでは鍵が空」の断言と、MixRoutingWiringTests.swift:31/47 の既存断言（空・false）が、これを裏づける。

### 観点4: 回帰テストは旧実装で失敗する
- `testVST3OnlyTrackFxNeedsRouting`: 旧 needsRouting は VST3 を見ないため、2つ目の `XCTAssertTrue`（VST3 有効スロットのみ）が失敗する。無効スロットのみ→false の断言は新旧どちらでも通るが、「無効なら対象外」の仕様固定としては有効。
- `testCacheTokenIncludesVST3Material`: 旧実装は needsRouting が false のため、そもそも cacheToken が空文字になり、`contains("vst3=")` が失敗する。needsRouting と cacheToken の追加行の両方が揃って初めて通る作りで、片方だけ戻しても検出できる。
- 補足: cacheToken の追加行だけを戻した場合は、needsRouting は true のまま「vst3=」が入らず、`contains("vst3=")` で失敗する。needsRouting だけ戻した場合も同様に失敗する。2件で両行を個別に検出できている。
- 実行: 新規2件を含む MixerBusTests 10件がすべて成功。旧実装での失敗そのものは、コードを変更しない方針のため実行せず、コードの読みで判定。

### 観点5: 変更範囲外への影響
- needsRouting の利用箇所は AudioMixer.swift:722 だけ（コメントの :526 を除く）。cacheToken は AudioCacheKey.swift:89 だけ。ほかの呼び出し元はない（テストを除く）。
- 影響は「VST3 有効スロットを持つトラックFX のレイヤー」だけ。
- トラックFX 以外（クリップの audioFx）の経路は未変更。AudioMixer.swift:752 は別経路で、クリップ側の VST3 はもともと正しく動く。
- 試聴（`trackMixOverride != nil`）では routedTrackSet が空（:722）。この場合は VST3 のトラックFX がもともと効かない設計で、今回の修正の範囲外。
- 書式: `|vst3=\(fx.vst3CacheToken)` はクリップ側 AudioCacheKey.swift:26 と同じ。vst3CacheToken の中身も `vst3=` で始まるため、鍵の文字列は `|vst3=vst3=...` になる。クリップ側も同じ二重表記なので整合しており、衝突や取りこぼしの問題はない。
