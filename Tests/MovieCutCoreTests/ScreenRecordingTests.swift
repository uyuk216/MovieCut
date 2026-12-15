import XCTest
@testable import MovieCutCore

/// 画面収録(X-3)の純粋な部分: 状態遷移・設定の検証・範囲の切り詰め・名前付け。
/// 実物のキャプチャや許可には依存しない。
final class ScreenRecordingTests: XCTestCase {

    private func displayTarget() -> ScreenCaptureTarget {
        ScreenCaptureTarget(kind: .display, displayID: 1, title: "ディスプレイ 1", displayWidth: 1920, displayHeight: 1080)
    }

    // MARK: 状態遷移

    func testStateMachineHappyPath() {
        var m = ScreenRecordingStateMachine()
        XCTAssertEqual(m.phase, .idle)
        XCTAssertTrue(m.canStart)
        XCTAssertFalse(m.canStop)
        XCTAssertTrue(m.transition(to: .preparing))
        XCTAssertTrue(m.transition(to: .recording))
        XCTAssertTrue(m.canStop)
        XCTAssertFalse(m.canStart)
        XCTAssertTrue(m.transition(to: .stopping))
        XCTAssertTrue(m.transition(to: .finished))
        XCTAssertTrue(m.canStart)
        XCTAssertTrue(m.transition(to: .idle))
    }

    func testStateMachineRejectsInvalidTransitions() {
        var m = ScreenRecordingStateMachine()
        XCTAssertFalse(m.transition(to: .recording))   // idle からいきなり収録中にはならない
        XCTAssertFalse(m.transition(to: .finished))
        XCTAssertFalse(m.transition(to: .stopping))
        XCTAssertEqual(m.phase, .idle)
        XCTAssertTrue(m.transition(to: .preparing))
        XCTAssertFalse(m.transition(to: .stopping))    // 準備中は止められない
        XCTAssertTrue(m.transition(to: .failed))       // 準備の失敗は許す
        XCTAssertTrue(m.transition(to: .preparing))    // 失敗からは再試行できる
        XCTAssertTrue(m.transition(to: .recording))
        XCTAssertFalse(m.transition(to: .preparing))
        XCTAssertFalse(m.transition(to: .finished))    // 停止を経ずに完了にはならない
        XCTAssertEqual(m.phase, .recording)
    }

    func testStateMachineReset() {
        var m = ScreenRecordingStateMachine()
        _ = m.transition(to: .preparing)
        _ = m.transition(to: .recording)
        m.reset()
        XCTAssertEqual(m.phase, .idle)
        XCTAssertFalse(m.isActive)
    }

    // MARK: 設定の検証

    func testValidateDisplayOK() {
        let s = ScreenRecordingSettings(target: displayTarget())
        XCTAssertNil(s.validate())
    }

    func testValidateDisplayMissing() {
        var t = displayTarget(); t.displayID = 0
        let s = ScreenRecordingSettings(target: t)
        XCTAssertEqual(s.validate(), .noTargetAvailable)
    }

    func testValidateWindowRequiresID() {
        let t = ScreenCaptureTarget(kind: .window, displayID: 0, windowID: 0, title: "x")
        XCTAssertEqual(ScreenRecordingSettings(target: t).validate(), .noTargetAvailable)
        let ok = ScreenCaptureTarget(kind: .window, displayID: 0, windowID: 42, title: "x")
        XCTAssertNil(ScreenRecordingSettings(target: ok).validate())
    }

    func testValidateRegionTooSmall() {
        var t = displayTarget(); t.kind = .region
        t.region = ScreenRecordingRegion(x: 0, y: 0, width: 8, height: 100)
        guard case .invalidRegion = ScreenRecordingSettings(target: t).validate() else {
            return XCTFail("小さい範囲は invalidRegion のはず")
        }
    }

    func testValidateRegionOutsideDisplay() {
        var t = displayTarget(); t.kind = .region
        t.region = ScreenRecordingRegion(x: 5000, y: 0, width: 200, height: 200)
        guard case .invalidRegion = ScreenRecordingSettings(target: t).validate() else {
            return XCTFail("画面外の範囲は invalidRegion のはず")
        }
    }

    func testValidateRegionOKAndClamp() {
        var t = displayTarget(); t.kind = .region
        t.region = ScreenRecordingRegion(x: 1800, y: 900, width: 400, height: 400)
        let s = ScreenRecordingSettings(target: t)
        XCTAssertNil(s.validate())
        let clamped = s.clampedToDisplay
        XCTAssertEqual(clamped.target.region?.width, 120)   // 1920 - 1800
        XCTAssertEqual(clamped.target.region?.height, 180)  // 1080 - 900
    }

