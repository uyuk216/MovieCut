# 指示書：MovieCut バグチェック期間 修正ラインB BC4-06 修正の精査

あなたはレビュアーです。コードは変更しないでください（読み取り専用の精査）。サブエージェントへ丸投げせず、自分で直接読んで判定してください。

## 対象
作業クローン `/Users/uyu/開発/作業用/MovieCut/moviecut-bugfix-core`（ブランチ bugfix-mac-core-1204、基点 68d9608）の未コミット変更のうち、MixerBus まわり：
- `Sources/MovieCutCore/MixerBus.swift`（MixerRouting.needsRouting と cacheToken に VST3 を追加）
- `Tests/MovieCutCoreTests/MixerBusTests.swift`（回帰テスト2件を追加）

`git diff` で変更範囲を確認してから読んでください（同ツリーには BC4-10 の変更も含まれますが、そちらは精査済みなので対象外です）。

## 背景（確定バグ BC4-06）
トラックFXで VST3 スロットのみが有効なレイヤーは、ミックスで VST3 が一切かからず、再生キャッシュ鍵にも VST3 の材料が入らなかった。
- `MixerRouting.needsRouting`（MixerBus.swift）が AU スロットしか見ておらず、VST3 のみのレイヤーはルーティング対象にならない。受け皿の AudioMixer.swift:561 には VST3 分岐があるが到達不能だった。
- `MixerRouting.cacheToken` も fx= と au= のみで、`AudioFx.vst3CacheToken`（AudioFxVST3.swift）の使用箇所がゼロだった。設計コメント（AudioFxVST3.swift 冒頭）では「再生キャッシュ鍵へは鍵材料 vst3CacheToken を別枠で足す」約束で、クリップ側は AudioCacheKey.swift で `|vst3=\(fx.vst3CacheToken)` の形で実施済み。トラックFX側だけ漏れていた。

## 修正の内容（統括＝Muse が実施）
- needsRouting に `|| !(track.trackFx?.enabledVST3Slots.isEmpty ?? true)` を追加（AU の行と同型）。
- cacheToken に `if let fx = t.trackFx, !fx.vst3CacheToken.isEmpty { s += "|vst3=\(fx.vst3CacheToken)" }` を au= の行の後に追加（クリップ側 AudioCacheKey と同じ書式）。
- 回帰テスト：`testVST3OnlyTrackFxNeedsRouting`（VST3 のみで needsRouting が true、無効スロットのみでは false）、`testCacheTokenIncludesVST3Material`（鍵に vst3 材料が入り、パラメータ変更で鍵が変わる。素のプロジェクトでは鍵が空のまま）。

## 精査してほしい点
1. 修正が BC4-06 を実際に塞いでいるか。needsRouting が true になったレイヤーが、AudioMixer の経路（:561 の VST3 分岐、:722 の needsRouting 利用）を通って実際に VST3 処理へ届くか。
2. プロバイダが無い経路（vst3Provider = nil）で音が変わらないか。AU の前例（ルーティング対象になるがプロバイダ無しではバイパス）と同等か。
3. cacheToken の変更で、VST3 を使っていないプロジェクトの再生キャッシュ鍵が従来から変わっていないか（既存キャッシュの互換）。
4. 回帰テストが旧実装で失敗するか（検出能力）。
5. 変更範囲外への影響（needsRouting／cacheToken の他の利用箇所）。

## テストについて
全体テストは統括側で実行済み（結果は台帳に記録）。精査でテストを回す場合は対象を絞ること（例：`swift test --filter MixerBusTests`）。

## 出力
結果を `docs/review-result-bugfix-lineB-bc406.md` に書いてください。区分は「確定バグ（修正に問題あり）／要確認／問題なし」で、各項目に根拠（ファイル名・行番号・該当コードの要点）を付けること。
