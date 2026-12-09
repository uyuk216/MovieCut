import XCTest
import AppIntents
@testable import MovieCut
@testable import MovieCutCore

/// バッチS(画面収録 X-3 / Shortcuts・AppleScript X-4)のアプリ側テスト。
/// 実物のキャプチャや TCC の許可には依存しない(エンジンと許可判定を差し替える)。
final class PlatformIntegrationAppTests: XCTestCase {

    // MARK: 偽のエンジン

    final class FakeEngine: ScreenRecordingEngine {
        var targetsToReturn = ScreenRecordingTargets(
            displays: [ScreenCaptureTarget(kind: .display, displayID: 7, title: "ディスプレイ 7", displayWidth: 1920, displayHeight: 1080)],
            windows: [ScreenCaptureTarget(kind: .window, displayID: 0, windowID: 9, title: "メモ帳")],
            applications: [ScreenCaptureApplication(bundleID: "com.example.a", name: "アプリA"),
                           ScreenCaptureApplication(bundleID: "com.example.b", name: "アプリB")])
        private(set) var terminationHandler: ((ScreenRecordingApplicationTerminationEvent) -> Void)?
        func setApplicationTerminationHandler(_ handler: ((ScreenRecordingApplicationTerminationEvent) -> Void)?) {
            terminationHandler = handler
        }
        /// 選択アプリの終了をエンジン側から通知したことにする。
        func emitTermination(_ event: ScreenRecordingApplicationTerminationEvent) { terminationHandler?(event) }
        var startError: Error?
        var stopURL = URL(fileURLWithPath: "/tmp/画面収録テスト.mov")
        private(set) var startedSettings: ScreenRecordingSettings?
        private(set) var startCount = 0
        private(set) var stopCount = 0
        private(set) var cancelCount = 0
        private(set) var pauseCount = 0
        private(set) var resumeCount = 0
        func pause() async { pauseCount += 1 }
        func resume() async { resumeCount += 1 }

        func loadTargets() async throws -> ScreenRecordingTargets { targetsToReturn }
        func start(settings: ScreenRecordingSettings, outputURL: URL) async throws {
            if let startError { throw startError }
            startedSettings = settings
            startCount += 1
        }
        func stop() async throws -> URL { stopCount += 1; return stopURL }
        func cancel() async { cancelCount += 1 }
    }

    /// start が外から解放されるまで終わらない偽のエンジン(準備中にシートが閉じられる競合の再現用)。
    final class SlowStartEngine: ScreenRecordingEngine {
        private var gate: CheckedContinuation<Void, Never>?
        private(set) var startEntered = false
        private(set) var cancelCount = 0
        var startError: Error?

        func loadTargets() async throws -> ScreenRecordingTargets {
            ScreenRecordingTargets(
                displays: [ScreenCaptureTarget(kind: .display, displayID: 7, title: "ディスプレイ 7", displayWidth: 1920, displayHeight: 1080)],
                windows: [])
        }
        func start(settings: ScreenRecordingSettings, outputURL: URL) async throws {
            startEntered = true
            await withCheckedContinuation { gate = $0 }
            if let startError { throw startError }
        }
        func stop() async throws -> URL { URL(fileURLWithPath: "/tmp/x.mov") }
        func cancel() async { cancelCount += 1 }
        func releaseStart() { gate?.resume(); gate = nil }
    }

    @MainActor
    private func makeController(engine: FakeEngine, granted: Bool) -> ScreenRecordingController {
        ScreenRecordingController(engine: engine, permissionCheck: { granted }, permissionRequest: { granted })
    }

    // MARK: 画面収録コントローラ

