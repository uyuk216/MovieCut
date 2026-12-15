import Foundation
import Combine
import CoreGraphics
import ScreenCaptureKit
import AVFoundation
import MovieCutCore

// MARK: - 画面収録の許可

/// 画面収録の許可(TCC)の確認と要求。許可が無くてもアプリは落とさず、案内を出すためのもの。
enum ScreenCapturePermission {
    static func isGranted() -> Bool { CGPreflightScreenCaptureAccess() }
    /// OS の確認を出す(まだ決まっていないとき)。すでに拒否されているときは false が返るだけで、案内は画面側が出す。
    @discardableResult
    static func request() -> Bool { CGRequestScreenCaptureAccess() }
}

// MARK: - エンジンの境界(テストで差し替えられるように)

/// 収録対象の一覧(ディスプレイとウィンドウ)。
struct ScreenRecordingTargets: Equatable {
    var displays: [ScreenCaptureTarget] = []
    var windows: [ScreenCaptureTarget] = []
    /// アプリ対象の選択肢(起動中アプリ。自分自身は含まない)。
    var applications: [ScreenCaptureApplication] = []
}

/// アプリ対象の録画中に選択アプリが終了したことを、エンジンからコントローラへ伝える出来事。
struct ScreenRecordingApplicationTerminationEvent: Equatable {
    /// 今回終了したアプリ。
    var terminated: [ScreenCaptureApplication]
    /// 選択したアプリが全て終了したか(真ならコントローラは自動停止して確定する)。
    var allTerminated: Bool
}

/// 実物のキャプチャを行う部分の境界。本番は `ScreenCaptureKitEngine`、テストは偽物に差し替える。
protocol ScreenRecordingEngine: AnyObject {
    func loadTargets() async throws -> ScreenRecordingTargets
    func start(settings: ScreenRecordingSettings, outputURL: URL) async throws
    func stop() async throws -> URL
    func cancel() async
    func pause() async
    func resume() async
    /// 録画は続けるが利用者に伝える注意(マイク/カメラが使えなかった等)。
    var recordingNotices: [String] { get }
    /// アプリ対象のとき、選択アプリの終了を通知する受け口を設定する(nil で解除)。
    func setApplicationTerminationHandler(_ handler: ((ScreenRecordingApplicationTerminationEvent) -> Void)?)
}

extension ScreenRecordingEngine {
    func pause() async {}
    func resume() async {}
    var recordingNotices: [String] { [] }
    func setApplicationTerminationHandler(_ handler: ((ScreenRecordingApplicationTerminationEvent) -> Void)?) {}
}

// MARK: - コントローラ(画面と状態)

/// 画面収録シートの状態と操作。状態遷移は Core の `ScreenRecordingStateMachine` に従い、
/// あり得ない操作(収録中にもう一度開始、など)は静かに無視する。失敗はすべて `error` に日本語で残す。
@MainActor
final class ScreenRecordingController: ObservableObject {
    @Published private(set) var machine = ScreenRecordingStateMachine()
    @Published private(set) var error: ScreenRecordingError?
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var finishedURL: URL?
    @Published private(set) var targets = ScreenRecordingTargets()
    @Published private(set) var permissionGranted = false
    @Published private(set) var isLoadingTargets = false

    // 選択(シートの入力)
    @Published var kind: ScreenCaptureSourceKind = .display
    @Published var displayID: UInt32 = 0
    @Published var windowID: UInt32 = 0
    @Published var regionX: Double = 0
    @Published var regionY: Double = 0
    @Published var regionWidth: Double = 640
    @Published var regionHeight: Double = 360
    /// アプリ対象で選択中のアプリ(bundle ID の集合。正規形は Core の選択モデルが保つ)。
    @Published var applicationSelection = ScreenRecordingApplicationSelection()
    @Published var includeSystemAudio = true
    @Published var includeMicrophone = false
    @Published var resolutionScale: ScreenRecordingResolutionScale = .full
    @Published var cameraOverlay: ScreenRecordingCameraOverlay = .none
    @Published private(set) var notices: [String] = []
    @Published var fps: Int = 30
    /// 保存先フォルダ(既定は「ムービー」)。
    @Published var outputDirectory: URL = ScreenRecordingController.defaultOutputDirectory()

    private let engine: any ScreenRecordingEngine
    private let permissionCheck: () -> Bool
    private let permissionRequest: () -> Bool
    private var startedAt: Date?
    /// 一時停止までに積み上げた経過時間(秒)。一時停止中はタイマーを止め、ここで固定する。
    private var elapsedAccumulated: Double = 0
    private var timerTask: Task<Void, Never>?
    /// 準備中(engine.start の完了待ち)にシートが閉じられた印。開始が済んでも収録へ進めず取り消す。
    private var startCancelled = false

