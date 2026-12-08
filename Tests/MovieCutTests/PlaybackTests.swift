import XCTest
import AppKit
import MovieCutCore
@testable import MovieCut

// MARK: - 偽物

final class FakeBackend: AudioBackend {
    var running = false
    var loaded: [URL] = []
    var starts: [Double] = []
    /// シャトルの音(2 倍・4 倍): (開始時刻, 速さ, 音程を保つか)
    var shuttleStarts: [(time: Double, rate: Double, keepPitch: Bool)] = []
    var pauses = 0
    var time: Double?
    /// load と start の呼ばれる順序(競合テストで「読み込みが先・再生開始が後」を確かめるため)
    var events: [String] = []
    var onConfigurationChange: (() -> Void)?
    var isRunning: Bool { running }
    func load(url: URL) throws -> Double { loaded.append(url); events.append("load"); return 10 }
    func unload() {}
    func start(at t: Double) throws { starts.append(t); events.append("start"); running = true }
    func startShuttle(at t: Double, rate: Double, keepPitch: Bool) throws { shuttleStarts.append((t, rate, keepPitch)); running = true }
    func pause() { pauses += 1; running = false }
    func currentTime() -> Double? { time }
    func shutdown() { running = false }
}

final class FakeClock: PlaybackClock {
    var t = 100.0
    func now() -> Double { t }
}

@MainActor
final class PlaybackTests: XCTestCase {
    private func voiceProject(end: Double = 5, fps: Double = 60) -> Project {
        var p = Project.new()
        p.fps = fps
        var c = Clip(); c.type = .voice; c.src = "/tmp/a.wav"; c.start = 0; c.duration = end
        p.tracks[0].clips.append(c)
        return p
    }

    private func make(end: Double = 5, fps: Double = 60) -> (ProjectModel, PlaybackController, FakeBackend, FakeClock) {
        let m = ProjectModel(project: voiceProject(end: end, fps: fps))
        let b = FakeBackend(), k = FakeClock()
        let c = PlaybackController(model: m, backend: b, clock: k, debounce: 0, mixer: { _, _ in 5 })
        c.timerFallback = false
        m.playback = c
        return (m, c, b, k)
    }

    private func startPlaying(_ c: PlaybackController) async {
        c.play()
        await c.preparation?.value
    }

    // MARK: 時間・座標

    func testTimeXRoundTrip() {
        var g = TimelineGeometry(); g.pps = 80; g.scrollX = 200
        let hw = TimelineLayout.headerWidth   // A6: ロックとソロのボタンのために 90 → 112
        XCTAssertEqual(g.x(forTime: 0), hw - 200, accuracy: 1e-9)
        XCTAssertEqual(g.x(forTime: 5), hw + 400 - 200, accuracy: 1e-9)
        XCTAssertEqual(g.time(forX: g.x(forTime: 3.25)), 3.25, accuracy: 1e-9)
    }

    func testTickStepSelection() {
        XCTAssertEqual(TimelineLayout.tickStep(pps: 400), 0.2)   // 0.1×400=40 <70, 0.2×400=80
        XCTAssertEqual(TimelineLayout.tickStep(pps: 140), 0.5)   // ちょうど 70
        XCTAssertEqual(TimelineLayout.tickStep(pps: 40), 2)
        XCTAssertEqual(TimelineLayout.tickStep(pps: 10), 10)
        XCTAssertEqual(TimelineLayout.tickStep(pps: 5), 30)
        XCTAssertEqual(TimelineLayout.tickStep(pps: 1), 60)      // 候補の最後
        XCTAssertEqual(TimelineLayout.tickLabel(seconds: 62, step: 2), "01:02")
        XCTAssertEqual(TimelineLayout.tickLabel(seconds: 1.5, step: 0.5), "00:01.5")
    }

    func testFitAndContentWidth() {
        XCTAssertEqual(TimelineLayout.fitPps(visibleWidth: 1000, projectEnd: 4), 100)   // 10 秒に収める
        XCTAssertEqual(TimelineLayout.fitPps(visibleWidth: 1000, projectEnd: 50), 20)
        XCTAssertEqual(TimelineLayout.fitPps(visibleWidth: 100000, projectEnd: 4), 400)  // 上限
        XCTAssertEqual(TimelineLayout.fitPps(visibleWidth: 100, projectEnd: 100), 5)     // 下限
        XCTAssertEqual(TimelineLayout.contentWidth(projectEnd: 0, pps: 40), 30 * 40)
        XCTAssertEqual(TimelineLayout.contentWidth(projectEnd: 60, pps: 10), 700)
    }