    @MainActor
    func testPermissionDeniedDoesNotStartEngine() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: false)
        await c.refreshTargets()
        await c.startRecording()
        XCTAssertEqual(c.phase, .failed)
        XCTAssertEqual(c.error, .permissionDenied)
        XCTAssertEqual(engine.startCount, 0)   // 許可が無いときはエンジンに触らない
    }

    @MainActor
    func testCancelDuringPreparingDoesNotEnterRecording() async {
        let engine = SlowStartEngine()
        let c = ScreenRecordingController(engine: engine, permissionCheck: { true }, permissionRequest: { true })
        await c.refreshTargets()
        let starting = Task { @MainActor in await c.startRecording() }
        while !engine.startEntered { await Task.yield() }
        XCTAssertEqual(c.phase, .preparing)

        await c.cancelIfNeeded()   // 準備中にシートが閉じられた
        XCTAssertEqual(c.phase, .idle)
        let cancelsBefore = engine.cancelCount

        engine.releaseStart()      // そのあと開始が完了する
        await starting.value
        XCTAssertEqual(c.phase, .idle)                          // 収録へ進まない
        XCTAssertEqual(engine.cancelCount, cancelsBefore + 1)   // 始まったキャプチャをもう一度止める
        XCTAssertNil(c.error)
    }

    @MainActor
    func testCancelDuringPreparingHidesLateStartFailure() async {
        let engine = SlowStartEngine()
        engine.startError = ScreenRecordingError.captureFailed("準備中に取り消されました")
        let c = ScreenRecordingController(engine: engine, permissionCheck: { true }, permissionRequest: { true })
        await c.refreshTargets()
        let starting = Task { @MainActor in await c.startRecording() }
        while !engine.startEntered { await Task.yield() }
        await c.cancelIfNeeded()
        engine.releaseStart()
        await starting.value
        XCTAssertEqual(c.phase, .idle)
        XCTAssertNil(c.error)   // 古い error が残らない
    }

    @MainActor
    func testStartStopHappyPath() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        XCTAssertEqual(c.displayID, 7)   // 一覧の先頭が選ばれる
        await c.startRecording()
        XCTAssertEqual(c.phase, .recording)
        XCTAssertEqual(engine.startedSettings?.target.displayID, 7)
        XCTAssertEqual(engine.startedSettings?.includeSystemAudio, true)
        await c.stopRecording()
        XCTAssertEqual(c.phase, .finished)
        XCTAssertEqual(c.finishedURL, engine.stopURL)
        XCTAssertEqual(engine.stopCount, 1)
    }

    @MainActor
    func testEngineFailureBecomesFailedState() async {
        let engine = FakeEngine()
        engine.startError = ScreenRecordingError.captureFailed("ダミーの失敗")
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        await c.startRecording()
        XCTAssertEqual(c.phase, .failed)
        XCTAssertEqual(c.error, .captureFailed("ダミーの失敗"))
        // 失敗からはもう一度始められる
        engine.startError = nil
        c.backToIdle()
        await c.startRecording()
        XCTAssertEqual(c.phase, .recording)
    }

    @MainActor
    func testStopWhileIdleIsIgnored() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        await c.stopRecording()
        XCTAssertEqual(c.phase, .idle)
        XCTAssertEqual(engine.stopCount, 0)
    }

    @MainActor
    func testNoTargetSelectedFailsCleanly() async {
        let engine = FakeEngine()
        engine.targetsToReturn = ScreenRecordingTargets()   // 対象ゼロ
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        await c.startRecording()
        XCTAssertEqual(c.phase, .failed)
        XCTAssertEqual(c.error, .noTargetAvailable)
        XCTAssertEqual(engine.startCount, 0)
    }

    @MainActor
    func testRegionSettingsBuiltFromFields() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        c.kind = .region
        c.regionX = 100; c.regionY = 50; c.regionWidth = 800; c.regionHeight = 450
        let settings = c.makeSettings()
        XCTAssertEqual(settings?.target.kind, .region)
        XCTAssertEqual(settings?.target.region, ScreenRecordingRegion(x: 100, y: 50, width: 800, height: 450))
        XCTAssertNil(settings?.validate())
    }

    @MainActor
    func testPauseResumeAndStopFromPaused() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        await c.pauseRecording()   // 収録前は無視される
        XCTAssertEqual(engine.pauseCount, 0)
        await c.startRecording()
        await c.pauseRecording()
        XCTAssertEqual(c.phase, .paused)
        XCTAssertEqual(engine.pauseCount, 1)
        await c.pauseRecording()   // 二重一時停止は無視
        XCTAssertEqual(engine.pauseCount, 1)
        await c.resumeRecording()
        XCTAssertEqual(c.phase, .recording)
        XCTAssertEqual(engine.resumeCount, 1)
        await c.pauseRecording()
        await c.stopRecording()    // 一時停止中から停止できる
        XCTAssertEqual(c.phase, .finished)
        XCTAssertEqual(engine.stopCount, 1)
    }

    @MainActor
    func testNewSettingsFlowToEngine() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        c.includeMicrophone = true
        c.resolutionScale = .half
        c.cameraOverlay = .bottomRight
        await c.startRecording()
        XCTAssertEqual(engine.startedSettings?.includeMicrophone, true)
        XCTAssertEqual(engine.startedSettings?.resolutionScale, .half)
        XCTAssertEqual(engine.startedSettings?.cameraOverlay, .bottomRight)
    }

    @MainActor
    func testApplicationSettingsBuiltFromSelection() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        c.kind = .applications
        c.setApplicationSelected("com.example.b", selected: true)
        c.setApplicationSelected("com.example.a", selected: true)
        c.setApplicationSelected("com.example.b", selected: false)
        let settings = c.makeSettings()
        XCTAssertEqual(settings?.target.kind, .applications)
        XCTAssertEqual(settings?.target.applicationBundleIDs, ["com.example.a"])
        XCTAssertEqual(settings?.target.displayID, 7)
        XCTAssertNil(settings?.validate())
    }

    @MainActor
    func testApplicationStartWithoutSelectionFails() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        c.kind = .applications
        c.applicationSelection = ScreenRecordingApplicationSelection()
        await c.startRecording()
        XCTAssertEqual(c.phase, .failed)
        guard case .invalidSettings = c.error else { return XCTFail("未選択は invalidSettings のはず: \(String(describing: c.error))") }
        XCTAssertEqual(engine.startCount, 0)   // 検証で弾くのでエンジンは呼ばない
    }

    @MainActor
    func testRefreshTargetsPrunesTerminatedAppSelection() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        c.applicationSelection = ScreenRecordingApplicationSelection(["com.example.a", "com.example.gone"])
        await c.refreshTargets()
        XCTAssertEqual(c.applicationSelection.bundleIDs, ["com.example.a"])   // 終了済みは選択から外れる
    }

    @MainActor
    func testApplicationTerminationContinuesThenAutoStops() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        c.kind = .applications
        c.applicationSelection = ScreenRecordingApplicationSelection(["com.example.a", "com.example.b"])
        await c.startRecording()
        XCTAssertEqual(c.phase, .recording)
        XCTAssertEqual(engine.startedSettings?.target.applicationBundleIDs, ["com.example.a", "com.example.b"])
        XCTAssertNotNil(engine.terminationHandler)

        // 1つ終了: 表示だけ出して録画は続く
        engine.emitTermination(ScreenRecordingApplicationTerminationEvent(
            terminated: [ScreenCaptureApplication(bundleID: "com.example.a", name: "アプリA")], allTerminated: false))
        for _ in 0..<50 where c.notices.isEmpty { await Task.yield() }
        XCTAssertTrue(c.notices.contains("アプリAが終了しました"))
        XCTAssertEqual(c.phase, .recording)
        XCTAssertEqual(engine.stopCount, 0)

        // 全部終了: 自動停止してファイルが確定する
        engine.emitTermination(ScreenRecordingApplicationTerminationEvent(
            terminated: [ScreenCaptureApplication(bundleID: "com.example.b", name: "アプリB")], allTerminated: true))
        for _ in 0..<200 where c.phase == .recording || c.phase == .stopping {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(c.phase, .finished)
        XCTAssertEqual(c.finishedURL, engine.stopURL)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertTrue(c.notices.contains("アプリBが終了しました"))
    }

    @MainActor
    func testCancelWhileRecording() async {
        let engine = FakeEngine()
        let c = makeController(engine: engine, granted: true)
        await c.refreshTargets()
        await c.startRecording()
        XCTAssertEqual(c.phase, .recording)
        await c.cancelIfNeeded()
        XCTAssertEqual(c.phase, .idle)
        XCTAssertEqual(engine.cancelCount, 1)
    }

    // MARK: AppleScript の引数変換

    func testScriptArgumentConversion() {
        let url = NSURL(fileURLWithPath: "/tmp/a.mcpjc")
        XCTAssertEqual(ScriptArgumentConversion.path(from: url), "/tmp/a.mcpjc")
        XCTAssertEqual(ScriptArgumentConversion.path(from: "/tmp/b.mcpjc"), "/tmp/b.mcpjc")
        XCTAssertNil(ScriptArgumentConversion.path(from: 42))
        let req = ScriptArgumentConversion.exportRequest(
            directParameter: url,
            arguments: ["output": "/tmp/out.mp4", "preset": "youtube1080"])
        XCTAssertEqual(req?.projectPath, "/tmp/a.mcpjc")
        XCTAssertEqual(req?.outputPath, "/tmp/out.mp4")
        XCTAssertEqual(req?.presetName, "youtube1080")
        XCTAssertNil(ScriptArgumentConversion.exportRequest(directParameter: nil, arguments: nil))
    }

    // MARK: Shortcuts の引数変換

    func testIntentPresetMapping() {
        XCTAssertNil(ExportPresetIntentValue.current.corePresetName)
        XCTAssertEqual(ExportPresetIntentValue.youtube1080.corePresetName, ExportPreset.youtube1080.rawValue)
        XCTAssertEqual(ExportPresetIntentValue.audio.corePresetName, ExportPreset.audio.rawValue)
        // 全ての選択肢が Core のプリセットに対応する(「設定のまま」を除く)
        for value in ExportPresetIntentValue.allCases where value != .current {
            XCTAssertNotNil(ExportPreset(cliName: value.corePresetName!), "\(value)")
        }
    }
}
