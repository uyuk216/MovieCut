import Foundation
import AppKit
import AVFoundation
import QuartzCore
import MovieCutCore

// MARK: - 音声バックエンドと時計(差し替えてテストできる)

/// 再生用の音声出力。マスタークロック(今どこを鳴らしているか)も返す。
protocol AudioBackend: AnyObject {
    /// 音が実際に流れている(エンジンが動いていて、プレイヤーが再生中)。
    var isRunning: Bool { get }
    /// 音声ファイルを読み込む(以前のものは捨てる)。長さ(秒)を返す。
    func load(url: URL) throws -> Double
    /// 読み込んだ音声を捨てる(無音で再生するとき)。
    func unload()
    /// プロジェクトの time 秒から鳴らし始める(鳴っていれば鳴らし直す)。
    func start(at time: Double) throws
    /// プロジェクトの time 秒から、rate 倍(2 倍・4 倍)の速さで鳴らし始める(シャトル用)。keepPitch が false なら音程も rate 倍に上がる。
    /// 音声が無いバックエンドは何もしない。通常の `start(at:)` で 1 倍に戻る。
    func startShuttle(at time: Double, rate: Double, keepPitch: Bool) throws
    /// 止める(位置は覚えない)。
    func pause()
    /// いま鳴っているプロジェクト時刻(秒)。時計が使えないとき(まだ最初の音が出ていない等)は nil。
    func currentTime() -> Double?
    func shutdown()
    /// 出力デバイスの変更などでエンジンが止まったときの通知先。
    var onConfigurationChange: (() -> Void)? { get set }
}

protocol PlaybackClock {
    /// 単調増加する秒。
    func now() -> Double
}

struct HostClock: PlaybackClock {
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
}

/// AVAudioEngine + AVAudioPlayerNode。時計はプレイヤーノードのサンプル時刻(出力の遅延ぶんは引く)。
final class EngineAudioBackend: AudioBackend {
    private var engine: AVAudioEngine?
    private let player = AVAudioPlayerNode()
    private var file: AVAudioFile?
    private var attached = false
    /// 速さを変える部品を挟んでいるか(挟んでいる間のプレイヤー時刻は素材の時刻で進む)
    private var rateUnit: AVAudioUnit?
    private var rate = 1.0
    private var baseTime = 0.0
    private var observer: NSObjectProtocol?
    var onConfigurationChange: (() -> Void)?

    var isRunning: Bool { (engine?.isRunning ?? false) && player.isPlaying }

    private func makeEngineIfNeeded() -> AVAudioEngine {
        if let e = engine { return e }
        let e = AVAudioEngine()
        engine = e
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in
            self?.onConfigurationChange?()
        }
        return e
    }

    func load(url: URL) throws -> Double {
        let e = makeEngineIfNeeded()
        player.stop()
        let f = try AVAudioFile(forReading: url)
        if !attached { e.attach(player); attached = true } else { e.disconnectNodeOutput(player) }
        e.connect(player, to: e.mainMixerNode, format: f.processingFormat)
        e.prepare()
        file = f
        return Double(f.length) / f.processingFormat.sampleRate
    }

    func unload() {
        player.stop()
        file = nil
    }

    func start(at time: Double) throws {
        guard let f = file, let e = engine else { return }  // 音声なし: エンジンは使わず、呼び出し側がホスト時計で進める
        player.stop()
        route(through: nil, format: f.processingFormat, engine: e)
        rate = 1
        if !e.isRunning { try e.start() }
        let sr = f.processingFormat.sampleRate
        let frame = AVAudioFramePosition(max(0, time) * sr)
        let count = f.length - frame
        if count > 0 {
            // 残りが AVAudioFrameCount の範囲を超える長さでは、変換で落ちないよう頭打ちする
            player.scheduleSegment(f, startingFrame: frame, frameCount: AVAudioFrameCount(min(count, Int64(AVAudioFrameCount.max))), at: nil)
        }
        baseTime = time
        player.play()
    }

    func startShuttle(at time: Double, rate newRate: Double, keepPitch: Bool) throws {
        guard let f = file, let e = engine else { return }
        player.stop()
        route(through: ShuttleAudio.makeRateUnit(rate: newRate, keepPitch: keepPitch), format: f.processingFormat, engine: e)
        rate = newRate
        if !e.isRunning { try e.start() }
        let sr = f.processingFormat.sampleRate
        let frame = AVAudioFramePosition(max(0, time) * sr)
        let count = f.length - frame
        if count > 0 {
            player.scheduleSegment(f, startingFrame: frame, frameCount: AVAudioFrameCount(min(count, Int64(AVAudioFrameCount.max))), at: nil)
        }
        baseTime = time
        player.play()
    }

    /// プレイヤー → (速さの部品) → ミキサー の道を作り直す。部品が同じ種類・同じ速さならそのまま。
    private func route(through unit: AVAudioUnit?, format: AVAudioFormat, engine e: AVAudioEngine) {
        if unit == nil && rateUnit == nil { return }
        e.disconnectNodeOutput(player)
        if let old = rateUnit { e.disconnectNodeOutput(old); e.detach(old); rateUnit = nil }
        if let u = unit {
            e.attach(u)
            e.connect(player, to: u, format: format)
            e.connect(u, to: e.mainMixerNode, format: format)
            rateUnit = u
        } else {
            e.connect(player, to: e.mainMixerNode, format: format)
        }
        e.prepare()
    }

    func pause() { player.stop() }

    func currentTime() -> Double? {
        guard player.isPlaying, let nt = player.lastRenderTime, let pt = player.playerTime(forNodeTime: nt), pt.sampleRate > 0 else { return nil }
        // 「描いた時刻」と「聞こえる時刻」の差(出力遅延)を引く。極端な値は無視する。
        let latency = min(0.3, max(0, engine?.outputNode.presentationLatency ?? 0))
        // 速さの部品を挟んでいるときは、プレイヤーの時刻が素材の時刻(出力の 1 秒で rate 秒進む)
        return baseTime + max(0, Double(pt.sampleTime) / pt.sampleRate - latency * rate)
    }

    func shutdown() {
        player.stop()
        engine?.stop()
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        observer = nil
        engine = nil
        file = nil
        attached = false
        rateUnit = nil
        rate = 1
    }
}

