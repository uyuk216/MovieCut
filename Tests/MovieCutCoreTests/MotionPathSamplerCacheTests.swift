import XCTest
@testable import MovieCutCore

/// フレーム跨ぎサンプラーキャッシュ(ラウンド7・cache-design 確定構造):
/// スロットはクリップ ID ごとに1つ、指紋は生の x/y キー列+静的 x/y 値+positionPath+種別の等値比較。
/// 上限は総量+件数の二本立て。
final class MotionPathSamplerCacheTests: XCTestCase {

    /// x/y のキー時刻が揃った単純な経路クリップ(制御点がキーそのものになる形)。
    private func splineClip(id: String, points n: Int = 4, xShift: Double = 0) -> Clip {
        var c = Clip()
        c.id = id; c.type = .image; c.start = 0; c.duration = Double(max(1, n - 1))
        c.keyframes = [
            "x": (0..<n).map { Keyframe(t: Double($0), v: Double($0) + xShift) },
            "y": (0..<n).map { Keyframe(t: Double($0), v: Double($0) * 0.5) },
        ]
        c.positionPath = "spline"
        return c
    }

    /// 構築回数を数える参照型カウンタ(ポインタ経由はエスケープするクロージャと相性が悪いため)。
    private final class BuildCounter { var count = 0 }

    /// テスト用の構築クロージャ: 呼び出し回数を数え、キー列から素朴にサンプラーを作る。
    private func makeBuilder(_ builds: BuildCounter) -> (Clip) -> MotionPathSampler? {
        { clip in
            builds.count += 1
            let xs = clip.keyframes["x"] ?? []
            let ys = clip.keyframes["y"] ?? []
            guard !xs.isEmpty || !ys.isEmpty else { return nil }
            let times = Array(Set(xs.map(\.t) + ys.map(\.t))).sorted()
            let pts = times.map { t in
                PathControlPoint(
                    t: t,
                    x: xs.first { $0.t == t }?.v ?? clip.staticValue(of: "x"),
                    y: ys.first { $0.t == t }?.v ?? clip.staticValue(of: "y"),
                    ease: xs.first { $0.t == t }?.ease ?? .linear)
            }
            let s = MotionPathSampler(points: pts)
            return s.isEmpty ? nil : s
        }
    }

