import XCTest
import ImageIO
import AVFoundation
import MovieCutCore
@testable import MovieCut

/// 第5波(編集の基本)のアプリ側の配線: 同期ロック・挿入/上書き・マッチフレーム・自動色補正・メニュー。
/// 録音・収録は実機(マイク・カメラ・許可ダイアログ)が要るので、ここではメニューと判定部分だけを見る。
@MainActor
final class EditBasicsAppTests: XCTestCase {

    private func media(_ start: Double, _ dur: Double, offset: Double = 0, src: String = "/m/a.mov") -> Clip {
        var c = ClipEditing.makeMediaClip(path: src, kind: .video, duration: dur, start: start)
        c.offset = offset
        c.srcDuration = 100
        return c
    }

    private func model(_ tracks: [[Clip]]) -> ProjectModel {
        var p = Project.new()
        p.tracks = tracks.enumerated().map { i, clips in var t = Track(name: "L\(i + 1)"); t.clips = clips; return t }
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    // MARK: 同期ロック

    func testSyncLockToggleFromHeaderMenuAndMenuBarWithUndo() throws {
        let m = model([[media(0, 2)], [media(0, 2)]])
        XCTAssertTrue(MenuState(model: m).layerSyncLocked, "既定オン")
        let canvas = TimelineCanvas(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        canvas.model = m
        let item = try XCTUnwrap(canvas.layerContextMenu(row: 1)?.items.first { $0.title.hasPrefix("同期ロック") })
        XCTAssertEqual(item.state, .on)
        (item.target as? MenuAction)?.run()
        XCTAssertEqual(m.project.tracks[1].syncLock, false, "外したときだけ false を書く")
        m.selectLayer(1)
        XCTAssertFalse(MenuState(model: m).layerSyncLocked)
        AppMenu.perform(.layerSyncLock, model: m)
        XCTAssertNil(m.project.tracks[1].syncLock, "掛け直すと書かない(既定)")
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project.tracks[1].syncLock, false)
    }

    // MARK: 挿入・上書き

    func testInsertFromMediaShiftsTargetAndSyncLockedLayersInOneUndo() async throws {
        let m = model([[media(0, 4)], [media(0, 4, src: "/m/b.mov")], [media(3, 2, src: "/m/c.mov")]])
        m.project.tracks[2].syncLock = false
        m.selectLayer(0)
        m.currentTime = 2
        let ok = await m.placeSource(path: "/m/new.mov", sourceIn: 10, duration: 3, mode: .insert, sourceDuration: 60)
        XCTAssertTrue(ok)
        let t0 = m.project.tracks[0].clips
        XCTAssertEqual(t0.map(\.start), [0, 2, 5])
        XCTAssertEqual(t0[1].src, "/m/new.mov")
        XCTAssertEqual(t0[1].offset, 10)
        XCTAssertEqual(t0[2].offset, 2, "分割した右は素材の続きから")
        XCTAssertEqual(m.project.tracks[1].clips.map(\.start), [0, 5], "同期ロックのレイヤーも同じ所で分けてずらす")
        XCTAssertEqual(m.project.tracks[2].clips.map(\.start), [3], "同期ロックを外したレイヤーは動かない")
        XCTAssertTrue(m.project.mediaPool.contains("/m/new.mov"), "素材リストにも入る")
        XCTAssertEqual(m.selectedClipId, t0[1].id)
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project.tracks[0].clips.count, 1, "1 回の Undo で戻る")
        XCTAssertEqual(m.project.tracks[1].clips.map(\.start), [0])
    }

    func testOverwriteFromMediaReplacesRangeOnly() async throws {
        let m = model([[media(0, 10)], [media(0, 10, src: "/m/b.mov")]])
        m.selectLayer(0)
        m.currentTime = 4
        let ok = await m.placeSource(path: "/m/new.mov", sourceIn: 0, duration: 2, mode: .overwrite, sourceDuration: 60)
        XCTAssertTrue(ok)
        XCTAssertEqual(m.project.tracks[0].clips.map(\.start), [0, 4, 6])
        XCTAssertEqual(m.project.tracks[0].clips.map(\.duration), [4, 2, 4])
        XCTAssertEqual(m.project.tracks[1].clips.map(\.start), [0], "上書きは他のレイヤーを動かさない")
    }

    func testInsertIntoLockedTargetIsRefused() async {
        let m = model([[media(0, 4)]])
        m.project.tracks[0].locked = true
        m.selectLayer(0)
        let before = m.project
        let ok = await m.placeSource(path: "/m/new.mov", sourceIn: 0, duration: 1, mode: .insert, sourceDuration: 10)
        XCTAssertFalse(ok)
        XCTAssertEqual(m.project, before)
    }

    func testInsertIntoEmptyProjectCreatesALayer() async {
        let m = model([])
        m.project.tracks = []
        let ok = await m.placeSource(path: "/m/new.mov", sourceIn: 0, duration: nil, mode: .insert, sourceDuration: 3)
        XCTAssertTrue(ok)
        XCTAssertEqual(m.project.tracks.count, 1)
        XCTAssertEqual(m.project.tracks[0].clips.first?.duration, 3)
    }

    // MARK: マッチフレーム