    init(engine: any ScreenRecordingEngine = ScreenCaptureKitEngine(),
         permissionCheck: @escaping () -> Bool = { ScreenCapturePermission.isGranted() },
         permissionRequest: @escaping () -> Bool = { ScreenCapturePermission.request() }) {
        self.engine = engine
        self.permissionCheck = permissionCheck
        self.permissionRequest = permissionRequest
        // 前回の設定を復元する(仕様11 §2: 設定は次回も覚える)
        let d = DataLocations.current.defaults
        if d.object(forKey: "screenRecording.includeSystemAudio") != nil { includeSystemAudio = d.bool(forKey: "screenRecording.includeSystemAudio") }
        includeMicrophone = d.bool(forKey: "screenRecording.includeMicrophone")
        if let raw = d.string(forKey: "screenRecording.resolutionScale"), let v = ScreenRecordingResolutionScale(rawValue: raw) { resolutionScale = v }
        if let raw = d.string(forKey: "screenRecording.cameraOverlay"), let v = ScreenRecordingCameraOverlay(rawValue: raw) { cameraOverlay = v }
        if d.object(forKey: "screenRecording.fps") != nil { fps = d.integer(forKey: "screenRecording.fps") }
        if let stored = d.array(forKey: "screenRecording.applicationBundleIDs") as? [String] {
            applicationSelection = ScreenRecordingApplicationSelection(storedValue: stored)
        }
    }

    private func persistSettings() {
        let d = DataLocations.current.defaults
        d.set(includeSystemAudio, forKey: "screenRecording.includeSystemAudio")
        d.set(includeMicrophone, forKey: "screenRecording.includeMicrophone")
        d.set(resolutionScale.rawValue, forKey: "screenRecording.resolutionScale")
        d.set(cameraOverlay.rawValue, forKey: "screenRecording.cameraOverlay")
        d.set(fps, forKey: "screenRecording.fps")
        d.set(applicationSelection.storedValue, forKey: "screenRecording.applicationBundleIDs")
    }

    /// アプリ対象のチェック切り替え(シートのトグル用)。
    func setApplicationSelected(_ bundleID: String, selected: Bool) {
        if selected { applicationSelection.select(bundleID) } else { applicationSelection.deselect(bundleID) }
    }

    static func defaultOutputDirectory() -> URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    var phase: ScreenRecordingPhase { machine.phase }

    // MARK: 許可

    func refreshPermission() {
        permissionGranted = permissionCheck()
    }

    func requestPermission() {
        _ = permissionRequest()
        refreshPermission()
        if permissionGranted { Task { await refreshTargets() } }
    }

    // MARK: 対象の一覧

    func refreshTargets() async {
        isLoadingTargets = true
        defer { isLoadingTargets = false }
        do {
            targets = try await engine.loadTargets()
            error = nil
            // 前回選んだアプリのうち、すでに終了しているものは選択から外す
            if !applicationSelection.isEmpty {
                applicationSelection = applicationSelection.pruned(toRunningBundleIDs: targets.applications.map(\.bundleID))
            }
            if displayID == 0, let first = targets.displays.first { displayID = first.displayID }
            if windowID == 0, let first = targets.windows.first { windowID = first.windowID }
        } catch let e as ScreenRecordingError {
            error = e
        } catch {
            self.error = .captureFailed("対象の一覧を取得できませんでした: \(error.localizedDescription)")
        }
    }

    // MARK: 設定の組み立て

    /// いまの選択から収録設定を作る。対象が無ければ nil。
    func makeSettings() -> ScreenRecordingSettings? {
        let target: ScreenCaptureTarget?
        switch kind {
        case .display:
            target = targets.displays.first { $0.displayID == displayID }
        case .window:
            target = targets.windows.first { $0.windowID == windowID }
        case .applications:
            guard var base = targets.displays.first(where: { $0.displayID == displayID }) else { target = nil; break }
            base.kind = .applications
            base.applicationSelection = applicationSelection
            target = base
        case .region:
            guard var base = targets.displays.first(where: { $0.displayID == displayID }) else { target = nil; break }
            base.kind = .region
            base.region = ScreenRecordingRegion(x: regionX, y: regionY, width: regionWidth, height: regionHeight)
            target = base
        }
        guard let target else { return nil }
        return ScreenRecordingSettings(target: target, includeSystemAudio: includeSystemAudio, fps: fps, includeMicrophone: includeMicrophone, resolutionScale: resolutionScale, cameraOverlay: cameraOverlay)
    }

    // MARK: 開始・停止