// MARK: - 再生コントローラ

/// ディスプレイリンクの呼び出し先(Objective-C のセレクタが要る)。
private final class DisplayLinkTarget: NSObject {
    let fire: () -> Void
    init(_ fire: @escaping () -> Void) { self.fire = fire }
    @objc func tick(_ link: CADisplayLink) { fire() }
}

/// 再生・一時停止・シーク・コマ送り。音は「プロジェクト全体のミックス(CAF)」をプレイヤーノードで鳴らし、
/// 画面の時刻は毎ティック、音のクロックから読み直す(ずれが溜まらない)。
@MainActor
final class PlaybackController {
    typealias Mixer = (Project, URL) throws -> Double

    weak var model: ProjectModel?
    let backend: AudioBackend
    let clock: PlaybackClock
    let mixer: Mixer
    /// 音声キャッシュの鍵の計算(テストで差し替え可能)。実物は素材ファイルの更新日時を読むため、
    /// メインスレッドでは行わず、必ず背景で呼ぶ(computeKey 経由)。
    var keyMaker: @Sendable (Project) -> AudioCacheKey = { AudioCacheKey.make(for: $0) }
    /// 編集が止まってからミックスを作り直すまでの待ち(秒)。
    var debounce: TimeInterval
    /// ディスプレイリンクが作れないとき(ウィンドウなし)に 60Hz のタイマーで代用する。テストでは切る。
    var timerFallback = true
    /// ディスプレイリンクを付けるビュー(無ければ model.window の contentView)。
    weak var displayHost: NSView?

    private(set) var isPlaying = false { didSet { if oldValue != isPlaying { model?.isPlaying = isPlaying } } }
    /// サウンドレベルメーター用: 再生用ミックスから先に測ったレベル(100 ms ごと)。再生経路には触らず、ミックスの用意ができたときに背景で測る。
    private(set) var levelEnvelope: PlaybackLevelEnvelope?
    private(set) var isPreparing = false
    private(set) var tickCount = 0
    /// ミックスを作り直した回数(検証用)。
    private(set) var rebuildCount = 0
    private(set) var lastMixError: String?
    /// J/K/L シャトルの速度段。停止・通常再生(1 倍)以外のときは音を出さず、時刻だけを速さに合わせて進める。
    private(set) var shuttleState = ShuttleState.stopped
    private var shuttling = false
    private var shuttleClock = 0.0

