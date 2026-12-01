# 第7波(項目1〜9)精査結果 — 2026-12-02

ブランチ `feat/expansion2-wave7-20261202`(本家 151b5ad に仮コード de5411e を `--no-ff` マージ。競合なし)。

## 全体テスト(`swift test`)
- **4283 件実行・スキップ10・失敗 3 テスト(4 アサーション)=既知の AquesTalk 実機系のみ**
  (AquesTalkPluginTests.testRealPlayerMatchesElectronReference / AquesTalkSpeedTests.testRealPlayerSpeedNilMatchesElectronReference(2) / RealEngineTests.testAquesTalkReimuMatchesElectronReference)。
- 第7波テストの実行を個別に確認(入れ子で飛ばされていない): SourceEditing 6／MixerBus 8／Wave7Finishing 11+1／PlanarTrack 7+1／LensCorrection 6+2／ScreenText 5+3／AudioUnitHost 23／HdrOutput 13+2／CameraTrack3D 11+2／ScopeRefreshGate 追加1。精査で追加したテストは 12 件。
- 途中の1回、TimelineMediaTests(サムネ・波形)2件が落ちたが、次回以降の全体実行では通った(並列負荷による揺れ。第7波の変更とは無関係)。

## 精査で見つけて直したもの(確定バグ・退行)
1. **Project サイズ上限(ProjectSizeGuardTests)超過**(560→400 > 376): バス・色管理・HDR の3フィールドを `finishingStore`(配列1本)へまとめ、増加を 8 バイトに抑え、上限 376→384 へ。KitchenSinkTests の SIGBUS は出ていない。docs/X3-formats.md 更新。
2. **OTIO 網羅テスト失敗**: 新しい Clip 属性6つ(shotMatch／rollingShutter／lensCorrection／planarTrack／cameraTrack3D／screenText)が「保存も申告もされていない」→ `reportedClipKeys` へ追加し、書き出し時に落ちた要素として申告。
3. **PlanarTrack.quad(at:) が ObjectTrack と不整合**: 最後のサンプル以降を無期限に保持していた → ObjectTrack.rect(at:) と同じ規則(maxGap 内だけ端を保持、その外は nil)へ。凸でない・ねじれた・3点一直線の四角形も isValid=false(ホモグラフィが特異になる入力を事前に弾く)。
4. **LensCorrection.undistort**: コメントは「収束しなければ nil」だが実際は8回で打ち切って返していた → 40回＋戻し検算(1e-6)で、戻せなければ nil。
5. **ScreenText**: 行が型違いで読めないと保存時に消えていた → 退避して書き戻す。読む順に `vertical`(縦書き:右の列から左へ)を追加、確信度の既定閾値(0.5)を定数化。
6. **HdrOutputSettings**: `isDefault` が extra を見ず、SDR のとき未知キー・読めなかった maxCLL 等が保存で消えた／未知の転送関数名が黙って SDR に化けて消えた → 修正(未知名は SDR 扱いのまま生値を書き戻す)。
7. **CameraTrack3D**: 型違いの poses/points/intrinsics を読むと空になり保存で消えた → 退避して Clip が生値を書き戻す。三角測量の平行判定を 1e-12 → 1e-9(視差 約0.002° 未満は平行扱い)。
8. **AUUnitInstance.deinit**: 初期化済み unit を Uninitialize せず Dispose していた(破棄に失敗しうる)→ `AudioUnitUninitialize` を先に呼ぶ。
9. **ScopeRefreshGate**: シーク・素材差し替えで追従が間引きに遅れる／時計が巻き戻ると止まる → `invalidate()` 追加、巻き戻しは即再計算。

## 判定(問題なし・仕様として確認したもの)
- 項目1: 置換は範囲を元クリップのまま `InsertEditing.overwrite` へ渡す(第5波と同経路)。逆再生・速度・素材長(srcDuration)・頭出し負は nil。3点編集の In/Out 逆転・範囲外は nil。速度ランプ付きは対象外(nil)。
- 項目2: バス→バス接続は作っていないので循環は起きない。出力先が無い／空 id はマスター直行、`problems()` で報告。センドは未知バスを落とす。`mixerBuses` の空は書かない・型違いは退避(salvageTracker 経由でプローブ確認済み)。
- 項目3: 3a オートメーションはレイヤー値を**置き換える**(乗算しない)ので、クリップ単位の音量オートメーションと二重掛けにならない／3b 優先順位 クリップ→プロジェクト既定→Rec.709、作業空間は "rec709" 固定のまま/3d 先頭は previous=nil・末尾は next=nil。
- 項目5: ローリングシャッターの向きは topToBottom で上端 0・下端最大、bottomToTop で逆。強さ0・係数0は読込時に未設定へ(往復テストで恒等)。
- 項目8: PQ 定数(m1,m2,c1〜c3)・HLG 定数(a,b,c)を ITU/ST2084 の値と照合、既知値(0.508/0.544)はテストで固定済み。SDR の EOTF は指数2.4近似(コメント明記のとおり)。`Project.hdrOutput` の既定(SDR)はキーを書かない。作業空間 Rec.709 固定は崩していない。
- 項目9: 座標系は x右・y下・z前で PlanarTrack/ObjectTrack と同じ正規化・左上原点。回転補間は近い方採用(仮コードの近似のまま。厳密な球面補間は未決着)。姿勢1件は未設定と同じ。後ろの点は cheirality で nil。
- 文字まわり(TextStyle／文字描画経路)には触っていない。

## 未実施・未確認(要確認として残すもの)
- **配線は未実施**(指示書どおり「組み込み側で足す」項目): ミックス段(`AudioMixer.mixdownDetailed`)へのバス・センド・トラックFX・オートメーション配線／スコープ常駐パネル／ショットマッチ・色管理・HDR・ローリングシャッター・レンズ補正の描画への配線／平面・3Dトラッキングの Vision 計測／OCR の Vision 実走／AU の描画ホスト／各 UI。いずれも純粋ロジック・形式・保存の層までで、画面ビルドの追加確認は対象外。
- **Windows 往復(copyUnknown)**: このリポジトリに Windows 側のコードが無いため、未知キー保持は Mac 側(extra 退避)のみ確認。Windows 側の実機確認は未確認。
- 実機・目視確認(OCR の実走・実プラグインでの AU 音・HDR 実書き出し)は未確認。
- 3a のオートメーション適用先(トラック音量の置き換え)は配線時の約束として: base=Track.volume を値に置き換える。