    func startRecording() async {
        guard machine.canStart else { return }
        startCancelled = false
        error = nil
        finishedURL = nil
        refreshPermission()
        guard permissionGranted else {
            machine.transition(to: .preparing)
            machine.transition(to: .failed)
            error = .permissionDenied
            return
        }
        guard let settings = makeSettings() else {
            machine.transition(to: .preparing)
            machine.transition(to: .failed)
            error = .noTargetAvailable
            return
        }
        if let problem = settings.validate() {
            machine.transition(to: .preparing)
            machine.transition(to: .failed)
            error = problem
            return
        }
        machine.transition(to: .preparing)
        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            let url = ScreenRecordingFileNaming.outputURL(in: outputDirectory, date: Date()) {
                FileManager.default.fileExists(atPath: $0.path)
            }
            persistSettings()
            if settings.target.kind == .applications {
                engine.setApplicationTerminationHandler { [weak self] event in
                    Task { @MainActor [weak self] in await self?.handleApplicationTermination(event) }
                }
            } else {
                engine.setApplicationTerminationHandler(nil)
            }
            try await engine.start(settings: settings.clampedToDisplay, outputURL: url)
            notices = engine.recordingNotices
            if startCancelled {
                // 準備中に閉じられた。収録へは進まず、始まってしまったキャプチャを止める
                await engine.cancel()
                return
            }
            machine.transition(to: .recording)
            startedAt = Date()
            elapsedAccumulated = 0
            elapsed = 0
            startTimer()
        } catch let e as ScreenRecordingError {
            guard !startCancelled else { return }   // 閉じられた後の失敗は、利用者に見せない(状態は idle に戻済み)
            machine.transition(to: .failed)
            error = e
        } catch {
            guard !startCancelled else { return }
            machine.transition(to: .failed)
            self.error = .captureFailed("収録を始められませんでした: \(error.localizedDescription)")
        }
    }

    func pauseRecording() async {
        guard machine.canPause else { return }
        await engine.pause()
        guard machine.transition(to: .paused) else { return }
        if let startedAt { elapsedAccumulated += Date().timeIntervalSince(startedAt) }
        startedAt = nil
        stopTimer()
        elapsed = elapsedAccumulated
    }

    func resumeRecording() async {
        guard machine.canResume else { return }
        await engine.resume()
        guard machine.transition(to: .recording) else { return }
        startedAt = Date()
        startTimer()
    }

    /// 選択アプリの終了通知を受けたときの処理。残りがあれば表示だけ出して続け、
    /// 全て終了したら自動停止してファイルを確定する(ウィンドウ対象でストリームが
    /// 止まったら確定するのと同じ考え方を、アプリ対象では終了通知で実現する)。
    func handleApplicationTermination(_ event: ScreenRecordingApplicationTerminationEvent) async {
        guard machine.phase == .recording || machine.phase == .paused else { return }
        for app in event.terminated {
            notices.append("\(app.name)が終了しました")
        }
        if event.allTerminated {
            notices.append("選択したアプリがすべて終了したため、収録を停止します")
            await stopRecording()
        }
    }

    func stopRecording() async {
        guard machine.canStop else { return }
        engine.setApplicationTerminationHandler(nil)
        machine.transition(to: .stopping)
        stopTimer()
        do {
            let url = try await engine.stop()
            finishedURL = url
            machine.transition(to: .finished)
        } catch let e as ScreenRecordingError {
            machine.transition(to: .failed)
            error = e
        } catch {
            machine.transition(to: .failed)
            self.error = .writerFailed("収録の保存に失敗しました: \(error.localizedDescription)")
        }
    }

    /// シートを閉じるときの後片付け(収録中なら取り消す)。
    func cancelIfNeeded() async {
        guard machine.isActive else { return }
        engine.setApplicationTerminationHandler(nil)
        startCancelled = true
        stopTimer()
        await engine.cancel()
        machine.reset()
        error = nil
    }

    /// 終わった/失敗した状態から、もう一度始められる状態へ。
    func backToIdle() {
        if machine.phase == .finished || machine.phase == .failed {
            machine.transition(to: .idle)
            error = nil
            finishedURL = nil
            notices = []
            elapsed = 0
            elapsedAccumulated = 0
        }
    }

    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, let startedAt = self.startedAt else { return }
                self.elapsed = self.elapsedAccumulated + Date().timeIntervalSince(startedAt)
            }
        }
    }

    private func stopTimer() { timerTask?.cancel(); timerTask = nil }
}

// MARK: - ScreenCaptureKit エンジン(本番)