    func testClipRectGeometry() {
        var g = TimelineGeometry(); g.pps = 40
        let r = g.clipRect(start: 2, duration: 1.5, track: 2)
        XCTAssertEqual(r, CGRect(x: TimelineLayout.headerWidth + 80, y: 22 + 80 + 3, width: 60, height: 34))
        // 極端に短いクリップ
        XCTAssertEqual(g.clipRect(start: 0, duration: 0.001, track: 0).width, 4)
        XCTAssertEqual(g.clipRect(start: 0, duration: 0, track: 0).width, 4)
        g.scrollY = 10
        XCTAssertEqual(g.clipRect(start: 0, duration: 1, track: 0).minY, 22 - 10 + 3)
        XCTAssertEqual(g.rowIndex(forY: 22 + 45 - 10, rowCount: 5), 1)
        XCTAssertNil(g.rowIndex(forY: 10, rowCount: 5))
    }

    // MARK: 音声キャッシュの鍵

    func testAudioCacheKeyOnlyChangesForAudioFields() {
        var p = voiceProject()
        var img = Clip(); img.type = .image; img.src = "/tmp/x.png"; img.duration = 3
        p.tracks[1].clips.append(img)
        let dates: (String) -> Date? = { _ in Date(timeIntervalSinceReferenceDate: 1000) }
        let k0 = AudioCacheKey.make(for: p, fileDate: dates)
        func key(_ f: (inout Project) -> Void) -> AudioCacheKey { var q = p; f(&q); return AudioCacheKey.make(for: q, fileDate: dates) }
        // 音に関係しない変更
        XCTAssertEqual(key { $0.tracks[0].clips[0].text = "別のセリフ" }, k0)
        XCTAssertEqual(key { $0.tracks[0].clips[0].fontSize = 99; $0.tracks[0].clips[0].charId = "zzz"; $0.tracks[0].clips[0].subtitle = false }, k0)
        XCTAssertEqual(key { $0.tracks[1].clips[0].x = 0.1; $0.tracks[1].clips[0].opacity = 0.5; $0.tracks[1].clips[0].start = 9 }, k0)
        XCTAssertEqual(key { $0.tracks[0].hidden = true }, k0)
        XCTAssertEqual(key { $0.width = 1280; $0.bg = "#ffffff" }, k0)
        XCTAssertEqual(key { $0.tracks.append(Track(name: "追加")) }, k0)            // ＋レイヤー
        XCTAssertEqual(key { $0.tracks[4].muted = true }, k0)                       // 音のないレイヤーの消音
        XCTAssertEqual(key { $0.tracks[0].clips[0].volume = 1 }, k0)   // nil と 1 は同じ音
        // 音に関係する変更
        XCTAssertNotEqual(key { $0.tracks[0].clips[0].src = "/tmp/b.wav" }, k0)
        XCTAssertNotEqual(key { $0.tracks[0].clips[0].start = 0.5 }, k0)
        XCTAssertNotEqual(key { $0.tracks[0].clips[0].duration = 4 }, k0)
        XCTAssertNotEqual(key { $0.tracks[0].clips[0].offset = 0.2 }, k0)
        XCTAssertNotEqual(key { $0.tracks[0].clips[0].volume = 0.5 }, k0)
        XCTAssertNotEqual(key { $0.tracks[0].muted = true }, k0)
        XCTAssertNotEqual(key { var v = Clip(); v.type = .audio; v.src = "/tmp/c.wav"; v.duration = 1; $0.tracks[2].clips.append(v) }, k0)
        // ファイルの更新日時
        XCTAssertNotEqual(AudioCacheKey.make(for: p, fileDate: { _ in Date(timeIntervalSinceReferenceDate: 2000) }), k0)
        XCTAssertNotEqual(AudioCacheKey.make(for: p, fileDate: { _ in nil }), k0)
    }

    // MARK: 再生コントローラ