    private var startT = 0.0, clockStart = 0.0, lastT = 0.0
    private var scrubbing = false
    private var cacheKey: AudioCacheKey?
    private var cacheURL: URL?
    private var failedKey: AudioCacheKey?
    private var buildingKey: AudioCacheKey?
    private var armed = false
    private var generation = 0
    private var debounceTask: Task<Void, Never>?
    /// 再生前のミックス待ち(テストが await する)。
    private(set) var preparation: Task<Void, Never>?
    private var link: CADisplayLink?
    private var timer: Timer?
    private lazy var linkTarget = DisplayLinkTarget { [weak self] in
        MainActor.assumeIsolated { self?.tick() }
    }

    init(model: ProjectModel?, backend: AudioBackend = EngineAudioBackend(), clock: PlaybackClock = HostClock(),
         debounce: TimeInterval = 0.25,
         // 既定のミックス経路は VST3 プロバイダを `AppServices` の共有生成元から渡す(書き出しと同じ音にそろえる)
         mixer: @escaping Mixer = { p, u in try AudioMixer.mixdown(project: p, assets: RenderAssets(), to: u, vst3Provider: AppServices.vst3EffectProvider) }) {
        self.model = model
        self.backend = backend
        self.clock = clock
        self.mixer = mixer
        self.debounce = debounce
        backend.onConfigurationChange = { [weak self] in
            MainActor.assumeIsolated { self?.configurationChanged() }
        }
    }

    deinit {
        backend.shutdown()
        if let u = cacheURL { try? FileManager.default.removeItem(at: u) }
    }