    func testCacheHitBuildsOnceAndMatchesUncached() {
        let cache = MotionPathSamplerCache()
        let builds = BuildCounter()
        let build = makeBuilder(builds)
        let c = splineClip(id: "a")
        let s1 = cache.sampler(for: c) { build(c) }
        let s2 = cache.sampler(for: c) { build(c) }
        XCTAssertEqual(builds.count, 1, "同じ指紋では2回目は構築しない")
        XCTAssertNotNil(s1); XCTAssertNotNil(s2)
        // キャッシュなし(直接構築)と評価結果が一致する
        let direct = MotionPathSampler(points: [
            PathControlPoint(t: 0, x: 0, y: 0), PathControlPoint(t: 1, x: 1, y: 0.5),
            PathControlPoint(t: 2, x: 2, y: 1.0), PathControlPoint(t: 3, x: 3, y: 1.5),
        ])
        for t in [0.0, 0.3, 1.25, 2.7, 3.0] {
            let a = s2!.sample(at: t)!
            let b = direct.sample(at: t)!
            XCTAssertEqual(a.x, b.x, accuracy: 1e-12)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-12)
        }
    }

    func testFingerprintChangeRebuilds() {
        let cache = MotionPathSamplerCache()
        let builds = BuildCounter()
        let build = makeBuilder(builds)
        let base = splineClip(id: "a")
        _ = cache.sampler(for: base) { build(base) }
        XCTAssertEqual(builds.count, 1)

        var keyEdit = base
        keyEdit.keyframes["x"]![1].v = 9
        _ = cache.sampler(for: keyEdit) { build(keyEdit) }
        XCTAssertEqual(builds.count, 2, "キー値の編集で再構築")

        var easeEdit = keyEdit
        easeEdit.keyframes["x"]![0].ease = .easeIn
        _ = cache.sampler(for: easeEdit) { build(easeEdit) }
        XCTAssertEqual(builds.count, 3, "イージングの変更で再構築")

        var staticEdit = easeEdit
        staticEdit.x = 0.25
        _ = cache.sampler(for: staticEdit) { build(staticEdit) }
        XCTAssertEqual(builds.count, 4, "静的 x 値の変更で再構築")

        var modeEdit = staticEdit
        modeEdit.positionPath = nil
        _ = cache.sampler(for: modeEdit) { build(modeEdit) }
        XCTAssertEqual(builds.count, 5, "モード変更で再構築")

        var orderEdit = staticEdit
        orderEdit.keyframes["x"] = Array(orderEdit.keyframes["x"]!.reversed())
        _ = cache.sampler(for: orderEdit) { build(orderEdit) }
        XCTAssertEqual(builds.count, 6, "キー列の順序も指紋に含む(近接統合の先勝ちが順序依存のため)")

        var typeEdit = orderEdit
        typeEdit.type = .video
        _ = cache.sampler(for: typeEdit) { build(typeEdit) }
        XCTAssertEqual(builds.count, 7, "クリップ種別の変更で再構築")
    }

    func testSlotIsPerClipIdAndReplacedOnFingerprintChange() {
        let cache = MotionPathSamplerCache()
        let builds = BuildCounter()
        let build = makeBuilder(builds)
        let a = splineClip(id: "a")
        let b = splineClip(id: "b")
        _ = cache.sampler(for: a) { build(a) }
        _ = cache.sampler(for: b) { build(b) }
        XCTAssertEqual(cache.entryCount, 2)
        var a2 = a
        a2.keyframes["y"]![0].v = 3
        _ = cache.sampler(for: a2) { build(a2) }
        XCTAssertEqual(cache.entryCount, 2, "指紋が変わってもスロットは ID ごとに1つのまま中身を置換")
        XCTAssertEqual(builds.count, 3)
    }

    func testEvictionByCount() {
        let cache = MotionPathSamplerCache(maxBytes: MotionPathSamplerCache.defaultMaxBytes, maxCount: 2)
        let builds = BuildCounter()
        let build = makeBuilder(builds)
        for id in ["a", "b", "c"] {
            let c = splineClip(id: id)
            _ = cache.sampler(for: c) { build(c) }
        }
        XCTAssertEqual(cache.entryCount, 2, "件数上限で退避される")
        XCTAssertFalse(cache.contains(clipId: "a"), "最も古く使われたものから退避")
        XCTAssertTrue(cache.contains(clipId: "c"))
        let a = splineClip(id: "a")
        _ = cache.sampler(for: a) { build(a) }
        XCTAssertEqual(builds.count, 4, "退避されたクリップは再構築される")
    }

    func testEvictionByBytesAndOversizedEntry() {
        let probe = BuildCounter()
        let probeBuild = makeBuilder(probe)
        let big = splineClip(id: "big", points: 60)
        let sampler = probeBuild(big)!
        let bytes = sampler.estimatedTableBytes
        XCTAssertGreaterThan(bytes, 0)

        // 1件は入るが2件は入らない上限
        let cache = MotionPathSamplerCache(maxBytes: bytes + bytes / 2, maxCount: 32)
        let builds = BuildCounter()
        let build = makeBuilder(builds)
        _ = cache.sampler(for: big) { build(big) }
        let big2 = splineClip(id: "big2", points: 60)
        _ = cache.sampler(for: big2) { build(big2) }
        XCTAssertEqual(cache.entryCount, 1, "総量上限で古い方が退避される")
        XCTAssertTrue(cache.contains(clipId: "big2"))
        XCTAssertFalse(cache.contains(clipId: "big"))

        // 1件すら入らない上限では保持しない(毎回構築)
        let tiny = MotionPathSamplerCache(maxBytes: bytes - 1, maxCount: 32)
        let tinyBuilds = BuildCounter()
        let tinyBuild = makeBuilder(tinyBuilds)
        _ = tiny.sampler(for: big) { tinyBuild(big) }
        _ = tiny.sampler(for: big) { tinyBuild(big) }
        XCTAssertEqual(tiny.entryCount, 0)
        XCTAssertEqual(tinyBuilds.count, 2, "上限を超える単体エントリはキャッシュしない")
    }

    func testNilBuildIsNotCached() {
        let cache = MotionPathSamplerCache()
        let builds = BuildCounter()
        let build = makeBuilder(builds)
        var c = splineClip(id: "a")
        _ = cache.sampler(for: c) { build(c) }
        XCTAssertEqual(cache.entryCount, 1)
        c.keyframes = [:]
        let r = cache.sampler(for: c) { build(c) }
        XCTAssertNil(r)
        XCTAssertEqual(cache.entryCount, 0, "構築結果が無い指紋では古いスロットを残さない")
    }

    // MARK: Animation への配線(集約点の共有キャッシュ経由でも結果が同じで、編集が反映される)

    func testAnimationPositionThroughCacheMatchesDirectAndReflectsEdits() {
        var c = Clip()
        c.id = "cache-wire"; c.type = .image; c.start = 0; c.duration = 3
        c.keyframes = [
            "x": [Keyframe(t: 0, v: 0), Keyframe(t: 1, v: 1), Keyframe(t: 2, v: 1), Keyframe(t: 3, v: 2)],
            "y": [Keyframe(t: 0, v: 0), Keyframe(t: 1, v: 0), Keyframe(t: 2, v: 1), Keyframe(t: 3, v: 1)],
        ]
        c.positionPath = "spline"
        let p1 = Animation.position(in: c, at: 1.25)
        let p2 = Animation.position(in: c, at: 1.25)
        XCTAssertEqual(p1.x, p2.x, accuracy: 1e-12)
        XCTAssertEqual(p1.y, p2.y, accuracy: 1e-12)
        XCTAssertGreaterThan(p1.x, 1.02, "経路評価そのものが効いている(弦から外れる)")
        // 同じ ID のままキーを編集すると、指紋変化で新しい経路が返る
        var edited = c
        edited.keyframes["x"]![3].v = 5
        let p3 = Animation.position(in: edited, at: 3)
        XCTAssertEqual(p3.x, 5, accuracy: 1e-9, "編集後の終点が返る(古いキャッシュで描かない)")
        XCTAssertEqual(p3.y, 1, accuracy: 1e-9)
    }

    // MARK: ゲート条件の追加検証(実構築との一致・LRU・NaN・交互・並行)

    /// 実構築(Animation.buildMotionPathSampler)とキャッシュ経由で sample が一致するか。
    /// 近接 1e-9 のキー・片軸だけのキー・イージング混在の3形で確かめる。
    func testRealBuildCacheMatchesDirectForTrickyClips() {
        var near = Clip()
        near.id = "near"; near.type = .image; near.start = 0; near.duration = 3
        near.keyframes = [
            "x": [Keyframe(t: 0, v: 0), Keyframe(t: 1, v: 1), Keyframe(t: 1 + 5e-10, v: 1.5), Keyframe(t: 3, v: 2)],
            "y": [Keyframe(t: 0, v: 0), Keyframe(t: 1, v: 0.5), Keyframe(t: 3, v: 1)],
        ]
        near.positionPath = "spline"

        var single = Clip()
        single.id = "single"; single.type = .image; single.start = 0; single.duration = 2
        single.keyframes = ["x": [Keyframe(t: 0, v: 0), Keyframe(t: 2, v: 2)]]
        single.y = 0.3
        single.positionPath = "spline"

        var eased = Clip()
        eased.id = "eased"; eased.type = .video; eased.start = 0; eased.duration = 3
        eased.keyframes = [
            "x": [Keyframe(t: 0, v: 0, ease: .easeIn), Keyframe(t: 1, v: 1, ease: .easeOut), Keyframe(t: 3, v: 2, ease: .linear)],
            "y": [Keyframe(t: 0, v: 0, ease: .easeInOut), Keyframe(t: 2, v: 1), Keyframe(t: 3, v: 1)],
        ]
        eased.positionPath = "spline"

        for clip in [near, single, eased] {
            let cache = MotionPathSamplerCache()
            let builds = BuildCounter()
            let cached = cache.sampler(for: clip) { builds.count += 1; return Animation.buildMotionPathSampler(in: clip) }
            let cached2 = cache.sampler(for: clip) { builds.count += 1; return Animation.buildMotionPathSampler(in: clip) }
            XCTAssertEqual(builds.count, 1, "\(clip.id): 2回目はヒット")
            let direct = Animation.buildMotionPathSampler(in: clip)
            XCTAssertNotNil(cached); XCTAssertNotNil(direct)
            for t in stride(from: 0.0, through: 3.0, by: 0.17) {
                let a = cached2!.sample(at: t)
                let b = direct!.sample(at: t)
                XCTAssertEqual(a?.x ?? .nan, b?.x ?? .nan, accuracy: 1e-12, "\(clip.id) t=\(t)")
                XCTAssertEqual(a?.y ?? .nan, b?.y ?? .nan, accuracy: 1e-12, "\(clip.id) t=\(t)")
            }
        }
    }

    func testLRUTouchRefreshesEvictionOrder() {
        let cache = MotionPathSamplerCache(maxBytes: MotionPathSamplerCache.defaultMaxBytes, maxCount: 2)
        let builds = BuildCounter()
        let build = makeBuilder(builds)
        let a = splineClip(id: "a"), b = splineClip(id: "b"), c = splineClip(id: "c")
        _ = cache.sampler(for: a) { build(a) }
        _ = cache.sampler(for: b) { build(b) }
        _ = cache.sampler(for: a) { build(a) }   // a に触る(ヒット)
        XCTAssertEqual(builds.count, 2)
        _ = cache.sampler(for: c) { build(c) }   // 退避されるのは b のはず
        XCTAssertTrue(cache.contains(clipId: "a"), "触ったエントリは残る")
        XCTAssertFalse(cache.contains(clipId: "b"), "最も古く使われたものが退避される")
        XCTAssertTrue(cache.contains(clipId: "c"))
    }

    func testNaNFingerprintStaysSafe() {
        let cache = MotionPathSamplerCache()
        let builds = BuildCounter()
        let build = makeBuilder(builds)
        var c = splineClip(id: "nan")
        c.keyframes["x"]![1].v = .nan
        let s1 = cache.sampler(for: c) { build(c) }
        // 未変更の同一入力はヒットしてよい(配列 == の同一バッファ高速パス。入力が文字通り同一なので正しい)
        let s2 = cache.sampler(for: c) { build(c) }
        XCTAssertEqual(builds.count, 1)
        // 複製されて別バッファになった NaN 入力は要素比較で不一致になり、再構築される(安全側)
        var c2 = c
        c2.keyframes["x"] = c2.keyframes["x"]!.map { $0 }
        let s3 = cache.sampler(for: c2) { build(c2) }
        XCTAssertEqual(builds.count, 2, "NaN を含む別バッファの指紋は一致しないので再構築")
        XCTAssertNotNil(s1); XCTAssertNotNil(s2); XCTAssertNotNil(s3)
    }

    func testSameIdAlternatingContentStaysCorrect() {
        let cache = MotionPathSamplerCache()
        let builds = BuildCounter()
        let build = makeBuilder(builds)
        let a = splineClip(id: "same", xShift: 0)
        let b = splineClip(id: "same", xShift: 10)
        for _ in 0..<3 {
            let sa = cache.sampler(for: a) { build(a) }!
            XCTAssertEqual(sa.sample(at: 3)!.x, 3, accuracy: 1e-9)
            let sb = cache.sampler(for: b) { build(b) }!
            XCTAssertEqual(sb.sample(at: 3)!.x, 13, accuracy: 1e-9)
        }
        XCTAssertEqual(builds.count, 6, "同一 ID で内容が交互に来ると毎回再構築になるが、結果は常に正しい")
        XCTAssertEqual(cache.entryCount, 1)
    }

    func testConcurrentAccessStaysCorrect() {
        let cache = MotionPathSamplerCache()
        let clips = (0..<4).map { splineClip(id: "cc\($0 % 2)", xShift: Double($0)) }
        let expected = clips.map { Animation.buildMotionPathSampler(in: $0)!.sample(at: 1.25)! }
        var failures = 0
        let failureLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            let idx = i % clips.count
            let got = cache.sampler(for: clips[idx]) { Animation.buildMotionPathSampler(in: clips[idx]) }!.sample(at: 1.25)!
            if abs(got.x - expected[idx].x) > 1e-12 || abs(got.y - expected[idx].y) > 1e-12 {
                failureLock.lock(); failures += 1; failureLock.unlock()
            }
        }
        XCTAssertEqual(failures, 0, "並行アクセスでも他クリップの経路を引かない")
    }
}