    func testPlayPauseSeekStep() async {
        let (m, c, b, k) = make()
        await startPlaying(c)
        XCTAssertTrue(c.isPlaying); XCTAssertTrue(m.isPlaying)
        XCTAssertEqual(b.starts, [0])
        XCTAssertEqual(b.loaded.count, 1)
        // 音のクロックに追従する(画面側で足し算しない)
        b.time = 1.25; c.tick()
        XCTAssertEqual(m.currentTime, 1.25)
        b.time = 1.20; c.tick()                      // 巻き戻らない
        XCTAssertEqual(m.currentTime, 1.25)
        // 再生中のシーク → 音も鳴らし直す
        c.seek(to: 3)
        XCTAssertEqual(m.currentTime, 3); XCTAssertEqual(b.starts.last, 3)
        b.time = 3.5; c.tick()
        XCTAssertEqual(m.currentTime, 3.5)
        c.pause()
        XCTAssertFalse(c.isPlaying); XCTAssertFalse(m.isPlaying)
        XCTAssertEqual(m.currentTime, 3.5)
        // コマ送り(60fps)
        c.step(frames: 1)
        XCTAssertEqual(m.currentTime, 3.5 + 1.0 / 60, accuracy: 1e-9)
        c.step(frames: -2)
        XCTAssertEqual(m.currentTime, 3.5 - 1.0 / 60, accuracy: 1e-9)
        c.goToStart()
        XCTAssertEqual(m.currentTime, 0)
        c.step(frames: -1)
        XCTAssertEqual(m.currentTime, 0)             // 0 より前へは行かない
        XCTAssertEqual(b.loaded.count, 1)            // ミックスは作り直していない
    }

    /// 再生中に画面へ出す時刻はコマ境界にそろう(30fps のプロジェクトで、連続した音クロックを入れても
    /// コマの時刻だけが出て、同じコマの間は動かない = プレビューの描き直しが増えない)。
    func testTickSnapsPublishedTimeToFrameGrid() async {
        let (m, c, b, _) = make(fps: 30)
        await startPlaying(c)
        b.time = 0.51; c.tick()
        XCTAssertEqual(m.currentTime, 0.5, accuracy: 1e-9)            // 15 コマ目
        b.time = 0.5499; c.tick()
        XCTAssertEqual(m.currentTime, 16.0 / 30.0, accuracy: 1e-9)    // 16 コマ目
        b.time = 0.55; c.tick()
        XCTAssertEqual(m.currentTime, 16.0 / 30.0, accuracy: 1e-9)    // 同じコマの間は据え置き
    }

    func testHostClockFallbackWhenBackendHasNoTime() async {
        let (m, c, b, k) = make()
        b.time = nil
        await startPlaying(c)
        k.t += 0.5; c.tick()
        XCTAssertEqual(m.currentTime, 0.5, accuracy: 1e-9)
        k.t += 0.5; c.tick()
        XCTAssertEqual(m.currentTime, 1.0, accuracy: 1e-9)
    }

    /// 低メモリ(minimal)だけ、画面の時刻を fps の半分の格子に量子化する。音声(backend)は止めず、後退もさせない。
    func testMinimalTierQuantizesOnlyTheDisplayedTime() async {
        let saved = UserDefaults.standard.string(forKey: PreviewTierStore.defaultsKey)
        addTeardownBlock {
            if let saved { UserDefaults.standard.set(saved, forKey: PreviewTierStore.defaultsKey) } else { UserDefaults.standard.removeObject(forKey: PreviewTierStore.defaultsKey) }
        }
        PreviewTierStore.set(.full)
        let (m, c, b, _) = make(end: 5)     // fps 60 → 格子は 2/60 秒(1/30 秒)
        await startPlaying(c)
        b.time = 0.11; c.tick()
        XCTAssertEqual(m.currentTime, 6.0 / 60, accuracy: 1e-9, "フルは格子量子化しない(コマ境界へのスナップのみ: 0.11 は 6 コマ目)")

        PreviewTierStore.set(.minimal)
        b.time = 0.14; c.tick()             // 4.2 格子 → 4/30 へ
        XCTAssertEqual(m.currentTime, 4.0 / 30, accuracy: 1e-9)
        b.time = 0.15; c.tick()             // 4.5 格子 → まだ 4/30(次の格子まで動かない)
        XCTAssertEqual(m.currentTime, 4.0 / 30, accuracy: 1e-9)
        XCTAssertTrue(c.isPlaying)
        XCTAssertEqual(b.starts.count, 1, "音声は途切れず再開しない")

        // 階級を戻すと、格子に落とした時刻が表示より前になる場合でも後退しない
        PreviewTierStore.set(.full)
        b.time = 0.19; c.tick()             // スナップで 11 コマ目 = 11/60
        XCTAssertEqual(m.currentTime, 11.0 / 60, accuracy: 1e-9)
        PreviewTierStore.set(.minimal)
        b.time = 0.195; c.tick()            // スナップで 11 コマ目、格子に落とすと 10/60 = 5/30 ≈ 0.1667 だが、表示は 11/60 のまま後退しない
        XCTAssertEqual(m.currentTime, 11.0 / 60, accuracy: 1e-9)
    }

