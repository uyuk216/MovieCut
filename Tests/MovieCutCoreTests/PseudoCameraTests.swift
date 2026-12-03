import XCTest
@testable import MovieCutCore

/// 擬似カメラロール（被写体追従の仮想カメラ。仕様 07）の Core テスト。
/// 保存と互換（S-01〜S-03）、生成（C-03〜C-05・P-01〜P-04 の計算部分）、補間（M-03）、
/// 窓のクランプ（C-04）、描画の切り出し（R-01 の土台）を固定する。
/// 追跡そのもの（Vision の実走）と実写での追従品質は実機確認の範囲（未確認事項）。
final class PseudoCameraTests: XCTestCase {

    private func sampleCamera() -> PseudoCamera {
        var pc = PseudoCamera()
        pc.targetHeight = 0.7
        pc.smoothness = 0.4
        pc.lag = 0.2
        pc.handheld = 0
        pc.subjectRect = TrackRect(x: 0.4, y: 0.2, w: 0.2, h: 0.5)
        pc.keyframes = [
            PseudoCameraKeyframe(t: 0, cx: 0.5, cy: 0.5, zoom: 1, rotation: 0),
            PseudoCameraKeyframe(t: 2, cx: 0.6, cy: 0.45, zoom: 2, rotation: 5),
        ]
        return pc
    }

    private func projectWithCamera(_ pc: PseudoCamera?) -> Project {
        var p = Project()
        var tr = Track(name: "映像")
        var c = Clip()
        c.id = "cam1"; c.type = .video; c.src = "a.mp4"; c.start = 3; c.duration = 10
        c.pseudoCamera = pc
        tr.clips = [c]
        p.tracks = [tr]
        return p
    }

    // MARK: 保存と互換（S-01〜S-03）

    func testRoundTripThroughProject() throws {
        let p = projectWithCamera(sampleCamera())
        let data = try p.encoded()
        let json = String(data: data, encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("\"pseudoCamera\""), "設定があるときだけキーが書かれる")
        let back = try Project.decode(from: data)
        XCTAssertEqual(back.tracks[0].clips[0].pseudoCamera, sampleCamera())
    }

    func testNoCameraWritesNoKey() throws {
        let p = projectWithCamera(nil)
        let data = try p.encoded()
        let json = String(data: data, encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("pseudoCamera"), "未設定のクリップは従来と完全一致（キーを書かない）")
        let back = try Project.decode(from: data)
        XCTAssertNil(back.tracks[0].clips[0].pseudoCamera)
    }

    func testDisabledStateRoundTrips() throws {
        // R-03: オフでもパラメータとキーフレームが保持される
        var pc = sampleCamera()
        pc.enabled = false
        let back = try Project.decode(from: projectWithCamera(pc).encoded())
        XCTAssertEqual(back.tracks[0].clips[0].pseudoCamera?.enabled, false)
        XCTAssertEqual(back.tracks[0].clips[0].pseudoCamera?.keyframes.count, 2)
    }