    func testMatchFrameOpensSourceSheetAtTheSourceTime() {
        var fast = media(10, 4, offset: 100); fast.speed = 2
        let m = model([[fast]])
        m.selectedClipId = fast.id
        m.currentTime = 11
        XCTAssertTrue(MenuState(model: m).canMatchFrame)
        AppMenu.perform(.matchFrame, model: m)
        XCTAssertTrue(m.showSourceEditSheet)
        XCTAssertEqual(m.sourceEditRequest?.path, "/m/a.mov")
        XCTAssertEqual(m.sourceEditRequest?.inPoint ?? 0, 102, accuracy: 1e-9)
    }

    func testMatchFrameNeedsPlayheadOnTheSelectedClip() {
        let c = media(10, 4)
        let m = model([[c]])
        m.selectedClipId = c.id
        m.currentTime = 2
        XCTAssertFalse(MenuState(model: m).canMatchFrame)
        XCTAssertFalse(m.matchFrameSelected())
        XCTAssertFalse(m.showSourceEditSheet)
    }

    // MARK: 自動色補正

    func testAutoColorBrightensADarkImageClipInOneUndo() async throws {
        let w = 40, h = 40
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
        ctx.setFillColor(CGColor(srgbRed: 0.25, green: 0.25, blue: 0.25, alpha: 1)); ctx.fill(CGRect(x: 20, y: 0, width: 20, height: 40))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("w5app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("dark.png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        var c = ClipEditing.makeMediaClip(path: url.path, kind: .image, duration: 3, start: 0)
        c.effects = [Effect(.vibrance)]
        let m = model([[c]])
        m.project.width = 192; m.project.height = 108
        m.selectedClipId = c.id
        m.currentTime = 1
        XCTAssertTrue(MenuState(model: m).canAutoColor)
        AppMenu.perform(.autoColor, model: m)
        for _ in 0..<200 where m.clip(c.id)?.effects.count == 1 { try await Task.sleep(nanoseconds: 20_000_000) }
        let fx = try XCTUnwrap(m.clip(c.id)?.effects)
        XCTAssertEqual(fx.first?.kind, "exposure", "\(m.statusText)")
        XCTAssertGreaterThan(fx.first?.params["ev"] ?? 0, 0.3)
        XCTAssertEqual(fx.last?.kind, "vibrance")
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.clip(c.id)?.effects.map(\.kind), ["vibrance"])
    }

    // MARK: メニュー

    func testMenuItemsAreReachableWithoutShortcuts() {
        let all = AppMenuSpec.all(MenuState())
        for cmd in [MenuCommand.captureRecord, .matchFrame, .sourceEdit, .autoColor, .layerSyncLock] {
            let spec = all.first { $0.command == cmd }
            XCTAssertNotNil(spec, "\(cmd)")
            XCTAssertNil(spec?.shortcut, "\(cmd)")
            XCTAssertTrue(L10n.hasEnglish(spec?.title ?? ""), "\(cmd)")
        }
        XCTAssertTrue(EffectKind.allCases.contains(.vibrance), "エフェクト追加の一覧は allCases から自動で並ぶ")
    }

    func testSourceEditMenuNeedsMediaInThePool() {
        let m = model([[media(0, 2)]])
        m.project.mediaPool = []
        XCTAssertFalse(MenuState(model: m).hasMediaPool)
        m.project.mediaPool = ["/m/a.mov"]
        XCTAssertTrue(MenuState(model: m).hasMediaPool)
        AppMenu.perform(.sourceEdit, model: m)
        XCTAssertTrue(m.showSourceEditSheet)
        XCTAssertNil(m.sourceEditRequest?.path)
    }

    // MARK: 録音・収録(判定部分)

    func testRecorderModeExtensionsAreImportableAndNamesDoNotCollide() {
        for mode in CaptureRecorder.Mode.allCases {
            XCTAssertTrue(ClipEditing.isSupportedMedia(path: "x.\(mode.fileExtension)"), "\(mode)")
        }
        XCTAssertEqual(ClipEditing.kindOf(path: "x.m4a"), .audio)
        XCTAssertEqual(ClipEditing.kindOf(path: "x.mov"), .video)
        let dir = URL(fileURLWithPath: "/tmp/rec")
        let date = Date(timeIntervalSince1970: 0)
        let first = CaptureRecorder.outputURL(mode: .voiceOver, in: dir, date: date) { _ in false }
        let second = CaptureRecorder.outputURL(mode: .voiceOver, in: dir, date: date) { $0 == first }
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(second.lastPathComponent.hasSuffix("-2.m4a"))
    }

    func testRecorderSuccessJudgementFollowsTheFinishedKey() {
        XCTAssertTrue(CaptureRecorder.finishedSuccessfully(error: nil))
        XCTAssertTrue(CaptureRecorder.finishedSuccessfully(error: NSError(domain: "x", code: 1, userInfo: [AVErrorRecordingSuccessfullyFinishedKey: true])))
        XCTAssertFalse(CaptureRecorder.finishedSuccessfully(error: NSError(domain: "x", code: 1, userInfo: [AVErrorRecordingSuccessfullyFinishedKey: false])))
        XCTAssertFalse(CaptureRecorder.finishedSuccessfully(error: NSError(domain: "x", code: 1)))
    }

    func testRecorderStopWithoutStartFailsAndStaysIdle() {
        let r = CaptureRecorder()
        var got: Result<URL, CaptureRecorder.RecorderError>?
        r.stop { got = $0 }
        if case .failure = got {} else { XCTFail("始まっていなければ失敗を返す") }
        XCTAssertEqual(r.state, .idle)
        r.cancel()
        XCTAssertEqual(r.state, .idle)
    }
}