    func testStopsAtEndAndRestartsFromZero() async {
        let (m, c, b, _) = make(end: 5)
        m.currentTime = 4.9
        await startPlaying(c)
        b.time = 5.01; c.tick()
        XCTAssertFalse(c.isPlaying)
        XCTAssertEqual(m.currentTime, 5)             // 終端で止まり、時刻は終わり
        await startPlaying(c)                        // 終わりから押すと先頭から
        XCTAssertTrue(c.isPlaying)
        XCTAssertEqual(b.starts.last, 0)
        XCTAssertEqual(m.currentTime, 0)
        XCTAssertEqual(b.loaded.count, 1)            // 同じミックスを使い回す
    }

    func testEditStopsPlaybackAndTriggersRebuild() async {
        let (m, c, b, _) = make()
        await startPlaying(c)
        XCTAssertTrue(c.isPlaying)
        m.edit("色") { $0.tracks[1].name = "名前だけ変更" }
        XCTAssertFalse(c.isPlaying)                  // 編集で止まる
        await Task.yield()
        XCTAssertEqual(b.loaded.count, 1)            // 音に関係しない編集では作り直さない
        m.edit("消音") { $0.tracks[0].muted = true }
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(b.loaded.count, 2)            // 消音で作り直した
        // Undo も止める
        m.edit("戻す準備") { $0.tracks[0].muted = nil }
        try? await Task.sleep(nanoseconds: 100_000_000)
        await startPlaying(c)
        XCTAssertTrue(c.isPlaying)
        m.effectiveUndoManager.undo()
        XCTAssertFalse(c.isPlaying)
    }

    func testScrubWhilePlayingRestartsOnce() async {
        let (m, c, b, _) = make()
        await startPlaying(c)
        let n = b.starts.count
        c.beginScrub()
        c.seek(to: 1); c.seek(to: 2); c.seek(to: 2.2)
        XCTAssertEqual(m.currentTime, 2.2)
        XCTAssertEqual(b.starts.count, n)            // ドラッグ中は鳴らし直さない
        b.time = 0.1; c.tick()
        XCTAssertEqual(m.currentTime, 2.2)           // ドラッグ中はクロックで上書きしない
        c.endScrub()
        XCTAssertEqual(b.starts.count, n + 1); XCTAssertEqual(b.starts.last, 2.2)
        XCTAssertTrue(c.isPlaying)
    }

    func testEmptyProjectDoesNotPlay() {
        let m = ProjectModel(project: .new())
        let c = PlaybackController(model: m, backend: FakeBackend(), clock: FakeClock(), debounce: 0, mixer: { _, _ in 0 })
        c.play()
        XCTAssertFalse(c.isPlaying)
    }

    func testMixFailureStillPlaysSilently() async {
        let m = ProjectModel(project: voiceProject())
        let b = FakeBackend(), k = FakeClock()
        struct Boom: Error {}
        let c = PlaybackController(model: m, backend: b, clock: k, debounce: 0, mixer: { _, _ in throw Boom() })
        c.timerFallback = false
        m.playback = c
        await startPlaying(c)
        XCTAssertTrue(c.isPlaying)
        XCTAssertTrue(b.loaded.isEmpty)
        XCTAssertNotNil(c.lastMixError)
    }

    // MARK: BC2-03: 鍵の計算(素材ファイルの更新日時を読む)をメインスレッドで行わない