/// ScreenCaptureKit で画面・ウィンドウ・矩形を .mov(H.264)に書く本番エンジン。
/// 自分(Movie Cut)のウィンドウは画面全体・矩形の収録から除く(操作用のシートが映り込まないように)。
/// 失敗はすべて `ScreenRecordingError` で返し、強制アンラップや例外でアプリを落とさない。
final class ScreenCaptureKitEngine: NSObject, ScreenRecordingEngine, SCStreamDelegate, SCStreamOutput {
    private var content: SCShareableContent?
    private var stream: SCStream?
    private var writer: RecordingFileWriter?
    private var outputURL: URL?
    private var micCapture: MicrophoneCapture?
    private var cameraCapture: CameraCapture?
    private(set) var recordingNotices: [String] = []
    /// アプリ対象の終了監視(NSWorkspace の終了通知)。監視はメインキューで受け、
    /// 終了判定そのものは Core の `ScreenRecordingApplicationTracker` が持つ。
    private var applicationTerminationHandler: ((ScreenRecordingApplicationTerminationEvent) -> Void)?
    private var appTerminationObserver: NSObjectProtocol?
    private var appTracker: ScreenRecordingApplicationTracker?
    private var appNames: [String: String] = [:]

    func setApplicationTerminationHandler(_ handler: ((ScreenRecordingApplicationTerminationEvent) -> Void)?) {
        applicationTerminationHandler = handler
    }