    func testRegionClampedNoOverlap() {
        let r = ScreenRecordingRegion(x: 3000, y: 0, width: 200, height: 200)
        XCTAssertNil(r.clamped(toDisplayWidth: 1920, height: 1080))
    }

    func testFpsClampedInInit() {
        XCTAssertEqual(ScreenRecordingSettings(target: displayTarget(), fps: 0).fps, ScreenRecordingSettings.fpsRange.lowerBound)
        XCTAssertEqual(ScreenRecordingSettings(target: displayTarget(), fps: 999).fps, ScreenRecordingSettings.fpsRange.upperBound)
        XCTAssertEqual(ScreenRecordingSettings(target: displayTarget(), fps: 30).fps, 30)
    }

    func testOutputPixelSizeEven() {
        let odd = ScreenCaptureTarget(kind: .display, displayID: 1, title: "d", displayWidth: 1921, displayHeight: 1081)
        XCTAssertEqual(odd.outputPixelSize?.width, 1920)
        XCTAssertEqual(odd.outputPixelSize?.height, 1080)
        var region = displayTarget(); region.kind = .region
        region.region = ScreenRecordingRegion(x: 0, y: 0, width: 641, height: 361)
        XCTAssertEqual(region.outputPixelSize?.width, 640)
        XCTAssertEqual(region.outputPixelSize?.height, 360)
    }

    // MARK: エラーの案内

    func testPermissionErrorHasGuidance() {
        let e = ScreenRecordingError.permissionDenied
        XCTAssertFalse(e.message.isEmpty)
        XCTAssertNotNil(e.guidance)
        XCTAssertTrue(e.guidance!.contains("画面収録"))
        XCTAssertNil(ScreenRecordingError.alreadyRunning.guidance)
    }

    // MARK: 名前付け

