# 精査結果：修正ラインB B-1／M-4 最終確認

対象ブランチ: bugfix-mac-core-1204(コードは変更していない。読み取りのみ)

## 結論
確定指摘2件はどちらも解消。確定バグなし。要確認が軽微な1件(コメントの位置のみ)。

## 指摘1：子の走査範囲を親クリップの区間で切る → 解消
- `MissingMediaPlaceholder.swift:88-91`(compound)、`:97-100`(scene)で、`lo = max(start, c.start)`、`hi = min(end, c.start + c.duration)` を計算し、`lo < hi` のときだけ再帰している。
- 子へ渡す範囲は `lo - c.start + c.offset` 〜 `hi - c.start + c.offset`。親の時間軸から子の時間軸への変換は、offset を足す向きも含めて正しい。
- 再帰先の入口条件(`c.start < end && c.start + c.duration > start`)は子の時間軸で評価される。入れ子が深くなっても、各段で親の区間で切られる。
- テスト `testMissingFileNamesClipsChildRangeToParentClip`(Tests/.../MissingMediaPlaceholderTests.swift:56-67)は2点を固定している。親の尺(0〜5)の外にある子(8〜10)は対象外になる。offset=6 なら子が窓に入って検出される。

## 指摘2：「短くました」の文面 → 解消
- `SubtitleEmbed.trimDisclosure(shortened:dropped:)`(SubtitleEmbed.swift:60-66)は、「N 件を短くし」「M 件を省き」を並べて末尾に「ました」を付ける。両方0なら nil を返す。
- 出力は、短くしただけなら「…2 件を短くしました」、省いただけなら「…1 件を省きました」、両方なら「…3 件を短くし、1 件を省きました」。日本語は正しい。
- Exporter.swift:253 はこの関数を使い、nil のときは何も出さない。
- テスト `testTrimDisclosureWording`(SubtitleEmbedTests.swift:127-130)は3パターンと nil を固定している。

## テスト
`swift test --filter "MissingMediaPlaceholderTests|SubtitleEmbedTests"` → 31 件実行、失敗 0。

## 要確認(軽微・動作には影響しない)
- SubtitleEmbed.swift:56-59 の `cuesWithReport` 用ドキュメントコメント(「`cues(from:range:)` の結果に加え、…」)が、新設した `trimDisclosure`(:60)の直前に残っている。このままだと `trimDisclosure` の説明として表示され、`cuesWithReport`(:68)にはコメントが付かない。`trimDisclosure` を `cuesWithReport` のコメントより前に移すか、コメントを `cuesWithReport` の直前へ移すとよい。

## 新たな確定バグ
なし。