    /// 選択アプリの終了監視を始める(録画開始が済んでから呼ぶ)。
    private func beginMonitoringApplications(selection: ScreenRecordingApplicationSelection, names: [String: String]) {
        stopMonitoringApplications()
        appTracker = ScreenRecordingApplicationTracker(selection: selection)
        appNames = names
        appTerminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else { return }
            self?.handleApplicationTerminated(bundleID: bundleID)
        }
    }

    private func handleApplicationTerminated(bundleID: String) {
        guard var tracker = appTracker else { return }
        let outcome = tracker.noteTermination(of: bundleID)
        appTracker = tracker
        switch outcome {
        case .notTracked:
            return
        case .continues, .allTerminated:
            let app = ScreenCaptureApplication(bundleID: bundleID, name: appNames[bundleID] ?? bundleID)
            applicationTerminationHandler?(ScreenRecordingApplicationTerminationEvent(
                terminated: [app], allTerminated: tracker.allTerminated))
        }
    }

    private func stopMonitoringApplications() {
        if let appTerminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appTerminationObserver)
            self.appTerminationObserver = nil
        }
        appTracker = nil
        appNames = [:]
    }
    /// `streamError` と `cancelled` は、デリゲートのキュー・メイン・呼び出し側の別スレッドから触るためロックで守る。
    private let stateLock = NSLock()
    private var _streamError: Error?
    private var _cancelled = false
    private var streamError: Error? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _streamError }
        set { stateLock.lock(); defer { stateLock.unlock() }; _streamError = newValue }
    }
    /// 開始の最中に `cancel()` が呼ばれたか(startCapture の完了を待たずに取り消された印)。
    private var cancelled: Bool {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _cancelled }
        set { stateLock.lock(); defer { stateLock.unlock() }; _cancelled = newValue }
    }

    func loadTargets() async throws -> ScreenRecordingTargets {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            // 一覧の取得自体が許可の壁に当たる代表的な失敗。許可なしとして案内する。
            if !ScreenCapturePermission.isGranted() { throw ScreenRecordingError.permissionDenied }
            throw ScreenRecordingError.captureFailed("対象の一覧を取得できませんでした: \(error.localizedDescription)")
        }
        self.content = content
        let displays = content.displays.map {
            ScreenCaptureTarget(kind: .display, displayID: $0.displayID,
                                title: "ディスプレイ \($0.displayID)(\(Int($0.frame.width))×\(Int($0.frame.height)))",
                                displayWidth: Double($0.frame.width), displayHeight: Double($0.frame.height))
        }
        let windows = content.windows.compactMap { w -> ScreenCaptureTarget? in
            guard w.isOnScreen, w.frame.width >= 16, w.frame.height >= 16 else { return nil }
            let app = w.owningApplication?.applicationName ?? ""
            let title = (w.title?.isEmpty == false) ? w.title! : app
            guard !title.isEmpty else { return nil }
            return ScreenCaptureTarget(kind: .window, displayID: 0, windowID: w.windowID,
                                       title: app.isEmpty ? title : "\(title)(\(app))")
        }
        let ownBundleID = Bundle.main.bundleIdentifier
        var seenAppIDs = Set<String>()
        let applications = content.applications.compactMap { app -> ScreenCaptureApplication? in
            guard !app.bundleIdentifier.isEmpty, app.bundleIdentifier != ownBundleID,
                  !app.applicationName.isEmpty, seenAppIDs.insert(app.bundleIdentifier).inserted else { return nil }
            return ScreenCaptureApplication(bundleID: app.bundleIdentifier, name: app.applicationName)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return ScreenRecordingTargets(displays: displays, windows: windows, applications: applications)
    }

    func start(settings: ScreenRecordingSettings, outputURL: URL) async throws {
        guard stream == nil else { throw ScreenRecordingError.alreadyRunning }
        cancelled = false
        if content == nil { _ = try await loadTargets() }
        guard let content else { throw ScreenRecordingError.noTargetAvailable }

        let filter: SCContentFilter
        let config = SCStreamConfiguration()
        config.queueDepth = 5
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.fps))
        config.capturesAudio = settings.includeSystemAudio
        if settings.includeSystemAudio {
            config.sampleRate = 48000
            config.channelCount = 2
        }
        let ownApps = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }

        switch settings.target.kind {
        case .display:
            guard let display = content.displays.first(where: { $0.displayID == settings.target.displayID }) else {
                throw ScreenRecordingError.noTargetAvailable
            }
            filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            config.width = max(2, Int(filter.contentRect.width * CGFloat(filter.pointPixelScale)))
            config.height = max(2, Int(filter.contentRect.height * CGFloat(filter.pointPixelScale)))
        case .window:
            guard let window = content.windows.first(where: { $0.windowID == settings.target.windowID }) else {
                throw ScreenRecordingError.noTargetAvailable
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
            config.width = max(2, Int(filter.contentRect.width * CGFloat(filter.pointPixelScale)))
            config.height = max(2, Int(filter.contentRect.height * CGFloat(filter.pointPixelScale)))
        case .applications:
            guard let display = content.displays.first(where: { $0.displayID == settings.target.displayID }) else {
                throw ScreenRecordingError.noTargetAvailable
            }
            let wanted = Set(settings.target.applicationBundleIDs)
            let selectedApps = content.applications.filter { wanted.contains($0.bundleIdentifier) }
            guard !selectedApps.isEmpty else { throw ScreenRecordingError.noTargetAvailable }
            // 選んだアプリだけを撮るフィルタ。音声(capturesAudio)もこのフィルタに従うため、
            // システム音声 ON のとき入るのは選んだアプリの音だけになる(ScreenCaptureKit の仕様)。
            filter = SCContentFilter(display: display, including: selectedApps, exceptingWindows: [])
            config.width = max(2, Int(filter.contentRect.width * CGFloat(filter.pointPixelScale)))
            config.height = max(2, Int(filter.contentRect.height * CGFloat(filter.pointPixelScale)))
        case .region:
            guard let display = content.displays.first(where: { $0.displayID == settings.target.displayID }),
                  let region = settings.target.region else {
                throw ScreenRecordingError.invalidRegion("範囲が指定されていません")
            }
            filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            config.sourceRect = region.cgRect
            let scale = CGFloat(filter.pointPixelScale)
            config.width = max(2, Int(region.width * Double(scale)))
            config.height = max(2, Int(region.height * Double(scale)))
        }
        config.width -= config.width % 2
        config.height -= config.height % 2
        // 解像度縮小(仕様11 §2): SCStreamConfiguration の出力寸法で実現する
        let scaled = settings.scaledOutputSize(width: config.width, height: config.height)
        config.width = scaled.width
        config.height = scaled.height

        // マイク/カメラは許可や機器が無くても録画自体は失敗にしない(仕様11 §4・§6)。
        // 使えない場合は無効化して notices で利用者に伝える。
        recordingNotices = []
        var micEnabled = settings.includeMicrophone
        if micEnabled {
            let ok = await MicrophoneCapture.requestPermissionIfNeeded()
            if !ok {
                micEnabled = false
                recordingNotices.append("マイクの許可がなかったため、マイクなしで収録します")
            } else if AVCaptureDevice.default(for: .audio) == nil {
                micEnabled = false
                recordingNotices.append("マイクが見つからなかったため、マイクなしで収録します")
            }
        }
        var overlayEnabled = settings.cameraOverlay
        var camera: CameraCapture? = nil
        if overlayEnabled.isEnabled {
            let ok = await CameraCapture.requestPermissionIfNeeded()
            let cam = CameraCapture()
            if !ok {
                overlayEnabled = .none
                recordingNotices.append("カメラの許可がなかったため、カメラ小窓なしで収録します")
            } else if !cam.hasDevice {
                overlayEnabled = .none
                recordingNotices.append("カメラが見つからなかったため、カメラ小窓なしで収録します")
            } else {
                camera = cam
            }
        }
        cameraCapture = camera

        let writer: RecordingFileWriter
        do {
            writer = try RecordingFileWriter(outputURL: outputURL, width: config.width, height: config.height,
                                             includeAudio: settings.includeSystemAudio,
                                             includeMicrophone: micEnabled,
                                             cameraOverlay: overlayEnabled,
                                             cameraProvider: { [weak camera] in camera?.latestPixelBuffer })
        } catch {
            throw ScreenRecordingError.writerFailed("保存先ファイルを用意できませんでした: \(error.localizedDescription)")
        }
        self.writer = writer
        self.outputURL = outputURL
        streamError = nil

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        // startCapture の完了を待つ間に cancel() が来ても止められるよう、先に保持しておく
        self.stream = stream
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: writer.queue)
            if settings.includeSystemAudio {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: writer.queue)
            }
            if micEnabled {
                let mic = MicrophoneCapture()
                mic.onSample = { [weak writer] buf in writer?.appendMicrophone(buf) }
                if mic.start() {
                    micCapture = mic
                } else {
                    recordingNotices.append("マイクを開始できなかったため、マイクなしで収録します")
                }
            }
            cameraCapture?.start()
            try await stream.startCapture()
        } catch {
            stopMonitoringApplications()
            // 開始に失敗したら、先に動かしたマイクとカメラも必ず止める(残すと次の開始まで
            // 収録し続け、マイクのサンプルは writer が無いまま流れ続ける)
            micCapture?.stop(); micCapture = nil
            cameraCapture?.stop(); cameraCapture = nil
            if self.stream === stream { self.stream = nil }
            if self.writer === writer { self.writer = nil }
            throw ScreenRecordingError.captureFailed("収録を始められませんでした: \(error.localizedDescription)")
        }
        if settings.target.kind == .applications {
            // 開始が確定してから終了監視を始める(開始前の終了は一覧の取り直しで扱う)
            var names: [String: String] = [:]
            for app in content.applications where settings.target.applicationBundleIDs.contains(app.bundleIdentifier) {
                names[app.bundleIdentifier] = app.applicationName
            }
            beginMonitoringApplications(selection: settings.target.applicationSelection, names: names)
        }
        if cancelled {
            // 準備中に取り消された。開始が済んだ分を止めて、できかけのファイルも消す
            stopMonitoringApplications()
            micCapture?.stop(); micCapture = nil
            cameraCapture?.stop(); cameraCapture = nil
            try? await stream.stopCapture()
            await writer.cancel()
            try? FileManager.default.removeItem(at: outputURL)
            if self.stream === stream { self.stream = nil }
            if self.writer === writer { self.writer = nil }
            self.outputURL = nil
            throw ScreenRecordingError.captureFailed("収録の準備中に取り消されました")
        }
    }

    func pause() async { writer?.pause() }

    func resume() async { writer?.resume() }

    func stop() async throws -> URL {
        guard let stream, let writer, let outputURL else { throw ScreenRecordingError.notRecording }
        stopMonitoringApplications()
        micCapture?.stop(); micCapture = nil
        cameraCapture?.stop(); cameraCapture = nil
        do { try await stream.stopCapture() } catch {
            // 停止の失敗でも、書ける分は閉じて返すよう試みる
            NSLog("screen recording stopCapture failed: %@", error.localizedDescription)
        }
        self.stream = nil
        self.writer = nil
        try await writer.finish()
        // ファイルは正常に閉じられた。途中でストリームが止まっていても、書けた分は返す(記録だけ残す)
        if let streamError {
            NSLog("screen recording stream stopped with error: %@", streamError.localizedDescription)
        }
        return outputURL
    }

    func cancel() async {
        cancelled = true
        stopMonitoringApplications()
        micCapture?.stop(); micCapture = nil
        cameraCapture?.stop(); cameraCapture = nil
        if let stream { try? await stream.stopCapture() }
        stream = nil
        if let writer, let outputURL = self.outputURL {
            await writer.cancel()
            try? FileManager.default.removeItem(at: outputURL)
        }
        writer = nil
    }

    // MARK: SCStreamDelegate / SCStreamOutput

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        streamError = error
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            // 収録中のフレームだけを使う(空フレーム・停止中などは状態で見分ける)
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
               let statusRaw = attachments.first?[.status] as? Int,
               let status = SCFrameStatus(rawValue: statusRaw), status != .complete {
                return
            }
            writer?.appendVideo(sampleBuffer)
        case .audio:
            writer?.appendAudio(sampleBuffer)
        default:
            break
        }
    }
}