    func testTypeMismatchIsSalvaged() throws {
        // S-02 の作法: 型違いは捨てずに extra へ退避し、書き戻される
        let p = projectWithCamera(nil)
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: p.encoded()) as? [String: Any])
        var tracks = try XCTUnwrap(obj["tracks"] as? [[String: Any]])
        var clips = try XCTUnwrap(tracks[0]["clips"] as? [[String: Any]])
        clips[0]["pseudoCamera"] = 42
        tracks[0]["clips"] = clips
        obj["tracks"] = tracks
        let data = try JSONSerialization.data(withJSONObject: obj)
        let back = try Project.decode(from: data)
        XCTAssertNil(back.tracks[0].clips[0].pseudoCamera)
        // 書き戻しを構造で確認する（整形出力の空白に依存しない）
        let obj2 = try XCTUnwrap(JSONSerialization.jsonObject(with: back.encoded()) as? [String: Any])
        let tracks2 = try XCTUnwrap(obj2["tracks"] as? [[String: Any]])
        let clips2 = try XCTUnwrap(tracks2[0]["clips"] as? [[String: Any]])
        XCTAssertEqual((clips2[0]["pseudoCamera"] as? NSNumber)?.intValue, 42, "読めなかった値はそのまま書き戻される")
    }

    func testUnknownKeysInsideCameraArePreserved() throws {
        var pc = sampleCamera()
        pc.extra["futureFlag"] = .bool(true)
        let back = try Project.decode(from: projectWithCamera(pc).encoded())
        XCTAssertEqual(back.tracks[0].clips[0].pseudoCamera?.extra["futureFlag"], .bool(true))
    }

    func testNormalizedClamps() {
        var pc = PseudoCamera()
        pc.targetHeight = 5; pc.smoothness = -1; pc.lag = 99; pc.handheld = 2
        pc.keyframes = [
            PseudoCameraKeyframe(t: 2, cx: 2, cy: -1, zoom: 100, rotation: 90),
            PseudoCameraKeyframe(t: 0, cx: 0.5, cy: 0.5, zoom: 0.5, rotation: 0),
            PseudoCameraKeyframe(t: 2, cx: 0.4, cy: 0.4, zoom: 2, rotation: 0),
        ]
        let n = pc.normalized
        XCTAssertEqual(n.targetHeight, 1)
        XCTAssertEqual(n.smoothness, 0)
        XCTAssertEqual(n.lag, 2)
        XCTAssertEqual(n.handheld, 1)
        XCTAssertEqual(n.keyframes.count, 2, "同時刻は後勝ちで 1 つに")
        XCTAssertEqual(n.keyframes[0].t, 0)
        XCTAssertEqual(n.keyframes[0].zoom, 1, "拡大率は 1 未満にならない")
        XCTAssertEqual(n.keyframes[1].cx, 0.4)
        XCTAssertEqual(n.keyframes[1].zoom, 2)
    }

    // MARK: 補間（M-03）と手ブレ（P-04）

    func testKeyframeStateIdentityWithoutKeys() {
        let pc = PseudoCamera()
        XCTAssertTrue(pc.keyframeState(at: 3).isIdentity)
        XCTAssertTrue(pc.state(at: 3).isIdentity)
    }

    func testKeyframeStateInterpolation() {
        let pc = sampleCamera()
        // 範囲外は端の値を保つ
        XCTAssertEqual(pc.keyframeState(at: -1).cx, 0.5)
        XCTAssertEqual(pc.keyframeState(at: 99).zoom, 2)
        // 中点（easeInOut の 0.5 は 0.5）では各値が中間になる
        let mid = pc.keyframeState(at: 1)
        XCTAssertEqual(mid.cx, 0.55, accuracy: 1e-9)
        XCTAssertEqual(mid.cy, 0.475, accuracy: 1e-9)
        XCTAssertEqual(mid.zoom, 1.5, accuracy: 1e-9)
        XCTAssertEqual(mid.rotation, 2.5, accuracy: 1e-9)
        // 滑らかな曲線: 4 分点は直線補間より端寄り（easeInOut は両端で緩やか）
        let q = pc.keyframeState(at: 0.5)
        XCTAssertLessThan(q.cx, 0.525, "easeInOut は序盤ゆっくり")
    }

    func testHandheldIsDeterministicAndBounded() {
        var pc = sampleCamera()
        pc.handheld = 0
        XCTAssertEqual(pc.state(at: 1.3), pc.keyframeState(at: 1.3), "手ブレ 0 では揺れない")
        pc.handheld = 1
        let a = pc.state(at: 1.3), b = pc.state(at: 1.3)
        XCTAssertEqual(a, b, "同じ時刻では同じ揺れ（決定的）")
        XCTAssertNotEqual(a, pc.keyframeState(at: 1.3), "手ブレを上げると揺れが付く")
        XCTAssertLessThanOrEqual(abs(a.cx - pc.keyframeState(at: 1.3).cx), 0.008 + 1e-9)
        XCTAssertLessThanOrEqual(abs(a.cy - pc.keyframeState(at: 1.3).cy), 0.008 + 1e-9)
    }

    // MARK: 手ブレの位相オフセット（分割・頭トリムで揺れが途切れない）

    func testShakeOffsetRoundTripsAndDefaultsOmitted() throws {
        var pc = sampleCamera()
        pc.shakeOffset = 1.25
        let back = try Project.decode(from: projectWithCamera(pc).encoded())
        XCTAssertEqual(back.tracks[0].clips[0].pseudoCamera?.shakeOffset, 1.25)
        // 既定 0 のときはキーを書かない（従来ファイルと一致）
        let json = String(data: try projectWithCamera(sampleCamera()).encoded(), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("shakeOffset"))
        // 非有限は normalized で 0 に戻る
        pc.shakeOffset = .nan
        XCTAssertEqual(pc.normalized.shakeOffset, 0)
    }

    /// キーが 1 つだけ（補間が定数）のカメラ。揺れの位相だけを切り分けて見るため。
    private func constantCamera() -> PseudoCamera {
        var pc = PseudoCamera()
        pc.handheld = 1
        pc.keyframes = [PseudoCameraKeyframe(t: 0, cx: 0.6, cy: 0.4, zoom: 2, rotation: 0)]
        return pc
    }

    func testShakePhaseSurvivesSplit() {
        let pc = constantCamera()
        let cut = 0.7
        let before = pc.state(at: 1.3)
        let parts = pc.split(at: cut)
        let after = parts.right.state(at: 1.3 - cut)
        XCTAssertEqual(after.cx, before.cx, accuracy: 1e-9, "分割しても切れ目の先の揺れが連続する")
        XCTAssertEqual(after.cy, before.cy, accuracy: 1e-9)
        XCTAssertEqual(parts.left.shakeOffset, 0)
        XCTAssertEqual(parts.right.shakeOffset, cut)
        // キーが無いカメラでも位相だけは引き継がれる
        var bare = PseudoCamera()
        bare.handheld = 1
        let bp = bare.split(at: cut)
        XCTAssertEqual(bp.right.state(at: 0.6).cx, bare.state(at: 0.6 + cut).cx, accuracy: 1e-9)
    }

    func testShakePhaseSurvivesHeadTrim() {
        let pc = constantCamera()
        let shifted = pc.shiftedByHead(0.5)
        XCTAssertEqual(shifted.shakeOffset, 0.5)
        XCTAssertEqual(shifted.state(at: 0.8).cx, pc.state(at: 1.3).cx, accuracy: 1e-9, "頭トリムしても揺れが連続する")
        XCTAssertEqual(shifted.state(at: 0.8).cy, pc.state(at: 1.3).cy, accuracy: 1e-9)
    }

    func testWindowBoxInClipBox() {
        let box = TransformBox(center: CGPoint(x: 100, y: 100), width: 200, height: 100, rotation: 0)
        // 中心 0.75/0.5・拡大率 2: 窓の中心は枠の中心から右へ 50、大きさは半分
        let w = PseudoCameraMath.windowBox(in: box, state: PseudoCameraState(cx: 0.75, cy: 0.5, zoom: 2, rotation: 0))
        XCTAssertEqual(Double(w.center.x), 150, accuracy: 1e-9)
        XCTAssertEqual(Double(w.center.y), 100, accuracy: 1e-9)
        XCTAssertEqual(w.width, 100, accuracy: 1e-9)
        XCTAssertEqual(w.height, 50, accuracy: 1e-9)
        XCTAssertEqual(w.rotation, 0, accuracy: 1e-9)
        // 枠が 90 度回っていれば中心のずれも 90 度回る。カメラ側の回転は窓では逆向きに出る（90 − 10）
        let boxR = TransformBox(center: CGPoint(x: 100, y: 100), width: 200, height: 100, rotation: 90)
        let wr = PseudoCameraMath.windowBox(in: boxR, state: PseudoCameraState(cx: 1.0, cy: 0.5, zoom: 1, rotation: 10))
        XCTAssertEqual(Double(wr.center.x), 100, accuracy: 1e-9)
        XCTAssertEqual(Double(wr.center.y), 200, accuracy: 1e-9)
        XCTAssertEqual(wr.rotation, 80, accuracy: 1e-9)
        // 左右反転: 中心のずれが鏡像になり、回転の符号も逆になる
        let wf = PseudoCameraMath.windowBox(in: box, state: PseudoCameraState(cx: 0.75, cy: 0.5, zoom: 2, rotation: 10), flipH: true)
        XCTAssertEqual(Double(wf.center.x), 50, accuracy: 1e-9)
        XCTAssertEqual(Double(wf.center.y), 100, accuracy: 1e-9)
        XCTAssertEqual(wf.rotation, 10, accuracy: 1e-9)
        // 両方反転: 中心は両軸とも鏡像、回転の符号は戻る
        let wb = PseudoCameraMath.windowBox(in: box, state: PseudoCameraState(cx: 0.75, cy: 0.25, zoom: 2, rotation: 10), flipH: true, flipV: true)
        XCTAssertEqual(Double(wb.center.x), 50, accuracy: 1e-9)
        XCTAssertEqual(Double(wb.center.y), 125, accuracy: 1e-9)
        XCTAssertEqual(wb.rotation, -10, accuracy: 1e-9)
        // 上下反転だけでも回転の符号は逆になる
        let wv = PseudoCameraMath.windowBox(in: box, state: PseudoCameraState(cx: 0.5, cy: 0.75, zoom: 2, rotation: 10), flipV: true)
        XCTAssertEqual(Double(wv.center.y), 75, accuracy: 1e-9)
        XCTAssertEqual(wv.rotation, 10, accuracy: 1e-9)
        // 反転＋枠回転: 局所で反転してから、枠の回転で回す
        let wfr = PseudoCameraMath.windowBox(in: boxR, state: PseudoCameraState(cx: 1.0, cy: 0.5, zoom: 1, rotation: 10), flipH: true)
        XCTAssertEqual(Double(wfr.center.x), 100, accuracy: 1e-9)
        XCTAssertEqual(Double(wfr.center.y), 0, accuracy: 1e-9)
        XCTAssertEqual(wfr.rotation, 100, accuracy: 1e-9)
    }

    // MARK: 窓のクランプ（C-04）と実効解像度（M-05）

    func testClampKeepsWindowInside() {
        // 端に寄せた中心は、窓が素材内に収まる位置まで戻される
        let s = PseudoCameraMath.clamped(PseudoCameraState(cx: 0.02, cy: 0.98, zoom: 2, rotation: 0),
                                         sourceWidth: 200, sourceHeight: 100)
        XCTAssertEqual(s.cx, 0.25, accuracy: 1e-9)
        XCTAssertEqual(s.cy, 0.75, accuracy: 1e-9)
        XCTAssertEqual(s.zoom, 2)
        // 全体表示はそのまま
        XCTAssertTrue(PseudoCameraMath.clamped(PseudoCameraState(), sourceWidth: 200, sourceHeight: 100).isIdentity)
    }

    func testClampRotationShrinksWindow() {
        // 回転 45 度・拡大率 1 では窓の外接矩形が素材を超えるので、収まるまで拡大率が上がる
        let s = PseudoCameraMath.clamped(PseudoCameraState(cx: 0.5, cy: 0.5, zoom: 1, rotation: 45),
                                         sourceWidth: 100, sourceHeight: 100)
        XCTAssertGreaterThan(s.zoom, 1.4)
        let r = PseudoCameraMath.windowRect(s)
        XCTAssertGreaterThanOrEqual(r.minX, -0.001)
        XCTAssertLessThanOrEqual(r.maxX, 1.001)
    }

    func testEffectiveResolution() {
        XCTAssertEqual(PseudoCameraMath.effectiveResolution(zoom: 1), 1)
        XCTAssertEqual(PseudoCameraMath.effectiveResolution(zoom: 2), 0.5)
        XCTAssertEqual(PseudoCameraMath.effectiveResolution(zoom: 4), 0.25)
    }

    func testRectThroughCrop() {
        let crop = Crop(l: 0.1, t: 0.2, r: 0.1, b: 0.2)   // 残りは x 0.1〜0.9 / y 0.2〜0.8
        let out = PseudoCameraMath.rectThroughCrop(TrackRect(x: 0.1, y: 0.2, w: 0.8, h: 0.6), crop: crop)
        XCTAssertEqual(out.x, 0, accuracy: 1e-9)
        XCTAssertEqual(out.y, 0, accuracy: 1e-9)
        XCTAssertEqual(out.w, 1, accuracy: 1e-9)
        XCTAssertEqual(out.h, 1, accuracy: 1e-9)
        let r = TrackRect(x: 0.3, y: 0.4, w: 0.2, h: 0.2)
        XCTAssertEqual(PseudoCameraMath.rectThroughCrop(r, crop: Crop()), r, "空のクロップではそのまま")
    }

    // MARK: 生成（C-03〜C-05・P-01〜P-03）

    /// 10Hz のサンプル列から追跡結果を作る。
    private func makeTrack(duration: Double, lostAt: Double? = nil, rect: (Double) -> TrackRect) -> ObjectTrack {
        let n = Int((duration * ObjectTracking.sampleRate).rounded()) + 1
        let samples = (0..<n).map { k -> TrackSample in
            let t = Double(k) / ObjectTracking.sampleRate
            if let l = lostAt, t >= l { return TrackSample(t: t, rect: nil) }
            return TrackSample(t: t, rect: rect(t))
        }
        return ObjectTrack(sourceClipId: "cam1", startRect: rect(0), samples: samples, lostAt: lostAt)
    }

    func testGenerateFollowsMovingSubject() {
        // 被写体が左から右へ等速で動く。高さ 0.35 → 寄り 0.7 で拡大率は約 2
        let track = makeTrack(duration: 4) { t in
            TrackRect(x: 0.1 + 0.15 * t, y: 0.3, w: 0.2, h: 0.35)
        }
        var params = PseudoCamera()
        params.targetHeight = 0.7; params.smoothness = 0.5; params.lag = 0
        let keys = PseudoCameraGenerator.generate(track: track, params: params, duration: 4)
        XCTAssertFalse(keys.isEmpty)
        XCTAssertTrue(keys.allSatisfy { $0.rotation == 0 }, "生成は回転を作らない（M-04）")
        let first = keys.first!, last = keys.last!
        XCTAssertLessThan(first.cx, 0.35)
        XCTAssertGreaterThan(last.cx, 0.65, "被写体の中心を追って右へ動く")
        XCTAssertEqual(first.zoom, 2, accuracy: 0.15, "寄り = 目標の高さ ÷ 被写体の高さ")
        // 動きに不連続な跳ねがない（C-04）: 隣り合うキーの中心の差は小さい
        for i in 1..<keys.count {
            XCTAssertLessThan(abs(keys[i].cx - keys[i - 1].cx), 0.3)
        }
    }

    func testGenerateHoldsPositionWhenSubjectLeaves() {
        // 2 秒で見失い（サンプルが尽きる）。その先は最後の位置で保持される（C-05）
        let track = makeTrack(duration: 2, lostAt: 2) { t in
            TrackRect(x: 0.2 + 0.1 * t, y: 0.3, w: 0.2, h: 0.35)
        }
        var params = PseudoCamera()
        params.lag = 0
        let keys = PseudoCameraGenerator.generate(track: track, params: params, duration: 5)
        XCTAssertFalse(keys.isEmpty)
        var pc = PseudoCamera()
        pc.keyframes = keys
        // 見失いの直後は平滑化のなじみで僅かに動くが、落ち着いた先では最後の位置で静止する
        let held = pc.keyframeState(at: 4.5)
        let heldEarlier = pc.keyframeState(at: 3.5)
        XCTAssertEqual(held.cx, heldEarlier.cx, accuracy: 0.005, "見失った先は最後の位置で静止")
        XCTAssertEqual(held.cx, 0.49, accuracy: 0.01, "保持位置は見失い直前の被写体位置")
        XCTAssertEqual(held.zoom, heldEarlier.zoom, accuracy: 0.02)
    }

    func testGenerateLagDelaysFollow() {
        let track = makeTrack(duration: 4) { t in
            TrackRect(x: 0.1 + 0.15 * t, y: 0.3, w: 0.2, h: 0.35)
        }
        var p0 = PseudoCamera(); p0.lag = 0; p0.smoothness = 0
        var p1 = PseudoCamera(); p1.lag = 0.6; p1.smoothness = 0
        let k0 = PseudoCameraGenerator.generate(track: track, params: p0, duration: 4)
        let k1 = PseudoCameraGenerator.generate(track: track, params: p1, duration: 4)
        var c0 = PseudoCamera(); c0.keyframes = k0
        var c1 = PseudoCamera(); c1.keyframes = k1
        XCTAssertLessThan(c1.keyframeState(at: 2).cx, c0.keyframeState(at: 2).cx - 0.03,
                          "遅れを大きくするとフレームは被写体より後ろにいる（P-03）")
    }

    func testGenerateSmoothnessReducesJitter() {
        // 0.6 秒周期で左右に震える被写体。滑らかさ最大では中心のばらつきが小さくなる（C-04 / P-02）
        let track = makeTrack(duration: 3) { t in
            let phase = (Int((t * 10).rounded()) / 3) % 2 == 0
            return TrackRect(x: 0.4 + (phase ? 0.03 : -0.03), y: 0.3, w: 0.2, h: 0.35)
        }
        func spread(_ smoothness: Double) -> Double {
            var p = PseudoCamera(); p.smoothness = smoothness; p.lag = 0
            let keys = PseudoCameraGenerator.generate(track: track, params: p, duration: 3)
            var pc = PseudoCamera(); pc.keyframes = keys
            let xs = (0...30).map { pc.keyframeState(at: Double($0) * 0.1).cx }
            return (xs.max() ?? 0) - (xs.min() ?? 0)
        }
        XCTAssertLessThan(spread(1), spread(0) * 0.5, "滑らかさを上げると細かいブレを拾わない")
    }

    func testGenerateEmptyWithoutValidSamples() {
        let track = ObjectTrack(sourceClipId: "cam1", startRect: TrackRect(x: 0, y: 0, w: 0.2, h: 0.2),
                                samples: [TrackSample(t: 0, rect: nil)])
        XCTAssertTrue(PseudoCameraGenerator.generate(track: track, params: PseudoCamera(), duration: 3).isEmpty)
    }

    func testGenerateThinsKeysForConstantMotion() {
        // 等速の直線運動は少ないキーで表せる（手で直せる量。間引きの確認）
        let track = makeTrack(duration: 10) { t in
            TrackRect(x: 0.05 + 0.08 * t, y: 0.3, w: 0.2, h: 0.35)
        }
        var params = PseudoCamera(); params.lag = 0
        let keys = PseudoCameraGenerator.generate(track: track, params: params, duration: 10)
        XCTAssertLessThanOrEqual(keys.count, 15, "10 秒の等速運動がキーだらけにならない")
        XCTAssertGreaterThanOrEqual(keys.count, 2)
    }

    func testThinKeepsIsolatedSpikeAndMaxGap() {
        // 1 点だけ許容を超えて外れたコマ（a+1）は間引きで落とさない。直線部分でも間隔は 1 秒を超えない
        let times = (0..<5).map { Double($0) * 0.1 }
        let spike = PseudoCameraGenerator.thin(times: times, cx: [0.5, 0.6, 0.5, 0.5, 0.5], cy: Array(repeating: 0.5, count: 5), zoom: Array(repeating: 1, count: 5))
        XCTAssertTrue(spike.contains { abs($0.t - 0.1) < 1e-9 && abs($0.cx - 0.6) < 1e-9 }, "スパイクのキーが残る")
        let flatTimes = (0..<41).map { Double($0) * 0.1 }
        let flat = PseudoCameraGenerator.thin(times: flatTimes, cx: Array(repeating: 0.5, count: 41), cy: Array(repeating: 0.5, count: 41), zoom: Array(repeating: 1, count: 41))
        for (a, b) in zip(flat, flat.dropFirst()) { XCTAssertLessThanOrEqual(b.t - a.t, 1.0 + 1e-9) }
    }

    // MARK: 分割 / 頭トリム

    func testSplitKeepsContinuity() {
        let pc = sampleCamera()
        let parts = pc.split(at: 1)
        XCTAssertEqual(parts.left.keyframes.last?.t, 1)
        XCTAssertEqual(parts.right.keyframes.first?.t, 0)
        let boundary = pc.keyframeState(at: 1)
        XCTAssertEqual(parts.left.keyframes.last?.cx, boundary.cx)
        XCTAssertEqual(parts.right.keyframes.first?.cx, boundary.cx)
        XCTAssertEqual(parts.right.keyframes.last?.t, 1, "右側は時刻が頭基準にずれる")
        // パラメータは両側に残る
        XCTAssertEqual(parts.left.targetHeight, pc.targetHeight)
        XCTAssertEqual(parts.right.subjectRect, pc.subjectRect)
    }

    func testShiftedByHeadKeepsHeadValue() {
        let pc = sampleCamera()
        let shifted = pc.shiftedByHead(1)
        let before = pc.keyframeState(at: 1), after = shifted.keyframeState(at: 0)
        XCTAssertEqual(after.cx, before.cx, accuracy: 1e-9)
        XCTAssertEqual(after.zoom, before.zoom, accuracy: 1e-9)
        XCTAssertEqual(shifted.keyframes.last?.t, 1)
    }

    func testClipSplitCarriesCamera() throws {
        // ClipEditing.split で両側にカメラが引き継がれる
        var c = Clip()
        c.id = "cam1"; c.type = .video; c.src = "a.mp4"; c.start = 0; c.duration = 10
        c.pseudoCamera = sampleCamera()
        let parts = try XCTUnwrap(ClipEditing.split(c, at: 4))
        XCTAssertNotNil(parts.left.pseudoCamera)
        XCTAssertNotNil(parts.right.pseudoCamera)
        XCTAssertEqual(parts.right.pseudoCamera?.keyframes.first?.t, 0)
    }

    // MARK: 描画の切り出し（R-01 の土台）

    /// 上半分が赤・下半分が青の 200x100 画像。
    private func halfImage() -> CGImage {
        let ctx = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 50, width: 200, height: 50))   // CGContext は下原点: 上半分
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 50))
        return ctx.makeImage()!
    }

    private func centerPixel(_ img: CGImage) -> (r: Int, g: Int, b: Int) {
        let w = img.width, h = img.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let i = ((h / 2) * w + w / 2) * 4
        return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]))
    }

    func testRendererFrameCropsWindow() {
        let img = halfImage()
        // 全体表示は元の絵そのもの
        XCTAssertTrue(PseudoCameraRenderer.frame(img, state: PseudoCameraState()) === img)
        // 拡大率 2・中心が上寄り → 窓は上半分（赤）で、大きさは半分になる
        let out = try? XCTUnwrap(PseudoCameraRenderer.frame(img, state: PseudoCameraState(cx: 0.5, cy: 0.25, zoom: 2, rotation: 0)))
        XCTAssertEqual(out?.width, 100)
        XCTAssertEqual(out?.height, 50)
        if let out { XCTAssertGreaterThan(centerPixel(out).r, 200, "窓の中身は上の赤い半分") }
        // 中心が下寄り → 青
        if let out2 = PseudoCameraRenderer.frame(img, state: PseudoCameraState(cx: 0.5, cy: 0.75, zoom: 2, rotation: 0)) {
            XCTAssertLessThan(centerPixel(out2).r, 60)
            XCTAssertGreaterThan(centerPixel(out2).b, 200)
        } else { XCTFail("下半分の窓が作れない") }
    }

    func testRendererFrameRotationKeepsWindowSize() {
        let img = halfImage()
        let out = PseudoCameraRenderer.frame(img, state: PseudoCameraState(cx: 0.5, cy: 0.5, zoom: 2, rotation: 20))
        XCTAssertEqual(out?.width, 100)
        XCTAssertEqual(out?.height, 50)
    }

    /// 画像の (x, 上から y) の画素を読む。行の向きの不定さを避けるため、検証は中段の行で使う。
    private func pixelAt(_ img: CGImage, x: Int, yFromTop: Int) -> (r: Int, g: Int, b: Int) {
        let w = img.width, h = img.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let i = ((h - 1 - yFromTop) * w + x) * 4
        return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]))
    }

    func testRendererFrameRotationDirection() throws {
        // 400x400 の黒、上部中央に白い四角。回転 +90 度（絵が時計回りに傾く）で白は右へ来るはず
        let ctx = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 180, y: 260, width: 40, height: 40))   // CGContext は下原点: 窓（中央 200x200）の上寄り中央
        let img = ctx.makeImage()!
        let out = try XCTUnwrap(PseudoCameraRenderer.frame(img, state: PseudoCameraState(cx: 0.5, cy: 0.5, zoom: 2, rotation: 90)))
        XCTAssertEqual(out.width, 200)
        XCTAssertEqual(out.height, 200)
        XCTAssertGreaterThan(pixelAt(out, x: 170, yFromTop: 100).r, 200, "時計回り 90 度で、上の四角は右へ来る")
        XCTAssertLessThan(pixelAt(out, x: 30, yFromTop: 100).r, 60, "左は黒のまま")
        // 逆向き（-90 度）では左へ来る
        let out2 = try XCTUnwrap(PseudoCameraRenderer.frame(img, state: PseudoCameraState(cx: 0.5, cy: 0.5, zoom: 2, rotation: -90)))
        XCTAssertGreaterThan(pixelAt(out2, x: 30, yFromTop: 100).r, 200)
        XCTAssertLessThan(pixelAt(out2, x: 170, yFromTop: 100).r, 60)
    }
}
