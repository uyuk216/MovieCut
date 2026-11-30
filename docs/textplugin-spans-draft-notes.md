# 装飾文字 第2弾 仮コードのメモ（Claude Code レビュー用）

このブランチ（feat/textplugin-spans-20261201）のコミットは、セッション上限待ちの間に統括が書いた**仮コード**。
ユーザーの確定ルール「claudeなしに本番実装は無し」に従い、Claude Code がレビューして問題ないと判断するまで
本線へ統合しないこと。ビルド成功＋仮テスト15件合格までは統括が確認済み（2026-12-01）。

## 入っているもの
- `CharDecor.swift`：文字装飾スパン `CharStyleSpan`（対象文字列＋色・回転・拡大・傾け）と位置決め `CharDecor.resolve`。
  位置決めはルビ（RubyText）と同じ「前から順に文字列を探す」方式（文字位置の数値方式は採らない。設計判断は台帳）。
- `Project.swift`：`Clip.charDecor`（キーは "charDecor"。空なら書かない。読めない型は extra へ回す、ルビと同じ作法）。
- `TextStyle.swift`：`stretch`（中点ストレッチ。anchorX/anchorY は枠に対する割合・画面の向き、strength は -1〜1）。
  knownKeys・decode の書き戻し・encode・isEmpty・normalized・affectsLine・lineKey へ配線済み。
- `TextDeform.swift`：輪郭の細分化（曲線→直線）、放射型ストレッチ、文字ごとの変形行列（傾け→拡大→回転、中心基準）。
- `RendererTextDecor.swift`：スパン付き文字の描画経路。配置→文字変形→ストレッチ→帯（drawTextBackground）→
  全文字の縁取り（strokeOutlines 共用）→全文字の塗り、のパス分け。`Renderer.strokeOutlines` を private から
  internal へ変更して共用した。
- `Renderer.swift`：drawText に `charDecor` 引数を追加し、タグ無し・横書き・文字アニメ無しのときに装飾経路へ振り分け。
  通常経路では行の輪郭へストレッチを適用（lineD）。呼び出し側2か所＋字幕経路1か所で `c.charDecor` を渡す。
- `Tests/MovieCutCoreTests/TextDecorDraftTests.swift`：モデル・位置決め・変形・描画の煙テスト15件。

## レビューで判断・修正してほしい点
1. **ストレッチの基準は行ごと**（仮コードは行の枠で基準点を決める）。複数行の見出しでは行ごとに効き方が変わる。
   ブロック全体の枠で効かせるには drawText 側の組み立て替えが要る。どちらにするか判断してほしい。
2. **装飾経路はビットマップキャッシュ無し**（毎コマ描き直し）。書き出し速度への影響を測り、必要なら行ビットマップ化する。
3. **グラデーションと文字ごとの色が同時のとき**、仮コードはグラデーション優先で文字色を無視する。仕様として決めてほしい。
4. **ルビは装飾経路では出ない**（ルビと同じ制限の踏襲）。カラオケの色つけ重ね描きも通常経路のまま（文字色は重ならない）。
5. **回転の向き**：正＝画面で時計回り、として符号を決めた。実機の目視で確認してほしい。
6. **はみ出しの見積もり**：`textBlockSize` / `TextStyle.lineOverflow` はストレッチと回転後のはみ出しを数えていない。
   エフェクトの作業範囲やプレビューの取っ手で切れる可能性がある。
7. **UI は未着手**：スパンの編集（対象文字列の指定・色・回転・拡大・傾け）とストレッチの項目を
   TextStyleInspector / 文字インスペクタへ足すのが本実装の続き。
8. 縦書き・文字アニメ・タグ付き文では装飾が効かない（制限として docs に明記する）。