// MARK: - マイク収録(AVCapture。macOS 14 でも動く方式)

/// マイク音声を CMSampleBuffer で渡す担当。SCStream の capturesMicrophone は macOS 15+ のため使わない。
final class MicrophoneCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let queue = DispatchQueue(label: "jp.local.moviecut.screen-recording-mic")
    var onSample: ((CMSampleBuffer) -> Void)?

    static func requestPermissionIfNeeded() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start() -> Bool {
        guard let device = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        if session.canAddInput(input) { session.addInput(input) }
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        queue.async { [session] in session.startRunning() }
        return true
    }

    func stop() {
        let s = session
        queue.async { if s.isRunning { s.stopRunning() } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        onSample?(sampleBuffer)
    }
}

// MARK: - Webカメラ小窓(AVCapture)

/// カメラ映像の最新フレームを保持する担当。合成は RecordingFileWriter が CIContext で行う。
final class CameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "jp.local.moviecut.screen-recording-camera")
    private let bufferLock = NSLock()
    private var _latest: CVPixelBuffer?
    var latestPixelBuffer: CVPixelBuffer? { bufferLock.lock(); defer { bufferLock.unlock() }; return _latest }
    var hasDevice: Bool { AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified) != nil || AVCaptureDevice.default(for: .video) != nil }

    static func requestPermissionIfNeeded() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    func start() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        if session.canAddInput(input) { session.addInput(input) }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        queue.async { [session] in session.startRunning() }
    }

    func stop() {
        let s = session
        queue.async { if s.isRunning { s.stopRunning() } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        bufferLock.lock(); _latest = pb; bufferLock.unlock()
    }
}