    // MARK: 操作

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        guard let model, !isPlaying, !isPreparing, !model.isLocked else { return }
        model.auditionPlayer.stop()                 // 試聴の短い音は止めて、全体を鳴らす(試聴のオンオフはそのまま)
        model.prewarmTachies()                      // 立ち絵パーツの先読み(済みなら何もしない)
        armed = true
        let end = model.project.endTime
        guard end > 0 else { return }
        shuttleState = .normal   // 早期 return の経路では残さない(空のプロジェクトで L が 2 倍から始まるのを防ぐ)
        if let r = model.activeLoopRange {
            model.currentTime = ExportRangeLoop.startTime(current: model.currentTime, range: r)   // 範囲の外なら範囲の頭から
        } else if model.currentTime >= end - 1e-6 {
            model.currentTime = 0   // 終わりにいるときは先頭から
        }
        // 鍵の計算(素材ファイルの更新日時を読む)は背景で行う。メインスレッドで同期的に読むと、
        // ファイルアクセスが止まったときに画面全体が固まる(BC2-03)。
        isPreparing = true
        preparation = Task { [weak self] in
            guard let self else { return }
            // 準備中に編集が入ったら、最新の状態で準備をやり直して再生を始める(再生を押した意図を消さない)。
            // 編集が続いて収束しない場合だけ諦める(armed を下ろし、状態欄で知らせる)。
            for _ in 0..<Self.maxPreparationAttempts {
                // 計算中に編集が入っていないことが確認できた鍵で判定する(古い版の鍵で始めない)
                guard let (p, key) = await self.freshKey() else {
                    self.isPreparing = false; self.preparation = nil; self.shuttleState = .stopped; return
                }
                if key == self.cacheKey || key == self.failedKey {
                    self.isPreparing = false
                    self.preparation = nil
                    // 前の周で出した「準備中」の表示が残らないようにする(他の文言は消さない)
                    if self.model?.statusText == "音声を準備しています…" { self.model?.statusText = "" }
                    self.begin()
                    return
                }
                self.model?.statusText = "音声を準備しています…"
                await self.rebuild(project: p, key: key)
                if Task.isCancelled { break }
                // 待っている間に編集されていたら、その版の音で始める(鍵が合わなければ作り直す)
                if let (_, nowKey) = await self.freshKey(), nowKey == self.cacheKey || nowKey == self.failedKey {
                    self.isPreparing = false
                    self.preparation = nil
                    if self.model?.statusText == "音声を準備しています…" { self.model?.statusText = "" }
                    self.begin()
                    return
                }
            }
            // 収束しなかった(編集が続いている)。黙って終わらず、押し直してもらえるよう知らせる
            self.isPreparing = false
            self.preparation = nil
            self.armed = false
            self.shuttleState = .stopped   // 再生しないのに .normal を残さない(次の L が 2 倍から始まるのを防ぐ)
            if Task.isCancelled {
                if self.model?.statusText == "音声を準備しています…" { self.model?.statusText = "" }
            } else {
                self.model?.statusText = "編集が続いたため再生を開始できませんでした。もう一度再生してください"
            }
        }
    }

    /// 再生前の準備を、編集に追従してやり直す最大回数。
    static let maxPreparationAttempts = 5

    func pause() {
        guard isPlaying else { return }
        stopInternal()
    }

    /// ⏮: 先頭へ(鳴っていれば先頭から鳴らし直す)。
    func goToStart() { seek(to: 0) }

    /// J(step -1)/ L(step 1): 速さを一段動かす。停止からの J は逆 1 倍、L は順 1 倍(音あり)。
    func shuttle(by step: Int) {
        guard let model, !isPreparing, !model.isLocked, model.project.endTime > 0 else { return }
        applyShuttle(shuttleState.moved(by: step), model: model)
    }

    /// K: 停止。
    func shuttleStop() { pause() }

    private func applyShuttle(_ next: ShuttleState, model: ProjectModel) {
        if next.isStopped { pause(); return }
        if next.speed == 1 {
            // 順 1 倍は通常の再生(音あり)
            if isPlaying {
                if shuttling { shuttling = false; shuttleState = .normal; restartAudio(at: model.currentTime) }
            } else {
                play()
            }
            return
        }
        // 2 倍・4 倍(順方向)は音も同じ速さで鳴らす。逆再生は音を止めて、時刻だけを進める
        if isPlaying && !shuttling { backend.pause() }
        if !isPlaying {
            model.assets.beginExportMode(preview: true)
            isPlaying = true
            scrubbing = false
            startTicking()
        }
        shuttleState = next
        shuttling = true
        shuttleClock = clock.now()
        restartShuttleAudio(at: model.currentTime)
    }

    /// シャトル中の音: 順方向の 2 倍・4 倍は速さを変えて鳴らし、それ以外(逆再生)は止める。
    private func restartShuttleAudio(at t: Double) {
        guard let model else { return }
        let speed = shuttleState.speed
        guard ShuttleAudio.playsAudio(speed: speed) else { backend.pause(); return }
        startT = t; clockStart = clock.now(); lastT = t
        do { try backend.startShuttle(at: t, rate: speed, keepPitch: ShuttleAudio.keepsPitch(in: model.project, at: t)) }
        catch { reportAudioError(error) }
    }

    /// ←/→: 1 コマ(1/fps)ずつ。
    func step(frames: Int) {
        guard let model else { return }
        let end = model.project.endTime
        var t = model.project.frameRate.stepped(from: model.currentTime, frames: frames)
        t = max(0, end > 0 ? min(t, max(end, model.currentTime)) : t)
        seek(to: t)
    }

    /// 時刻を動かす。鳴っていれば、その位置から鳴らし直す。
    func seek(to t: Double) {
        guard let model else { return }
        let nt = max(0, t)
        model.currentTime = nt
        guard isPlaying, !scrubbing else {
            if !isPlaying { model.auditionAtPlayhead() }   // 止まっているとき: 試聴がオンなら、その位置の対象の音だけを鳴らす
            return
        }
        restartAudio(at: nt)
    }

    /// ルーラーのドラッグ中は音を止めておき、離したところから鳴らし直す(細切れに鳴らし直さない)。
    func beginScrub() {
        guard isPlaying, !scrubbing else { return }
        scrubbing = true
        backend.pause()
    }

    func endScrub() {
        guard scrubbing else { return }
        scrubbing = false
        if isPlaying, let model { restartAudio(at: model.currentTime) }
    }

    /// 編集が入った(ProjectModel.edit / Undo)。再生中なら止め、音が変わったならミックスを作り直す。
    func projectDidChange() {
        if isPlaying { stopInternal() }
        scheduleRebuildIfNeeded()
    }

    /// 開いた直後など: 先にミックスを作っておく(再生ボタンですぐ鳴らせるように)。
    func warmUp() {
        armed = true
        scheduleRebuildIfNeeded()
    }

    /// ドキュメントを閉じるとき: 止めて、エンジンと一時ファイルを手放す。
    func shutdown() {
        debounceTask?.cancel(); debounceTask = nil
        preparation?.cancel()
        generation += 1
        if isPlaying { stopInternal() }
        stopTicking()
        backend.shutdown()
        if let u = cacheURL { try? FileManager.default.removeItem(at: u) }
        cacheURL = nil; cacheKey = nil
        levelEnvelope = nil
        model?.assets.endExportMode()
    }

    /// 検証用: いまの状態。
    var debugBackendRunning: Bool { backend.isRunning }

    // MARK: 内部: 開始と停止

    private func restartAudio(at t: Double) {
        if shuttling { restartShuttleAudio(at: t); return }
        startT = t; clockStart = clock.now(); lastT = t
        do { try backend.start(at: t) } catch { reportAudioError(error) }
    }

    private func begin() {
        guard let model else { return }
        let t = model.currentTime
        model.assets.beginExportMode(preview: true)          // 再生中は動画を順次読みにする
        restartAudio(at: t)
        isPlaying = true
        scrubbing = false
        startTicking()
    }

    private func stopInternal() {
        backend.pause()
        stopTicking()
        scrubbing = false
        shuttling = false
        shuttleState = .stopped
        isPlaying = false
        model?.trimLoop = nil                   // 反復再生は止めたら終わり(Space でも止まる)
        model?.assets.endExportMode()           // 止まったら正確なフレーム(generator)に戻す
        model?.previewEpoch += 1                // 止まった位置の絵を描き直させる
    }

    private func reportAudioError(_ e: Error) {
        model?.statusText = "音を出せませんでした: \(e.localizedDescription)"
    }

    private func configurationChanged() {
        guard isPlaying, !scrubbing, let model else { return }
        restartAudio(at: model.currentTime)
    }

    // MARK: 内部: ティック

    /// 毎フレーム。画面の時刻を音のクロックから読み直す。
    func tick() {
        guard isPlaying, !scrubbing, let model else { return }
        tickCount += 1
        if shuttling { tickShuttle(model: model); return }
        var t = backend.currentTime() ?? (startT + clock.now() - clockStart)
        t = max(t, lastT)                        // 巻き戻らない
        if let r = model.activeLoopRange, let back = ExportRangeLoop.wrap(t, range: r) {
            model.currentTime = back             // 範囲ループ: 範囲の終わりで頭へ戻して鳴らし直す
            restartAudio(at: back)
            return
        }
        lastT = t
        let end = model.project.endTime
        if t >= end {
            model.currentTime = end
            stopInternal()
            return
        }
        // 画面に出す時刻はプロジェクトのコマ境界にそろえる(常時)。音のクロックは連続値で、そのまま出すと
        // ディスプレイ更新(60/120Hz)のたびに新しい時刻になり、プレビューが同じコマを何度も
        // 全解像度で描き直して負荷が跳ね上がる(落ちたコマが境界だと字幕が欠けて見え、音も途切れやすい)。
        // コマに無い時刻の絵は存在しないので、そろえても見た目は失われない。
        model.currentTime = displayedTime(t, model: model)
    }

    /// 画面に出す時刻。まずコマ境界へスナップし(常時)、実効階級が minimal のときは追加でプロジェクト fps の
    /// 半分の格子に量子化する(映像の更新間隔が 2 倍。音声はそのまま)。格子はコマ境界の 2 つ分なので、スナップ済みの
    /// 時刻を落としても結果は生の時刻を落とした場合と同じになる。
    /// 格子に落としても、いま表示している時刻より後退はさせない(階級が変わった直後も同じ)。
    private func displayedTime(_ t: Double, model: ProjectModel) -> Double {
        let snapped = model.project.frameRate.snapped(t)
        guard model.currentPreviewTier() == .minimal, model.project.fps > 0 else { return snapped }
        let step = 2 / model.project.fps
        return max(floor(snapped / step) * step, model.currentTime)
    }

    /// シャトル中: 時計の経過 × 速さだけ進める。端に着いたら止まる。
    private func tickShuttle(model: ProjectModel) {
        let now = clock.now()
        let dt = now - shuttleClock
        shuttleClock = now
        let end = model.project.endTime
        let t = model.currentTime + shuttleState.speed * dt
        if t <= 0 && shuttleState.speed < 0 { model.currentTime = 0; stopInternal(); return }
        if t >= end { model.currentTime = end; stopInternal(); return }
        model.currentTime = max(0, t)
    }

    private func startTicking() {
        stopTicking()
        if let host = displayHost ?? model?.window?.contentView {
            let l = host.displayLink(target: linkTarget, selector: #selector(DisplayLinkTarget.tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        } else if timerFallback {
            let tm = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(tm, forMode: .common)
            timer = tm
        }
    }

    private func stopTicking() {
        link?.invalidate(); link = nil
        timer?.invalidate(); timer = nil
    }

    // MARK: 内部: ミックスのキャッシュ

    /// 鍵の計算を背景で行う。鍵には素材ファイルの更新日時が入るため、メインスレッドで同期的に
    /// 計算するとファイルアクセスが止まったときに画面全体が固まる(BC2-03: 起動時のドキュメント復元で発生)。
    /// 鍵が必要な経路(play・編集後の再構築判定)はすべてこちらを通す。
    private func computeKey(for project: Project) async -> AudioCacheKey {
        let maker = keyMaker
        return await Task.detached(priority: .userInitiated) { maker(project) }.value
    }

    /// 現在のプロジェクトの鍵を、計算中に編集が入っていないことを確認して返す。
    /// 鍵の計算は背景で非同期に行うため、計算している間に編集が入ると、計算した鍵が
    /// 今のプロジェクトと対応しなくなる。計算後にプロジェクトが変わっていないことを確認し、
    /// 変わっていたら計算し直す(古い版の鍵・古い版のミックスで再生を始めないため)。
    private func freshKey() async -> (project: Project, key: AudioCacheKey)? {
        while !Task.isCancelled {
            guard let current = model?.project else { return nil }
            let key = await computeKey(for: current)
            if model?.project == current { return (current, key) }
        }
        return nil
    }

    private func scheduleRebuildIfNeeded() {
        guard armed, model != nil else { return }
        debounceTask?.cancel()
        let delay = debounce
        debounceTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled, let self, let model = self.model else { return }
            let p = model.project
            // 鍵の計算(素材ファイルの更新日時を読む)は背景で。比較と世代の扱いは従来どおり
            let key = await self.computeKey(for: p)
            guard !Task.isCancelled else { return }
            // 計算中にさらに編集が入っていたら、その編集側のタスクに任せる(古い版で作り直さない)
            guard model.project == p else { return }
            if key == self.cacheKey || key == self.failedKey || key == self.buildingKey {
                // キャッシュ済みの音に戻ったときは、作りかけの別のミックスが後から読み込まれないよう世代を進める
                if key == self.cacheKey || key == self.failedKey { self.generation += 1 }
                return
            }
            await self.rebuild(project: p, key: key)
        }
    }

    /// ミックスを背景で作り、できたらバックエンドへ読み込む。作っている間に新しい依頼が来たら、古い結果は捨てる。
    func rebuild(project: Project, key: AudioCacheKey) async {
        if key == cacheKey || key == failedKey { return }
        generation += 1
        let gen = generation
        buildingKey = key
        let url = PlaybackTempFiles.newFileURL()
        let mixer = self.mixer
        let assets = model?.assets
        let result: Result<Double, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let d = try mixer(project, url)
                // 口パク用の音量エンベロープも先に作っておく(最初のフレームで待たされないように)
                if let assets { for c in project.allClips where c.type == .voice { if let s = c.src { _ = assets.mouthEnvelope(for: s) } } }
                // ビジュアライザがあれば、合成音声の音量も先に作る(もう 1 回ミックスするので、ある時だけ)
                if let assets, project.allClips.contains(where: { $0.type == .visualizer }) { assets.prepareVisualizers(for: project) }
                return .success(d)
            } catch { return .failure(error) }
        }.value
        guard gen == generation else { if buildingKey == key { buildingKey = nil }; try? FileManager.default.removeItem(at: url); return }  // 古い依頼
        buildingKey = nil
        rebuildCount += 1
        switch result {
        case .success:
            do {
                _ = try backend.load(url: url)
                if let old = cacheURL { try? FileManager.default.removeItem(at: old) }
                cacheURL = url; cacheKey = key; failedKey = nil; lastMixError = nil
                // レベルメーター用に、ミックスを背景で測っておく(再生が始まってから測らないので、再生の負荷にならない)
                let env = await Task.detached(priority: .utility) { PlaybackLevelEnvelope.compute(fromFileAt: url) }.value
                if gen == generation { levelEnvelope = env }
            } catch {
                try? FileManager.default.removeItem(at: url)
                markFailed(key, error)
            }
        case .failure(let e):
            try? FileManager.default.removeItem(at: url)
            markFailed(key, e)
        }
    }

    /// 読めない素材があったとき: 音なしで進める(エラーは状態欄に出す)。
    private func markFailed(_ key: AudioCacheKey, _ error: Error) {
        failedKey = key
        cacheKey = nil
        levelEnvelope = nil
        backend.unload()
        if let old = cacheURL { try? FileManager.default.removeItem(at: old); cacheURL = nil }
        lastMixError = error.localizedDescription
        model?.statusText = "音声を準備できませんでした(無音で再生します): \(error.localizedDescription)"
    }
}