    /// 鍵の計算がどのスレッドで走ったかを記録する箱。
    private final class KeyThreadRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var wasMainThread: Bool?
        func record() {
            lock.lock(); defer { lock.unlock() }
            wasMainThread = Thread.isMainThread
        }
    }

    func testWarmUpComputesKeyOffMainThread() async {
        let (m, c, _, _) = make()
        _ = m   // モデルはコントローラから弱参照なので、テストの間は保持する
        let recorder = KeyThreadRecorder()
        c.keyMaker = { p in recorder.record(); return AudioCacheKey.make(for: p, fileDate: { _ in nil }) }
        c.warmUp()
        for _ in 0..<100 where c.rebuildCount < 1 { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertGreaterThanOrEqual(c.rebuildCount, 1, "warmUp でミックスが作られる")
        XCTAssertEqual(recorder.wasMainThread, false, "鍵の計算はメインスレッドで行わない(BC2-03)")
    }

    func testWarmUpReturnsImmediatelyWhileKeyComputationIsSlow() async {
        let (m, c, _, _) = make()
        _ = m   // モデルはコントローラから弱参照なので、テストの間は保持する
        c.keyMaker = { p in Thread.sleep(forTimeInterval: 1.0); return AudioCacheKey.make(for: p, fileDate: { _ in nil }) }
        let start = Date()
        c.warmUp()
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 0.5, "鍵の計算が遅くても warmUp は待たない(BC2-03)")
        for _ in 0..<150 where c.rebuildCount < 1 { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertGreaterThanOrEqual(c.rebuildCount, 1, "背景の鍵計算の後にミックスが作られる")
    }

    func testPlayComputesKeyOffMainThread() async {
        let (m, c, _, _) = make()
        _ = m   // モデルはコントローラから弱参照なので、テストの間は保持する
        let recorder = KeyThreadRecorder()
        c.keyMaker = { p in recorder.record(); return AudioCacheKey.make(for: p, fileDate: { _ in nil }) }
        await startPlaying(c)
        XCTAssertTrue(c.isPlaying)
        XCTAssertEqual(recorder.wasMainThread, false, "再生開始時の鍵の計算もメインスレッドで行わない(BC2-03)")
    }

    /// 鍵の計算を最初の1回だけ止める門(精査で見つかった競合の再現用)。
    private final class KeyGate: @unchecked Sendable {
        let semaphore = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var calls = 0
        func run(_ p: Project) -> AudioCacheKey {
            lock.lock(); calls += 1; let n = calls; lock.unlock()
            if n == 1 { semaphore.wait() }
            return AudioCacheKey.make(for: p, fileDate: { _ in nil })
        }
    }

    /// 再生開始の鍵の計算中に編集が入ったら、編集前のミックスでは始めず、
    /// 編集後のミックスができてから始める(精査の確定バグの回帰テスト)。
    func testPlayDoesNotBeginWithStaleMixWhenEditedDuringKeyComputation() async {
        let (m, c, b, _) = make()
        // まずキャッシュ(編集前のミックス)を作る
        c.warmUp()
        for _ in 0..<100 where c.rebuildCount < 1 { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(b.loaded.count, 1)
        // 鍵の計算を最初の1回だけ止められるようにしてから再生を押す
        let gate = KeyGate()
        c.keyMaker = { gate.run($0) }
        c.play()
        // 鍵の計算が止まっている間に編集する
        try? await Task.sleep(nanoseconds: 100_000_000)
        m.edit("消音") { $0.tracks[0].muted = true }
        gate.semaphore.signal()
        await c.preparation?.value
        // 編集後のミックス(2つ目)ができてから再生が始まっている
        XCTAssertTrue(c.isPlaying)
        XCTAssertEqual(b.loaded.count, 2, "編集後のミックスで始める(編集前のミックスで始めない)")
        // 順序も見る: 2つ目の読み込みが、再生開始より前に起きている
        let loadIndices = b.events.indices.filter { b.events[$0] == "load" }
        if let firstStart = b.events.firstIndex(of: "start"), loadIndices.count >= 2 {
            XCTAssertLessThan(loadIndices[1], firstStart, "編集後のミックスが読み込まれてから再生が始まる")
        } else {
            XCTFail("読み込み2回と再生開始が記録されているはず: \(b.events)")
        }
    }

    /// 呼び出しを番号順に止める門。blockFrom 番目以降の呼び出しは、allow(through:) で許されるまで待つ。
    private final class CallGate: @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0
        private var allowed = 0
        private let blockFrom: Int
        init(blockFrom: Int) { self.blockFrom = blockFrom }
        var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls }
        func allow(through n: Int) { lock.lock(); allowed = max(allowed, n); lock.unlock() }
        func run() {
            lock.lock(); calls += 1; let n = calls; lock.unlock()
            guard n >= blockFrom else { return }
            while true {
                lock.lock(); let ok = allowed >= n; lock.unlock()
                if ok { return }
                usleep(2_000)
            }
        }
    }

    private func waitUntil(_ cond: () -> Bool) async {
        for _ in 0..<250 where !cond() { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    private func makeGated(mixGate: CallGate) -> (ProjectModel, PlaybackController, FakeBackend) {
        let m = ProjectModel(project: voiceProject())
        let b = FakeBackend(), k = FakeClock()
        let c = PlaybackController(model: m, backend: b, clock: k, debounce: 0, mixer: { _, _ in mixGate.run(); return 5 })
        c.timerFallback = false
        m.playback = c
        return (m, c, b)
    }

    /// BC11-13: 再生の準備(ミックス作成)中に編集が入っても、準備をやり直して最新の音で再生が始まる。
    /// ミックス作成を全呼び出しで止め、編集側(debounce)の作成が先にキャッシュを作れない形にしてある
    /// (修正前は末尾の判定が外れて begin() されず、再生が始まらないまま armed が残った)。
    func testPlayStillBeginsWhenEditedWhilePreparingMix() async {
        let mix = CallGate(blockFrom: 1)
        let (m, c, b) = makeGated(mixGate: mix)
        c.play()
        await waitUntil { mix.callCount >= 1 }
        m.edit("消音") { $0.tracks[0].muted = true }          // 1回目のミックスが止まっている間に編集する
        await waitUntil { mix.callCount >= 2 }                 // 編集側の作成(2回目)も止まっている
        mix.allow(through: 1)                                  // 1回目だけ解放: 古い版なので捨てられる
        await waitUntil { mix.callCount >= 3 }                 // 準備のやり直し(2周目)が3回目の作成を始める
        XCTAssertGreaterThanOrEqual(mix.callCount, 3, "準備が編集に追従してやり直される")
        XCTAssertFalse(c.isPlaying, "最新の音ができるまでは始めない")
        XCTAssertTrue(c.isPreparing)
        mix.allow(through: 99)
        await c.preparation?.value
        XCTAssertTrue(c.isPlaying, "準備中に編集が入っても再生は始まる")
        XCTAssertFalse(c.isPreparing)
        XCTAssertEqual(b.loaded.count, 1, "読み込まれるのは最新の版のミックスだけ")
        XCTAssertEqual(b.starts.count, 1)
    }

    /// BC11-13: 2周目の先頭で、編集側の作成がすでに終わっていて begin() するときも、状態欄の「音声を準備しています…」を消す。
    func testPreparingStatusClearedWhenSecondLapBeginsAtTheHead() async {
        let mix = CallGate(blockFrom: 1)
        let keys = CallGate(blockFrom: 4)   // 鍵の計算: 再生の先頭(1)・編集側(2)・1周目の末尾(3)・2周目の先頭(4)
        let (m, c, b) = makeGated(mixGate: mix)
        c.keyMaker = { p in keys.run(); return AudioCacheKey.make(for: p, fileDate: { _ in nil }) }
        c.play()
        await waitUntil { mix.callCount >= 1 }
        m.edit("消音") { $0.tracks[0].muted = true }
        await waitUntil { mix.callCount >= 2 }
        mix.allow(through: 1)                                  // 1周目が終わる(古い版なので捨てられる)
        await waitUntil { keys.callCount >= 4 }                // 2周目の先頭の鍵の計算で止まる
        XCTAssertEqual(m.statusText, "音声を準備しています…")
        mix.allow(through: 2)                                  // その間に編集側の作成が終わりキャッシュができる
        await waitUntil { b.loaded.count >= 1 }
        try? await Task.sleep(nanoseconds: 100_000_000)
        keys.allow(through: 4)                                 // 2周目の先頭が「できている」と判定して begin() する
        await c.preparation?.value
        XCTAssertTrue(c.isPlaying)
        XCTAssertEqual(mix.callCount, 2, "2周目の先頭で始めるので、準備のやり直しの作成は起きない")
        XCTAssertEqual(m.statusText, "", "再生が始まったら「音声を準備しています…」は残さない")
    }

    /// BC11-13: 編集が収束せず5回で諦めたら、状態欄で知らせ、再生は始めず、armed を下ろす(以後の編集で作り直さない)。
    func testPreparationGivesUpAfterMaxAttemptsAndDisarms() async {
        let m = ProjectModel(project: voiceProject())
        let b = FakeBackend(), k = FakeClock()
        let c = PlaybackController(model: m, backend: b, clock: k, debounce: 0, mixer: { _, _ in 5 })
        c.timerFallback = false
        m.playback = c
        // 鍵が毎回変わる(=作ったミックスの鍵と二度と一致しない)ので、準備は収束しない
        let counter = NSLock(); nonisolated(unsafe) var n = 0
        c.keyMaker = { p in
            counter.lock(); n += 1; let v = n; counter.unlock()
            return AudioCacheKey.make(for: p, fileDate: { _ in Date(timeIntervalSince1970: Double(v)) })
        }
        c.play()
        await c.preparation?.value
        XCTAssertFalse(c.isPlaying)
        XCTAssertFalse(c.isPreparing)
        XCTAssertEqual(c.rebuildCount, PlaybackController.maxPreparationAttempts, "試行は上限の回数で止まる")
        XCTAssertEqual(m.statusText, "編集が続いたため再生を開始できませんでした。もう一度再生してください")
        // armed が下りている: 以後の編集で再構築は走らない
        let before = c.rebuildCount
        m.edit("消音") { $0.tracks[0].muted = true }
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(c.rebuildCount, before, "諦めたあとは armed が下りていて、編集しても作り直さない")
    }

    // MARK: キー操作

    func testKeyRouterIgnoresTextInputs() {
        let space: UInt16 = 49, left: UInt16 = 123
        let tv = NSTextView(), tf = NSTextField(), plain = NSView()
        XCTAssertNil(KeyRouter.command(keyCode: space, modifiers: [], firstResponder: tv))
        XCTAssertNil(KeyRouter.command(keyCode: left, modifiers: [], firstResponder: tf))
        XCTAssertEqual(KeyRouter.command(keyCode: space, modifiers: [], firstResponder: plain), .playPause)
        XCTAssertEqual(KeyRouter.command(keyCode: left, modifiers: [.numericPad, .function], firstResponder: plain), .stepBack)  // 矢印キーの付随フラグは無視
        XCTAssertEqual(KeyRouter.command(keyCode: 124, modifiers: [.shift], firstResponder: nil), .stepForward)
        XCTAssertNil(KeyRouter.command(keyCode: space, modifiers: [.command], firstResponder: plain))
        XCTAssertNil(KeyRouter.command(keyCode: space, modifiers: [.option], firstResponder: plain))
        XCTAssertNil(KeyRouter.command(keyCode: space, modifiers: [.control], firstResponder: plain))
        XCTAssertNil(KeyRouter.command(keyCode: 0, modifiers: [], firstResponder: plain))
        XCTAssertEqual(KeyRouter.command(keyCode: 115, modifiers: [], firstResponder: plain), .toStart)
    }

    func testKeyRouterDispatchCallsHandlers() {
        let r = KeyRouter()
        var log: [KeyCommand] = []
        r.handlers[.playPause] = { log.append(.playPause); return true }
        r.handlers[.stepForward] = { log.append(.stepForward); return true }
        XCTAssertTrue(r.dispatch(keyCode: 49, modifiers: [], firstResponder: NSView()))
        XCTAssertFalse(r.dispatch(keyCode: 49, modifiers: [], firstResponder: NSTextView()))   // 入力欄では通す
        XCTAssertTrue(r.dispatch(keyCode: 124, modifiers: [], firstResponder: NSView()))
        XCTAssertFalse(r.dispatch(keyCode: 1, modifiers: [], firstResponder: NSView()))        // S: M4 まで未割り当て
        XCTAssertTrue(r.dispatch(keyCode: 49, modifiers: [], firstResponder: NSView(), isRepeat: true))   // 長押しは消費だけ
        XCTAssertEqual(log, [.playPause, .stepForward])
    }

    // MARK: モデル

    func testTrackActionsAreUndoable() {
        let m = ProjectModel(project: .new())
        m.addTrack()
        XCTAssertEqual(m.project.tracks.last?.name, "レイヤー6")
        m.toggleTrack(0, .hidden); m.toggleTrack(1, .muted)
        XCTAssertTrue(m.project.tracks[0].isHidden); XCTAssertTrue(m.project.tracks[1].isMuted)
        m.effectiveUndoManager.undo(); m.effectiveUndoManager.undo()
        XCTAssertFalse(m.project.tracks[0].isHidden); XCTAssertFalse(m.project.tracks[1].isMuted)
        XCTAssertEqual(m.project.tracks.count, 6)
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project.tracks.count, 5)
    }
}