// MARK: - ファイル書き込み(AVAssetWriter)

/// サンプルを受けて .mov に書く担当。直列キューで動き、失敗は握って状態に残す(落とさない)。
final class RecordingFileWriter {
    let queue = DispatchQueue(label: "jp.local.moviecut.screen-recording-writer")
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    /// マイク用の別入力。システム音声とは別トラックにする(編集時に個別調整できるようにするため。
    /// ミックスすると PCM デコード+加算が必要で書き出し経路が不安定になる。仕様11 §4 の
    /// 「ミックスして1本」は Windows 側の方式で、Mac は台帳に理由を明記して別トラックを選ぶ)。
    private let micInput: AVAssetWriterInput?
    private let cameraOverlay: ScreenRecordingCameraOverlay
    private let cameraProvider: () -> CVPixelBuffer?
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    /// 一時停止の PTS 詰め計算(映像・システム音声・マイクで共有する単一の時計)。
    private var pauseClock = ScreenRecordingPauseClock()
    private var lastPTS: CMTime?
    /// 最後に受けたサンプルの終了時刻(PTS+尺)。一時停止の開始点はここ(最後のフレームの直後)。
    private var lastEndSeconds: Double = 0
    private var started = false
    private var failed: Error?
    /// 最後に書いた映像サンプルの時刻。静止画面では映像が止まり音声だけが続くため、終了時刻をここに揃える。
    private var lastVideoPTS: CMTime?