    func testFileNaming() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let date = cal.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 12, minute: 3, second: 4))!
        // DateFormatter は実行環境のタイムゾーンで整形するので、名前の形だけを見る
        let name = ScreenRecordingFileNaming.baseName(for: date)
        XCTAssertTrue(name.hasPrefix("画面収録 "))
        let dir = URL(fileURLWithPath: "/tmp/rec")
        let first = ScreenRecordingFileNaming.outputURL(in: dir, date: date) { _ in false }
        XCTAssertEqual(first.pathExtension, "mov")
        let second = ScreenRecordingFileNaming.outputURL(in: dir, date: date) { $0 == first }
        XCTAssertTrue(second.lastPathComponent.contains("-2"))
    }

    // MARK: 一時停止・縮小・小窓(仕様11 拡張)

    func testStateMachinePauseResume() {
        var m = ScreenRecordingStateMachine()
        _ = m.transition(to: .preparing); _ = m.transition(to: .recording)
        XCTAssertTrue(m.canPause)
        XCTAssertTrue(m.transition(to: .paused))
        XCTAssertTrue(m.isPaused); XCTAssertTrue(m.isActive); XCTAssertTrue(m.canStop); XCTAssertTrue(m.canResume)
        XCTAssertFalse(m.transition(to: .preparing))
        XCTAssertTrue(m.transition(to: .recording))
        XCTAssertTrue(m.transition(to: .paused))
        XCTAssertTrue(m.transition(to: .stopping))   // 一時停止中からも停止できる
        XCTAssertTrue(m.transition(to: .finished))
    }

    func testPauseClockDropsAndCompacts() {
        var c = ScreenRecordingPauseClock()
        XCTAssertEqual(c.adjustedTime(for: 0), 0)
        XCTAssertEqual(c.adjustedTime(for: 5), 5)
        XCTAssertTrue(c.pause(at: 5))
        XCTAssertFalse(c.pause(at: 6))               // 二重一時停止は不可
        XCTAssertNil(c.adjustedTime(for: 6))         // 一時停止中は破棄
        XCTAssertNil(c.adjustedTime(for: 9))
        XCTAssertTrue(c.resume())
        XCTAssertFalse(c.resume())
        // 再開後の最初のサンプル(元12秒)は停止開始の5秒位置へ詰まる
        XCTAssertEqual(c.adjustedTime(for: 12), 5)
        XCTAssertEqual(c.adjustedTime(for: 13), 6)
        XCTAssertEqual(c.totalPausedDuration, 7)
    }

    func testPauseClockMultiplePauses() {
        var c = ScreenRecordingPauseClock()
        _ = c.adjustedTime(for: 0)
        XCTAssertTrue(c.pause(at: 2)); XCTAssertTrue(c.resume())
        XCTAssertEqual(c.adjustedTime(for: 4), 2)    // 2秒分詰まる
        XCTAssertTrue(c.pause(at: 6)); XCTAssertTrue(c.resume())
        XCTAssertEqual(c.adjustedTime(for: 10), 4)   // さらに4秒分(合計6秒)詰まる
        XCTAssertEqual(c.adjustedTime(for: 11), 5)
        XCTAssertEqual(c.totalPausedDuration, 6)
    }

    func testPauseClockRepauseBeforeResumeSample() {
        var c = ScreenRecordingPauseClock()
        XCTAssertEqual(c.adjustedTime(for: 0), 0)
        XCTAssertTrue(c.pause(at: 5))
        XCTAssertTrue(c.resume())
        // 再開後、サンプルが1つも来る前に再度の一時停止: 最初の一時停止から
        // 続いているものとして受け付ける(2026-12-15 後追い精査: 以前は false で捨てられていた)
        XCTAssertTrue(c.pause(at: 7))
        XCTAssertTrue(c.isPaused)
        XCTAssertNil(c.adjustedTime(for: 8))         // 一時停止中は破棄
        XCTAssertTrue(c.resume())
        // 区間は最初の停止開始(5)から確定する
        XCTAssertEqual(c.adjustedTime(for: 12), 5)
        XCTAssertEqual(c.totalPausedDuration, 7)
    }

    func testPauseClockElapsedFreezes() {
        var c = ScreenRecordingPauseClock()
        _ = c.pause(at: 3)
        XCTAssertEqual(c.elapsed(sourceElapsed: 3), 3)
        XCTAssertEqual(c.elapsed(sourceElapsed: 8), 3)   // 一時停止中は進まない
        _ = c.resume(); _ = c.adjustedTime(for: 8)
        XCTAssertEqual(c.elapsed(sourceElapsed: 10), 5)
    }

    func testResolutionScale() {
        XCTAssertEqual(ScreenRecordingResolutionScale.full.scaledSize(width: 1920, height: 1080).width, 1920)
        let half = ScreenRecordingResolutionScale.half.scaledSize(width: 1921, height: 1081)
        XCTAssertEqual(half.width, 960); XCTAssertEqual(half.height, 540)   // 偶数丸め
        let s = ScreenRecordingSettings(target: displayTarget(), resolutionScale: .half)
        XCTAssertEqual(s.scaledOutputSize(width: 100, height: 50).width, 50)
    }

    func testNewSettingsDefaults() {
        let s = ScreenRecordingSettings(target: displayTarget())
        XCTAssertFalse(s.includeMicrophone)          // マイクは既定 OFF
        XCTAssertEqual(s.resolutionScale, .full)
        XCTAssertEqual(s.cameraOverlay, .none)
        XCTAssertNil(s.validate())
    }

    func testElapsedText() {
        XCTAssertEqual(ScreenRecordingFileNaming.elapsedText(0), "0:00")
        XCTAssertEqual(ScreenRecordingFileNaming.elapsedText(7.9), "0:07")
        XCTAssertEqual(ScreenRecordingFileNaming.elapsedText(65), "1:05")
        XCTAssertEqual(ScreenRecordingFileNaming.elapsedText(3723), "1:02:03")
    }

    // MARK: アプリ対象(複数アプリ選択)

    func testApplicationKindTitle() {
        XCTAssertEqual(ScreenCaptureSourceKind.applications.title, "アプリ")
        XCTAssertTrue(ScreenCaptureSourceKind.allCases.contains(.applications))
    }

    func testApplicationSelectionCanonicalDedupesAndTrims() {
        let sel = ScreenRecordingApplicationSelection([" com.example.a ", "com.example.b", "com.example.a", "", "  "])
        XCTAssertEqual(sel.bundleIDs, ["com.example.a", "com.example.b"])
        XCTAssertEqual(sel.count, 2)
        XCTAssertFalse(sel.isEmpty)
        XCTAssertTrue(ScreenRecordingApplicationSelection().isEmpty)
    }

    func testApplicationSelectionToggleSelectDeselect() {
        var sel = ScreenRecordingApplicationSelection()
        XCTAssertTrue(sel.toggle("com.example.a"))
        XCTAssertTrue(sel.contains("com.example.a"))
        XCTAssertFalse(sel.toggle("com.example.a"))
        XCTAssertTrue(sel.isEmpty)
        sel.select("com.example.b"); sel.select("com.example.b")
        XCTAssertEqual(sel.bundleIDs, ["com.example.b"])   // 重複して増えない
        sel.deselect("com.example.b")
        XCTAssertTrue(sel.isEmpty)
    }

    func testApplicationSelectionStoredRoundTrip() {
        let sel = ScreenRecordingApplicationSelection(["com.example.b", "com.example.a", "com.example.b"])
        let restored = ScreenRecordingApplicationSelection(storedValue: sel.storedValue)
        XCTAssertEqual(restored, sel)
        XCTAssertEqual(restored.bundleIDs, ["com.example.b", "com.example.a"])
    }

    func testApplicationSelectionPrunesTerminatedApps() {
        let sel = ScreenRecordingApplicationSelection(["com.example.a", "com.example.gone", "com.example.b"])
        let running = ["com.example.a", "com.example.b", "com.example.other"]
        XCTAssertEqual(sel.pruned(toRunningBundleIDs: running).bundleIDs, ["com.example.a", "com.example.b"])
        XCTAssertEqual(sel.missing(fromRunningBundleIDs: running), ["com.example.gone"])
        XCTAssertEqual(sel.pruned(toRunningBundleIDs: []).bundleIDs, [])
    }

    func testApplicationTargetNormalizesBundleIDs() {
        var t = displayTarget(); t.kind = .applications
        t.applicationBundleIDs = ["com.example.a", "com.example.a", " com.example.b "]
        // Target の init で正規形になる(直接代入は素の配列なので init 経由で確認する)
        let built = ScreenCaptureTarget(kind: .applications, displayID: 1, title: "d",
                                        displayWidth: 1920, displayHeight: 1080,
                                        applicationBundleIDs: ["com.example.a", "com.example.a", " com.example.b "])
        XCTAssertEqual(built.applicationBundleIDs, ["com.example.a", "com.example.b"])
        XCTAssertEqual(built.applicationSelection.bundleIDs, ["com.example.a", "com.example.b"])
        XCTAssertEqual(t.kind, .applications)
    }

    func testValidateApplicationsRequiresSelection() {
        var t = displayTarget(); t.kind = .applications
        guard case .invalidSettings = ScreenRecordingSettings(target: t).validate() else {
            return XCTFail("アプリ未選択は invalidSettings のはず")
        }
        t.applicationBundleIDs = ["com.example.a"]
        XCTAssertNil(ScreenRecordingSettings(target: t).validate())
        // ディスプレイが無ければ対象なし
        var noDisplay = t; noDisplay.displayID = 0
        XCTAssertEqual(ScreenRecordingSettings(target: noDisplay).validate(), .noTargetAvailable)
    }

    func testApplicationOutputPixelSizeUsesDisplay() {
        let t = ScreenCaptureTarget(kind: .applications, displayID: 1, title: "d",
                                    displayWidth: 1921, displayHeight: 1081,
                                    applicationBundleIDs: ["com.example.a"])
        XCTAssertEqual(t.outputPixelSize?.width, 1920)
        XCTAssertEqual(t.outputPixelSize?.height, 1080)
    }

    func testApplicationTrackerContinuesThenAllTerminated() {
        var tracker = ScreenRecordingApplicationTracker(
            selection: ScreenRecordingApplicationSelection(["com.example.a", "com.example.b"]))
        XCTAssertEqual(tracker.noteTermination(of: "com.example.other"), .notTracked)
        XCTAssertEqual(tracker.noteTermination(of: "com.example.a"), .continues(terminatedBundleID: "com.example.a"))
        XCTAssertEqual(tracker.remainingBundleIDs, ["com.example.b"])
        XCTAssertFalse(tracker.allTerminated)
        XCTAssertEqual(tracker.noteTermination(of: "com.example.a"), .notTracked)   // 二重通知は無視
        XCTAssertEqual(tracker.noteTermination(of: "com.example.b"), .allTerminated(terminatedBundleID: "com.example.b"))
        XCTAssertTrue(tracker.allTerminated)
        XCTAssertEqual(tracker.remainingBundleIDs, [])
    }

    func testApplicationTrackerSingleApp() {
        var tracker = ScreenRecordingApplicationTracker(
            selection: ScreenRecordingApplicationSelection(["com.example.only"]))
        XCTAssertEqual(tracker.noteTermination(of: "com.example.only"), .allTerminated(terminatedBundleID: "com.example.only"))
    }
}