    init(outputURL: URL, width: Int, height: Int, includeAudio: Bool,
         includeMicrophone: Bool = false,
         cameraOverlay: ScreenRecordingCameraOverlay = .none,
         cameraProvider: @escaping () -> CVPixelBuffer? = { nil }) throws {
        self.cameraOverlay = cameraOverlay
        self.cameraProvider = cameraProvider
        writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        videoInput.expectsMediaDataInRealTime = true
        if includeAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000,
            ])
            a.expectsMediaDataInRealTime = true
            audioInput = a
        } else {
            audioInput = nil
        }
        if includeMicrophone {
            let m = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128_000,
            ])
            m.expectsMediaDataInRealTime = true
            micInput = m
        } else {
            micInput = nil
        }
        if writer.canAdd(videoInput) { writer.add(videoInput) }
        if let audioInput, writer.canAdd(audioInput) { writer.add(audioInput) }
        if let micInput, writer.canAdd(micInput) { writer.add(micInput) }
    }

    // MARK: 一時停止

    func pause() {
        queue.async { [self] in _ = pauseClock.pause(at: lastEndSeconds) }
    }

    func resume() {
        queue.async { [self] in _ = pauseClock.resume() }
    }

    /// 元 PTS を一時停止分だけ詰めたコピーを返す。一時停止中のサンプルは nil(破棄)。
    private func adjustedBuffer(_ buffer: CMSampleBuffer) -> CMSampleBuffer? {
        let pts = buffer.presentationTimeStamp
        guard pts.isValid, pts.seconds.isFinite else { return buffer }
        if let lastPTS, pts > lastPTS { self.lastPTS = pts } else if lastPTS == nil { lastPTS = pts }
        let end = pts.seconds + max(0, buffer.duration.seconds)
        if end.isFinite, end > lastEndSeconds { lastEndSeconds = end }
        guard let adj = pauseClock.adjustedTime(for: pts.seconds) else { return nil }
        if adj == pts.seconds { return buffer }
        var timing = CMSampleTimingInfo(duration: buffer.duration,
                                        presentationTimeStamp: CMTime(seconds: adj, preferredTimescale: pts.timescale),
                                        decodeTimeStamp: .invalid)
        var copy: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: buffer,
                                                           sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                           sampleBufferOut: &copy)
        return status == noErr ? copy : buffer
    }

    /// カメラ小窓を画面フレームへ合成したサンプルを返す。失敗時は元のサンプルをそのまま返す(録画を止めない)。
    private func compositedWithCamera(_ buffer: CMSampleBuffer) -> CMSampleBuffer {
        guard cameraOverlay.isEnabled, let screenPB = CMSampleBufferGetImageBuffer(buffer),
              let cameraPB = cameraProvider() else { return buffer }
        let screenW = CVPixelBufferGetWidth(screenPB), screenH = CVPixelBufferGetHeight(screenPB)
        let camW = CVPixelBufferGetWidth(cameraPB), camH = CVPixelBufferGetHeight(cameraPB)
        guard screenW > 0, screenH > 0, camW > 0, camH > 0 else { return buffer }
        let base = CIImage(cvPixelBuffer: screenPB)
        var cam = CIImage(cvPixelBuffer: cameraPB)
        let targetW = Double(screenW) / 5.0
        let scale = targetW / Double(camW)
        let targetH = Double(camH) * scale
        cam = cam.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let margin = max(8.0, Double(screenW) * 0.02)
        let x: Double, y: Double   // CIImage は左下原点
        switch cameraOverlay {
        case .bottomRight: x = Double(screenW) - targetW - margin; y = margin
        case .bottomLeft: x = margin; y = margin
        case .topRight: x = Double(screenW) - targetW - margin; y = Double(screenH) - targetH - margin
        case .topLeft: x = margin; y = Double(screenH) - targetH - margin
        case .none: return buffer
        }
        cam = cam.transformed(by: CGAffineTransform(translationX: x, y: y))
        let composed = cam.composited(over: base)
        var outPB: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                    kCVPixelBufferWidthKey as String: screenW,
                                    kCVPixelBufferHeightKey as String: screenH,
                                    kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
        guard CVPixelBufferCreate(nil, screenW, screenH, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &outPB) == kCVReturnSuccess,
              let outPB else { return buffer }
        ciContext.render(composed, to: outPB)
        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: outPB, formatDescriptionOut: &formatDesc) == noErr,
              let formatDesc else { return buffer }
        var timing = CMSampleTimingInfo(duration: buffer.duration, presentationTimeStamp: buffer.presentationTimeStamp, decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(allocator: nil, imageBuffer: outPB, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: formatDesc, sampleTiming: &timing, sampleBufferOut: &out) == noErr,
              let out else { return buffer }
        return out
    }

    private func beginIfNeeded(at pts: CMTime) {
        guard !started else { return }
        started = true
        if !writer.startWriting() {
            failed = writer.error ?? ScreenRecordingError.writerFailed("ファイルへの書き込みを始められませんでした")
            return
        }
        writer.startSession(atSourceTime: pts)
    }

    func appendVideo(_ buffer: CMSampleBuffer) {
        queue.async { [self] in
            guard failed == nil else { return }
            guard let adjusted = adjustedBuffer(buffer) else { return }   // 一時停止中は破棄
            beginIfNeeded(at: adjusted.presentationTimeStamp)
            guard started, writer.status == .writing, videoInput.isReadyForMoreMediaData else { return }
            let toWrite = compositedWithCamera(adjusted)
            if videoInput.append(toWrite) {
                lastVideoPTS = adjusted.presentationTimeStamp
            } else if let e = writer.error {
                failed = e
            }
        }
    }

    func appendAudio(_ buffer: CMSampleBuffer) {
        queue.async { [self] in
            guard failed == nil, started, writer.status == .writing,
                  let audioInput, audioInput.isReadyForMoreMediaData else { return }
            guard let adjusted = adjustedBuffer(buffer) else { return }
            if !audioInput.append(adjusted), let e = writer.error { failed = e }
        }
    }

    func appendMicrophone(_ buffer: CMSampleBuffer) {
        queue.async { [self] in
            guard failed == nil, started, writer.status == .writing,
                  let micInput, micInput.isReadyForMoreMediaData else { return }
            guard let adjusted = adjustedBuffer(buffer) else { return }
            if !micInput.append(adjusted), let e = writer.error { failed = e }
        }
    }

    func finish() async throws {
        let done = await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                guard started, writer.status == .writing else { c.resume(); return }
                // 音声が映像より長くならないよう、セッションの終わりを最後の映像に揃える
                if let lastVideoPTS { writer.endSession(atSourceTime: lastVideoPTS) }
                videoInput.markAsFinished()
                audioInput?.markAsFinished()
                micInput?.markAsFinished()
                writer.finishWriting { c.resume() }
            }
        }
        _ = done
        if let failed { throw ScreenRecordingError.writerFailed("収録の保存に失敗しました: \(failed.localizedDescription)") }
        if writer.status == .failed, let e = writer.error {
            throw ScreenRecordingError.writerFailed("収録の保存に失敗しました: \(e.localizedDescription)")
        }
        if !started { throw ScreenRecordingError.writerFailed("映像を受け取れず、収録できませんでした") }
    }

    func cancel() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if writer.status == .writing || writer.status == .unknown { writer.cancelWriting() }
                c.resume()
            }
        }
    }
}
